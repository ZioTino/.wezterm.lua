# revive-window.ps1 - force a stuck wezterm window to repaint
#
# Symptom this addresses: after a Modern Standby (sleep) / lock cycle the
# window shows stale content and never updates, but the process is alive
# (Responding = True, no thread spinning, main thread idle in
# MsgWaitForMultipleObjects). Nothing is queuing a paint, so it just sits there.
#
#   powershell -ExecutionPolicy Bypass -File revive-window.ps1
#
# A real resize is used rather than InvalidateRect: invalidating is
# demonstrably ignored in this state, while SetWindowPos to a different size
# and back forces WINDOWPOSCHANGED -> Resized -> full repaint. Verified against
# a live frozen instance.
#
# This does not recover the mux/socket side. If `wezterm cli list` still fails
# afterwards, the session cannot be driven externally; start a fresh GUI.

[CmdletBinding()]
param(
    [int]$ProcessId,
    [int]$Width,
    [int]$Height,
    [int]$HoldMilliseconds = 1500
)

$ErrorActionPreference = 'Stop'

$sig = @'
using System;
using System.Runtime.InteropServices;
public class RW {
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr p);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  public delegate bool EnumProc(IntPtr h, IntPtr p);
  public static System.Collections.Generic.List<IntPtr> All() {
    var l = new System.Collections.Generic.List<IntPtr>();
    EnumWindows((h, p) => { l.Add(h); return true; }, IntPtr.Zero);
    return l;
  }
}
'@
Add-Type -TypeDefinition $sig

# SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE
$flags = 0x0002 -bor 0x0004 -bor 0x0010

$pids = if ($ProcessId) { @($ProcessId) } else { @(Get-Process wezterm-gui -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id) }
if (-not $pids) { Write-Error 'No wezterm-gui process found.'; exit 1 }

$touched = 0
foreach ($h in [RW]::All()) {
    $owner = 0
    [void][RW]::GetWindowThreadProcessId($h, [ref]$owner)
    if ($pids -notcontains $owner) { continue }
    if (-not [RW]::IsWindowVisible($h)) { continue }

    $r = New-Object RW+RECT
    [void][RW]::GetWindowRect($h, [ref]$r)
    $w = $r.Right - $r.Left
    $ht = $r.Bottom - $r.Top
    if ($w -lt 200 -or $ht -lt 200) { continue }

    # keep the window inside the screen when shrinking
    $smallW = if ($Width)  { $Width }  else { [Math]::Max(300, [int]($w * 0.85)) }
    $smallH = if ($Height) { $Height } else { [Math]::Max(200, [int]($ht * 0.85)) }

    Write-Host ("pid {0} hwnd 0x{1:X}: {2}x{3} -> {4}x{5} -> {2}x{3}" -f $owner, [int64]$h, $w, $ht, $smallW, $smallH)

    [void][RW]::SetWindowPos($h, [IntPtr]::Zero, 0, 0, $smallW, $smallH, $flags)
    Start-Sleep -Milliseconds $HoldMilliseconds
    [void][RW]::SetWindowPos($h, [IntPtr]::Zero, 0, 0, $w, $ht, $flags)
    $touched++
}

if ($touched -eq 0) {
    Write-Warning 'No suitable wezterm window found (need a visible window > 200x200).'
    exit 1
}
Write-Host "Resized $touched window(s). If it is still stale, the paint path is not the problem."
