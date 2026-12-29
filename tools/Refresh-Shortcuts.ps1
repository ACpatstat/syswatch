<#
.SYNOPSIS
    Updates only the descriptions of the three SysWatch shortcuts on the local Desktop.

.DESCRIPTION
    Reads the current version from the version constant in syswatch.ps1.
    Only changes existing shortcuts and never creates new ones.
    Target, arguments, working directory and icon stay the same.
    Uses the local Desktop only (never OneDrive).

    Run:
      powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\Refresh-Shortcuts.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = Join-Path $root 'syswatch.ps1'
$version = $null

foreach ($line in [System.IO.File]::ReadAllLines($source)) {
    if ($line -match '^\s*\$script:Version\s*=\s*''(v?[0-9]+(?:\.[0-9]+)*)''\s*(?:#.*)?$') {
        $version = $Matches[1]
        break
    }
}
if (-not $version) { throw "Could not read the SysWatch version from $source." }

$desktop = Join-Path $env:USERPROFILE 'Desktop'
if ($desktop -match '(?i)OneDrive') { throw "Refusing to use a OneDrive Desktop: $desktop" }
if (-not (Test-Path -LiteralPath $desktop -PathType Container)) { throw "Desktop folder not found: $desktop" }
$desktopItem = Get-Item -LiteralPath $desktop -Force
if (($desktopItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    throw "Refusing to use a linked Desktop folder: $desktop"
}

$shortcuts = @(
    @{ Name = 'SysWatch.lnk';            Description = "SysWatch $version - live log of everything changing on this PC" },
    @{ Name = 'SysWatch Dashboard.lnk';  Description = "SysWatch $version dashboard in your browser" },
    @{ Name = 'SysWatch Auto-Start.lnk'; Description = "SysWatch $version - turn SysWatch auto-start at login on or off" }
)

$wsh = New-Object -ComObject WScript.Shell
foreach ($item in $shortcuts) {
    $path = Join-Path $desktop $item.Name
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Write-Host "Skipped (not found, not created): $path"
        continue
    }
    $file = Get-Item -LiteralPath $path -Force
    if (($file.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Refusing to change a linked shortcut: $path"
    }
    $lnk = $wsh.CreateShortcut($path)
    if ($lnk.Description -ceq $item.Description) {
        Write-Host "Already current: $path | $($lnk.Description)"
        continue
    }
    $target = $lnk.TargetPath
    $arguments = $lnk.Arguments
    $workdir = $lnk.WorkingDirectory
    $icon = $lnk.IconLocation

    $lnk.Description = $item.Description
    $lnk.Save()

    $check = $wsh.CreateShortcut($path)
    if ($check.TargetPath -cne $target -or $check.Arguments -cne $arguments -or
        $check.WorkingDirectory -cne $workdir -or $check.IconLocation -cne $icon -or
        $check.Description -cne $item.Description) {
        throw "Shortcut verification failed: $path"
    }
    Write-Host "Updated: $path | $($check.Description)"
}
