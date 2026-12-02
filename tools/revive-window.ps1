# revive-window.ps1 - make a frozen wezterm window draw a fresh frame
#
# Symptom: after a Modern Standby (sleep/lock) cycle the window stays visible
# but its content never changes again. The process is fine: Responding = True,
# main thread idle in MsgWaitForMultipleObjects, no thread spinning. WM_PAINT,
# RedrawWindow and UpdateWindow all succeed and change nothing, and `wezterm cli`
# can no longer connect to the GUI's socket.
#
#   powershell -ExecutionPolicy Bypass -File revive-window.ps1
#
# Steps, each verified by hashing PrintWindow output rather than trusting the
# API return code:
#
#   1. AttachThreadInput + SetForegroundWindow - makes it the foreground window
#      (plain SetForegroundWindow is refused when another app owns the fg lock)
#   2. resize out and back                      - produces a new frame
#   3. DwmFlush                                 - forces DWM to hand over the
#                                                 pending surface
#
# Step 3 is the one that mattered on a real occurrence: the frame hash changed
# only after DwmFlush, from 3F1048317A90AB66A5CDF825 to AED9EF3677CF567335954CAE.
#
# What this does NOT fix: the terminal content behind the frame is frozen at the
# moment of the suspend. You may get a fresh, correctly-composited image of the
# old contents. The control socket stays dead, so `wezterm cli` remains broken.
# If you need a live terminal, close the window and start a new one.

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
public class RV2 {
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr p);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr p);
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool f);
  [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
  [DllImport("dwmapi.dll")] public static extern int DwmFlush();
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
    $r = New-Object RV2+RECT
    [void][RV2]::GetWindowRect($h, [ref]$r)
    $r
}

function Get-FrameHash($h, $w, $ht) {
    if ($w -le 0 -or $ht -le 0) { return '' }
    $bmp = New-Object System.Drawing.Bitmap($w, $ht)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $dc = $g.GetHdc()
    [void][RV2]::PrintWindow($h, $dc, 2)   # PW_RENDERFULLCONTENT
    $g.ReleaseHdc($dc)
    $g.Dispose()
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    $sha = [System.Security.Cryptography.SHA256]::Create().ComputeHash($ms.ToArray())
    $ms.Dispose()
    [BitConverter]::ToString($sha).Replace('-', '').Substring(0, 24)
}

function Set-Foreground($h) {
    $fg = [RV2]::GetForegroundWindow()
    $fgTid = [RV2]::GetWindowThreadProcessId($fg, [IntPtr]::Zero)
    $myTid = [RV2]::GetCurrentThreadId()
    [void][RV2]::AttachThreadInput($myTid, $fgTid, $true)
    [void][RV2]::ShowWindow($h, 9)        # SW_RESTORE
    $ok = [RV2]::SetForegroundWindow($h)
    [void][RV2]::BringWindowToTop($h)
    [void][RV2]::AttachThreadInput($myTid, $fgTid, $false)
    $ok
}

$flags = 0x0002 -bor 0x0004 -bor 0x0010   # NOMOVE | NOZORDER | NOACTIVATE
$fixed = 0

foreach ($h in [RV2]::All()) {
    $owner = 0
    [void][RV2]::GetWindowThreadProcessId($h, [ref]$owner)
    if ($pids -notcontains $owner) { continue }
    if (-not [RV2]::IsWindowVisible($h)) { continue }

    $r = Get-Rect $h
    $w = $r.Right - $r.Left
    $ht = $r.Bottom - $r.Top
    if ($w -lt 200 -or $ht -lt 200) { continue }

    Write-Host ("pid {0} hwnd 0x{1:X}  {2}x{3} at {4},{5}" -f $owner, [int64]$h, $w, $ht, $r.Left, $r.Top)
    $hash = Get-FrameHash $h $w $ht
    Write-Host "  frame hash        : $hash"

    $ok = Set-Foreground $h
    Start-Sleep -Milliseconds 700
    $isFg = [RV2]::GetForegroundWindow() -eq $h
    Write-Host "  set foreground    : call=$ok isForeground=$isFg"

    $smallW = [Math]::Max(320, [int]($w * 0.85))
    $smallH = [Math]::Max(240, [int]($ht * 0.85))
    [void][RV2]::SetWindowPos($h, [IntPtr]::Zero, 0, 0, $smallW, $smallH, $flags)
    Start-Sleep -Milliseconds $HoldMilliseconds
    [void][RV2]::SetWindowPos($h, [IntPtr]::Zero, 0, 0, $w, $ht, $flags)
    Start-Sleep -Milliseconds $HoldMilliseconds
    $afterResize = Get-FrameHash $h $w $ht
    Write-Host "  after resize      : $afterResize  (changed: $($afterResize -ne $hash))"

    $hr = [RV2]::DwmFlush()
    Start-Sleep -Milliseconds 600
    $afterFlush = Get-FrameHash $h $w $ht
    Write-Host "  after DwmFlush    : $afterFlush  (hr=$hr, changed: $($afterFlush -ne $hash))"

    if ($afterFlush -ne $hash) {
        Write-Host '  => new frame committed to the screen'
        $fixed++
    } else {
        Write-Host '  => no new frame; the window is stuck deeper than the compositor'
    }
    Write-Host ''
}

if ($fixed -eq 0) {
    Write-Warning 'No window produced a new frame. Close it and start a new one.'
} else {
    Write-Host "Committed a new frame for $fixed window(s)."
    Write-Host 'The terminal content behind it may still be frozen at the suspend moment;'
    Write-Host 'check that output is advancing before relying on this session.'
}
