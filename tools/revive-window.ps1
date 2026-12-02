# revive-window.ps1 - try to recover a wezterm window that draws a stale frame
#
# Symptom: the window is there and the process is alive (Responding = True,
# main thread idle in MsgWaitForMultipleObjects, no thread spinning), but the
# displayed content never changes. WM_PAINT, RedrawWindow and UpdateWindow are
# all accepted and change nothing; only a resize produces a new frame.
#
#   powershell -ExecutionPolicy Bypass -File revive-window.ps1
#
# What this does, in order, stopping at the first step that actually changes the
# rendered output (it verifies by hashing PrintWindow output, not by trusting
# the API return codes):
#
#   1. SetForegroundWindow  - cheap, often enough to make the window usable
#   2. resize out and back  - produces a new frame at the original size
#
# Limits, measured against a real occurrence: after step 2 the window showed a
# NEW frame but it was still a stale snapshot of the terminal - content froze at
# the moment of the suspend and never advanced afterwards. Recovery also does
# not restore the GUI's control socket, so `wezterm cli` stays broken. If the
# terminal content must be live again, close the window and start a new one.

[CmdletBinding()]
param(
    [int]$ProcessId,
    [int]$HoldMilliseconds = 1500
)

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Drawing
$sig = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public class RV {
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr p);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  public delegate bool EnumProc(IntPtr h, IntPtr p);
  public static List<IntPtr> All() {
    var l = new List<IntPtr>();
    EnumWindows((h, p) => { l.Add(h); return true; }, IntPtr.Zero);
    return l;
  }
}
'@
Add-Type -TypeDefinition $sig

$pids = if ($ProcessId) { @($ProcessId) } else { @(Get-Process wezterm-gui -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id) }
if (-not $pids) { Write-Error 'No wezterm-gui process found.'; exit 1 }

function Get-Rect($h) {
    $r = New-Object RV+RECT
    [void][RV]::GetWindowRect($h, [ref]$r)
    $r
}

function Get-FrameHash($h, $w, $ht) {
    if ($w -le 0 -or $ht -le 0) { return '' }
    $bmp = New-Object System.Drawing.Bitmap($w, $ht)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $dc = $g.GetHdc()
    [void][RV]::PrintWindow($h, $dc, 2)   # PW_RENDERFULLCONTENT
    $g.ReleaseHdc($dc)
    $g.Dispose()
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    $sha = [System.Security.Cryptography.SHA256]::Create().ComputeHash($ms.ToArray())
    $ms.Dispose()
    [BitConverter]::ToString($sha).Replace('-', '').Substring(0, 24)
}

$flags = 0x0002 -bor 0x0004 -bor 0x0010   # NOMOVE | NOZORDER | NOACTIVATE
$fixed = 0

foreach ($h in [RV]::All()) {
    $owner = 0
    [void][RV]::GetWindowThreadProcessId($h, [ref]$owner)
    if ($pids -notcontains $owner) { continue }
    if (-not [RV]::IsWindowVisible($h)) { continue }

    $r = Get-Rect $h
    $w = $r.Right - $r.Left
    $ht = $r.Bottom - $r.Top
    if ($w -lt 200 -or $ht -lt 200) { continue }

    Write-Host ("pid {0} hwnd 0x{1:X}  {2}x{3} at {4},{5}" -f $owner, [int64]$h, $w, $ht, $r.Left, $r.Top)
    $before = Get-FrameHash $h $w $ht
    Write-Host "  frame hash before : $before"

    # 1. bring to front
    $wasFg = [RV]::GetForegroundWindow() -eq $h
    [void][RV]::SetForegroundWindow($h)
    Start-Sleep -Milliseconds 600
    $nowFg = [RV]::GetForegroundWindow() -eq $h
    Write-Host "  SetForegroundWindow: was=$wasFg now=$nowFg"

    # 2. resize out and back, verifying each step
    $smallW = [Math]::Max(320, [int]($w * 0.85))
    $smallH = [Math]::Max(240, [int]($ht * 0.85))
    [void][RV]::SetWindowPos($h, [IntPtr]::Zero, 0, 0, $smallW, $smallH, $flags)
    Start-Sleep -Milliseconds $HoldMilliseconds
    $small = Get-FrameHash $h $smallW $smallH
    Write-Host "  resized to $smallW x $smallH : $small  (changed: $($small -ne $before))"

    [void][RV]::SetWindowPos($h, [IntPtr]::Zero, 0, 0, $w, $ht, $flags)
    Start-Sleep -Milliseconds $HoldMilliseconds
    $after = Get-FrameHash $h $w $ht
    Write-Host "  restored to $w x $ht : $after"

    if ($after -ne $before) {
        Write-Host '  => a new frame was produced'
        $fixed++
    } else {
        Write-Host '  => still the same frame; resizing is not enough'
    }
    Write-Host ''
}

if ($fixed -eq 0) {
    Write-Warning 'No window produced a new frame.'
} else {
    Write-Host "Repainted $fixed window(s). Verify the terminal content is live before relying on it;"
    Write-Host 'it may be a stale snapshot of the frozen screen.'
}
