<#
.SYNOPSIS
    SysWatch v6.1 - turn the optional Auto-Start Background Logger ON or OFF.

.DESCRIPTION
    When Auto-Start is ON, SysWatch starts quietly in the background every
    time you sign in to Windows, and logs everything to the daily logs in
    the "logs" folder. No terminal window is needed.

    How it works (safe and easy to undo):
      - It creates ONE shortcut named SysWatch-Background.lnk in YOUR OWN
        Windows Startup folder. Windows starts the programs in that folder
        when you sign in.
      - No Administrator rights are needed.
      - Nothing in the registry or in Windows settings is changed.
      - Turning it OFF simply deletes that one shortcut.

    The shortcut starts:
      powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden
        -File "<this folder>\syswatch.ps1" -Headless -WithDashboard

.PARAMETER Action
    Status      - print AUTOSTART=ON or AUTOSTART=OFF and the shortcut path
    Enable      - turn Auto-Start ON (create the Startup shortcut)
    Disable     - turn Auto-Start OFF (remove the Startup shortcut)
    Interactive - show a simple menu (default)

.PARAMETER WithDashboard
    When Auto-Start is ON, also start the live web dashboard hidden at
    sign-in (default: $true). Use -WithDashboard:$false to skip it.

.EXAMPLE
    .\Toggle-AutoStart.ps1
    .\Toggle-AutoStart.ps1 -Action Status
    .\Toggle-AutoStart.ps1 -Action Enable
    .\Toggle-AutoStart.ps1 -Action Disable
#>
[CmdletBinding()]
param(
    [ValidateSet('Status', 'Enable', 'Disable', 'Interactive')]
    [string]$Action = 'Interactive',
    [bool]$WithDashboard = $true,
    # Optional: use a different Startup folder (mainly for testing).
    [string]$StartupDir = ''
)

$scriptDir = $PSScriptRoot
if (-not $scriptDir) { $scriptDir = (Get-Location).Path }
$StateDir   = Join-Path $scriptDir 'state'
$StatusFile = Join-Path $StateDir 'status.json'
$StopFlag   = Join-Path $StateDir 'stop-background.flag'
$SysWatch   = Join-Path $scriptDir 'syswatch.ps1'
$ShortcutName = 'SysWatch-Background.lnk'

function Get-StartupFolder {
    if ($StartupDir) { return $StartupDir }
    $dir = ''
    try { $dir = [Environment]::GetFolderPath('Startup') } catch { $dir = '' }
    if (-not $dir -and $env:APPDATA) {
        $dir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
    }
    return $dir
}

$StartupFolder = Get-StartupFolder
$ShortcutPath = ''
if ($StartupFolder) { $ShortcutPath = Join-Path $StartupFolder $ShortcutName }

function Test-AutoStartOn {
    if (-not $ShortcutPath) { return $false }
    return [bool](Test-Path -LiteralPath $ShortcutPath -PathType Leaf)
}

function Get-PowerShellExe {
    if ($env:SystemRoot) {
        $winPs = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        if (Test-Path -LiteralPath $winPs -PathType Leaf) { return $winPs }
    }
    $cmd = Get-Command pwsh -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return 'pwsh'
}

# Read state\status.json (or $null).
function Read-Status {
    try {
        if (-not (Test-Path -LiteralPath $StatusFile -PathType Leaf)) { return $null }
        $text = [System.IO.File]::ReadAllText($StatusFile)
        if (-not $text -or -not $text.Trim()) { return $null }
        return ($text | ConvertFrom-Json)
    } catch {
        return $null
    }
}

# Is the SysWatch process named in status.json still alive?
function Test-ProcessAlive {
    param($ProcId)
    try {
        $p = Get-Process -Id ([int]$ProcId) -ErrorAction Stop
        return ($null -ne $p)
    } catch {
        return $false
    }
}

# Returns: Running ($true/$false), Mode, Pid
function Get-SysWatchRunState {
    $st = Read-Status
    $result = @{ Running = $false; Mode = ''; ProcId = 0 }
    if (-not $st) { return $result }
    if ($st.PSObject.Properties['mode']) { $result.Mode = [string]$st.mode }
    if ($st.PSObject.Properties['pid']) { try { $result.ProcId = [int]$st.pid } catch { $result.ProcId = 0 } }
    $running = $false
    if ($st.PSObject.Properties['running']) { $running = [bool]$st.running }
    if ($running) {
        if ($result.ProcId -gt 0) {
            $running = Test-ProcessAlive $result.ProcId
        } else {
            # Older status files have no pid: trust "running" only if updated recently.
            try {
                $upd = [datetimeoffset]::Parse([string]$st.updated_at)
                if ((([datetimeoffset]::Now) - $upd).TotalMinutes -gt 5) { $running = $false }
            } catch { }
        }
    }
    $result.Running = $running
    return $result
}

