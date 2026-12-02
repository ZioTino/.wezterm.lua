# start-debug.ps1 - launch wezterm with maximum diagnostic logging
#
# WEZTERM_LOG is read once at process start, so it cannot be set after the fact
# or from wezterm.lua. It is also not a document-level setting: use this script
# or set it in the environment before launching.
#
#   powershell -ExecutionPolicy Bypass -File start-debug.ps1
#   powershell -ExecutionPolicy Bypass -File start-debug.ps1 -Quiet   # info only
#
# Each GUI process writes its own log, named after its pid:
#   %USERPROFILE%\.local\share\wezterm\wezterm-gui.exe-log-<pid>.txt
#
# The log file is only created when something is actually logged, so a silent
# run leaves no file at all. With -Quiet (the default level, Info) you get the
# resize warnings and errors only. Without it, every WindowEvent is recorded,
# which is what is needed to tell "the mux stopped delivering content" apart
# from "DWM stopped presenting".

[CmdletBinding()]
param(
    [switch]$Quiet,
    [string[]]$Arguments = @()
)

$ErrorActionPreference = 'Stop'

if ($Quiet) {
    # default level; this is what wezterm uses when WEZTERM_LOG is unset
    $env:WEZTERM_LOG = 'info'
} else {
    # termwindow at debug logs every WindowEvent (Resized, NeedRepaint, ...)
    $env:WEZTERM_LOG = 'wezterm_gui::termwindow=debug,info'
}

$gui = 'C:\Program Files\WezTerm\wezterm-gui.exe'
if (-not (Test-Path $gui)) {
    Write-Error "wezterm-gui.exe not found at $gui"
    exit 1
}

Write-Host "WEZTERM_LOG=$env:WEZTERM_LOG"
Write-Host "config: $env:WEZTERM_CONFIG_FILE"

$before = @(Get-Process wezterm-gui -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
$proc = Start-Process -FilePath $gui -ArgumentList (@('start', '--always-new-process') + $Arguments) -PassThru
Start-Sleep -Seconds 6

# Start-Process returns the launcher; the GUI is whichever pid is new
$after = @(Get-Process wezterm-gui -ErrorAction SilentlyContinue)
$new = $after | Where-Object { $before -notcontains $_.Id }

if (-not $new) {
    Write-Warning 'No new wezterm-gui process appeared; check for a config error.'
    exit 1
}

foreach ($p in $new) {
    $log = Join-Path $env:USERPROFILE ('.local\share\wezterm\wezterm-gui.exe-log-{0}.txt' -f $p.Id)
    Write-Host ("pid {0}  log: {1}" -f $p.Id, $log)
    if (Test-Path $log) {
        Write-Host ("  {0} lines so far" -f @(Get-Content $log).Count)
    } else {
        Write-Host '  (no log file yet - it is created on the first log record)'
    }
}
