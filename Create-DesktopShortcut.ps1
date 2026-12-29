<#
.SYNOPSIS
    Creates Desktop shortcuts named SysWatch.lnk (starts SysWatch) and
    "SysWatch Dashboard.lnk" (opens the live web dashboard).

.DESCRIPTION
    SysWatch can live in its own folder, for example
    C:\Users\donta\AI-Apps\syswatch, and still be one double-click away
    on the Desktop.

    The shortcut:
      - is saved as  %USERPROFILE%\Desktop\SysWatch.lnk
      - starts       <this folder>\Start-SysWatch.bat
      - uses         <this folder>  as its working folder
      - uses the SysWatch icon style of the Windows command prompt

    A second shortcut "SysWatch Dashboard.lnk" starts
    <this folder>\Start-Dashboard.bat, which opens http://127.0.0.1:8750/

    Run it once (right-click > Run with PowerShell, or from a terminal):
      powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Create-DesktopShortcut.ps1

    Running it again simply recreates (overwrites) the shortcut.
    v6: shortcuts are ALWAYS saved to the local Desktop
    (%USERPROFILE%\Desktop, e.g. C:\Users\donta\Desktop), never to a
    OneDrive folder. If "My Local AI Apps" exists on the local Desktop,
    a copy of SysWatch.lnk is refreshed there too.

    Works on Windows PowerShell 5.1 and PowerShell 7+. No installs needed.
#>
[CmdletBinding()]
param()

# Folder this script lives in.
$scriptDir = $PSScriptRoot
if (-not $scriptDir) { $scriptDir = (Get-Location).Path }

$launcher = Join-Path $scriptDir 'Start-SysWatch.bat'
if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) {
    Write-Host "Start-SysWatch.bat was not found next to this script: $launcher" -ForegroundColor Red
    exit 1
}

# Read the current version from the logger, the single source of truth.
$currentVersion = $null
$loggerSource = Join-Path $scriptDir 'syswatch.ps1'
if (Test-Path -LiteralPath $loggerSource -PathType Leaf) {
    foreach ($line in [System.IO.File]::ReadAllLines($loggerSource)) {
        if ($line -match '^\s*\$script:Version\s*=\s*''(v?[0-9]+(?:\.[0-9]+)*)''\s*(?:#.*)?$') {
            $currentVersion = $Matches[1]
            break
        }
    }
}
$versionLabel = 'SysWatch'
if ($currentVersion) { $versionLabel = 'SysWatch ' + $currentVersion }

# v6: always use the LOCAL Desktop folder, never OneDrive.
$desktop = Join-Path $env:USERPROFILE 'Desktop'
if ($desktop -match '(?i)\\OneDrive') {
    Write-Host "Refusing to write shortcuts into OneDrive: $desktop" -ForegroundColor Red
    exit 1
}
if (-not (Test-Path -LiteralPath $desktop -PathType Container)) {
    Write-Host "Desktop folder not found: $desktop" -ForegroundColor Red
    exit 1
}

$shortcutPath = Join-Path $desktop 'SysWatch.lnk'

try {
    # WScript.Shell is built into Windows and can create .lnk files.
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut($shortcutPath)
    $lnk.TargetPath = $launcher
    $lnk.WorkingDirectory = $scriptDir
    $lnk.Description = "$versionLabel - live log of everything changing on this PC"
    $lnk.WindowStyle = 1
    $cmdIcon = Join-Path $env:SystemRoot 'System32\cmd.exe'
    if (Test-Path -LiteralPath $cmdIcon) { $lnk.IconLocation = $cmdIcon + ',0' }
    $lnk.Save()
} catch {
    Write-Host ("Could not create the shortcut: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}

if (Test-Path -LiteralPath $shortcutPath -PathType Leaf) {
    Write-Host "Desktop shortcut created: $shortcutPath" -ForegroundColor Green
    Write-Host "  Starts:  $launcher"
    Write-Host "  Folder:  $scriptDir"

    # Second shortcut for the live web dashboard.
    $dashLauncher = Join-Path $scriptDir 'Start-Dashboard.bat'
    if (Test-Path -LiteralPath $dashLauncher -PathType Leaf) {
        $dashPath = Join-Path $desktop 'SysWatch Dashboard.lnk'
        try {
            $dlnk = $shell.CreateShortcut($dashPath)
            $dlnk.TargetPath = $dashLauncher
            $dlnk.WorkingDirectory = $scriptDir
            $dlnk.Description = "$versionLabel dashboard in your browser"
            $dlnk.WindowStyle = 1
            if (Test-Path -LiteralPath $cmdIcon) { $dlnk.IconLocation = $cmdIcon + ',0' }
            $dlnk.Save()
            Write-Host "Desktop shortcut created: $dashPath" -ForegroundColor Green
            Write-Host "  Starts:  $dashLauncher"
        } catch {
            Write-Host ("Could not create the dashboard shortcut: " + $_.Exception.Message) -ForegroundColor Yellow
        }
    }
    # v5: third shortcut for the Auto-Start Background Logger menu.
    $autoLauncher = Join-Path $scriptDir 'Toggle-AutoStart.bat'
    if (Test-Path -LiteralPath $autoLauncher -PathType Leaf) {
        $autoPath = Join-Path $desktop 'SysWatch Auto-Start.lnk'
        try {
            $alnk = $shell.CreateShortcut($autoPath)
            $alnk.TargetPath = $autoLauncher
            $alnk.WorkingDirectory = $scriptDir
            $alnk.Description = "$versionLabel - turn SysWatch auto-start at login on or off"
            $alnk.WindowStyle = 1
            if (Test-Path -LiteralPath $cmdIcon) { $alnk.IconLocation = $cmdIcon + ',0' }
            $alnk.Save()
            Write-Host "Desktop shortcut created: $autoPath" -ForegroundColor Green
            Write-Host "  Starts:  $autoLauncher"
        } catch {
            Write-Host ("Could not create the Auto-Start shortcut: " + $_.Exception.Message) -ForegroundColor Yellow
        }
    }
    # v6: refresh the copy in the local "My Local AI Apps" folder, if that folder exists.
    $appsDir = Join-Path $desktop 'My Local AI Apps'
    if ((Test-Path -LiteralPath $appsDir -PathType Container) -and ($appsDir -notmatch '(?i)\\OneDrive')) {
        try {
            Copy-Item -LiteralPath $shortcutPath -Destination (Join-Path $appsDir 'SysWatch.lnk') -Force -ErrorAction Stop
            Write-Host ("Shortcut refreshed: " + (Join-Path $appsDir 'SysWatch.lnk')) -ForegroundColor Green
        } catch {
            Write-Host ("Could not refresh the My Local AI Apps shortcut: " + $_.Exception.Message) -ForegroundColor Yellow
        }
    }
    exit 0
} else {
    Write-Host "The shortcut was not created: $shortcutPath" -ForegroundColor Red
    exit 1
}