function Enable-AutoStart {
    if (-not $ShortcutPath) {
        Write-Host 'Could not find your Windows Startup folder.' -ForegroundColor Red
        return $false
    }
    if (-not (Test-Path -LiteralPath $SysWatch -PathType Leaf)) {
        Write-Host ('syswatch.ps1 was not found next to this script: ' + $SysWatch) -ForegroundColor Red
        return $false
    }
    if ($env:OS -ne 'Windows_NT') {
        Write-Host 'Auto-Start uses Windows shortcuts and only works on Windows.' -ForegroundColor Yellow
        return $false
    }
    try {
        if (-not (Test-Path -LiteralPath $StartupFolder -PathType Container)) {
            New-Item -ItemType Directory -Path $StartupFolder -Force -ErrorAction Stop | Out-Null
        }
        $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $args = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $SysWatch + '" -Headless'
        if ($WithDashboard) { $args += ' -WithDashboard' }
        $shell = New-Object -ComObject WScript.Shell
        $lnk = $shell.CreateShortcut($ShortcutPath)
        $lnk.TargetPath = $psExe
        $lnk.Arguments = $args
        $lnk.WorkingDirectory = $scriptDir
        $lnk.WindowStyle = 7
        $lnk.Description = 'SysWatch v6.1 - Background Logger (starts hidden at sign-in)'
        $lnk.Save()
    } catch {
        Write-Host ('Could not turn Auto-Start ON: ' + $_.Exception.Message) -ForegroundColor Red
        return $false
    }
    if (Test-AutoStartOn) {
        Write-Host 'Auto-Start is now ON.' -ForegroundColor Green
        Write-Host ('  SysWatch will start quietly in the background each time you sign in to Windows.')
        Write-Host ('  Shortcut: ' + $ShortcutPath)
        Write-Host '  To undo this, choose Turn Auto-Start OFF (or run: Toggle-AutoStart.ps1 -Action Disable).'
        return $true
    }
    Write-Host ('The Startup shortcut was not created: ' + $ShortcutPath) -ForegroundColor Red
    return $false
}

function Disable-AutoStart {
    if (-not $ShortcutPath) {
        Write-Host 'Could not find your Windows Startup folder.' -ForegroundColor Red
        return $false
    }
    if (-not (Test-AutoStartOn)) {
        Write-Host 'Auto-Start is already OFF (no Startup shortcut found).' -ForegroundColor Yellow
        Write-Host ('  Looked for: ' + $ShortcutPath)
        return $true
    }
    try {
        Remove-Item -LiteralPath $ShortcutPath -Force -ErrorAction Stop
    } catch {
        Write-Host ('Could not remove the Startup shortcut: ' + $_.Exception.Message) -ForegroundColor Red
        return $false
    }
    if (-not (Test-AutoStartOn)) {
        Write-Host 'Auto-Start is now OFF.' -ForegroundColor Green
        Write-Host '  SysWatch will no longer start by itself when you sign in.'
        Write-Host '  (A background logger that is running right now keeps running until you stop it or sign out.)'
        return $true
    }
    Write-Host ('The Startup shortcut is still there: ' + $ShortcutPath) -ForegroundColor Red
    return $false
}

function Start-BackgroundLogger {
    $run = Get-SysWatchRunState
    if ($run.Running -and $run.Mode -eq 'background') {
        Write-Host 'The background logger is already running.' -ForegroundColor Yellow
        return
    }
    if (-not (Test-Path -LiteralPath $SysWatch -PathType Leaf)) {
        Write-Host ('syswatch.ps1 was not found: ' + $SysWatch) -ForegroundColor Red
        return
    }
    try {
        if (Test-Path -LiteralPath $StopFlag -PathType Leaf) { Remove-Item -LiteralPath $StopFlag -Force -ErrorAction SilentlyContinue }
        $psExe = Get-PowerShellExe
        $a = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $SysWatch + '" -Headless'
        if ($WithDashboard) { $a += ' -WithDashboard' }
        if ($env:OS -eq 'Windows_NT') {
            [void](Start-Process -FilePath $psExe -ArgumentList $a -WorkingDirectory $scriptDir -WindowStyle Hidden -ErrorAction Stop)
        } else {
            $a = $a.Replace(' -WindowStyle Hidden', '')
            [void](Start-Process -FilePath $psExe -ArgumentList $a -WorkingDirectory $scriptDir -ErrorAction Stop)
        }
        Write-Host 'Background logger started (hidden). It logs to the "logs" folder.' -ForegroundColor Green
        Write-Host '  Open the SysWatch Dashboard to watch it live: http://127.0.0.1:8750/'
    } catch {
        Write-Host ('Could not start the background logger: ' + $_.Exception.Message) -ForegroundColor Red
    }
}

