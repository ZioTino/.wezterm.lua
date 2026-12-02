# capture-freeze.ps1 - grab stuck-stack evidence from wezterm-gui
#
# Run this AFTER wezterm has stopped redrawing. It works on a hung or a live
# process because it attaches noninvasively (`cdb -pv`), which snapshots
# threads and stacks without changing memory or halting the target.
#
#   powershell -ExecutionPolicy Bypass -File capture-freeze.ps1
#
# Output goes to $env:USERPROFILE\wezterm-freeze-<timestamp>\. Nothing is
# uploaded anywhere.

[CmdletBinding()]
param(
    [int[]]$ProcessId,
    [int]$StackFrames = 24,
    [string]$Cdb = 'C:\Program Files (x86)\Windows Kits\10\Debuggers\x64\cdb.exe'
)

$ErrorActionPreference = 'Stop'

function Find-Guis {
    if ($ProcessId) {
        return Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    }
    Get-Process wezterm-gui -ErrorAction SilentlyContinue
}

$guis = @(Find-Guis)
if ($guis.Count -eq 0) {
    Write-Error 'No wezterm-gui process found. Pass -ProcessId if it is running under another user.'
    exit 1
}

$outDir = Join-Path $env:USERPROFILE ('wezterm-freeze-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $outDir | Out-Null
Write-Host "Output: $outDir"

# --- window plumbing ---------------------------------------------------------
$sig = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public class WZ {
  [DllImport("user32.dll")] public static extern bool IsHungAppWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr res);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr p);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int attr, out int val, int size);
  [DllImport("dwmapi.dll")] public static extern int DwmFlush();
  [DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr h, uint f);
  [DllImport("user32.dll")] public static extern bool GetMonitorInfoW(IntPtr m, ref MONITORINFO mi);
  [StructLayout(LayoutKind.Sequential)] public struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }
  public delegate bool EnumProc(IntPtr h, IntPtr p);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  public static List<IntPtr> All() { var l = new List<IntPtr>(); EnumWindows((h,p)=>{ l.Add(h); return true; }, IntPtr.Zero); return l; }
}
'@
Add-Type -TypeDefinition $sig

$probe = @()
foreach ($h in [WZ]::All()) {
    $owner = 0
    [void][WZ]::GetWindowThreadProcessId($h, [ref]$owner)
    if ($guis.Id -notcontains $owner) { continue }
    $title = New-Object System.Text.StringBuilder 256
    [void][WZ]::GetWindowTextW($h, $title, 256)
    $reply = [IntPtr]::Zero
    # WM_NULL with SMTO_ABORTIFHUNG: non-zero back means the message loop answered
    $answered = [WZ]::SendMessageTimeout($h, 0, [IntPtr]::Zero, [IntPtr]::Zero, 2, 500, [ref]$reply) -ne [IntPtr]::Zero
    $r = New-Object WZ+RECT
    [void][WZ]::GetWindowRect($h, [ref]$r)
    $cloaked = 0
    $cloakHr = [WZ]::DwmGetWindowAttribute($h, 14, [ref]$cloaked, 4)   # DWMWA_CLOAKED
    $mi = New-Object WZ+MONITORINFO
    $mi.cbSize = [System.Runtime.InteropServices.Marshal]::SizeOf($mi)
    $mon = [WZ]::MonitorFromWindow($h, 2)   # DEFAULTTONEAREST
    $monText = 'unknown'
    if ([WZ]::GetMonitorInfoW($mon, [ref]$mi)) {
        $monText = '{0},{1} {2}x{3} primary={4}' -f $mi.rcMonitor.Left, $mi.rcMonitor.Top, ($mi.rcMonitor.Right - $mi.rcMonitor.Left), ($mi.rcMonitor.Bottom - $mi.rcMonitor.Top), (($mi.dwFlags -band 1) -ne 0)
    }
    $probe += [pscustomobject]@{
        Hwnd        = ('0x{0:X}' -f [int64]$h)
        Pid         = $owner
        Visible     = [WZ]::IsWindowVisible($h)
        HungFlag    = [WZ]::IsHungAppWindow($h)
        LoopAnswers = $answered
        Cloaked     = ('{0} (hr=0x{1:X8})' -f $cloaked, $cloakHr)
        Monitor     = $monText
        Rect        = '{0},{1} {2}x{3}' -f $r.Left, $r.Top, ($r.Right - $r.Left), ($r.Bottom - $r.Top)
        Title       = $title.ToString()
    }
}
$probeText = $probe | Format-List | Out-String -Width 200
$probeText | Out-File -FilePath (Join-Path $outDir 'windows.txt') -Encoding utf8
Write-Host $probeText