function Stop-BackgroundLogger {
    $run = Get-SysWatchRunState
    if (-not $run.Running) {
        Write-Host 'SysWatch is not running right now.' -ForegroundColor Yellow
        return
    }
    if ($run.Mode -ne 'background') {
        Write-Host 'SysWatch is running in a terminal window, not in the background.' -ForegroundColor Yellow
        Write-Host '  To stop it, click its window and press Q.'
        return
    }
    try {
        if (-not (Test-Path -LiteralPath $StateDir -PathType Container)) {
            New-Item -ItemType Directory -Path $StateDir -Force | Out-Null
        }
        # Ask the background logger to stop cleanly (it checks this file every loop).
        [System.IO.File]::WriteAllText($StopFlag, 'stop')
        Write-Host 'Asking the background logger to stop...' -ForegroundColor DarkCyan
        for ($i = 0; $i -lt 40; $i++) {
            Start-Sleep -Milliseconds 250
            $run = Get-SysWatchRunState
            if (-not $run.Running) { break }
        }
        if (-not $run.Running) {
            Write-Host 'Background logger stopped.' -ForegroundColor Green
        } else {
            Write-Host 'The background logger has not stopped yet. Wait a few seconds and check again.' -ForegroundColor Yellow
        }
    } catch {
        Write-Host ('Could not stop the background logger: ' + $_.Exception.Message) -ForegroundColor Red
    }
}

function Show-Menu {
    while ($true) {
        $on = Test-AutoStartOn
        $run = Get-SysWatchRunState
        $bar = '+' + ('=' * 62) + '+'
        Write-Host ''
        Write-Host $bar -ForegroundColor DarkCyan
        Write-Host '|  SysWatch v6.1 - Auto-Start Background Logger                  |' -ForegroundColor White
        Write-Host $bar -ForegroundColor DarkCyan
        if ($on) { Write-Host '  Auto-Start at sign-in : ON' -ForegroundColor Green }
        else     { Write-Host '  Auto-Start at sign-in : OFF' -ForegroundColor Yellow }
        if ($run.Running) {
            $modeText = $run.Mode
            if (-not $modeText) { $modeText = 'terminal' }
            Write-Host ('  SysWatch right now    : RUNNING (' + $modeText + ' mode)') -ForegroundColor Green
        } else {
            Write-Host '  SysWatch right now    : NOT RUNNING' -ForegroundColor Gray
        }
        Write-Host ''
        Write-Host '  [1] Turn Auto-Start ON    (SysWatch logs quietly from every sign-in)'
        Write-Host '  [2] Turn Auto-Start OFF   (removes the Startup shortcut)'
        Write-Host '  [3] Start Background Logger Now'
        Write-Host '  [4] Stop Background Logger'
        Write-Host '  [Q] Quit'
        Write-Host ''
        Write-Host '  Safe: no admin rights needed. Auto-Start only adds or removes one' -ForegroundColor DarkGray
        Write-Host '  shortcut in your own Startup folder, and is easy to undo.' -ForegroundColor DarkGray
        Write-Host ''
        $choice = ''
        try {
            $choice = (Read-Host 'Choose an option').Trim().ToUpperInvariant()
        } catch {
            return
        }
        Write-Host ''
        switch ($choice) {
            '1' { [void](Enable-AutoStart) }
            '2' { [void](Disable-AutoStart) }
            '3' { Start-BackgroundLogger }
            '4' { Stop-BackgroundLogger }
            'Q' { return }
            default { Write-Host 'Please type 1, 2, 3, 4 or Q.' -ForegroundColor Yellow }
        }
    }
}

switch ($Action) {
    'Status' {
        if (Test-AutoStartOn) { Write-Host 'AUTOSTART=ON' } else { Write-Host 'AUTOSTART=OFF' }
        Write-Host ('Shortcut: ' + $ShortcutPath)
    }
    'Enable'  { if (Enable-AutoStart) { exit 0 } else { exit 1 } }
    'Disable' { if (Disable-AutoStart) { exit 0 } else { exit 1 } }
    default   { Show-Menu }
}