# --- process state -----------------------------------------------------------
foreach ($g in $guis) {
    $g.Refresh()
    $threads = $g.Threads | ForEach-Object {
        [pscustomobject]@{
            Id          = $_.Id
            State       = $_.ThreadState
            WaitReason  = $_.WaitReason
            StartAddr   = ('0x{0:X}' -f [int64]$_.StartAddress)
            CpuMs       = [math]::Round($_.TotalProcessorTime.TotalMilliseconds)
        }
    }
    $path = Join-Path $outDir ("process-{0}.txt" -f $g.Id)
    @(
        "pid            : $($g.Id)"
        "started        : $($g.StartTime)"
        "responding     : $($g.Responding)"
        "private_bytes  : $($g.PrivateMemorySize64)"
        "working_set    : $($g.WorkingSet64)"
        "total_cpu_ms   : $([math]::Round($g.TotalProcessorTime.TotalMilliseconds))"
        "handles        : $($g.HandleCount)"
        "threads        : $($g.Threads.Count)"
        ''
        'per-thread state (one busy thread at high CpuMs in Running is a spin):'
        ($threads | Format-Table -AutoSize | Out-String -Width 200)
    ) | Out-File -FilePath $path -Encoding utf8
    Write-Host (Get-Content $path | Select-Object -First 8)

    # stack sample twice, a moment apart: identical stacks across both samples
    # mean the thread is not progressing
    if (Test-Path $Cdb) {
        foreach ($n in 1, 2) {
            $dump = Join-Path $outDir ("stacks-{0}-{1}.txt" -f $g.Id, $n)
            Write-Host "Sampling stacks (sample $n of 2)..."
            & $Cdb -pv -p $g.Id -c "~*kb $StackFrames; q" 2>&1 |
                Out-File -FilePath $dump -Encoding utf8
            Start-Sleep -Seconds 2
        }
    } else {
        Write-Warning "cdb not found at '$Cdb'; skipped stack sampling (set -Cdb)."
    }
}

# --- wezterm's own log -------------------------------------------------------
$runtime = Join-Path $env:USERPROFILE '.local\share\wezterm'
if (Test-Path $runtime) {
    Get-ChildItem $runtime -Filter '*-log-*.txt' -ErrorAction SilentlyContinue |
        ForEach-Object {
            # filename is <exe>-log-<pid>.txt - pull the pid out of the NAME,
            # never call .Split() on a process id
            if ($_.Name -match '-log-(\d+)\.txt$') {
                $logPid = [int]$Matches[1]
                if ($guis.Id -contains $logPid) {
                    Copy-Item $_.FullName -Destination $outDir -ErrorAction SilentlyContinue
                }
            }
        }
    Copy-Item (Join-Path $runtime 'wezterm.log') -Destination $outDir -ErrorAction SilentlyContinue
}

# If DWM refuses to hand over the surface, the window can be visible but blank.
$flushHr = [WZ]::DwmFlush()
Write-Host "DwmFlush: hr=$flushHr"

Write-Host ''
Write-Host 'Done. The interesting parts:'
Write-Host '  windows.txt            - LoopAnswers=False or HungFlag=True points at the message loop'
Write-Host '  process-<pid>.txt      - a thread stuck Running with growing CpuMs is a spin'
Write-Host '  stacks-<pid>-1/2.txt   - diff the two samples; identical = wedged, different = slow'
Write-Host '  windows.txt            - Check for Cloaked != 0 and which Monitor the window thinks it is on'
Write-Host ''
Write-Host 'If the freeze reproduces, run this and share the folder.'
