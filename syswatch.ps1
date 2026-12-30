<#
.SYNOPSIS
    SysWatch v6.1 - a live, terminal-style logger that shows and records changes
    on your Windows computer in real time.

.DESCRIPTION
    Watches six things at once and prints each change as a colored line:
      [FILE]  files created, modified, deleted or renamed under -Path
      [PROC]  programs (processes) starting and stopping
      [NET ]  network (TCP) connections opening and closing
      [SVC ]  Windows services changing status, installed or removed
      [REG ]  startup / auto-run entries added, changed or removed (registry + Startup folder)
      [EVT ]  new warnings and errors in the Application and System event logs

    New in v6:
      - The live dashboard can start and stop the logger: a background
        logger AND a terminal logger both stop cleanly when
        <StateDir>\stop-background.flag appears (the dashboard's
        "Stop Live Logger" button creates it). status.json always records
        pid and mode ("background" or "terminal").
      - Disk-Space Guard: besides -RetentionDays (14 days), the daily logs
        are kept under -MaxLogSizeMB (default 250 MB). If they grow past
        that, the oldest dated log files are deleted first. Today's active
        log files are never deleted. The settings and the result of the
        last cleanup are saved to <StateDir>\disk-guard.json for the
        dashboard's Disk-Space Guard meter.

    New in v5:
      - Background mode: start with -Headless to log quietly without a
        terminal window (no hotkeys, no banner). Everything is still written
        to the automatic daily logs, the debug log, status.json
        (mode: "background") and the alert hook files, and critical alerts
        are still POSTed to Lighter.
      - -WithDashboard: also make sure the live web dashboard (viewer.ps1)
        is running on localhost, started hidden if it is not.
      - Auto-Start: Toggle-AutoStart.bat (or Toggle-AutoStart.ps1) turns a
        safe, no-admin "start at sign-in" background logger on or off by
        adding or removing a shortcut in your own Startup folder.
      - Stop request: a background logger stops cleanly when
        <StateDir>\stop-background.flag appears (created by
        Toggle-AutoStart.ps1 option 4).

    New in v4:
      - Automatic daily logs: EVERY event from all 6 streams is written, as it
        happens, to <LogDir>\syswatch-YYYY-MM-DD.jsonl (with a
        beginner-friendly plain-English explanation). New files start each
        day at midnight; files older than -RetentionDays are deleted.
      - Live web dashboard: press W (or run Start-Dashboard.bat) to open
        http://127.0.0.1:8750/ , a beginner-friendly searchable view of the logs.
      - Webhook: critical [REG]/[EVT] alerts (and test alerts) are also POSTed
        to the Lighter OpenRGB app at http://127.0.0.1:8742/api/alert.

    New in v3:
      - Critical alerts: every [REG] startup change and every [EVT] warning,
        error, critical or important install/service event is saved as a
        structured alert.
      - Local alert hook: each critical alert is written to
        <StateDir>\latest-alert.json and appended to <StateDir>\alerts.jsonl,
        and <StateDir>\status.json says whether SysWatch is running, so
        another local app (for example an OpenRGB lighting app) can react.
      - Export: the E key saves all critical alerts of the session as JSON
        and CSV files in <ExportDir>.

    Works on Windows PowerShell 5.1 (built into Windows 10/11) and
    PowerShell 7+. No installs needed and no Administrator rights needed
    for the core features.

.PARAMETER Path
    Folder to watch for file changes (including subfolders).
    Default: your user profile folder (C:\Users\<you>).

.PARAMETER IncludeAll
    Turn OFF the default noise filter, so AppData\Temp, browser caches,
    .git, node_modules, *.tmp and *.log changes are shown too.
    You can also toggle this while running with the I key.

.PARAMETER PollMs
    How often (milliseconds) to check processes, network, services,
    startup entries and event logs. Default: 1000 (once per second).

.PARAMETER LogFile
    Optional file path. When given, every event is also written there.

.PARAMETER Filter
    Optional keyword. Only events containing this text (in the category,
    action or detail) are shown. You can change it while running with /.

.PARAMETER StateDir
    Folder for the local alert hook files: status.json, latest-alert.json
    and alerts.jsonl. Default: the "state" folder next to this script.
    Relative paths are relative to the script folder.

.PARAMETER ExportDir
    Folder where the E key (and -ExportOnExit) saves the JSON and CSV
    exports of critical alerts. Default: the "exports" folder next to
    this script. Relative paths are relative to the script folder.

.PARAMETER ExportOnExit
    When quitting, automatically export the critical alerts (only if at
    least one critical alert happened).

.PARAMETER EmitTestAlert
    Right after startup, write one clearly labeled synthetic test alert
    (action TEST-ALERT) to the alert hook files, to test another app that
    reads them. The T key does the same while SysWatch is running.

.PARAMETER LogDir
    Folder for the automatic daily logs (syswatch-YYYY-MM-DD.jsonl).
    Default: the "logs" folder next to this script.
    Relative paths are relative to the script folder.

.PARAMETER RetentionDays
    Daily log files older than this many days are deleted at startup.
    Default: 14.

.PARAMETER MaxLogSizeMB
    v6 Disk-Space Guard: if all daily log files together are bigger than
    this many MB, the oldest dated log files are deleted first until the
    total is under the limit. Today's active log files are never deleted.
    Default: 250.

.PARAMETER WebhookUrl
    Address that receives a POST with each critical alert.
    Default: http://127.0.0.1:8742/api/alert (the Lighter OpenRGB app).

.PARAMETER DisableWebhook
    Do not POST critical alerts to -WebhookUrl.

.PARAMETER DashboardPort
    Port of the local live web dashboard opened with the W key.
    Default: 8750 (http://127.0.0.1:8750/).

.PARAMETER DebugMode
    Start with Debug Mode ON. Debug Mode prints internal [DBG] lines in
    the terminal: poll timing, file events hidden by the noise filter or
    debounce, events hidden by the keyword filter, webhook results and
    caught errors. Press D to switch it on or off while running.
    Debug lines are always saved to <LogDir>\syswatch-debug-YYYY-MM-DD.log.

.PARAMETER Headless
    Run quietly in the background (no terminal window needed). Hotkeys and
    the banner are skipped; everything is still logged to the daily logs,
    the debug log, status.json and the alert hook files. Stop it with
    Toggle-AutoStart.bat option 4 (or by ending the PowerShell process).

.PARAMETER WithDashboard
    Make sure the live web dashboard is running: if
    http://127.0.0.1:<DashboardPort>/api/status does not answer, start
    viewer.ps1 hidden on this computer. Used by Auto-Start at sign-in.

.EXAMPLE
    .\syswatch.ps1
    .\syswatch.ps1 -Headless -WithDashboard
    .\syswatch.ps1 -Path C:\Users\donta\Documents -IncludeAll
    .\syswatch.ps1 -Filter chrome -LogFile C:\Users\donta\syswatch.log
    .\syswatch.ps1 -ExportOnExit
    .\syswatch.ps1 -EmitTestAlert
    .\syswatch.ps1 -RetentionDays 30 -DisableWebhook
    .\syswatch.ps1 -DebugMode
#>
[CmdletBinding()]
param(
    [string]$Path = $(if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }),
    [switch]$IncludeAll,
    [ValidateRange(100, 60000)]
    [int]$PollMs = 1000,
    [string]$LogFile,
    [string]$Filter = '',
    [string]$StateDir = '',
    [string]$ExportDir = '',
    [switch]$ExportOnExit,
    [switch]$EmitTestAlert,
    [string]$LogDir = '',
    [ValidateRange(0, 36500)]
    [int]$RetentionDays = 14,
    [ValidateRange(1, 1000000)]
    [int]$MaxLogSizeMB = 250,
    [string]$WebhookUrl = 'http://127.0.0.1:8742/api/alert',
    [switch]$DisableWebhook,
    [ValidateRange(1, 65535)]
    [int]$DashboardPort = 8750,
    [switch]$DebugMode,
    [switch]$Headless,
    [switch]$WithDashboard
)

# v5: background (headless) mode. Console output functions return early.
# v6.1: remember whether the Disk-Space Guard values were given on the command line.
$script:MaxLogSizeExplicit  = $PSBoundParameters.ContainsKey('MaxLogSizeMB')
$script:RetentionExplicit   = $PSBoundParameters.ContainsKey('RetentionDays')

$script:Headless = [bool]$Headless
if ($script:Headless) { $script:RunMode = 'background' } else { $script:RunMode = 'terminal' }
$script:StopFlagFile = $null

# =====================================================================
#  GLOBAL STATE
#  Variables that start with $script: are shared by the whole script,
#  so functions and the main loop can all read and change them.
# =====================================================================

$script:Version = 'v7.4'

# Which streams are switched on (hotkeys 1-6).
$script:Enabled = [ordered]@{
    'FILE' = $true; 'PROC' = $true; 'NET' = $true
    'SVC'  = $true; 'REG'  = $true; 'EVT' = $true
    'SYS'  = $true; 'DEV'  = $true; 'PWR'  = $true; 'ERR' = $true
}
$script:Tags = @('FILE', 'PROC', 'NET', 'SVC', 'REG', 'EVT', 'SYS', 'DEV', 'PWR', 'ERR')

$script:Paused      = $false     # hotkey P
$script:Quit        = $false     # hotkey Q
$script:Logging     = $false     # hotkey L (or -LogFile)
$script:LogPath     = $null
$script:ShowAll     = [bool]$IncludeAll   # $true = noise filter OFF (hotkey I)
$script:Keyword     = $Filter             # keyword filter (hotkey /)
$script:Watcher     = $null
$script:Subscribers = @()        # event subscriptions to clean up on exit
$script:PauseBuffer = New-Object System.Collections.ArrayList
$script:PauseDropped = 0
$script:LastChanged = @{}        # file path -> last time a MODIFIED was shown
$script:FolderCounts = @{}       # folder -> number of file events this session
$script:Counts      = @{}        # category -> number of events this session
foreach ($t in $script:Tags) { $script:Counts[$t] = 0 }
$script:TotalEvents = 0
$script:ShownEvents = 0
$script:StartedAt   = Get-Date
$script:KeyboardOk  = $true
$script:OwnDirs     = @()        # v3: state/export folders hidden from the file feed

# Folder this script lives in (where the L hotkey writes its log).
$script:ScriptDir = $PSScriptRoot
if (-not $script:ScriptDir) { $script:ScriptDir = (Get-Location).Path }

# Noisy paths hidden unless the noise filter is off (compared in lowercase).
$script:NoiseFolders = @(
    '\appdata\local\temp\',
    '\appdata\local\google\chrome\',
    '\appdata\local\microsoft\edge\',
    '\.git\',
    '\$recycle.bin\',
    '\node_modules\',
    # v6.1: high-churn app persistence / cache folders (not user documents).
    '\sand-client-persistence\',
    '\.grokbot\',
    '\indexeddb.blob\',
    '\spotifyab.spotifymusic_',
    '\appdata\roaming\grok bot\dune-reliability\',
    '\appdata\roaming\grok bot\sentry\',
    '\nvidia\dxcache\',
    '\microsoft\tokenbroker\cache\',
    '\cachestorage\',
    '\code cache\'
)
$script:NoiseExtensions = @('.tmp', '.log', '.blob')

# Source identifiers used for the file-watcher event subscriptions.
$script:FileEventIds = @(
    'SysWatch.Created', 'SysWatch.Changed', 'SysWatch.Deleted',
    'SysWatch.Renamed', 'SysWatch.Error'
)

# =====================================================================
#  SMALL HELPERS
# =====================================================================

function Get-OnOff {
    param([bool]$Value)
    if ($Value) { return 'ON ' } else { return 'OFF' }
}

# Shorten long text so one event stays on one line.
function Limit-Text {
    param([string]$Text, [int]$Max = 110)
    if ($null -eq $Text) { return '' }
    # Turn line breaks and tabs into spaces.
    $t = ($Text -replace '\s+', ' ').Trim()
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max - 3) + '...' }
    return $t
}

# =====================================================================
#  COLORS
# =====================================================================

# Color of the category tag.
function Get-CategoryColor {
    param([string]$Tag, [string]$Action)
    switch ($Tag) {
        'FILE' { return 'Cyan' }
        'PROC' { return 'Green' }
        'NET'  { return 'Magenta' }
        'SVC'  { return 'Yellow' }
        'DEV'  { return 'Cyan' }
        'PWR'  { return 'Yellow' }
        'ERR'  { return 'Red' }
        'REG'  { return 'Red' }
        'SYS'  {
            if ($Action -like '*-CRIT') { return 'Red' }
            return 'DarkYellow'
        }
        'EVT'  {
            if ($Action -eq 'ERROR' -or $Action -eq 'CRIT') { return 'Red' }
            return 'DarkYellow'
        }
        default { return 'White' }
    }
}

# Color of the action word.
function Get-ActionColor {
    param([string]$Tag, [string]$Action)
    if ($Tag -eq 'REG') {
        # Startup changes are important: make them stand out.
        if ($Action -eq 'REG-CHG') { return 'Yellow' }
        return 'Red'
    }
    switch ($Action) {
        'CREATED'  { return 'Green' }
        'STARTED'  { return 'Green' }
        'CONNECT'  { return 'Green' }
        'OPENED'   { return 'Green' }
        'CONNECTED' { return 'Green' }
        'DISCONNECTED' { return 'Red' }
        'STATUS'   { return 'Yellow' }
        'STATE_CHANGE' { return 'Yellow' }
        'LISTEN'   { return 'Green' }
        'MODIFIED' { return 'Yellow' }
        'RENAMED'  { return 'Cyan' }
        'DELETED'  { return 'Red' }
        'STOPPED'  { return 'Red' }
        'CLOSED'   { return 'DarkGray' }
        'SVC-CHG'  { return 'Yellow' }
        'WARN'     { return 'DarkYellow' }
        'INFO'     { return 'Gray' }
        'ERROR'    { return 'Red' }
        'CRIT'     { return 'Red' }
        default    { return 'White' }
    }
}

# =====================================================================
#  OUTPUT HELPERS
# =====================================================================

# Is this category currently switched on?
function Test-CategoryEnabled {
    param([string]$Tag)
    if ($script:Enabled.Contains($Tag)) { return [bool]$script:Enabled[$Tag] }
    return $true
}

# Does the event contain the keyword filter? (case-insensitive)
function Test-KeywordMatch {
    param([string]$Tag, [string]$Action, [string]$Detail)
    if (-not $script:Keyword) { return $true }
    $haystack = $Tag + ' ' + $Action + ' ' + $Detail
    return $haystack.ToLowerInvariant().Contains($script:Keyword.ToLowerInvariant())
}

# =====================================================================
#  v6.5: LIVE WATCH RULES  (state\watch-rules.json)
# =====================================================================
#  Alan can save simple rules from the dashboard (Live Watch Rules panel):
#    process  - an app / process starts (matches the process name)
#    folder   - a watched folder changes (matches the file path)
#    host     - an outbound host connects (matches the remote host/IP/port)
#  The rules file is re-read ONLY when its LastWriteTimeUtc changes, and
#  that is checked at most every 2 seconds from the main loop, never per
#  event. Matching happens in memory. A match writes one [EVT] WATCH alert
#  (plain English + rule name). Each rule raises at most one alert every
#  60 seconds, so a noisy rule cannot flood the logs.

$script:WatchRulesFile       = $null
$script:WatchRules           = @()
$script:WatchRulesStamp      = $null
$script:WatchRulesCheckedAt  = $null
$script:WatchRulesCheckSec   = 2
$script:WatchRuleCooldownSec = 60
$script:WatchRuleLastAlert   = @{}
$script:WatchRuleSuppressed  = @{}
$script:WatchRuleHits        = 0
$script:InWatchRule          = $false

function Get-WatchRulesPath {
    if ($script:StatePath) { return (Join-Path $script:StatePath 'watch-rules.json') }
    return (Join-Path (Resolve-OutputDir $StateDir 'state') 'watch-rules.json')
}

# Create a starter (empty) rules file if it does not exist yet.
function Initialize-WatchRules {
    try {
        $script:WatchRulesFile = Get-WatchRulesPath
        $dir = Split-Path -Parent $script:WatchRulesFile
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return }
        if (-not (Test-Path -LiteralPath $script:WatchRulesFile -PathType Leaf)) {
            $seed = '{' + [char]10 + '  "version": 1,' + [char]10 + '  "rules": []' + [char]10 + '}' + [char]10
            Write-FileAtomic $script:WatchRulesFile $seed
        }
    } catch {
        Add-RecentError 'WATCH' ('Watch rules setup failed: ' + $_.Exception.Message)
    }
    $script:WatchRulesStamp = $null
    $script:WatchRulesCheckedAt = $null
    Update-WatchRules -Force
}

# Reload the rules only if the file changed since the last read.
function Update-WatchRules {
    param([switch]$Force)
    try {
        $now = Get-Date
        if (-not $Force -and $null -ne $script:WatchRulesCheckedAt) {
            if (($now - $script:WatchRulesCheckedAt).TotalSeconds -lt $script:WatchRulesCheckSec) { return }
        }
        $script:WatchRulesCheckedAt = $now
        if (-not $script:WatchRulesFile) { $script:WatchRulesFile = Get-WatchRulesPath }
        if (-not (Test-Path -LiteralPath $script:WatchRulesFile -PathType Leaf)) {
            if ($null -ne $script:WatchRulesStamp) {
                $script:WatchRules = @()
                $script:WatchRulesStamp = $null
            }
            return
        }
        $stamp = [System.IO.File]::GetLastWriteTimeUtc($script:WatchRulesFile)
        if (-not $Force -and $null -ne $script:WatchRulesStamp -and $stamp -eq $script:WatchRulesStamp) { return }
        $text = [System.IO.File]::ReadAllText($script:WatchRulesFile)
        $list = New-Object System.Collections.ArrayList
        if ($text -and $text.Trim()) {
            $doc = $text | ConvertFrom-Json
            $raw = $doc
            if ($doc -and -not ($doc -is [System.Array]) -and $doc.PSObject.Properties['rules']) { $raw = $doc.rules }
            foreach ($r in @($raw)) {
                if ($null -eq $r) { continue }
                $type = ([string]$r.type).Trim().ToLowerInvariant()
                if ($type -eq 'app') { $type = 'process' }
                if ($type -eq 'outbound' -or $type -eq 'outbound_host') { $type = 'host' }
                if (@('process', 'folder', 'host') -notcontains $type) { continue }
                $match = ([string]$r.match).Trim()
                if (-not $match) { continue }
                $enabled = $true
                if ($null -ne $r.enabled) { $enabled = [bool]$r.enabled }
                $sev = ([string]$r.severity).Trim().ToLowerInvariant()
                if (@('info', 'notice', 'warning', 'error', 'critical') -notcontains $sev) { $sev = 'warning' }
                $name = ([string]$r.name).Trim()
                if (-not $name) { $name = $match }
                $id = [string]$r.id
                if (-not $id) { $id = $type + ':' + $name + ':' + $match }
                [void]$list.Add([pscustomobject]@{
                    Id = $id; Name = $name; Type = $type; Match = $match
                    MatchLower = $match.ToLowerInvariant(); Severity = $sev; Enabled = $enabled
                })
            }
        }
        $script:WatchRules = @($list.ToArray())
        $script:WatchRulesStamp = $stamp
        $on = @($script:WatchRules | Where-Object { $_.Enabled }).Count
        Write-DebugEntry -Component 'WATCH' -Message ('Watch rules loaded: ' + $script:WatchRules.Count + ' rule(s), ' + $on + ' enabled.')
    } catch {
        # Keep the previous rules if the file is half-written or invalid.
        Add-RecentError 'WATCH' ('Watch rules could not be read: ' + $_.Exception.Message)
    }
}

# Check one event against the enabled rules (in memory only).
function Test-WatchRules {
    param([string]$Tag, [string]$Action, [string]$Detail, [datetime]$Time)
    if ($script:InWatchRule) { return }
    if ($script:WatchRules.Count -eq 0) { return }
    if ($Tag -ne 'PROC' -and $Tag -ne 'FILE' -and $Tag -ne 'NET') { return }
    $det = ''
    if ($Detail) { $det = [string]$Detail }
    $detLower = $det.ToLowerInvariant()
    foreach ($rule in $script:WatchRules) {
        if (-not $rule.Enabled) { continue }
        $what = ''
        if ($rule.Type -eq 'process') {
            if ($Tag -ne 'PROC' -or $Action -ne 'STARTED') { continue }
            $what = 'the app "' + $rule.Match + '" started'
        } elseif ($rule.Type -eq 'folder') {
            if ($Tag -ne 'FILE') { continue }
            $what = 'something changed in the watched folder "' + $rule.Match + '"'
        } elseif ($rule.Type -eq 'host') {
            if ($Tag -ne 'NET' -or ($Action -ne 'CONNECT' -and $Action -ne 'OPENED')) { continue }
            $what = 'a program connected to the outbound host "' + $rule.Match + '"'
        } else { continue }
        $hay = $detLower
        if ($rule.Type -eq 'host') {
            # Only look at the remote side ("local -> remote"), not the local port.
            $arrow = $detLower.IndexOf(' -> ')
            if ($arrow -ge 0) { $hay = $detLower.Substring($arrow + 4) }
        }
        if (-not $hay.Contains($rule.MatchLower)) { continue }

        $script:WatchRuleHits++
        $now = Get-Date
        $last = $script:WatchRuleLastAlert[$rule.Id]
        if ($last -and (($now - $last).TotalSeconds -lt $script:WatchRuleCooldownSec)) {
            $n = 0
            if ($script:WatchRuleSuppressed.ContainsKey($rule.Id)) { $n = [int]$script:WatchRuleSuppressed[$rule.Id] }
            $script:WatchRuleSuppressed[$rule.Id] = $n + 1
            continue
        }
        $extra = ''
        if ($script:WatchRuleSuppressed.ContainsKey($rule.Id) -and [int]$script:WatchRuleSuppressed[$rule.Id] -gt 0) {
            $extra = ' (' + $script:WatchRuleSuppressed[$rule.Id] + ' more match(es) of this rule were grouped into this alert)'
        }
        $script:WatchRuleSuppressed[$rule.Id] = 0
        $script:WatchRuleLastAlert[$rule.Id] = $now
        $sevTag = $rule.Severity
        $text = 'Watch rule "' + $rule.Name + '" matched: ' + $what + '. Event: [' + $Tag + '] ' + $Action + ' ' + (Limit-Text $det 300) + $extra + ' [severity: ' + $sevTag + ']'
        $wact = 'WATCH'
        if ($sevTag -eq 'critical') { $wact = 'WATCHCRT' } elseif ($sevTag -eq 'error') { $wact = 'WATCHERR' }
        $script:InWatchRule = $true
        try {
            Write-Event 'EVT' $wact $text $Time
        } catch {
            Add-RecentError 'WATCH' ('Watch rule alert failed: ' + $_.Exception.Message)
        } finally {
            $script:InWatchRule = $false
        }
    }
}


# v7.4: Log Storage Settings (state\retention.json), shared with the dashboard.
# keep_days 0 = off. Defaults: keep-days off, 250 MB cap.
function Get-RetentionSettingsLive {
    $s = @{ keep_days = 0; max_mb = 250 }
    try {
        $sd = $script:StatePath
        if (-not $sd) { $sd = Resolve-OutputDir $StateDir 'state' }
        $f = Join-Path $sd 'retention.json'
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return $s }
        $d = [System.IO.File]::ReadAllText($f) | ConvertFrom-Json
        $v = 0
        if ($d -and $d.PSObject.Properties['keep_days'] -and [int]::TryParse([string]$d.keep_days, [ref]$v) -and $v -ge 0 -and $v -le 3650) { $s.keep_days = $v }
        $v = 0
        if ($d -and $d.PSObject.Properties['max_mb'] -and [int]::TryParse([string]$d.max_mb, [ref]$v) -and $v -ge 50 -and $v -le 2000) { $s.max_mb = $v }
    } catch { }
    return $s
}

function Invoke-RetentionLive {
    param([string]$Reason)
    $rs = Get-RetentionSettingsLive
    Set-Variable -Name MaxLogSizeMB -Value ([int]$rs.max_mb) -Scope Script
    $days = [int]$rs.keep_days
    Set-Variable -Name RetentionDays -Value $days -Scope Script
    return (Invoke-LogRetention -Dir $script:DailyLogDir -Days $days -MaxMB ([int]$rs.max_mb) -Reason $Reason)
}

# v6.5: run the Disk-Space Guard while the logger keeps running (every 60 s),
# not only at startup. Older dated logs are pruned when the folder passes the
# cap; today's active logs are never deleted, and logging is not interrupted.
$script:LastGuardCheckAt = Get-Date
$script:GuardCheckSec    = 60
$script:GuardRunsLive    = 0

function Update-DiskGuardLive {
    try {
        if (((Get-Date) - $script:LastGuardCheckAt).TotalSeconds -lt $script:GuardCheckSec) { return }
        $script:LastGuardCheckAt = Get-Date
        if (-not $script:DailyLogOk -or -not $script:DailyLogDir) { return }
        $res = Invoke-RetentionLive -Reason 'live check'
        $script:GuardRunsLive++
        if ($res.deleted_count -gt 0) {
            Save-DiskGuardSettings
            Write-Notice ('Disk-Space Guard: removed ' + $res.deleted_count + ' old log file(s) to stay under ' + $MaxLogSizeMB + ' MB.') 'DarkYellow'
        }
    } catch {
        Add-RecentError 'LOG' ('Live log cleanup check failed: ' + $_.Exception.Message)
    }
}

# =====================================================================
#  v7.4: LIVE SPIKE ALERTS
# =====================================================================
#  Lightweight in-memory sliding windows that flag unusual bursts:
#    net_burst      one process opened many network connections (>= 60 in 60 s)
#    file_flood     a flood of file changes in the watched folders (>= 300 in 60 s)
#    service_restart  the same service stopped/started >= 3 times in 10 min
#    proc_storm     many programs started (>= 80 in 60 s)
#  Each spike writes one plain-English [EVT] SPIKE alert with a "What this means:"
#  line. The same spike key alerts at most once per 5 minutes; repeats inside
#  that time are counted and shown on the next alert. Everything is in memory:
#  no extra disk I/O beyond the alert lines themselves.
#  Thresholds can be changed in state\spike-config.json (re-read only when the
#  file changes, checked at most every 10 s).

$script:SpikeDefaults = [ordered]@{
    enabled                  = $true
    net_window_sec           = 60
    net_per_process_max      = 60
    file_window_sec          = 60
    file_flood_max           = 300
    service_window_sec       = 600
    service_restart_max      = 3
    proc_window_sec          = 60
    proc_storm_max           = 80
    dedupe_sec               = 300
}
$script:SpikeCfg          = @{}
foreach ($k in $script:SpikeDefaults.Keys) { $script:SpikeCfg[$k] = $script:SpikeDefaults[$k] }
$script:SpikeCfgFile      = $null
$script:SpikeCfgStamp     = $null
$script:SpikeCfgCheckedAt = $null
$script:SpikeNet          = @{}   # process name -> Queue[datetime]
$script:SpikeFile         = New-Object System.Collections.Queue
$script:SpikeProc         = New-Object System.Collections.Queue
$script:SpikeSvc          = @{}   # service name -> Queue[datetime]
$script:SpikeLastAlert    = @{}   # key -> datetime
$script:SpikeSuppressed   = @{}   # key -> int
$script:SpikeAlerts       = 0
$script:InSpike           = $false

function Get-SpikeConfigPath {
    if ($script:StatePath) { return (Join-Path $script:StatePath 'spike-config.json') }
    return (Join-Path (Resolve-OutputDir $StateDir 'state') 'spike-config.json')
}

function Update-SpikeConfig {
    param([switch]$Force)
    try {
        $now = Get-Date
        if (-not $Force -and $null -ne $script:SpikeCfgCheckedAt) {
            if (($now - $script:SpikeCfgCheckedAt).TotalSeconds -lt 10) { return }
        }
        $script:SpikeCfgCheckedAt = $now
        if (-not $script:SpikeCfgFile) { $script:SpikeCfgFile = Get-SpikeConfigPath }
        if (-not (Test-Path -LiteralPath $script:SpikeCfgFile -PathType Leaf)) {
            if ($null -ne $script:SpikeCfgStamp) {
                foreach ($k in $script:SpikeDefaults.Keys) { $script:SpikeCfg[$k] = $script:SpikeDefaults[$k] }
                $script:SpikeCfgStamp = $null
            }
            return
        }
        $stamp = (Get-Item -LiteralPath $script:SpikeCfgFile -Force).LastWriteTimeUtc
        if (-not $Force -and $null -ne $script:SpikeCfgStamp -and $stamp -eq $script:SpikeCfgStamp) { return }
        $script:SpikeCfgStamp = $stamp
        $doc = (Get-Content -LiteralPath $script:SpikeCfgFile -Raw -ErrorAction Stop) | ConvertFrom-Json
        foreach ($k in $script:SpikeDefaults.Keys) {
            $v = $script:SpikeDefaults[$k]
            $p = $doc.PSObject.Properties[$k]
            if ($p -and $null -ne $p.Value) {
                if ($k -eq 'enabled') { $v = [bool]$p.Value }
                else {
                    $n = 0
                    if ([int]::TryParse([string]$p.Value, [ref]$n) -and $n -ge 1) { $v = $n }
                }
            }
            $script:SpikeCfg[$k] = $v
        }
        Write-DebugEntry -Component 'SPIKE' -Message ('Spike alert settings loaded from spike-config.json.')
    } catch {
        Add-RecentError 'SPIKE' ('Spike config could not be read: ' + $_.Exception.Message)
    }
}

function Add-SpikeTime {
    param($Queue, [datetime]$Time, [int]$WindowSec)
    [void]$Queue.Enqueue($Time)
    $cut = $Time.AddSeconds(-$WindowSec)
    while ($Queue.Count -gt 0 -and $Queue.Peek() -lt $cut) { [void]$Queue.Dequeue() }
    # Safety cap so a huge burst cannot grow memory.
    while ($Queue.Count -gt 20000) { [void]$Queue.Dequeue() }
}

function Send-SpikeAlert {
    param([string]$Key, [string]$Text, [datetime]$Time)
    $now = Get-Date
    $last = $script:SpikeLastAlert[$Key]
    if ($last -and (($now - $last).TotalSeconds -lt [int]$script:SpikeCfg['dedupe_sec'])) {
        $n = 0
        if ($script:SpikeSuppressed.ContainsKey($Key)) { $n = [int]$script:SpikeSuppressed[$Key] }
        $script:SpikeSuppressed[$Key] = $n + 1
        return
    }
    $extra = ''
    if ($script:SpikeSuppressed.ContainsKey($Key) -and [int]$script:SpikeSuppressed[$Key] -gt 0) {
        $extra = ' (' + $script:SpikeSuppressed[$Key] + ' more burst(s) like this were grouped into this alert)'
    }
    $script:SpikeSuppressed[$Key] = 0
    $script:SpikeLastAlert[$Key] = $now
    $script:SpikeAlerts++
    $script:InSpike = $true
    try {
        Write-Event 'EVT' 'SPIKE' ($Text + $extra) $Time
    } catch {
        Add-RecentError 'SPIKE' ('Spike alert failed: ' + $_.Exception.Message)
    } finally {
        $script:InSpike = $false
    }
}

function Get-SpikeProcessName {
    param([string]$Detail, $Extra)
    if ($Extra -and $Extra.Contains('process_name') -and $Extra['process_name']) { return ([string]$Extra['process_name']).Trim() }
    if ($Detail -match '^\s*(.+?)\s*\(PID\s+\d+\)') { return $Matches[1].Trim() }
    return ''
}

# Called for every logged event (in memory only).
function Test-Spike {
    param([string]$Tag, [string]$Action, [string]$Detail, [datetime]$Time, $Extra)
    if ($script:InSpike) { return }
    if (-not $script:SpikeCfg['enabled']) { return }
    $act = ([string]$Action).ToUpperInvariant()
    if ($Tag -eq 'NET') {
        if ($act -ne 'OPENED' -and $act -ne 'CONNECT') { return }
        $name = Get-SpikeProcessName $Detail $Extra
        if (-not $name) { $name = 'unknown program' }
        $key = $name.ToLowerInvariant()
        if (-not $script:SpikeNet.ContainsKey($key)) { $script:SpikeNet[$key] = New-Object System.Collections.Queue }
        $win = [int]$script:SpikeCfg['net_window_sec']
        Add-SpikeTime $script:SpikeNet[$key] $Time $win
        $cnt = $script:SpikeNet[$key].Count
        if ($cnt -ge [int]$script:SpikeCfg['net_per_process_max']) {
            $winText = $(if ($win -eq 60) { '1 minute' } else { "$win seconds" })
            $text = 'SPIKE: ' + $name + ' opened ' + $cnt + ' network connections in ' + $winText + ' (threshold ' + $script:SpikeCfg['net_per_process_max'] + '). ' +
                    'What this means: one program is opening connections much faster than usual. It can be a busy app, an update or sync, or something worth checking if you do not recognize the program.'
            Send-SpikeAlert ('net|' + $key) $text $Time
        }
        # Drop idle process queues now and then.
        if ($script:SpikeNet.Count -gt 500) {
            foreach ($k in @($script:SpikeNet.Keys)) { if ($script:SpikeNet[$k].Count -eq 0) { $script:SpikeNet.Remove($k) } }
        }
    } elseif ($Tag -eq 'FILE') {
        $win = [int]$script:SpikeCfg['file_window_sec']
        Add-SpikeTime $script:SpikeFile $Time $win
        $cnt = $script:SpikeFile.Count
        if ($cnt -ge [int]$script:SpikeCfg['file_flood_max']) {
            $winText = $(if ($win -eq 60) { '1 minute' } else { "$win seconds" })
            $where = ''
            if ($Extra -and $Extra.Contains('folder') -and $Extra['folder']) { $where = ' (latest: ' + (Limit-Text ([string]$Detail) 120) + ')' }
            elseif ($Detail) { $where = ' (latest: ' + (Limit-Text ([string]$Detail) 120) + ')' }
            $text = 'SPIKE: ' + $cnt + ' file changes in the watched folders in ' + $winText + ' (threshold ' + $script:SpikeCfg['file_flood_max'] + ')' + $where + '. ' +
                    'What this means: a lot of files were created, changed, renamed or deleted very quickly. This often happens during installs, updates, builds or unpacking, but a sudden flood can also be worth a look.'
            Send-SpikeAlert 'file|flood' $text $Time
        }
    } elseif ($Tag -eq 'SVC') {
        if ($act -ne 'STARTED' -and $act -ne 'STOPPED') { return }
        $svc = ''
        if ($Extra -and $Extra.Contains('service_name') -and $Extra['service_name']) { $svc = [string]$Extra['service_name'] }
        if (-not $svc -and $Detail) { $svc = (([string]$Detail) -split '\s{2,}')[0].Trim() }
        if (-not $svc) { return }
        $key = $svc.ToLowerInvariant()
        if (-not $script:SpikeSvc.ContainsKey($key)) { $script:SpikeSvc[$key] = New-Object System.Collections.Queue }
        $win = [int]$script:SpikeCfg['service_window_sec']
        Add-SpikeTime $script:SpikeSvc[$key] $Time $win
        $cnt = $script:SpikeSvc[$key].Count
        if ($cnt -ge [int]$script:SpikeCfg['service_restart_max']) {
            $winText = $(if (($win % 60) -eq 0) { ([string]($win / 60)) + ' minutes' } else { "$win seconds" })
            $text = 'SPIKE: the Windows service "' + $svc + '" started or stopped ' + $cnt + ' times in ' + $winText + ' (threshold ' + $script:SpikeCfg['service_restart_max'] + '). ' +
                    'What this means: a service that keeps stopping and starting is often crashing and restarting, or being restarted by an updater. If something that depends on it stops working, this is a good clue.'
            Send-SpikeAlert ('svc|' + $key) $text $Time
        }
    } elseif ($Tag -eq 'PROC') {
        if ($act -ne 'STARTED') { return }
        $win = [int]$script:SpikeCfg['proc_window_sec']
        Add-SpikeTime $script:SpikeProc $Time $win
        $cnt = $script:SpikeProc.Count
        if ($cnt -ge [int]$script:SpikeCfg['proc_storm_max']) {
            $winText = $(if ($win -eq 60) { '1 minute' } else { "$win seconds" })
            $text = 'SPIKE: ' + $cnt + ' programs started in ' + $winText + ' (threshold ' + $script:SpikeCfg['proc_storm_max'] + '). ' +
                    'What this means: many programs launched in a very short time. This can be normal at sign-in or during updates, but it can also make the PC slow for a while.'
            Send-SpikeAlert 'proc|storm' $text $Time
        }
    }
}

# =====================================================================
#  v7.4: LIVE RESOURCE THRESHOLD ALERTS  (state\thresholds.json)
# =====================================================================
#  About every 5 seconds SysWatch samples (all in memory):
#    CPU %        GetSystemTimes delta (cheap, no WMI)
#    Memory %     GlobalMemoryStatusEx
#    Disk free GB every fixed drive (DriveInfo)
#    GPU %        nvidia-smi (about 40 ms). The Windows GPU Engine performance
#                 counters took about 4 s per read on this PC, so they are not used.
#  When a value stays over its threshold for the configured time, one plain-English
#  [EVT] THRESHOLD alert is written, with the top program and a "What this means:"
#  line. One alert per episode; if it stays high, a reminder at most every 15 min.
#  When the value recovers, one [EVT] NORMAL "back to normal" event with the duration.
#  Settings live in state\thresholds.json (edited from the dashboard). The file is
#  re-read only when it changes, checked at most every 5 s, so changes apply
#  within about 10 s without a restart.

$script:ThrDefaults = [ordered]@{ cpu = 90; cpu_sec = 120; memory = 90; memory_sec = 120; disk_c_gb = 50; disk_other_gb = 20; gpu = 95; gpu_sec = 120 }
$script:ThrCfg = @{}
foreach ($k in $script:ThrDefaults.Keys) { $script:ThrCfg[$k] = $script:ThrDefaults[$k] }
foreach ($k in @('cpu_on', 'memory_on', 'disk_on', 'gpu_on')) { $script:ThrCfg[$k] = $true }
$script:ThrFile        = $null
$script:ThrStamp       = $null
$script:ThrCheckedAt   = $null
$script:ThrSampleSec   = 5
$script:ThrLastSample  = $null
$script:ThrRealertSec  = 900
$script:ThrState       = @{}     # key -> episode state
$script:ThrLatest      = [ordered]@{}   # latest readings for status.json
$script:ThrAlerts      = 0
$script:ThrCpuReady    = $false
$script:ThrProcPrev    = @{}     # pid -> total CPU ms at previous sample
$script:ThrProcPrevAt  = $null
$script:ThrGpuOk       = $null
$script:ThrGpuFails    = 0

if (-not ('SysWatchRes70' -as [type])) {
    try {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SysWatchRes70 {
    [StructLayout(LayoutKind.Sequential)]
    struct FT { public uint lo; public uint hi; public long V { get { return ((long)hi << 32) | lo; } } }
    [DllImport("kernel32.dll")]
    static extern bool GetSystemTimes(out FT idle, out FT kernel, out FT user);
    [StructLayout(LayoutKind.Sequential)]
    class MEMSTAT {
        public uint dwLength;
        public uint dwMemoryLoad;
        public ulong ullTotalPhys;
        public ulong ullAvailPhys;
        public ulong ullTotalPageFile;
        public ulong ullAvailPageFile;
        public ulong ullTotalVirtual;
        public ulong ullAvailVirtual;
        public ulong ullAvailExtendedVirtual;
    }
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GlobalMemoryStatusEx([In, Out] MEMSTAT lpBuffer);
    static long pi, pk, pu;
    static bool have = false;
    // CPU % since the previous call, or -1 on the first call.
    public static double CpuPct() {
        FT i, k, u;
        if (!GetSystemTimes(out i, out k, out u)) return -1;
        long di = i.V - pi, dk = k.V - pk, du = u.V - pu;
        pi = i.V; pk = k.V; pu = u.V;
        if (!have) { have = true; return -1; }
        long total = dk + du;
        if (total <= 0) return -1;
        double v = 100.0 * (total - di) / total;
        if (v < 0) v = 0;
        if (v > 100) v = 100;
        return v;
    }
    public static double MemPct() {
        MEMSTAT m = new MEMSTAT();
        m.dwLength = (uint)Marshal.SizeOf(typeof(MEMSTAT));
        if (!GlobalMemoryStatusEx(m)) return -1;
        return m.dwMemoryLoad;
    }
}
'@ -ErrorAction Stop
    } catch {
        Add-RecentError 'THRESHOLD' ('Resource sampler could not be compiled: ' + $_.Exception.Message)
    }
}

function Get-ThresholdsPath {
    if ($script:StatePath) { return (Join-Path $script:StatePath 'thresholds.json') }
    return (Join-Path (Resolve-OutputDir $StateDir 'state') 'thresholds.json')
}

function Update-ThresholdConfig {
    param([switch]$Force)
    try {
        $now = Get-Date
        if (-not $Force -and $null -ne $script:ThrCheckedAt) {
            if (($now - $script:ThrCheckedAt).TotalSeconds -lt 5) { return }
        }
        $script:ThrCheckedAt = $now
        if (-not $script:ThrFile) { $script:ThrFile = Get-ThresholdsPath }
        if (-not (Test-Path -LiteralPath $script:ThrFile -PathType Leaf)) {
            if ($null -ne $script:ThrStamp) {
                foreach ($k in $script:ThrDefaults.Keys) { $script:ThrCfg[$k] = $script:ThrDefaults[$k] }
                foreach ($k in @('cpu_on', 'memory_on', 'disk_on', 'gpu_on')) { $script:ThrCfg[$k] = $true }
                $script:ThrStamp = $null
            }
            return
        }
        $stamp = [string](Get-Item -LiteralPath $script:ThrFile -Force).LastWriteTimeUtc.Ticks
        if (-not $Force -and $null -ne $script:ThrStamp -and $stamp -eq $script:ThrStamp) { return }
        $script:ThrStamp = $stamp
        $doc = [System.IO.File]::ReadAllText($script:ThrFile) | ConvertFrom-Json
        foreach ($k in $script:ThrDefaults.Keys) {
            $v = $script:ThrDefaults[$k]
            $p = $doc.PSObject.Properties[$k]
            if ($p -and $null -ne $p.Value) {
                $n = 0.0
                if ([double]::TryParse([string]$p.Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$n) -and $n -gt 0) { $v = $n }
            }
            $script:ThrCfg[$k] = $v
        }
        foreach ($pair in @(@('cpu_on', 'cpu_enabled'), @('memory_on', 'memory_enabled'), @('disk_on', 'disk_enabled'), @('gpu_on', 'gpu_enabled'))) {
            $on = $true
            $p = $doc.PSObject.Properties[$pair[1]]
            if ($p -and $null -ne $p.Value) { $on = [bool]$p.Value }
            $script:ThrCfg[$pair[0]] = $on
        }
        Write-DebugEntry -Component 'THRESHOLD' -Message ('Threshold settings loaded from thresholds.json.')
    } catch {
        Add-RecentError 'THRESHOLD' ('thresholds.json could not be read: ' + $_.Exception.Message)
    }
}

function Format-ThrDuration {
    param([double]$Seconds)
    $s = [int][math]::Round($Seconds)
    if ($s -lt 60) { return "$s second" + $(if ($s -eq 1) { '' } else { 's' }) }
    $m = [int][math]::Floor($s / 60)
    $r = $s % 60
    $t = "$m minute" + $(if ($m -eq 1) { '' } else { 's' })
    if ($r -gt 0 -and $m -lt 10) { $t += " $r second" + $(if ($r -eq 1) { '' } else { 's' }) }
    if ($m -ge 120) { $h = [int][math]::Floor($m / 60); $mm = $m % 60; $t = "$h hours" + $(if ($mm -gt 0) { " $mm minutes" } else { '' }) }
    return $t
}

function Format-ThrNum {
    param([double]$V)
    if ([math]::Abs($V - [math]::Round($V)) -lt 0.05) { return [string][int][math]::Round($V) }
    return $V.ToString('0.0', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Add-ExeName {
    param([string]$Name)
    if (-not $Name) { return 'unknown' }
    if ($Name -like '*.exe') { return $Name }
    return $Name + '.exe'
}

# Top program by CPU since the previous sample (percent of the whole CPU).
function Get-TopCpuProcess {
    $now = Get-Date
    $cur = @{}
    $procs = [System.Diagnostics.Process]::GetProcesses()
    $list = New-Object System.Collections.ArrayList
    $elapsedMs = 0.0
    if ($null -ne $script:ThrProcPrevAt) { $elapsedMs = ($now - $script:ThrProcPrevAt).TotalMilliseconds }
    foreach ($p in $procs) {
        try {
            $id = $p.Id
            $ms = $p.TotalProcessorTime.TotalMilliseconds
            $cur[$id] = $ms
            if ($id -eq 0 -or $elapsedMs -le 0) { continue }
            if ($script:ThrProcPrev.ContainsKey($id)) {
                $d = $ms - [double]$script:ThrProcPrev[$id]
                if ($d -gt 0) { [void]$list.Add([pscustomobject]@{ Name = $p.ProcessName; V = $d }) }
            }
        } catch { }
        finally { try { $p.Dispose() } catch { } }
    }
    $script:ThrProcPrev = $cur
    $script:ThrProcPrevAt = $now
    if ($list.Count -eq 0 -or $elapsedMs -le 0) { return '' }
    $sorted = @($list | Sort-Object -Property V -Descending)
    $out = @()
    foreach ($x in @($sorted | Select-Object -First 2)) {
        $pct = [double]$x.V * 100.0 / ($elapsedMs * [Environment]::ProcessorCount)
        if ($pct -gt 100) { $pct = 100 }
        $out += (Add-ExeName $x.Name) + ' (' + [int][math]::Round($pct) + '%)'
    }
    return ($out -join '; second: ')
}

# Top programs by working set (memory): "top; second: next".
function Get-TopMemoryProcess {
    $list = New-Object System.Collections.ArrayList
    foreach ($p in [System.Diagnostics.Process]::GetProcesses()) {
        try {
            if ($p.Id -ne 0) { [void]$list.Add([pscustomobject]@{ Name = $p.ProcessName; V = [long]$p.WorkingSet64 }) }
        } catch { }
        finally { try { $p.Dispose() } catch { } }
    }
    if ($list.Count -eq 0) { return '' }
    $sorted = @($list | Sort-Object -Property V -Descending)
    $out = @()
    foreach ($x in @($sorted | Select-Object -First 2)) {
        $out += (Add-ExeName $x.Name) + ' (' + (Format-ThrNum ([math]::Round([double]$x.V / 1GB, 1))) + ' GB)'
    }
    return ($out -join '; second: ')
}

function Get-GpuSampleFast {
    if ($script:ThrGpuOk -eq $false) { return $null }
    if ($null -eq $script:ThrGpuOk) {
        $null = Get-NvidiaSample
        $script:ThrGpuOk = [bool]$script:NvidiaSmiPath
        if (-not $script:ThrGpuOk) { return $null }
    }
    $g = Get-NvidiaSample
    if ($null -eq $g -or $null -eq $g.util) {
        $script:ThrGpuFails++
        if ($script:ThrGpuFails -ge 5) { $script:ThrGpuOk = $false }
        return $null
    }
    $script:ThrGpuFails = 0
    return [double]$g.util
}

function Write-ThrEvent {
    param([string]$Action, [string]$Text, [datetime]$Time)
    try {
        Write-Event 'EVT' $Action $Text $Time
        $script:ThrAlerts++
    } catch {
        Add-RecentError 'THRESHOLD' ('Threshold alert failed: ' + $_.Exception.Message)
    }
}

# One metric reading. $Over = is the value past its threshold right now.
function Update-ThrEpisode {
    param([string]$Key, [bool]$Enabled, [bool]$Over, [datetime]$Now, [int]$DurationSec, [scriptblock]$AlertText, [string]$NormalName)
    if (-not $script:ThrState.ContainsKey($Key)) {
        $script:ThrState[$Key] = @{ over_since = $null; alerted = $false; last_alert = $null; episode_start = $null }
    }
    $st = $script:ThrState[$Key]
    if (-not $Enabled) {
        $st.over_since = $null; $st.alerted = $false; $st.last_alert = $null; $st.episode_start = $null
        return
    }
    if ($Over) {
        if ($null -eq $st.over_since) { $st.over_since = $Now }
        $held = ($Now - $st.over_since).TotalSeconds
        if (-not $st.alerted) {
            if ($held -ge $DurationSec) {
                $st.alerted = $true
                $st.episode_start = $st.over_since
                $st.last_alert = $Now
                Write-ThrEvent 'THRESHOLD' (& $AlertText $false $held) $Now
            }
        } elseif ($null -ne $st.last_alert -and ($Now - $st.last_alert).TotalSeconds -ge $script:ThrRealertSec) {
            $st.last_alert = $Now
            Write-ThrEvent 'THRESHOLD' (& $AlertText $true $held) $Now
        }
    } else {
        if ($st.alerted) {
            $dur = ($Now - $st.episode_start).TotalSeconds
            Write-ThrEvent 'NORMAL' ($NormalName + ' is back to normal after ' + (Format-ThrDuration $dur) + '. What this means: the earlier threshold alert for ' + $NormalName + ' is over, and it is now within the limit you set.') $Now
        }
        $st.over_since = $null; $st.alerted = $false; $st.last_alert = $null; $st.episode_start = $null
    }
}

# v7.4: temporary test override (state\threshold-test.json), written by the dashboard API.
# It is never stored in thresholds.json, expires on its own (TTL 60 s max), and is deleted
# by the logger once it expires. Used only to test alerts below the normal floors.
$script:ThrTestFile = $null
$script:ThrTestActive = $null

function Update-ThresholdTestOverride {
    $script:ThrTestActive = $null
    try {
        if (-not $script:ThrTestFile) {
            $dir = Split-Path -Parent (Get-ThresholdsPath)
            $script:ThrTestFile = Join-Path $dir 'threshold-test.json'
        }
        if (-not (Test-Path -LiteralPath $script:ThrTestFile -PathType Leaf)) { return }
        $doc = [System.IO.File]::ReadAllText($script:ThrTestFile) | ConvertFrom-Json
        $exp = [datetimeoffset]::MinValue
        $ok = $false
        if ($doc -and $doc.PSObject.Properties['expires_at']) {
            $ok = [datetimeoffset]::TryParse([string]$doc.expires_at, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$exp)
        }
        if (-not $ok -or $exp -le [datetimeoffset](Get-Date)) {
            Remove-Item -LiteralPath $script:ThrTestFile -Force -ErrorAction SilentlyContinue
            Write-DebugEntry -Component 'THRESHOLD' -Message 'Test override expired and was removed.'
            return
        }
        $o = @{}
        foreach ($k in @('cpu', 'cpu_sec', 'memory', 'memory_sec', 'gpu', 'gpu_sec', 'disk_c_gb', 'disk_other_gb')) {
            $p = $doc.PSObject.Properties[$k]
            if ($p -and $null -ne $p.Value) {
                $n = 0.0
                if ([double]::TryParse([string]$p.Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$n) -and $n -gt 0) { $o[$k] = $n }
            }
        }
        $o['expires_at'] = $exp
        $script:ThrTestActive = $o
    } catch {
        Add-RecentError 'THRESHOLD' ('Test override could not be read: ' + $_.Exception.Message)
    }
}

function Get-ThrValue {
    param([string]$Key)
    if ($script:ThrTestActive -and $script:ThrTestActive.ContainsKey($Key)) { return $script:ThrTestActive[$Key] }
    return $script:ThrCfg[$Key]
}

function Update-ThresholdAlerts {
    try {
        $now = Get-Date
        if ($null -ne $script:ThrLastSample -and ($now - $script:ThrLastSample).TotalSeconds -lt $script:ThrSampleSec) { return }
        $script:ThrLastSample = $now
        Update-ThresholdConfig
        Update-ThresholdTestOverride
        $cfg = $script:ThrCfg

        # CPU
        $cpu = -1.0
        if ('SysWatchRes70' -as [type]) { $cpu = [SysWatchRes70]::CpuPct() }
        $topCpu = Get-TopCpuProcess
        if ($cpu -ge 0) {
            $script:ThrLatest['cpu_pct'] = [math]::Round($cpu, 1)
            $lim = [double](Get-ThrValue 'cpu')
            $dur = [int](Get-ThrValue 'cpu_sec')
            $cpuNow = $cpu
            $txt = {
                param($again, $held)
                $lead = $(if ($again) { 'Still high: ' } else { '' })
                $t = $lead + 'CPU above ' + (Format-ThrNum $lim) + '% for ' + (Format-ThrDuration $dur) + ' (now ' + [int][math]::Round($cpuNow) + '%, high for ' + (Format-ThrDuration $held) + ').'
                if ($topCpu) { $t += ' Top program: ' + $topCpu + '.' }
                if ($cpuNow -ge 97) { $t += ' Level: critical - the processor is extremely busy.' }
                return $t + ' What this means: the processor has been very busy for a while, so programs may feel slow or laggy. If you did not start anything heavy, the top program is a good place to look.'
            }.GetNewClosure()
            Update-ThrEpisode 'cpu' ([bool]$cfg['cpu_on']) ($cpu -ge $lim) $now $dur $txt 'CPU'
        }

        # Memory
        $mem = -1.0
        if ('SysWatchRes70' -as [type]) { $mem = [SysWatchRes70]::MemPct() }
        if ($mem -ge 0) {
            $script:ThrLatest['memory_pct'] = [math]::Round($mem, 1)
            $lim = [double](Get-ThrValue 'memory')
            $dur = [int](Get-ThrValue 'memory_sec')
            $over = ($mem -ge $lim)
            $topMem = ''
            $st = $script:ThrState['memory']
            if ($over -or ($st -and $st.alerted)) { $topMem = Get-TopMemoryProcess }
            $memNow = $mem
            $txt = {
                param($again, $held)
                $lead = $(if ($again) { 'Still high: ' } else { '' })
                $t = $lead + 'Memory above ' + (Format-ThrNum $lim) + '% for ' + (Format-ThrDuration $dur) + ' (now ' + [int][math]::Round($memNow) + '%, high for ' + (Format-ThrDuration $held) + ').'
                if ($topMem) { $t += ' Top program: ' + $topMem + '.' }
                if ($memNow -ge 96) { $t += ' Level: critical - memory is almost full.' }
                return $t + ' What this means: most of the memory (RAM) is in use, so Windows may slow down or start using the disk as extra memory. Closing unused programs or browser tabs usually helps.'
            }.GetNewClosure()
            Update-ThrEpisode 'memory' ([bool]$cfg['memory_on']) $over $now $dur $txt 'Memory'
        }

        # Disks (fixed drives)
        $disks = [ordered]@{}
        foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
            try {
                if ($d.DriveType -ne [System.IO.DriveType]::Fixed -or -not $d.IsReady) { continue }
                $letter = $d.Name.Substring(0, 2).ToUpperInvariant()
                $freeGb = [math]::Round($d.AvailableFreeSpace / 1GB, 1)
                $disks[$letter] = $freeGb
                $lim = $(if ($letter -eq 'C:') { [double](Get-ThrValue 'disk_c_gb') } else { [double](Get-ThrValue 'disk_other_gb') })
                $fg = $freeGb; $lt = $letter; $lm = $lim
                $usedPct = -1
                try { if ($d.TotalSize -gt 0) { $usedPct = [int][math]::Round(100.0 * ($d.TotalSize - $d.AvailableFreeSpace) / $d.TotalSize, 0) } } catch { }
                $up = $usedPct
                $txt = {
                    param($again, $held)
                    $lead = $(if ($again) { 'Still low: ' } else { '' })
                    return $lead + $lt + ' free space below ' + (Format-ThrNum $lm) + ' GB, now ' + (Format-ThrNum $fg) + ' GB' + $(if ($up -ge 0) { ' (' + $up + '% used)' } else { '' }) + ' (low for ' + (Format-ThrDuration $held) + ').' + $(if ($fg -le 5) { ' Level: critical - the drive is almost full.' } else { '' }) + ' What this means: this drive is running out of free space. Windows, updates and programs can fail or slow down when a drive is nearly full, so move or delete large files you no longer need.'
                }.GetNewClosure()
                Update-ThrEpisode ('disk ' + $letter) ([bool]$cfg['disk_on']) ($freeGb -lt $lim) $now 0 $txt ('Disk ' + $letter + ' free space')
            } catch { }
        }
        $script:ThrLatest['disk_free_gb'] = $disks

        # GPU (nvidia-smi, skipped when not available)
        if ([bool]$cfg['gpu_on']) {
            $gpu = Get-GpuSampleFast
            if ($null -ne $gpu) {
                $script:ThrLatest['gpu_pct'] = [math]::Round($gpu, 0)
                $lim = [double](Get-ThrValue 'gpu')
                $dur = [int](Get-ThrValue 'gpu_sec')
                $gNow = $gpu
                $txt = {
                    param($again, $held)
                    $lead = $(if ($again) { 'Still high: ' } else { '' })
                    return $lead + 'GPU above ' + (Format-ThrNum $lim) + '% for ' + (Format-ThrDuration $dur) + ' (now ' + [int][math]::Round($gNow) + '%, high for ' + (Format-ThrDuration $held) + '). What this means: the graphics card has been working almost at full power for a while, usually from a game, video or AI program. This is normal while gaming, but it can make other graphics work slower.'
                }.GetNewClosure()
                Update-ThrEpisode 'gpu' $true ($gpu -ge $lim) $now $dur $txt 'GPU'
            } else {
                $script:ThrLatest['gpu_pct'] = $null
            }
        }
        $script:ThrLatest['sampled_at'] = (Format-IsoTime)
        $script:ThrLatest['gpu_supported'] = ($script:ThrGpuOk -ne $false)
    } catch {
        Add-RecentError 'THRESHOLD' ('Threshold sampling failed: ' + $_.Exception.Message)
    }
}

# Record one event: count it, log it, and show it (if allowed).
#   - Category toggles (1-6), the keyword filter (/) and Pause (P)
#     only affect what is SHOWN. The session counts include everything.
function Write-Event {
    param(
        [string]$Tag,       # FILE / PROC / NET / SVC / REG / EVT
        [string]$Action,    # CREATED, STARTED, CONNECT, ...
        [string]$Detail,
        [datetime]$Time = (Get-Date),
        $Extra = $null
    )

    $script:Counts[$Tag] = $script:Counts[$Tag] + 1
    $script:TotalEvents++

    # v6.5: Live Watch Rules - evaluated in memory; a match adds one [EVT] WATCH alert.
    if (-not $script:InWatchRule -and $script:WatchRules.Count -gt 0) {
        try { Test-WatchRules $Tag $Action $Detail $Time } catch { Add-RecentError 'WATCH' $_.Exception.Message }
    }

    # v7.4: Live Spike Alerts - sliding windows in memory; a burst adds one [EVT] SPIKE alert.
    if (-not $script:InSpike -and $Tag -ne 'EVT' -and $Tag -ne 'REG') {
        try { Test-Spike $Tag $Action $Detail $Time $Extra } catch { Add-RecentError 'SPIKE' $_.Exception.Message }
    }

    # v3: every [REG] and [EVT] event is a critical alert -> remember it
    # and write it to the alert hook files (independent of what is shown).
    if ($Tag -eq 'REG' -or $Tag -eq 'EVT') {
        try {
            Register-CriticalAlert $Tag $Action $Detail $Time
        } catch {
            # An alert problem must never stop the monitor.
            Add-RecentError 'ALERT' $_.Exception.Message
        }
    }

    $stamp = $Time.ToString('HH:mm:ss')
    $line = [pscustomobject]@{
        Stamp       = $stamp
        Tag         = $Tag.PadRight(4)
        Action      = $Action.PadRight(8)
        Detail      = $Detail
        TagColor    = (Get-CategoryColor $Tag $Action)
        ActionColor = (Get-ActionColor $Tag $Action)
    }

    # v4: the automatic daily logs keep every event, even hidden or paused ones.
    try {
        Write-DailyLog $Tag $Action $Detail $Time $Extra
    } catch {
        # A log problem must never stop the monitor.
    }
    if ($Tag -eq 'PROC' -and $Action -eq 'STARTED') {
        try { Remember-ErrProcStart $Detail $Time } catch { }
    }

    # The log keeps every event, even hidden or paused ones.
    if ($script:Logging -and $script:LogPath) {
        try {
            Add-Content -LiteralPath $script:LogPath -Encoding ASCII -Value (
                '[' + $stamp + '] [' + $line.Tag + '] ' + $line.Action + ' ' + $Detail)
        } catch {
            # If the log cannot be written, stop logging instead of crashing.
            $script:Logging = $false
            Write-Host "Logging failed: $($_.Exception.Message)" -ForegroundColor Red
            Add-RecentError 'LOG' $_.Exception.Message
        }
    }

    if (-not (Test-CategoryEnabled $Tag)) { return }
    if (-not (Test-KeywordMatch $Tag $Action $Detail)) {
        # Debug: note events hidden from the screen by the / keyword filter.
        $script:HiddenKeyword++
        if ($script:DebugMode) {
            Write-DebugEntry -Component 'FILTER' -Message ('Hidden by keyword "' + $script:Keyword + '": [' + $Tag + '] ' + $Action + ' ' + (Limit-Text $Detail 90))
        }
        return
    }

    if ($script:Paused) {
        # Keep at most 2000 paused lines so memory does not grow forever.
        if ($script:PauseBuffer.Count -lt 2000) {
            [void]$script:PauseBuffer.Add($line)
        } else {
            $script:PauseDropped++
        }
        return
    }
    $script:ShownEvents++
    Write-EventLine $line
}

# Actually draw one prepared line on the screen.
function Write-EventLine {
    param($Line)
    if ($script:Headless) { return }
    Write-Host ('[' + $Line.Stamp + '] ') -NoNewline -ForegroundColor DarkGray
    Write-Host ('[' + $Line.Tag + '] ')   -NoNewline -ForegroundColor $Line.TagColor
    Write-Host ($Line.Action + ' ')      -NoNewline -ForegroundColor $Line.ActionColor
    Write-Host $Line.Detail              -ForegroundColor Gray
}

# Small status message (not an event), e.g. "Files: OFF".
function Write-Notice {
    param([string]$Text, [string]$Color = 'DarkYellow')
    if ($script:Headless) { return }
    Write-Host ('[' + (Get-Date -Format 'HH:mm:ss') + '] ') -NoNewline -ForegroundColor DarkGray
    Write-Host ('** ' + $Text) -ForegroundColor $Color
}

# Draw the SysWatch v3 banner with settings and hotkeys.
function Show-Header {
    if ($script:Headless) { return }
    $bar = '+' + ('=' * 78) + '+'
    $inner = 78

    if ($script:ShowAll) { $noiseText = 'OFF' } else { $noiseText = 'ON' }
    if ($script:Keyword) { $kwText = '"' + $script:Keyword + '"' } else { $kwText = 'none' }
    if ($script:Logging) { $logText = 'ON' } else { $logText = 'OFF' }
    if ($script:Paused)  { $feedText = 'PAUSED' } else { $feedText = 'LIVE' }
    if ($script:DebugMode) { $dbgText = 'ON' } else { $dbgText = 'OFF' }

    $streams = ''
    $i = 1
    foreach ($t in $script:Tags) {
        $streams += '[' + $i + ']' + $t + ':' + (Get-OnOff $script:Enabled[$t]).Trim().PadRight(3)
        $i++
    }

    Write-Host $bar -ForegroundColor DarkCyan
    Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
    Write-Host ('SYSWATCH ' + $script:Version + '  -  real-time Windows system change monitor').PadRight($inner - 1) -NoNewline -ForegroundColor White
    Write-Host '|' -ForegroundColor DarkCyan
    Write-Host $bar -ForegroundColor DarkCyan

    Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
    Write-Host 'Watching : ' -NoNewline -ForegroundColor Gray
    Write-Host (Limit-Text $Path 66).PadRight($inner - 12) -NoNewline -ForegroundColor Cyan
    Write-Host '|' -ForegroundColor DarkCyan

    Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
    Write-Host ('Streams  : ' + $streams.TrimEnd()).PadRight($inner - 1) -NoNewline -ForegroundColor Gray
    Write-Host '|' -ForegroundColor DarkCyan

    $status = 'Noise:' + $noiseText + ' Keyword:' + $kwText + ' Log:' + $logText +
              ' Events:' + $script:TotalEvents + ' Alerts:' + $script:Alerts.Count +
              ' Feed:' + $feedText + ' DBG:' + $dbgText + ' Poll:' + $PollMs + 'ms'
    Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
    Write-Host (Limit-Text $status ($inner - 2)).PadRight($inner - 1) -NoNewline -ForegroundColor Gray
    Write-Host '|' -ForegroundColor DarkCyan

    if ($script:Logging -and $script:LogPath) {
        Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
        Write-Host ('Log file : ' + (Limit-Text $script:LogPath 64)).PadRight($inner - 1) -NoNewline -ForegroundColor Gray
        Write-Host '|' -ForegroundColor DarkCyan
    }

    Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
    Write-Host '1-6 streams I noise / find S summary H help P pause L log C clear D debug Q quit'.PadRight($inner - 1) -NoNewline -ForegroundColor DarkGray
    Write-Host '|' -ForegroundColor DarkCyan
    Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
    Write-Host 'v3 keys:  E export critical alerts (JSON + CSV)   T write test alert to hook'.PadRight($inner - 1) -NoNewline -ForegroundColor DarkGray
    Write-Host '|' -ForegroundColor DarkCyan
    Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
    Write-Host ('v4 keys:  W open live web dashboard   Auto-log: ' + (Limit-Text $script:DailyLogDir 40)).PadRight($inner - 1) -NoNewline -ForegroundColor DarkGray
    Write-Host '|' -ForegroundColor DarkCyan
    Write-Host $bar -ForegroundColor DarkCyan
}

# Compact hotkey reference card (H key).
function Show-Help {
    $bar = '+--- HOTKEYS ' + ('-' * 66) + '+'
    $lines = @(
        '1 2 3 4 5 6  Show/hide FILE, PROC, NET, SVC, REG, EVT',
        'I            Toggle noise filter (hide AppData/Temp/caches/.git/...)',
        '/            Type a keyword filter (Enter on empty = clear filter)',
        'S            Session summary (counts, top folders, top memory)',
        'H            Show this help card',
        'P            Pause/resume the feed (events are kept while paused)',
        'L            Start/stop logging to a file in the script folder',
        'C            Clear the screen and redraw the header',
        'E            Export critical [REG]/[EVT] alerts to JSON + CSV',
        'T            Write a TEST-ALERT to the alert hook + POST it to Lighter',
        'W            Open the live web dashboard in your browser (port 8750)',
        'D            Toggle Debug Mode (internal [DBG] lines: timing, filters, webhook)',
        'Q or Ctrl+C  Quit cleanly'
    )
    Write-Host ''
    Write-Host $bar -ForegroundColor DarkCyan
    foreach ($l in $lines) {
        Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
        Write-Host $l.PadRight(77) -NoNewline -ForegroundColor Gray
        Write-Host '|' -ForegroundColor DarkCyan
    }
    Write-Host ('+' + ('-' * 78) + '+') -ForegroundColor DarkCyan
}

# Format a TimeSpan as HH:mm:ss (works past 24 hours too).
function Format-Uptime {
    param([TimeSpan]$Span)
    $h = [int][math]::Floor($Span.TotalHours)
    return ('{0:00}:{1:00}:{2:00}' -f $h, $Span.Minutes, $Span.Seconds)
}

# Session summary box (S key).
function Show-Summary {
    $bar = '+--- SESSION SUMMARY ' + ('-' * 58) + '+'
    Write-Host ''
    Write-Host $bar -ForegroundColor DarkCyan

    $rows = New-Object System.Collections.ArrayList
    [void]$rows.Add('Uptime        : ' + (Format-Uptime ((Get-Date) - $script:StartedAt)) +
                    '   (started ' + $script:StartedAt.ToString('HH:mm:ss') + ')')
    $countLine = ''
    foreach ($t in $script:Tags) { $countLine += $t + ' ' + $script:Counts[$t] + '   ' }
    [void]$rows.Add('Events total  : ' + $script:TotalEvents + '   shown: ' + $script:ShownEvents)
    [void]$rows.Add('Critical alerts: ' + $script:Alerts.Count + '   (REG + EVT; export with E)')
    [void]$rows.Add('By category   : ' + $countLine.TrimEnd())
    if ($script:Logging -and $script:LogPath) { [void]$rows.Add('Log file      : ' + $script:LogPath) }
    if ($script:DailyLogOk) {
        [void]$rows.Add('Daily logs    : ' + $script:DailyLogDir + '  (' + $script:DailyLogCount + ' events written this session)')
    }
    $dbgState = 'OFF'
    if ($script:DebugMode) { $dbgState = 'ON' }
    [void]$rows.Add('Debug mode    : ' + $dbgState + '   polls: ' + $script:PollCount + '   last poll: ' + $script:LastPollMs + ' ms   RAM: ' + $script:MemoryMb + ' MB')
    [void]$rows.Add('Hidden file ev: noise filter ' + $script:SuppressedNoise + '   debounce ' + $script:SuppressedDebounce +
                    '   keyword-hidden events ' + $script:HiddenKeyword)
    [void]$rows.Add('Webhook       : sent ' + $script:WebhookSent + '   failed ' + $script:WebhookFailed + '   last: ' + (Limit-Text $script:LastWebhookStatus 40))

    [void]$rows.Add('')
    [void]$rows.Add('Top folders by file changes:')
    $top = @($script:FolderCounts.GetEnumerator() | Sort-Object -Property Value -Descending | Select-Object -First 5)
    if ($top.Count -eq 0) { [void]$rows.Add('  (no file changes yet)') }
    $rank = 1
    foreach ($f in $top) {
        [void]$rows.Add(('  {0}. {1,6}  {2}' -f $rank, $f.Value, $f.Key))
        $rank++
    }

    [void]$rows.Add('')
    [void]$rows.Add('Top processes by memory right now:')
    try {
        $procs = @(Get-Process -ErrorAction SilentlyContinue | Sort-Object -Property WorkingSet64 -Descending | Select-Object -First 5)
        $rank = 1
        foreach ($p in $procs) {
            $mb = [math]::Round($p.WorkingSet64 / 1MB, 1)
            [void]$rows.Add(('  {0}. {1,8} MB  {2} (PID {3})' -f $rank, $mb, $p.ProcessName, $p.Id))
            $rank++
        }
    } catch {
        [void]$rows.Add('  (process memory not available)')
    }

    foreach ($r in $rows) {
        Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
        Write-Host (Limit-Text ([string]$r) 77).PadRight(77) -NoNewline -ForegroundColor Gray
        Write-Host '|' -ForegroundColor DarkCyan
    }
    Write-Host ('+' + ('-' * 78) + '+') -ForegroundColor DarkCyan
}

# =====================================================================
#  1. FILE SYSTEM WATCHER
# =====================================================================

# Should this path be hidden by the noise filter?
function Test-NoisyPath {
    param([string]$FullPath)
    if ($script:ShowAll) { return $false }
    if (-not $FullPath) { return $false }
    # Use backslashes everywhere so the checks work the same on any path style.
    $lower = $FullPath.ToLowerInvariant().Replace('/', '\')

    foreach ($folder in $script:NoiseFolders) {
        # Also hide events on the folder itself (e.g. deleting node_modules).
        if ($lower.Contains($folder) -or $lower.EndsWith($folder.TrimEnd('\'))) { return $true }
    }
    foreach ($ext in $script:NoiseExtensions) {
        if ($lower.EndsWith($ext)) { return $true }
    }
    # Never report our own log file (writing to it would create events).
    if ($script:LogPath -and $lower -eq $script:LogPath.ToLowerInvariant().Replace('/', '\')) { return $true }
    return $false
}

# Is this path inside one of SysWatch's own output folders (state, exports,
# logs)? Those are always hidden, even when the noise filter is off.
function Test-OwnPath {
    param([string]$FullPath)
    if (-not $FullPath) { return $false }
    $lower = $FullPath.ToLowerInvariant().Replace('/', '\')
    foreach ($own in $script:OwnDirs) {
        if ($own -and ($lower.StartsWith($own))) { return $true }
        # Also hide events on the output folder itself (e.g. the state folder).
        if ($own -and ($lower -eq $own.TrimEnd('\'))) { return $true }
    }
    return $false
}

# Should this file event be hidden (own folders, or the noise filter)?
# Keeps the debug counters: own-folder events are not counted as noise.
function Test-HiddenFileEvent {
    param([string]$FullPath, [string]$OldPath = '')
    if (Test-OwnPath $FullPath) { return $true }
    if ($OldPath -and (Test-OwnPath $OldPath) -and (Test-NoisyPath $FullPath)) { return $true }
    if (Test-NoisyPath $FullPath) {
        $script:SuppressedNoise++
        if ($script:DebugMode) {
            Write-DebugEntry -Component 'FILE' -Message ('Skipped by noise filter: ' + $FullPath)
        }
        return $true
    }
    return $false
}

# Count a file event for the folder it happened in (for the summary).
function Add-FolderCount {
    param([string]$FullPath)
    if (-not $FullPath) { return }
    $folder = Split-Path -Parent $FullPath
    if (-not $folder) { $folder = $FullPath }
    if ($script:FolderCounts.ContainsKey($folder)) {
        $script:FolderCounts[$folder] = $script:FolderCounts[$folder] + 1
    } else {
        $script:FolderCounts[$folder] = 1
    }
}

# v6.8: the file watchers are created per configured folder by
# Start-FileWatchers (see the v6.8 watched-folders section below).

# Take all waiting file events out of the queue and print them.
function Read-FileEvents {
    # v6.8: events from every per-folder watcher (SysWatch.FW<n>.<EventName>).
    $events = @(Get-Event | Where-Object { $_.SourceIdentifier -like 'SysWatch.FW*' } |
                Sort-Object EventIdentifier)
    foreach ($ev in $events) {
        try {
            $time = $ev.TimeGenerated
            if ($ev.SourceIdentifier -eq 'SysWatch.Error') {
                Write-Notice 'File watcher buffer overflow - some file events may have been missed.' 'Red'
                Add-RecentError 'FILE' 'File watcher buffer overflow - some file events may have been missed.'
                continue
            }

            $a = $ev.SourceEventArgs
            $full = $a.FullPath
            # v6.8: paused file watcher - drop the event quietly.
            if ($script:FileWatchPaused) { continue }
            if ((Test-OneDrivePath $full) -or (Test-OneDrivePath ([string]$a.OldFullPath))) { continue }
            if (Test-HiddenFileEvent $full) { continue }

            switch ($a.ChangeType.ToString()) {
                'Created' {
                    Add-FolderCount $full
                    Write-Event 'FILE' 'CREATED' $full $time -Extra (New-FileExtra $full)
                }
                'Changed' {
                    # Debounce: programs often write a file several times in a
                    # row. Show at most one MODIFIED per file every 500 ms.
                    $key = $full.ToLowerInvariant()
                    $last = $script:LastChanged[$key]
                    if ($last -and (($time - $last).TotalMilliseconds -lt 500)) {
                        $script:SuppressedDebounce++
                        if ($script:DebugMode) {
                            Write-DebugEntry -Component 'FILE' -Message ('Skipped by 500 ms debounce (repeat MODIFIED): ' + $full)
                        }
                        continue
                    }
                    $script:LastChanged[$key] = $time
                    Add-FolderCount $full
                    Write-Event 'FILE' 'MODIFIED' $full $time -Extra (New-FileExtra $full)
                }
                'Deleted' {
                    Add-FolderCount $full
                    Write-Event 'FILE' 'DELETED' $full $time -Extra (New-FileExtra $full)
                }
                'Renamed' {
                    # The old name was hidden by the noise filter (or is in one of
                    # our own folders) but the new name is not: show it as created.
                    if ((Test-NoisyPath $a.OldFullPath) -or (Test-OwnPath $a.OldFullPath)) {
                        # Moved out of a noisy folder: show it as created.
                        Add-FolderCount $full
                        Write-Event 'FILE' 'CREATED' $full $time -Extra (New-FileExtra $full)
                    } else {
                        Add-FolderCount $full
                        Write-Event 'FILE' 'RENAMED' ($a.OldFullPath + ' -> ' + $full) $time -Extra (New-FileExtra $full ([string]$a.OldFullPath))
                    }
                }
            }
        } catch {
            # One bad event should never stop the monitor.
            Add-RecentError 'FILE' $_.Exception.Message
        } finally {
            Remove-Event -EventIdentifier $ev.EventIdentifier -ErrorAction SilentlyContinue
        }
    }

    # Occasionally forget old debounce entries so the table stays small.
    if ($script:LastChanged.Count -gt 5000) {
        $cutoff = (Get-Date).AddSeconds(-5)
        foreach ($k in @($script:LastChanged.Keys)) {
            if ($script:LastChanged[$k] -lt $cutoff) { $script:LastChanged.Remove($k) }
        }
    }
}


# =====================================================================
#  v6.8: CONFIGURABLE LIVE FILE & FOLDER WATCHLIST (state\watched-folders.json)
# =====================================================================
#  The dashboard (Watched Folders panel) saves the list of folders to watch
#  and a paused flag in state\watched-folders.json. The logger checks that
#  file's LastWriteTimeUtc at most every 2 seconds and, when it changed,
#  cleanly rebuilds its FileSystemWatcher instances. Only metadata is
#  recorded (what changed, the path, the watched folder) - SysWatch never
#  reads, modifies or moves any watched file.

$script:WatchFoldersFile     = $null
$script:WatchFoldersStamp    = $null
$script:WatchFoldersCheckedAt = $null
$script:WatchFoldersCheckSec = 2
$script:WatchFolders         = @()
$script:FileWatchPaused      = $false
$script:FileWatchActive      = @()     # folders that currently have a live watcher
$script:FileWatchMissing     = @()     # configured folders that do not exist right now
$script:Watchers             = @()     # live FileSystemWatcher objects
$script:FileWatchSubs        = @()     # their event subscriptions
$script:FileWatchSeq         = 0
$script:FileWatchRebuilds    = 0
$script:DefaultWatchFolders  = @('C:\Users\donta\AI-Apps', 'C:\Users\donta\Desktop')

function Get-WatchFoldersPath {
    if ($script:StatePath) { return (Join-Path $script:StatePath 'watched-folders.json') }
    return (Join-Path (Resolve-OutputDir $StateDir 'state') 'watched-folders.json')
}

function Get-DefaultWatchFolders {
    $profile = $env:USERPROFILE
    if (-not $profile) { $profile = 'C:\Users\donta' }
    return @((Join-Path $profile 'AI-Apps'), (Join-Path $profile 'Desktop'))
}

function Test-OneDrivePath {
    param([string]$P)
    if (-not $P) { return $false }
    return ($P.ToLowerInvariant().Replace('/', '\') -match '\\onedrive[^\\]*(\\|$)')
}

function Save-WatchFoldersFile {
    param([string[]]$Folders, [bool]$Paused)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('{' + [char]10 + '  "version": 1,' + [char]10 + '  "paused": ' + $(if ($Paused) { 'true' } else { 'false' }) + ',' + [char]10 + '  "folders": [')
    for ($i = 0; $i -lt $Folders.Count; $i++) {
        if ($i -gt 0) { [void]$sb.Append(',') }
        [void]$sb.Append([char]10 + '    ' + (ConvertTo-Json -InputObject ([string]$Folders[$i]) -Compress))
    }
    if ($Folders.Count -gt 0) { [void]$sb.Append([char]10 + '  ') }
    [void]$sb.Append(']' + [char]10 + '}' + [char]10)
    Write-FileAtomic $script:WatchFoldersFile $sb.ToString()
}

function Initialize-WatchFolders {
    try {
        $script:WatchFoldersFile = Get-WatchFoldersPath
        $dir = Split-Path -Parent $script:WatchFoldersFile
        if ((Test-Path -LiteralPath $dir -PathType Container) -and -not (Test-Path -LiteralPath $script:WatchFoldersFile -PathType Leaf)) {
            Save-WatchFoldersFile -Folders (Get-DefaultWatchFolders) -Paused $false
        }
    } catch {
        Add-RecentError 'FILE' ('Watched folders setup failed: ' + $_.Exception.Message)
    }
    $script:WatchFoldersStamp = $null
    $script:WatchFoldersCheckedAt = $null
}

# Read the watchlist file. Returns $true when the settings changed.
function Read-WatchFolders {
    param([switch]$Force)
    $now = Get-Date
    if (-not $Force -and $null -ne $script:WatchFoldersCheckedAt) {
        if (($now - $script:WatchFoldersCheckedAt).TotalSeconds -lt $script:WatchFoldersCheckSec) { return $false }
    }
    $script:WatchFoldersCheckedAt = $now
    try {
        if (-not $script:WatchFoldersFile) { $script:WatchFoldersFile = Get-WatchFoldersPath }
        $folders = $null
        $paused = $false
        $stamp = 'missing'
        if (Test-Path -LiteralPath $script:WatchFoldersFile -PathType Leaf) {
            $stamp = [string][System.IO.File]::GetLastWriteTimeUtc($script:WatchFoldersFile).Ticks
            if (-not $Force -and $null -ne $script:WatchFoldersStamp -and $stamp -eq $script:WatchFoldersStamp) { return $false }
            $text = [System.IO.File]::ReadAllText($script:WatchFoldersFile)
            $doc = $null
            if ($text -and $text.Trim()) { $doc = $text | ConvertFrom-Json }
            if ($null -eq $doc) { return $false }
            if ($null -ne $doc.paused) { $paused = [bool]$doc.paused }
            $folders = @()
            foreach ($f in @($doc.folders)) {
                $p = ([string]$f).Trim().Trim('"')
                if (-not $p) { continue }
                if (Test-OneDrivePath $p) { continue }
                try { $p = [System.IO.Path]::GetFullPath($p).TrimEnd('\') } catch { continue }
                if ($folders -notcontains $p) { $folders += $p }
            }
        } else {
            if (-not $Force -and $null -ne $script:WatchFoldersStamp -and $stamp -eq $script:WatchFoldersStamp) { return $false }
            $folders = @(Get-DefaultWatchFolders)
        }
        $script:WatchFoldersStamp = $stamp
        $script:WatchFolders = @($folders)
        $script:FileWatchPaused = $paused
        return $true
    } catch {
        # Half-written or invalid file: keep the current watchers and try again later.
        Add-RecentError 'FILE' ('Watched folders could not be read: ' + $_.Exception.Message)
        return $false
    }
}

function Stop-FileWatchers {
    foreach ($w in @($script:Watchers)) {
        if ($w) { try { $w.EnableRaisingEvents = $false } catch { } }
    }
    foreach ($sub in @($script:FileWatchSubs)) {
        if ($sub) { Unregister-Event -SubscriptionId $sub.SubscriptionId -ErrorAction SilentlyContinue }
    }
    $script:FileWatchSubs = @()
    foreach ($w in @($script:Watchers)) {
        if ($w) { try { $w.Dispose() } catch { } }
    }
    $script:Watchers = @()
    if ($script:Watcher) {
        try { $script:Watcher.EnableRaisingEvents = $false; $script:Watcher.Dispose() } catch { }
        $script:Watcher = $null
    }
    Get-Event -ErrorAction SilentlyContinue | Where-Object { $_.SourceIdentifier -like 'SysWatch.FW*' } | Remove-Event -ErrorAction SilentlyContinue
    $script:FileWatchActive = @()
}

# Build one FileSystemWatcher per configured folder (unless paused).
function Start-FileWatchers {
    Stop-FileWatchers
    $script:FileWatchRebuilds++
    $script:FileWatchMissing = @()
    if ($script:FileWatchPaused) {
        Write-DebugEntry -Component 'FILE' -Message 'File watcher is paused (watched-folders.json paused: true).'
        return
    }
    $active = @()
    foreach ($folder in @($script:WatchFolders)) {
        if (-not (Test-Path -LiteralPath $folder -PathType Container)) {
            $script:FileWatchMissing += $folder
            continue
        }
        # Skip a folder that is already covered by another watched parent folder.
        $covered = $false
        foreach ($a in $active) {
            if ($folder.ToLowerInvariant().StartsWith($a.ToLowerInvariant() + '\')) { $covered = $true }
        }
        if ($covered) { $active += $folder; continue }
        try {
            $script:FileWatchSeq++
            $w = New-Object System.IO.FileSystemWatcher
            $w.Path = $folder
            $w.IncludeSubdirectories = $true
            $w.NotifyFilter = [System.IO.NotifyFilters]'FileName, DirectoryName, LastWrite, Size'
            $w.InternalBufferSize = 65536
            $id = 'SysWatch.FW' + $script:FileWatchSeq
            foreach ($en in @('Created', 'Changed', 'Deleted', 'Renamed', 'Error')) {
                $script:FileWatchSubs += Register-ObjectEvent -InputObject $w -EventName $en -SourceIdentifier ($id + '.' + $en)
            }
            $w.EnableRaisingEvents = $true
            $script:Watchers += $w
            $active += $folder
        } catch {
            Add-RecentError 'FILE' ('Could not watch folder ' + $folder + ': ' + $_.Exception.Message)
            $script:FileWatchMissing += $folder
        }
    }
    $script:FileWatchActive = @($active)
    if ($script:Watchers.Count -gt 0) { $script:Watcher = $script:Watchers[0] }
    $script:Path = (@($script:WatchFolders) -join '; ')
    Write-DebugEntry -Component 'FILE' -Message ('File watchers rebuilt: ' + $script:Watchers.Count + ' watcher(s) on ' + (@($active) -join '; '))
}

# Called from the main loop: reload + rebuild only when the file changed.
function Update-FileWatchers {
    try {
        if (Read-WatchFolders) { Start-FileWatchers }
    } catch {
        Add-RecentError 'FILE' ('File watcher update failed: ' + $_.Exception.Message)
    }
}

# Which configured watched folder contains this path?
function Get-WatchedFolderFor {
    param([string]$FullPath)
    if (-not $FullPath) { return '' }
    $low = $FullPath.ToLowerInvariant()
    $best = ''
    foreach ($f in @($script:WatchFolders)) {
        $fl = ([string]$f).ToLowerInvariant().TrimEnd('\')
        if ($low -eq $fl -or $low.StartsWith($fl + '\')) {
            if ($fl.Length -gt $best.Length) { $best = [string]$f }
        }
    }
    if (-not $best) { $best = [string](Split-Path -Parent $FullPath) }
    return $best
}

function New-FileExtra {
    param([string]$FullPath, [string]$OldPath = '')
    $x = @{ path = [string]$FullPath; folder = (Get-WatchedFolderFor $FullPath) }
    if ($OldPath) { $x['old_path'] = [string]$OldPath }
    return $x
}

# =====================================================================
#  v6.8: LIVE LOGON, SLEEP/WAKE & POWER EVENTS (PWR)
# =====================================================================
#  Two lightweight sources:
#   1. Microsoft.Win32.SystemEvents (PowerModeChanged, SessionSwitch) when
#      the session can deliver them.
#   2. Read-only, no-admin Get-WinEvent polling of the System log every
#      ~10 seconds with a time cursor: Kernel-Power 42 (sleep) / 107
#      (resume) / 105 (power source change), Power-Troubleshooter 1 (wake),
#      Kernel-General 12 (boot) / 13 (shutdown), Winlogon 7001 (logon) /
#      7002 (logoff). Works in headless / background PowerShell.
#  Duplicates (same action within 90 seconds, e.g. resume + wake) are merged.

$script:PwrIntervalSec  = 10
$script:PwrLastCheckAt  = $null
$script:PwrCursor       = $null
$script:PwrSeen         = @{}
$script:PwrRecent       = @{}
$script:PwrSubs         = @()
$script:PwrSystemEvents = $false
$script:PwrCount        = 0
$script:PwrEventIds     = @('SysWatch.PWR.PowerMode', 'SysWatch.PWR.SessionSwitch')

function Write-PowerEvent {
    param([string]$Action, [string]$Text, [datetime]$Time = (Get-Date), [string]$Source = '', [string]$EventId = '')
    $key = $Action
    if ($Action -eq 'WAKE') { $key = 'WAKE' }
    $prev = $script:PwrRecent[$key]
    if ($prev -and [math]::Abs(($Time - $prev).TotalSeconds) -lt 90) { return }
    $script:PwrRecent[$key] = $Time
    $extra = @{ power_source = $Source }
    if ($EventId) { $extra['event_id'] = [string]$EventId }
    $extra['power_action'] = $Action
    $script:PwrCount++
    Write-Event 'PWR' $Action ($Text + $(if ($Source) { '  [' + $Source + ']' } else { '' })) $Time -Extra $extra
}

function Initialize-PowerWatch {
    $script:PwrCursor = (Get-Date).AddSeconds(-2)
    $script:PwrLastCheckAt = $null
    try {
        $asm = [Microsoft.Win32.SystemEvents]
        $script:PwrSubs += Register-ObjectEvent -InputObject $asm -EventName PowerModeChanged -SourceIdentifier 'SysWatch.PWR.PowerMode' -ErrorAction Stop
        $script:PwrSubs += Register-ObjectEvent -InputObject $asm -EventName SessionSwitch -SourceIdentifier 'SysWatch.PWR.SessionSwitch' -ErrorAction Stop
        $script:PwrSystemEvents = $true
    } catch {
        $script:PwrSystemEvents = $false
    }
    Write-DebugEntry -Component 'PWR' -Message ('Power / logon watch started (SystemEvents subscribed: ' + $script:PwrSystemEvents + ', System log poll every ' + $script:PwrIntervalSec + ' s).')
}

function Read-PowerSystemEvents {
    $events = @(Get-Event -ErrorAction SilentlyContinue | Where-Object { $script:PwrEventIds -contains $_.SourceIdentifier } | Sort-Object EventIdentifier)
    foreach ($ev in $events) {
        try {
            $a = $ev.SourceEventArgs
            $time = $ev.TimeGenerated
            if ($ev.SourceIdentifier -eq 'SysWatch.PWR.PowerMode') {
                $mode = [string]$a.Mode
                if ($mode -eq 'Suspend') { Write-PowerEvent 'SLEEP' 'PC is going to sleep' $time 'SystemEvents' }
                elseif ($mode -eq 'Resume') { Write-PowerEvent 'WAKE' 'PC woke up from sleep' $time 'SystemEvents' }
                elseif ($mode -eq 'StatusChange') { Write-PowerEvent 'POWER_STATUS' 'Power status changed (for example plugged in or running on battery)' $time 'SystemEvents' }
            } else {
                $reason = [string]$a.Reason
                switch ($reason) {
                    'SessionLogon'  { Write-PowerEvent 'LOGON'  'User signed in to Windows' $time 'SystemEvents' }
                    'SessionLogoff' { Write-PowerEvent 'LOGOFF' 'User signed out of Windows' $time 'SystemEvents' }
                    'SessionLock'   { Write-PowerEvent 'LOCK'   'Windows was locked' $time 'SystemEvents' }
                    'SessionUnlock' { Write-PowerEvent 'UNLOCK' 'User signed in or unlocked Windows' $time 'SystemEvents' }
                }
            }
        } catch {
            Add-RecentError 'PWR' $_.Exception.Message
        } finally {
            Remove-Event -EventIdentifier $ev.EventIdentifier -ErrorAction SilentlyContinue
        }
    }
}

function Read-PowerEvents {
    Read-PowerSystemEvents
    $now = Get-Date
    if ($null -ne $script:PwrLastCheckAt -and ($now - $script:PwrLastCheckAt).TotalSeconds -lt $script:PwrIntervalSec) { return }
    $script:PwrLastCheckAt = $now
    if ($null -eq $script:PwrCursor) { $script:PwrCursor = $now.AddSeconds(-2) }
    $from = $script:PwrCursor.AddSeconds(-15)
    $found = @()
    try {
        $found = @(Get-WinEvent -FilterHashtable @{
            LogName = 'System'
            ProviderName = @('Microsoft-Windows-Kernel-Power', 'Microsoft-Windows-Power-Troubleshooter', 'Microsoft-Windows-Kernel-General', 'Microsoft-Windows-Winlogon')
            Id = @(42, 107, 105, 1, 12, 13, 7001, 7002)
            StartTime = $from
        } -ErrorAction Stop)
    } catch {
        if ($_.Exception.Message -notmatch 'No events were found') {
            if ($script:DebugMode) { Write-DebugEntry -Component 'PWR' -Message ('Power event log read failed: ' + $_.Exception.Message) -IsError }
        }
        $found = @()
    }
    $newest = $script:PwrCursor
    foreach ($e in @($found | Sort-Object TimeCreated)) {
        $rid = 'System:' + [string]$e.RecordId
        if ($script:PwrSeen.ContainsKey($rid)) { continue }
        $script:PwrSeen[$rid] = $e.TimeCreated
        if ($e.TimeCreated -gt $newest) { $newest = $e.TimeCreated }
        $prov = [string]$e.ProviderName
        $id = [int]$e.Id
        $t = $e.TimeCreated
        $src = $prov + ' ' + $id
        if ($prov -eq 'Microsoft-Windows-Kernel-Power') {
            if ($id -eq 42) { Write-PowerEvent 'SLEEP' 'PC went to sleep' $t $src ([string]$id) }
            elseif ($id -eq 107) { Write-PowerEvent 'WAKE' 'PC woke up from sleep' $t $src ([string]$id) }
            elseif ($id -eq 105) { Write-PowerEvent 'POWER_STATUS' 'Power source changed (plugged in or switched to battery)' $t $src ([string]$id) }
        } elseif ($prov -eq 'Microsoft-Windows-Power-Troubleshooter' -and $id -eq 1) {
            Write-PowerEvent 'WAKE' 'PC woke up from sleep' $t $src ([string]$id)
        } elseif ($prov -eq 'Microsoft-Windows-Kernel-General') {
            if ($id -eq 12) { Write-PowerEvent 'BOOT' 'Windows started up (boot)' $t $src ([string]$id) }
            elseif ($id -eq 13) { Write-PowerEvent 'SHUTDOWN' 'Windows is shutting down' $t $src ([string]$id) }
        } elseif ($prov -eq 'Microsoft-Windows-Winlogon') {
            if ($id -eq 7001) { Write-PowerEvent 'LOGON' 'User signed in or unlocked Windows' $t $src ([string]$id) }
            elseif ($id -eq 7002) { Write-PowerEvent 'LOGOFF' 'User signed out of Windows' $t $src ([string]$id) }
        }
    }
    $script:PwrCursor = $newest
    if ($script:PwrSeen.Count -gt 2000) {
        $cut = $now.AddHours(-1)
        foreach ($k in @($script:PwrSeen.Keys)) { if ($script:PwrSeen[$k] -lt $cut) { $script:PwrSeen.Remove($k) } }
    }
}

function Stop-PowerWatch {
    foreach ($sub in @($script:PwrSubs)) {
        if ($sub) { Unregister-Event -SubscriptionId $sub.SubscriptionId -ErrorAction SilentlyContinue }
    }
    $script:PwrSubs = @()
    foreach ($id in $script:PwrEventIds) {
        Unregister-Event -SourceIdentifier $id -ErrorAction SilentlyContinue
        Get-Event -SourceIdentifier $id -ErrorAction SilentlyContinue | Remove-Event -ErrorAction SilentlyContinue
    }
}

# =====================================================================
#  2. PROCESSES
# =====================================================================

# Snapshot: PID -> info about the process.
function Get-ProcessSnapshot {
    $snap = @{}
    foreach ($p in Get-Process -ErrorAction SilentlyContinue) {
        $title = ''
        $exe   = ''
        # Some system processes refuse access; just leave those fields empty.
        try { $title = $p.MainWindowTitle } catch { $title = '' }
        try { $exe   = $p.Path } catch { $exe = '' }
        $snap[[int]$p.Id] = [pscustomobject]@{
            Id = [int]$p.Id; Name = $p.ProcessName; Title = $title; Path = $exe
        }
    }
    return $snap
}

function Format-Process {
    param($Info)
    $text = $Info.Name + ' (PID ' + $Info.Id + ')'
    if ($Info.Title)    { $text += '  "' + $Info.Title + '"' }
    elseif ($Info.Path) { $text += '  ' + $Info.Path }
    return $text
}

# v6.6/v6.7: per-PID parent + sanitized command-line cache (queried only for newly started PIDs).
$script:ProcMetaCache = @{}

function Sanitize-CommandLine {
    param([string]$CmdLine)
    if (-not $CmdLine) { return '' }
    $t = [regex]::Replace($CmdLine, '[\r\n\t]+', ' ').Trim()
    if (-not $t) { return '' }
    # Redact secret/token values after common flags and key=value patterns.
    $t = [regex]::Replace($t, '(?i)(--(?:password|passwd|token|api[-_]?key|secret)|(?<=\s)-p)(?:\s*=\s*|\s+)("[^"]*"|\x27[^\x27]*\x27|\S+)', '$1 [REDACTED]')
    $t = [regex]::Replace($t, '(?i)(Bearer\s+)([A-Za-z0-9\-._~+/]+=*)', '$1[REDACTED]')
    $t = [regex]::Replace($t, '(?i)(Authorization\s*:\s*)(?:"[^"]*"|\x27[^\x27]*\x27|\S+(?:\s+\S+)?)', '$1[REDACTED]')
    $t = [regex]::Replace($t, '(?i)((?:api[-_]?key|apikey|token|password|passwd|secret)\s*=\s*)(?:"[^"]*"|\x27[^\x27]*\x27|[^\s&;]+)', '$1[REDACTED]')
    if ($t.Length -gt 220) { $t = $t.Substring(0, 217) + '...' }
    return $t
}

function Resolve-ParentProcessName {
    param([int]$ParentPid, $Snap)
    if ($ParentPid -eq 0) { return 'System Idle' }
    if ($ParentPid -eq 4) { return 'System' }
    if ($Snap -and $Snap.ContainsKey($ParentPid)) { return [string]$Snap[$ParentPid].Name }
    if ($script:PidNames -and $script:PidNames.ContainsKey($ParentPid)) { return [string]$script:PidNames[$ParentPid] }
    try {
        $pp = Get-Process -Id $ParentPid -ErrorAction SilentlyContinue
        if ($pp -and $pp.ProcessName) { return [string]$pp.ProcessName }
    } catch { }
    return ''
}

function Initialize-ProcessMetaCache {
    param($Snap)
    $script:ProcMetaCache = @{}
    try {
        $rows = Get-CimInstance -ClassName Win32_Process -Property ProcessId, ParentProcessId, CommandLine, Name -ErrorAction Stop
        foreach ($row in $rows) {
            $id = [int]$row.ProcessId
            $ppid = [int]$row.ParentProcessId
            $pname = Resolve-ParentProcessName $ppid $Snap
            $cmd = Sanitize-CommandLine ([string]$row.CommandLine)
            $script:ProcMetaCache[$id] = @{ parent_pid = $ppid; parent_name = $pname; command_line = $cmd }
        }
    } catch { }
}

function Get-ProcessMetaByPid {
    param([int]$ProcId, $Snap)
    if ($script:ProcMetaCache.ContainsKey($ProcId)) { return $script:ProcMetaCache[$ProcId] }
    $meta = $null
    try {
        $row = Get-CimInstance -ClassName Win32_Process -Filter ('ProcessId = ' + $ProcId) -Property ProcessId, ParentProcessId, CommandLine, Name -ErrorAction Stop | Select-Object -First 1
        if ($row) {
            $ppid = [int]$row.ParentProcessId
            $pname = Resolve-ParentProcessName $ppid $Snap
            $cmd = Sanitize-CommandLine ([string]$row.CommandLine)
            $meta = @{ parent_pid = $ppid; parent_name = $pname; command_line = $cmd }
        }
    } catch { }
    if ($meta) { $script:ProcMetaCache[$ProcId] = $meta }
    return $meta
}

function Build-ProcessExtra {
    param($Meta)
    if (-not $Meta) { return $null }
    $ex = @{}
    if ($null -ne $Meta.parent_pid -and [int]$Meta.parent_pid -gt 0) { $ex['parent_pid'] = [int]$Meta.parent_pid }
    if ($Meta.parent_name) { $ex['parent_name'] = [string]$Meta.parent_name }
    if ($Meta.command_line) { $ex['command_line'] = [string]$Meta.command_line }
    if ($ex.Count -eq 0) { return $null }
    return $ex
}

function Compare-Processes {
    param($Old, $New)
    foreach ($procId in $New.Keys) {
        if (-not $Old.ContainsKey($procId)) {
            $meta = Get-ProcessMetaByPid $procId $New
            $extra = Build-ProcessExtra $meta
            Write-Event 'PROC' 'STARTED' (Format-Process $New[$procId]) -Extra $extra
        }
    }
    foreach ($procId in $Old.Keys) {
        if (-not $New.ContainsKey($procId)) {
            $meta = $null
            if ($script:ProcMetaCache.ContainsKey($procId)) {
                $meta = $script:ProcMetaCache[$procId]
                $script:ProcMetaCache.Remove($procId)
            }
            $extra = Build-ProcessExtra $meta
            Write-Event 'PROC' 'STOPPED' (Format-Process $Old[$procId]) -Extra $extra
        }
    }
}

# =====================================================================
#  3. NETWORK (TCP connections)
# =====================================================================

$script:NetMethod = 'cmdlet'    # 'cmdlet' = Get-NetTCPConnection, 'netstat' = fallback
$script:NetBroken = $false
$script:PidNames  = @{}        # PID -> process name, refreshed each poll

function Get-ProcessNameById {
    param([int]$ProcId)
    if ($script:PidNames.ContainsKey($ProcId)) { return $script:PidNames[$ProcId] }
    if ($ProcId -eq 0) { return 'System Idle' }
    if ($ProcId -eq 4) { return 'System' }
    return ('PID ' + $ProcId)
}

function Format-Endpoint {
    param([string]$Address, $Port)
    # IPv6 addresses contain ':' so wrap them in [ ].
    if ($Address -and $Address.Contains(':')) { return '[' + $Address + ']:' + $Port }
    return $Address + ':' + $Port
}

# Snapshot: connection key -> info. Returns $null if network info is unavailable.
function Get-NetworkSnapshot {
    $snap = @{}
    if ($script:NetBroken) { return $null }

    if ($script:NetMethod -eq 'cmdlet') {
        try {
            $conns = Get-NetTCPConnection -State Established, Listen -ErrorAction Stop
            foreach ($c in $conns) {
                $key = $c.LocalAddress + ':' + $c.LocalPort + '|' + $c.RemoteAddress + ':' + $c.RemotePort + '|' + $c.OwningProcess
                $snap[$key] = [pscustomobject]@{
                    ProcId = [int]$c.OwningProcess
                    Local  = (Format-Endpoint $c.LocalAddress $c.LocalPort)
                    Remote = (Format-Endpoint $c.RemoteAddress $c.RemotePort)
                    State  = $c.State.ToString()
                }
            }
            return $snap
        } catch {
            # Get-NetTCPConnection missing or failing: switch to netstat.
            $script:NetMethod = 'netstat'
            Write-DebugEntry -Component 'NET' -Message ('Get-NetTCPConnection unavailable (' + $_.Exception.Message + ') - using netstat instead.')
        }
    }

    try {
        $lines = & netstat -ano -p TCP 2>$null
        if (-not $lines) { throw 'netstat returned nothing' }
        foreach ($line in $lines) {
            $parts = ($line.Trim() -split '\s+')
            if ($parts.Count -lt 5 -or $parts[0] -ne 'TCP') { continue }
            $state = $parts[3].ToUpperInvariant()
            if ($state -ne 'ESTABLISHED' -and $state -ne 'LISTENING') { continue }
            $procId = 0
            [void][int]::TryParse($parts[4], [ref]$procId)
            $key = $parts[1] + '|' + $parts[2] + '|' + $procId
            $snap[$key] = [pscustomobject]@{
                ProcId = $procId; Local = $parts[1]; Remote = $parts[2]; State = $state
            }
        }
        return $snap
    } catch {
        $script:NetBroken = $true
        Add-RecentError 'NET' ('Network monitoring unavailable: ' + $_.Exception.Message)
        Write-Notice 'Network monitoring unavailable on this system - continuing without it.' 'Red'
        return $null
    }
}

function Format-Connection {
    param($Conn)
    $name = Get-ProcessNameById $Conn.ProcId
    # v6.7: include the owning PID in the detail text.
    $who = $name + ' (PID ' + $Conn.ProcId + ')'
    if ($Conn.State -eq 'Listen' -or $Conn.State -eq 'LISTENING') {
        return $who + '  listening on ' + $Conn.Local
    }
    return $who + '  ' + $Conn.Local + ' -> ' + $Conn.Remote + '  (' + $Conn.State + ')'
}

# v6.7: split "addr:port" or "[ipv6]:port" into address and port.
function Split-EndpointParts {
    param([string]$Endpoint)
    $addr = ''
    $port = ''
    if ($Endpoint) {
        $ep = $Endpoint.Trim()
        if ($ep.StartsWith('[')) {
            $close = $ep.IndexOf(']')
            if ($close -gt 0) {
                $addr = $ep.Substring(1, $close - 1)
                if ($ep.Length -gt $close + 2) { $port = $ep.Substring($close + 2) }
            } else { $addr = $ep }
        } else {
            $colon = $ep.LastIndexOf(':')
            if ($colon -gt 0 -and $ep.IndexOf(':') -eq $colon) {
                $addr = $ep.Substring(0, $colon)
                $port = $ep.Substring($colon + 1)
            } else { $addr = $ep }
        }
    }
    return @{ addr = $addr; port = $port }
}

# v6.7: structured NET fields (owning process + PID, local and remote endpoints).
function Build-NetworkExtra {
    param($Conn)
    $ex = @{}
    $ex['pid'] = [int]$Conn.ProcId
    $ex['process_name'] = [string](Get-ProcessNameById $Conn.ProcId)
    $l = Split-EndpointParts $Conn.Local
    $ex['local_endpoint'] = [string]$Conn.Local
    if ($l.addr) { $ex['local_addr'] = [string]$l.addr }
    $lp = 0
    if ($l.port -and [int]::TryParse([string]$l.port, [ref]$lp)) { $ex['local_port'] = $lp }
    $isListen = ($Conn.State -eq 'Listen' -or $Conn.State -eq 'LISTENING')
    if (-not $isListen -and $Conn.Remote) {
        $r = Split-EndpointParts $Conn.Remote
        $ex['remote_endpoint'] = [string]$Conn.Remote
        if ($r.addr) { $ex['remote_addr'] = [string]$r.addr }
        $rp = 0
        if ($r.port -and [int]::TryParse([string]$r.port, [ref]$rp)) { $ex['remote_port'] = $rp }
    }
    if ($Conn.State) { $ex['connection_state'] = [string]$Conn.State }
    return $ex
}

function Compare-Network {
    param($Old, $New)
    if ($null -eq $Old -or $null -eq $New) { return }
    foreach ($key in $New.Keys) {
        if (-not $Old.ContainsKey($key)) {
            # v6.7: a new established connection is logged as OPENED (was CONNECT before v6.7).
            $action = 'OPENED'
            if ($New[$key].State -eq 'Listen' -or $New[$key].State -eq 'LISTENING') { $action = 'LISTEN' }
            Write-Event 'NET' $action (Format-Connection $New[$key]) -Extra (Build-NetworkExtra $New[$key])
        }
    }
    foreach ($key in $Old.Keys) {
        if (-not $New.ContainsKey($key)) {
            Write-Event 'NET' 'CLOSED' (Format-Connection $Old[$key]) -Extra (Build-NetworkExtra $Old[$key])
        }
    }
}

# =====================================================================
#  4. SERVICES
# =====================================================================

# Snapshot: service name -> status text.
function Get-ServiceSnapshot {
    $snap = @{}
    foreach ($s in Get-Service -ErrorAction SilentlyContinue) {
        $snap[$s.Name] = [pscustomobject]@{
            Name = $s.Name; Display = $s.DisplayName; Status = $s.Status.ToString()
        }
    }
    return $snap
}

# v6.7: structured SVC fields + clear STARTED / STOPPED / STATE_CHANGE actions.
function Build-ServiceExtra {
    param($Svc, [string]$Prev, [string]$Now)
    $ex = @{}
    $ex['service_name'] = [string]$Svc.Name
    if ($Svc.Display) { $ex['display_name'] = [string]$Svc.Display }
    if ($Prev) { $ex['previous_state'] = $Prev }
    if ($Now) { $ex['new_state'] = $Now }
    return $ex
}

function Compare-Services {
    param($Old, $New)
    foreach ($name in $New.Keys) {
        $cur = $New[$name]
        if (-not $Old.ContainsKey($name)) {
            Write-Event 'SVC' 'STATE_CHANGE' ($cur.Display + '  installed (' + $cur.Status + ')') -Extra (Build-ServiceExtra $cur '' ([string]$cur.Status))
        } elseif ($Old[$name].Status -ne $cur.Status) {
            $prev = [string]$Old[$name].Status
            $now = [string]$cur.Status
            $action = 'STATE_CHANGE'
            if ($now -eq 'Running') { $action = 'STARTED' }
            elseif ($now -eq 'Stopped') { $action = 'STOPPED' }
            Write-Event 'SVC' $action ($cur.Display + '  ' + $prev + ' -> ' + $now) -Extra (Build-ServiceExtra $cur $prev $now)
        }
    }
    foreach ($name in $Old.Keys) {
        if (-not $New.ContainsKey($name)) {
            Write-Event 'SVC' 'STATE_CHANGE' ($Old[$name].Display + '  removed') -Extra (Build-ServiceExtra $Old[$name] ([string]$Old[$name].Status) 'Removed')
        }
    }
}

# =====================================================================
#  4b. USB & DEVICES (plug / unplug)  (new in v6.7)
# =====================================================================
#
#  Every ~4 seconds, take a snapshot of the present USB, monitor, HID,
#  audio, Bluetooth, media, disk, network and port devices (one filtered
#  CIM query, about 0.4 s) and compare it with the previous snapshot.
#  A device that appears  -> [DEV] CONNECTED
#  A device that vanishes -> [DEV] DISCONNECTED
#  A device whose status changes while present -> [DEV] STATUS
#  To avoid false alarms, a vanished device is only reported after it has
#  been missing from 2 snapshots in a row (about 4-8 seconds).

$script:DevBroken      = $false
$script:DevIntervalSec = 4
$script:LastDevCheck   = $null
$script:DevMissing     = @{}     # instance id -> snapshots missed so far
$script:DevFilter      = "Present=TRUE AND (PNPClass='USB' OR PNPClass='USBDevice' OR PNPClass='Monitor' OR PNPClass='Display' OR PNPClass='HIDClass' OR PNPClass='Keyboard' OR PNPClass='Mouse' OR PNPClass='MEDIA' OR PNPClass='AudioEndpoint' OR PNPClass='Bluetooth' OR PNPClass='DiskDrive' OR PNPClass='Net' OR PNPClass='Camera' OR PNPClass='Image' OR PNPClass='WPD' OR PNPClass='Ports' OR PNPClass='Modem' OR PNPClass='Printer' OR PNPClass='SmartCardReader' OR PNPClass='Biometric' OR PNPClass='Sensor' OR PNPClass='AndroidUsbDeviceClass' OR PNPClass='WCEUSBS')"

# Friendly device kind for plain-English text.
function Get-DeviceKind {
    param([string]$Class, [string]$InstanceId)
    $c = ''
    if ($Class) { $c = $Class.Trim() }
    switch ($c) {
        'Monitor'     { return 'Monitor' }
        'Display'     { return 'Display adapter' }
        'USB'         { return 'USB' }
        'USBDevice'   { return 'USB' }
        'AndroidUsbDeviceClass' { return 'USB' }
        'WCEUSBS'     { return 'USB' }
        'HIDClass'    { return 'HID (input)' }
        'Keyboard'    { return 'Keyboard' }
        'Mouse'       { return 'Mouse' }
        'MEDIA'       { return 'Audio' }
        'AudioEndpoint' { return 'Audio' }
        'Bluetooth'   { return 'Bluetooth' }
        'DiskDrive'   { return 'Disk drive' }
        'Net'         { return 'Network adapter' }
        'Camera'      { return 'Camera' }
        'Image'       { return 'Camera or scanner' }
        'WPD'         { return 'Portable device' }
        'Ports'       { return 'Serial/COM port' }
        'Printer'     { return 'Printer' }
    }
    if ($InstanceId -and $InstanceId.ToUpperInvariant().StartsWith('USB')) { return 'USB' }
    if ($c) { return $c }
    return 'Device'
}

# Snapshot: instance id -> device info. Returns $null if device info is unavailable.
function Get-DeviceSnapshot {
    if ($script:DevBroken) { return $null }
    $snap = @{}
    try {
        $devs = @(Get-CimInstance -ClassName Win32_PnPEntity -Filter $script:DevFilter -Property Name, PNPClass, PNPDeviceID, Status, Present -ErrorAction Stop)
        foreach ($d in $devs) {
            $id = [string]$d.PNPDeviceID
            if (-not $id) { continue }
            $name = [string]$d.Name
            if (-not $name) { $name = $id }
            $snap[$id] = [pscustomobject]@{
                Name = $name; Class = [string]$d.PNPClass; Id = $id; Status = [string]$d.Status
            }
        }
        return $snap
    } catch {
        $script:DevBroken = $true
        Add-RecentError 'DEV' ('Device monitoring unavailable: ' + $_.Exception.Message)
        Write-Notice 'USB / device monitoring unavailable on this system - continuing without it.' 'Red'
        return $null
    }
}

function Write-DeviceEvent {
    param($Dev, [string]$Action, [string]$PrevStatus)
    $kind = Get-DeviceKind $Dev.Class $Dev.Id
    $cls = [string]$Dev.Class
    if (-not $cls) { $cls = 'Unknown' }
    $detail = $kind + ': ' + $Dev.Name + '  [' + $cls + ']  ' + $Dev.Id
    if ($Action -eq 'STATUS') { $detail += '  (' + $PrevStatus + ' -> ' + $Dev.Status + ')' }
    $extra = @{ device_name = [string]$Dev.Name; device_class = $cls; device_kind = $kind; instance_id = [string]$Dev.Id }
    if ($Dev.Status) { $extra['device_status'] = [string]$Dev.Status }
    if ($Action -eq 'STATUS' -and $PrevStatus) { $extra['previous_status'] = [string]$PrevStatus }
    Write-Event 'DEV' $Action $detail -Extra $extra
}

function Compare-Devices {
    param($Old, $New)
    if ($null -eq $Old -or $null -eq $New) { return }
    foreach ($id in $New.Keys) {
        if ($script:DevMissing.ContainsKey($id)) { $script:DevMissing.Remove($id) }
        if (-not $Old.ContainsKey($id)) {
            Write-DeviceEvent $New[$id] 'CONNECTED' ''
        } elseif ($Old[$id].Status -ne $New[$id].Status) {
            Write-DeviceEvent $New[$id] 'STATUS' ([string]$Old[$id].Status)
        }
    }
    foreach ($id in @($Old.Keys)) {
        if ($New.ContainsKey($id)) { continue }
        $missed = 1
        if ($script:DevMissing.ContainsKey($id)) { $missed = [int]$script:DevMissing[$id] + 1 }
        if ($missed -ge 2) {
            Write-DeviceEvent $Old[$id] 'DISCONNECTED' ''
            $script:DevMissing.Remove($id)
            $Old.Remove($id)
        } else {
            $script:DevMissing[$id] = $missed
            # Keep it in the baseline until the second miss confirms it is gone.
            $New[$id] = $Old[$id]
        }
    }
}

# =====================================================================
#  5. STARTUP & PERSISTENCE (registry Run keys + Startup folder)
# =====================================================================

# The places Windows looks for programs to start automatically.
# Malware often adds itself here, so any change is worth noticing.
$script:StartupKeys = @(
    @{ Label = 'HKCU Run';     Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' },
    @{ Label = 'HKCU RunOnce'; Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce' },
    @{ Label = 'HKLM Run';     Path = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run' },
    @{ Label = 'HKLM RunOnce'; Path = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce' }
)
$script:StartupFolder = $null
if ($env:APPDATA) {
    $script:StartupFolder = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
}
$script:RegWarned = $false

# Snapshot: "location|name" -> value text. Returns $null if nothing could be read.
function Get-StartupSnapshot {
    $snap = @{}
    $readable = $false

    foreach ($k in $script:StartupKeys) {
        try {
            if (-not (Test-Path -LiteralPath $k.Path -ErrorAction Stop)) {
                # Key does not exist (yet). That is readable: it is just empty.
                # If the registry drive itself is missing, Test-Path throws.
                [void](Get-PSDrive -PSProvider Registry -ErrorAction Stop)
                $readable = $true
                continue
            }
            $readable = $true
            $item = Get-Item -LiteralPath $k.Path -ErrorAction Stop
            foreach ($valueName in $item.GetValueNames()) {
                $data = $item.GetValue($valueName)
                $snap[$k.Label + '|' + $valueName] = [pscustomobject]@{
                    Location = $k.Label; Name = $valueName; Value = [string]$data
                }
            }
        } catch {
            # Access denied or no registry (non-Windows): skip this key.
            if ($script:DebugMode -and (Test-DebugRepeat ('REG|' + $k.Label) 60)) {
                Write-DebugEntry -Component 'REG' -Message ('Could not read ' + $k.Label + ': ' + $_.Exception.Message)
            }
        }
    }

    if ($script:StartupFolder) {
        try {
            if (Test-Path -LiteralPath $script:StartupFolder -PathType Container) {
                foreach ($f in Get-ChildItem -LiteralPath $script:StartupFolder -Force -ErrorAction Stop) {
                    $info = ''
                    try {
                        if ($f.PSIsContainer) { $info = '<folder>' } else { $info = [string]$f.Length + ' bytes' }
                    } catch { $info = '' }
                    $snap['Startup folder|' + $f.Name] = [pscustomobject]@{
                        Location = 'Startup folder'; Name = $f.Name; Value = $info
                    }
                }
            }
            $readable = $true
        } catch {
            # Startup folder unreadable: skip it.
        }
    }

    if (-not $readable) {
        if (-not $script:RegWarned) {
            $script:RegWarned = $true
            Add-RecentError 'REG' 'Startup/registry monitoring unavailable on this system.'
            Write-Notice 'Startup/registry monitoring unavailable on this system - continuing without it.' 'Red'
        }
        return $null
    }
    return $snap
}

function Format-StartupEntry {
    param($Entry)
    $text = $Entry.Location + '  ' + $Entry.Name
    if ($Entry.Value) { $text += ' = ' + (Limit-Text $Entry.Value 80) }
    return $text
}

function Compare-Startup {
    param($Old, $New)
    if ($null -eq $Old -or $null -eq $New) { return }
    foreach ($key in $New.Keys) {
        if (-not $Old.ContainsKey($key)) {
            Write-Event 'REG' 'REG-ADD' (Format-StartupEntry $New[$key])
        } elseif ($Old[$key].Value -ne $New[$key].Value) {
            Write-Event 'REG' 'REG-CHG' ((Format-StartupEntry $New[$key]) + '   (was: ' + (Limit-Text $Old[$key].Value 40) + ')')
        }
    }
    foreach ($key in $Old.Keys) {
        if (-not $New.ContainsKey($key)) {
            Write-Event 'REG' 'REG-DEL' (Format-StartupEntry $Old[$key])
        }
    }
}

# =====================================================================
#  v7.4: LIVE WINDOWS ERRORS & CRASHES EXPLAINED  (category ERR)
# =====================================================================
#  Read-only polling of the Application and System logs every 8 seconds.
#  Level 1 (Critical) and Level 2 (Error) are included. Level 3 (Warning)
#  only from a short list of useful sources. Startup bookmarks the newest
#  RecordId in each log, so old history is not replayed.

$script:ErrIntervalSec = 8
$script:ErrLastCheckAt = $null
$script:ErrLastId = @{}
$script:ErrReady = $false
$script:ErrBroken = $false
$script:ErrDedupeSec = 60
$script:ErrDedupe = @{}
$script:ErrProcStarts = @{}
$script:ErrWarnSources = @(
    'disk', 'Ntfs', 'Microsoft-Windows-Ntfs', 'nvlddmkm', 'Display',
    'Microsoft-Windows-WHEA-Logger', 'WHEA-Logger', 'volmgr', 'storahci', 'stornvme'
)

function ConvertTo-ErrAscii {
    param([string]$Text, [int]$Max = 240)
    if (-not $Text) { return '' }
    $t = ($Text -replace '\s+', ' ').Trim()
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $t.ToCharArray()) {
        $c = [int]$ch
        if ($c -ge 32 -and $c -le 126) { [void]$sb.Append($ch) } else { [void]$sb.Append('?') }
    }
    $t = $sb.ToString().Trim()
    if ($Max -gt 0 -and $t.Length -gt $Max) { $t = $t.Substring(0, $Max) + '...' }
    return $t
}

function Remember-ErrProcStart {
    param([string]$Detail, [datetime]$Time)
    if (-not $Detail) { return }
    $m = [regex]::Match($Detail, '^(.+?) \(PID (\d+)\)')
    if (-not $m.Success) { return }
    $procId = [int]$m.Groups[2].Value
    $script:ErrProcStarts[$procId] = @{ name = $m.Groups[1].Value.Trim(); time = $Time }
    if ($script:ErrProcStarts.Count -gt 4000) {
        $cut = (Get-Date).AddHours(-6)
        foreach ($k in @($script:ErrProcStarts.Keys)) {
            if ($script:ErrProcStarts[$k].time -lt $cut) { $script:ErrProcStarts.Remove($k) }
        }
    }
}

function Get-ErrProp {
    param($Event, [int]$Index)
    try {
        if ($Event.Properties -and $Event.Properties.Count -gt $Index -and $null -ne $Event.Properties[$Index].Value) {
            return [string]$Event.Properties[$Index].Value
        }
    } catch { }
    return ''
}

function ConvertTo-ErrPid {
    param([string]$Raw)
    if (-not $Raw) { return 0 }
    $s = $Raw.Trim()
    try {
        if ($s -match '^0x[0-9a-fA-F]+$') { return [Convert]::ToInt32($s.Substring(2), 16) }
        $n = 0
        if ([int]::TryParse($s, [ref]$n)) { return $n }
    } catch { }
    return 0
}

function Get-ErrStartFromFileTime {
    param([string]$Raw)
    if (-not $Raw) { return $null }
    try {
        $s = $Raw.Trim()
        $ft = [int64]0
        if ($s -match '^0x[0-9a-fA-F]+$') { $ft = [Convert]::ToInt64($s.Substring(2), 16) }
        elseif (-not [int64]::TryParse($s, [ref]$ft)) { return $null }
        if ($ft -le 0) { return $null }
        return [datetime]::FromFileTime($ft)
    } catch { return $null }
}

function Get-ErrExplanation {
    param([string]$Provider, [int]$Id, [int]$Level)
    $p = $Provider
    $key = $p + '|' + $Id
    $table = @{
        'Application Error|1000' = @('An app crashed and Windows closed it.', 'Open the app again. If it keeps crashing, update or reinstall that app, and restart the PC if needed.')
        'Application Hang|1002' = @('An app stopped responding (it froze) and Windows may have closed it.', 'Wait a moment, then close the app and open it again. If it freezes often, update the app.')
        'Windows Error Reporting|1001' = @('Windows Error Reporting saved a crash or hang report.', 'If the same app is named again and again, update or reinstall that app.')
        'Microsoft-Windows-Kernel-Power|41' = @('The PC restarted without a clean shutdown, often after a power loss, freeze, or crash.', 'Check the power cable and outlet. If this repeats, look at temperatures and recent driver changes.')
        'EventLog|6008' = @('Windows noticed that the previous shutdown was unexpected.', 'Think about whether the PC lost power or froze. If it keeps happening, check power and hardware health.')
        'disk|7' = @('A disk reported a bad block or a failed read/write.', 'Back up important files soon and check the drive health.')
        'disk|11' = @('The disk driver detected a controller error.', 'Check disk cables if this is a SATA drive, and back up important files.')
        'disk|51' = @('A disk operation failed and was retried or gave up.', 'Back up important files and check the drive health if this repeats.')
        'disk|153' = @('A disk I/O operation was retried because it failed.', 'Occasional retries can happen; repeated ones mean the drive or cable needs attention. Back up important files.')
        'Ntfs|55' = @('The file system on a drive is damaged and needs a repair.', 'Back up files, then run a disk check when convenient.')
        'Ntfs|98' = @('Windows found a file system problem on a volume.', 'Back up files and check the drive.')
        'Ntfs|137' = @('The file system logged a transaction or metadata problem.', 'Back up files and check the drive if this repeats.')
        'Microsoft-Windows-Ntfs|55' = @('The file system on a drive is damaged and needs a repair.', 'Back up files, then run a disk check when convenient.')
        'Microsoft-Windows-Ntfs|98' = @('Windows found a file system problem on a volume.', 'Back up files and check the drive.')
        'Microsoft-Windows-Ntfs|137' = @('The file system logged a transaction or metadata problem.', 'Back up files and check the drive if this repeats.')
        'Microsoft-Windows-WHEA-Logger|17' = @('Windows Hardware Error Architecture reported a corrected hardware error.', 'Usually the hardware recovered. If these pile up, check temperatures and drivers.')
        'Microsoft-Windows-WHEA-Logger|18' = @('A hardware error was reported by WHEA.', 'Note what you were doing. If it repeats, check cooling, memory, and drivers.')
        'Microsoft-Windows-WHEA-Logger|19' = @('A corrected hardware error was reported.', 'Usually recovered automatically. Repeated reports are worth checking.')
        'Microsoft-Windows-WHEA-Logger|47' = @('A hardware error record was logged.', 'If the PC is unstable, check temperatures and recent hardware or driver changes.')
        'WHEA-Logger|17' = @('Windows Hardware Error Architecture reported a corrected hardware error.', 'Usually the hardware recovered. If these pile up, check temperatures and drivers.')
        'WHEA-Logger|18' = @('A hardware error was reported by WHEA.', 'Note what you were doing. If it repeats, check cooling, memory, and drivers.')
        'WHEA-Logger|19' = @('A corrected hardware error was reported.', 'Usually recovered automatically. Repeated reports are worth checking.')
        'WHEA-Logger|47' = @('A hardware error record was logged.', 'If the PC is unstable, check temperatures and recent hardware or driver changes.')
        'nvlddmkm|13' = @('The NVIDIA graphics driver reported an error.', 'Update or reinstall the NVIDIA driver if the screen flickers, goes black, or games crash.')
        'nvlddmkm|14' = @('The NVIDIA graphics driver reported a problem.', 'Update the NVIDIA driver if display problems continue.')
        'nvlddmkm|153' = @('The NVIDIA graphics driver reset or reported a timeout.', 'If the screen went black or a game crashed, update the NVIDIA driver.')
        'Display|4101' = @('The display driver stopped responding and was recovered.', 'Update the graphics driver if the screen flickers or goes black.')
        'Service Control Manager|7031' = @('A Windows service crashed and Windows tried to recover it.', 'If the same service keeps crashing, restart the PC or check that service. It is often harmless once.')
        'Service Control Manager|7034' = @('A Windows service stopped unexpectedly.', 'If the same service keeps stopping, restart the PC and see whether something you use stops working.')
        '.NET Runtime|1026' = @('A .NET program crashed because of an unhandled error.', 'Restart the program. If it keeps crashing, update or reinstall it.')
    }
    if ($table.ContainsKey($key)) { return $table[$key] }
    if ($Level -eq 1) {
        return @('Windows recorded a critical problem from ' + $p + '.', 'Look at the raw details. If the PC is unstable, restart it and check recent changes.')
    }
    if ($Level -eq 3) {
        return @('Windows recorded a warning from ' + $p + ' (event ' + $Id + ').', 'A single warning is often harmless. Repeated warnings from the same source are worth checking.')
    }
    return @('Windows recorded an error from ' + $p + ' (event ' + $Id + ').', 'If this repeats, note the source and event ID and check whether an app or device is failing.')
}

function Get-ErrLabel {
    param([string]$Provider, [int]$Id)
    $key = $Provider + '|' + $Id
    $labels = @{
        'Application Error|1000' = 'App crash'
        'Application Hang|1002' = 'App hang'
        'Windows Error Reporting|1001' = 'Crash report'
        'Microsoft-Windows-Kernel-Power|41' = 'Unexpected restart'
        'EventLog|6008' = 'Unexpected shutdown'
        'Service Control Manager|7031' = 'Service crashed'
        'Service Control Manager|7034' = 'Service crashed'
        '.NET Runtime|1026' = 'App crash'
        'Display|4101' = 'Display driver recovered'
    }
    if ($labels.ContainsKey($key)) { return $labels[$key] }
    if ($Provider -match 'disk|Ntfs|volmgr|stor') { return 'Disk error' }
    if ($Provider -match 'WHEA') { return 'Hardware error' }
    if ($Provider -match 'nvlddmkm|Display') { return 'Graphics driver error' }
    return 'Windows error'
}

function Initialize-ErrWatch {
    foreach ($log in @('Application', 'System')) {
        try {
            $found = @(Get-WinEvent -LogName $log -MaxEvents 1 -ErrorAction Stop)
            if ($found.Count -gt 0) { $script:ErrLastId[$log] = [long]$found[0].RecordId } else { $script:ErrLastId[$log] = [long]0 }
            $script:ErrReady = $true
        } catch {
            if ($_.Exception.Message -match 'No events were found') {
                $script:ErrLastId[$log] = [long]0
                $script:ErrReady = $true
            }
        }
    }
    if (-not $script:ErrReady) {
        $script:ErrBroken = $true
        Add-RecentError 'ERR' 'Windows error watch unavailable (Get-WinEvent missing or no access).'
    } else {
        Write-DebugEntry -Component 'ERR' -Message 'Live Windows error watch started (Application + System, bookmark at newest record, poll every 8 s).'
    }
}

function Get-ErrSubject {
    param($Event)
    $prov = [string]$Event.ProviderName
    $id = [int]$Event.Id
    $app = ''
    $procId = 0
    $start = $null
    if ($prov -eq 'Application Error' -and $id -eq 1000) {
        $app = Get-ErrProp $Event 0
        $procId = ConvertTo-ErrPid (Get-ErrProp $Event 8)
        $start = Get-ErrStartFromFileTime (Get-ErrProp $Event 9)
    } elseif ($prov -eq 'Application Hang' -and $id -eq 1002) {
        $app = Get-ErrProp $Event 0
        $procId = ConvertTo-ErrPid (Get-ErrProp $Event 2)
        $start = Get-ErrStartFromFileTime (Get-ErrProp $Event 3)
    } elseif ($prov -eq 'Service Control Manager' -and ($id -eq 7031 -or $id -eq 7034)) {
        $app = Get-ErrProp $Event 0
    } elseif ($prov -eq '.NET Runtime' -and $id -eq 1026) {
        $msg = ''
        try { $msg = [string]$Event.Message } catch { }
        $m = [regex]::Match($msg, 'Application:\s*(\S+)')
        if ($m.Success) { $app = $m.Groups[1].Value }
    } elseif ($prov -eq 'Windows Error Reporting' -and $id -eq 1001) {
        $app = Get-ErrProp $Event 5
        if (-not $app) { $app = Get-ErrProp $Event 0 }
    }
    return @{ app = (ConvertTo-ErrAscii $app 80); pid = $procId; start = $start }
}

function Format-ErrProcLink {
    param([string]$App, [int]$ProcId, $StartHint, [datetime]$When, [string]$Verb)
    if (-not $App -and $ProcId -le 0) { return '' }
    $name = $App
    if (-not $name) { $name = 'A program' }
    $started = $null
    $linked = $false
    if ($ProcId -gt 0 -and $script:ErrProcStarts.ContainsKey($ProcId)) {
        $started = $script:ErrProcStarts[$ProcId].time
        $linked = $true
        if (-not $App -and $script:ErrProcStarts[$ProcId].name) { $name = $script:ErrProcStarts[$ProcId].name }
    } elseif ($StartHint) {
        $started = $StartHint
    }
    $pidTxt = ''
    if ($ProcId -gt 0) { $pidTxt = ' (PID ' + $ProcId + ')' }
    if ($started) {
        $sec = [int][math]::Round(($When - $started).TotalSeconds)
        if ($sec -lt 0) { $sec = 0 }
        $unit = 'seconds'
        if ($sec -eq 1) { $unit = 'second' }
        $how = ''
        if ($linked) { $how = '' }
        return $name + ' ' + $Verb + ' ' + $sec + ' ' + $unit + ' after it started' + $pidTxt + '.'
    }
    return $name + ' ' + $Verb + $pidTxt + '.'
}

function Write-ErrEvent {
    param($Event, [string]$LogName)
    $prov = [string]$Event.ProviderName
    $id = [int]$Event.Id
    $level = [int]$Event.Level
    $when = Get-Date
    try { if ($Event.TimeCreated) { $when = $Event.TimeCreated } } catch { }
    $sub = Get-ErrSubject $Event
    $label = Get-ErrLabel $prov $id
    $pair = Get-ErrExplanation $prov $id $level
    $explain = [string]$pair[0]
    $try = [string]$pair[1]
    $raw = ''
    try { $raw = [string]$Event.Message } catch { $raw = '' }
    $raw = ConvertTo-ErrAscii $raw 240

    $verb = 'failed'
    if ($label -eq 'App crash' -or $label -eq 'Service crashed') { $verb = 'crashed' }
    elseif ($label -eq 'App hang') { $verb = 'stopped responding' }
    $link = ''
    if ($sub.app -or $sub.pid -gt 0) {
        if ($label -eq 'App crash' -or $label -eq 'App hang' -or $label -eq 'Crash report' -or $label -eq 'Service crashed') {
            $link = Format-ErrProcLink $sub.app ([int]$sub.pid) $sub.start $when $verb
        }
    }

    $action = 'ERROR'
    if ($level -eq 1) { $action = 'CRITICAL' }
    elseif ($level -eq 3) { $action = 'WARN' }
    if ($label -eq 'App crash' -or $label -eq 'Service crashed') { $action = 'CRASH' }
    elseif ($label -eq 'App hang') { $action = 'HANG' }

    $subject = $sub.app
    $group = 'err:' + $prov + ':' + $id
    if ($subject -and ($label -eq 'App crash' -or $label -eq 'App hang' -or $label -eq 'Service crashed' -or $label -eq 'Crash report')) {
        $group = 'app:' + $subject.ToLowerInvariant()
    } elseif ($subject) {
        $group = 'err:' + $prov + ':' + $id + ':' + $subject.ToLowerInvariant()
    }
    $dedupeKey = $prov + '|' + $id + '|' + $subject.ToLowerInvariant()

    $now = Get-Date
    if ($script:ErrDedupe.ContainsKey($dedupeKey)) {
        $d = $script:ErrDedupe[$dedupeKey]
        if (($now - $d.last).TotalSeconds -lt $script:ErrDedupeSec) {
            $d.suppressed = [int]$d.suppressed + 1
            $d.last = $now
            return
        }
    }

    $detail = $label + ': ' + $prov + ' ' + $id
    if ($link) { $detail = $label + ': ' + $link }
    elseif ($subject) { $detail += ' (' + $subject + ')' }
    $detail += '  [' + $LogName + ']'

    $plain = $explain
    if ($link) { $plain = $link + ' ' + $explain }
    $plain = $plain + ' What to try: ' + $try

    $extra = @{}
    $extra['event_id'] = [string]$id
    $extra['err_source'] = ConvertTo-ErrAscii $prov 80
    $extra['err_label'] = $label
    $extra['what_to_try'] = $try
    $extra['raw_message'] = $raw
    $extra['err_group'] = $group
    $extra['log_name'] = $LogName
    $extra['plain_override'] = $plain
    if ($sub.app) { $extra['process_name'] = $sub.app }
    if ($sub.pid -gt 0) { $extra['pid'] = [int]$sub.pid }
    if ($link) { $extra['proc_link'] = $link }

    Write-Event 'ERR' $action $detail $when -Extra $extra
    $script:ErrDedupe[$dedupeKey] = @{ last = $now; suppressed = 0; prov = $prov; id = $id; subject = $subject; label = $label; log = $LogName; group = $group }
}

function Flush-ErrDedupe {
    $now = Get-Date
    foreach ($k in @($script:ErrDedupe.Keys)) {
        $d = $script:ErrDedupe[$k]
        if ([int]$d.suppressed -le 0) { continue }
        if (($now - $d.last).TotalSeconds -lt $script:ErrDedupeSec) { continue }
        $n = [int]$d.suppressed
        $who = $d.subject
        $detail = 'Repeated error: ' + $d.label + ' ' + $d.prov + ' ' + $d.id
        if ($who) { $detail += ' (' + $who + ')' }
        $detail += ' happened ' + $n + ' more time(s) and was grouped.  [' + $d.log + ']'
        $extra = @{}
        $extra['event_id'] = [string]$d.id
        $extra['err_source'] = [string]$d.prov
        $extra['err_label'] = [string]$d.label
        $extra['suppressed'] = $n
        $extra['err_group'] = [string]$d.group
        $extra['plain_override'] = 'The same error repeated ' + $n + ' more time(s) within about a minute, so SysWatch grouped the repeats instead of listing each one. What to try: If it keeps repeating, check the app or device named in the earlier error.'
        if ($who) { $extra['process_name'] = $who }
        Write-Event 'ERR' 'REPEAT' $detail $now -Extra $extra
        $d.suppressed = 0
    }
}

function Read-ErrWatch {
    if ($script:ErrBroken -or -not $script:ErrReady) { return }
    $now = Get-Date
    if ($null -ne $script:ErrLastCheckAt -and ($now - $script:ErrLastCheckAt).TotalSeconds -lt $script:ErrIntervalSec) { return }
    $script:ErrLastCheckAt = $now
    foreach ($log in @('Application', 'System')) {
        if (-not $script:ErrLastId.ContainsKey($log)) { continue }
        $last = [long]$script:ErrLastId[$log]
        $found = @()
        try {
            $found = @(Get-WinEvent -FilterHashtable @{ LogName = $log; Level = @(1, 2, 3); StartTime = $now.AddHours(-2) } -MaxEvents 250 -ErrorAction Stop)
        } catch {
            if ($_.Exception.Message -notmatch 'No events were found') {
                if ($script:DebugMode) { Write-DebugEntry -Component 'ERR' -Message ('Could not read ' + $log + ' errors: ' + $_.Exception.Message) -IsError }
            }
            continue
        }
        $newOnes = @($found | Where-Object { [long]$_.RecordId -gt $last } | Sort-Object RecordId)
        foreach ($e in $newOnes) {
            if ([long]$e.RecordId -gt $script:ErrLastId[$log]) { $script:ErrLastId[$log] = [long]$e.RecordId }
            $level = [int]$e.Level
            if ($level -eq 3) {
                $prov = [string]$e.ProviderName
                $ok = $false
                foreach ($w in $script:ErrWarnSources) { if ($prov -eq $w) { $ok = $true; break } }
                if (-not $ok) { continue }
            } elseif ($level -ne 1 -and $level -ne 2) {
                continue
            }
            try { Write-ErrEvent $e $log } catch { Add-RecentError 'ERR' ('Could not record a Windows error: ' + $_.Exception.Message) }
        }
    }
    try { Flush-ErrDedupe } catch { }
}

# =====================================================================
#  6. WINDOWS EVENT LOGS (Application + System)
# =====================================================================

$script:EvtLogs     = @('Application', 'System')
$script:EvtLastId   = @{}      # log name -> last RecordId we have looked at
$script:EvtBroken   = $false
$script:EvtBaselined = $false

# Event IDs that matter even when they are only "Information" level:
#   7045 = a new service was installed      7040 = service start type changed
#   7034 = service crashed                 19/20/43 = Windows Update installed/failed
#   1033/1034/11707/11708/11724 = MSI software install / uninstall results
$script:EvtImportantIds = @(7045, 7040, 7034, 19, 20, 43, 1033, 1034, 11707, 11708, 11724)

# Remember the newest RecordId in each log so we only report NEW events.
function Initialize-EventLogs {
    foreach ($log in $script:EvtLogs) {
        try {
            $found = @(Get-WinEvent -LogName $log -MaxEvents 1 -ErrorAction Stop)
            $latest = $null
            if ($found.Count -gt 0) { $latest = $found[0] }
            if ($latest) { $script:EvtLastId[$log] = [long]$latest.RecordId } else { $script:EvtLastId[$log] = [long]0 }
            $script:EvtBaselined = $true
        } catch {
            # "No events found" still means the log is readable.
            if ($_.Exception.Message -match 'No events were found') {
                $script:EvtLastId[$log] = [long]0
                $script:EvtBaselined = $true
            }
        }
    }
    if (-not $script:EvtBaselined) {
        $script:EvtBroken = $true
        Add-RecentError 'EVT' 'Event log monitoring unavailable (Get-WinEvent missing or no access).'
        Write-Notice 'Event log monitoring unavailable (Get-WinEvent missing or no access) - continuing without it.' 'Red'
    }
}

# Check for new event log records since the last poll.
function Read-EventLogs {
    if ($script:EvtBroken) { return }
    foreach ($log in $script:EvtLogs) {
        if (-not $script:EvtLastId.ContainsKey($log)) { continue }
        try {
            # Newest first; look at a recent window and keep only newer records.
            $recent = @(Get-WinEvent -LogName $log -MaxEvents 200 -ErrorAction Stop)
        } catch {
            if ($_.Exception.Message -notmatch 'No events were found') {
                if ($script:DebugMode) {
                    Write-DebugEntry -Component 'EVT' -Message ('Could not read ' + $log + ' log: ' + $_.Exception.Message) -IsError
                }
            }
            continue
        }
        $last = $script:EvtLastId[$log]
        $newOnes = @($recent | Where-Object { $_.RecordId -gt $last } | Sort-Object RecordId)
        foreach ($e in $newOnes) {
            if ($e.RecordId -gt $script:EvtLastId[$log]) { $script:EvtLastId[$log] = [long]$e.RecordId }

            $level = [int]$e.Level      # 1=Critical 2=Error 3=Warning 4=Information 0=LogAlways
            $important = $script:EvtImportantIds -contains [int]$e.Id
            if ($level -ge 1 -and $level -le 3) {
                if ($level -eq 1) { $action = 'CRIT' }
                elseif ($level -eq 2) { $action = 'ERROR' }
                else { $action = 'WARN' }
            } elseif ($important) {
                $action = 'INFO'
            } else {
                continue
            }

            $msg = ''
            try { $msg = $e.Message } catch { $msg = '' }
            if (-not $msg) { $msg = '(no message text)' }
            $detail = $log + '  ' + $e.ProviderName + '  ID ' + $e.Id + '  ' + (Limit-Text $msg 100)
            $time = Get-Date
            try { if ($e.TimeCreated) { $time = $e.TimeCreated } } catch { }
            Write-Event 'EVT' $action $detail $time
            # v6.1: watch for the same error repeating.
            if ($action -eq 'ERROR' -or $action -eq 'CRIT') { Add-EventErrorSample $e }
        }
    }
}

# =====================================================================
#  LOGGING
# =====================================================================

function Start-Logging {
    param([string]$File)
    try {
        $dir = Split-Path -Parent $File
        if ($dir -and -not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        Add-Content -LiteralPath $File -Encoding ASCII -Value (
            '=== SysWatch ' + $script:Version + ' log started ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ===')
        $script:LogPath = (Resolve-Path -LiteralPath $File).ProviderPath
        $script:Logging = $true
        return $true
    } catch {
        Write-Notice ("Could not open log file: " + $_.Exception.Message) 'Red'
        Add-RecentError 'LOG' $_.Exception.Message
        return $false
    }
}

# =====================================================================
#  KEYBOARD
# =====================================================================

# Ask for a keyword at the bottom of the screen, reading keys one by one
# so Backspace and Escape work. Returns $null if cancelled with Escape.
function Read-InlineText {
    param([string]$Prompt)
    Write-Host $Prompt -NoNewline -ForegroundColor White
    $text = ''
    while ($true) {
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq 'Enter') { break }
        if ($k.Key -eq 'Escape') {
            Write-Host ''
            return $null
        }
        if ($k.Key -eq 'Backspace') {
            if ($text.Length -gt 0) {
                $text = $text.Substring(0, $text.Length - 1)
                Write-Host ([string][char]8 + ' ' + [string][char]8) -NoNewline
            }
            continue
        }
        # Only accept printable ASCII characters.
        $code = [int]$k.KeyChar
        if ($code -ge 32 -and $code -le 126) {
            $text += $k.KeyChar
            Write-Host $k.KeyChar -NoNewline -ForegroundColor Cyan
        }
    }
    Write-Host ''
    return $text
}

function Read-Hotkeys {
    if (-not $script:KeyboardOk) { return }
    # In a non-interactive host (e.g. some editors) KeyAvailable throws,
    # so the whole thing is wrapped in try/catch.
    try {
        while ([Console]::KeyAvailable) {
            $key = [Console]::ReadKey($true)
            $ch = [char]::ToUpperInvariant($key.KeyChar)
            switch ($ch) {
                '1' { Switch-Stream 'FILE' }
                '2' { Switch-Stream 'PROC' }
                '3' { Switch-Stream 'NET' }
                '4' { Switch-Stream 'SVC' }
                '5' { Switch-Stream 'REG' }
                '6' { Switch-Stream 'EVT' }
                'I' {
                    $script:ShowAll = -not $script:ShowAll
                    if ($script:ShowAll) { Write-Notice 'Noise filter OFF - showing all file changes.' }
                    else { Write-Notice 'Noise filter ON - hiding AppData/Temp/caches/.git/node_modules/*.tmp/*.log.' }
                }
                '/' {
                    $answer = Read-InlineText 'Keyword filter (Enter on empty clears, Esc cancels): '
                    if ($null -ne $answer) {
                        $script:Keyword = $answer.Trim()
                        if ($script:Keyword) { Write-Notice ('Keyword filter: "' + $script:Keyword + '"') }
                        else { Write-Notice 'Keyword filter cleared.' }
                    } else {
                        Write-Notice 'Keyword filter unchanged.'
                    }
                }
                'S' { Show-Summary }
                'H' { Show-Help }
                'P' {
                    $script:Paused = -not $script:Paused
                    if ($script:Paused) {
                        Write-Notice 'Feed PAUSED (changes are still tracked). Press P to resume.'
                    } else {
                        Write-Notice ('Feed resumed - ' + $script:PauseBuffer.Count + ' event(s) happened while paused:')
                        foreach ($l in $script:PauseBuffer) {
                            $script:ShownEvents++
                            Write-EventLine $l
                        }
                        if ($script:PauseDropped -gt 0) {
                            Write-Notice ($script:PauseDropped.ToString() + ' more paused event(s) were dropped (buffer full). See the log if logging was on.')
                        }
                        $script:PauseBuffer.Clear()
                        $script:PauseDropped = 0
                    }
                }
                'L' {
                    if ($script:Logging) {
                        $script:Logging = $false
                        Write-Notice ('Logging OFF. Saved to ' + $script:LogPath)
                    } else {
                        # Reuse the -LogFile path if one was given; otherwise
                        # start a new timestamped log next to the script.
                        if ($LogFile -and $script:LogPath) {
                            $target = $script:LogPath
                        } else {
                            $name = 'syswatch-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log'
                            $target = Join-Path $script:ScriptDir $name
                        }
                        if (Start-Logging $target) { Write-Notice ('Logging ON -> ' + $script:LogPath) }
                    }
                }
                'C' {
                    Clear-Host
                    Show-Header
                }
                'E' { Export-Alerts }
                'T' { Send-TestAlert }
                'W' { Open-Dashboard }
                'D' { Switch-DebugMode }
                'Q' {
                    $script:Quit = $true
                }
            }
        }
    } catch {
        # No interactive console: keyboard controls are simply unavailable.
        $script:KeyboardOk = $false
        Write-DebugEntry -Component 'KEYS' -Message 'No interactive console - keyboard controls are unavailable.'
    }
}

function Switch-Stream {
    param([string]$Tag)
    $script:Enabled[$Tag] = -not $script:Enabled[$Tag]
    Write-Notice ($Tag + ' stream: ' + (Get-OnOff $script:Enabled[$Tag]).Trim())
}

# =====================================================================
#  7. CRITICAL ALERTS, LOCAL ALERT HOOK FILES, JSON/CSV EXPORT  (new in v3)
# =====================================================================
#
#  WHAT IS A "CRITICAL ALERT"?
#    - Every [REG] event: REG-ADD, REG-CHG, REG-DEL
#      (a program was added to / changed in / removed from Windows startup)
#    - Every [EVT] event that SysWatch shows: CRIT, ERROR, WARN, and the
#      important INFO install/service events (e.g. 7045 new service
#      installed, 7034 service crashed).
#
#  For each critical alert SysWatch:
#    1. remembers it in a list ($script:Alerts) for the E export, and
#    2. writes it to the "alert hook" files in the state folder, so another
#       local program (for example an OpenRGB lighting app) can notice it.
#
#  Alert hook files (state folder):
#    status.json        is SysWatch running? (running: true / false)
#    latest-alert.json  the newest critical alert (replaced each time)
#    alerts.jsonl       every critical alert, one JSON object per line
#
#  Alerts are recorded even if the REG/EVT stream is hidden (5/6), the
#  keyword filter hides it, or the feed is paused.

$script:SchemaVersion = 1
$script:Alerts        = New-Object System.Collections.ArrayList   # critical alerts this session
$script:AlertSeq      = 0        # running number used in alert_id
$script:HookOk        = $false   # $true when the state folder is usable
$script:HookErrors    = 0
$script:LastTestAlert = [datetime]::MinValue
$script:StatePath     = $null
$script:ExportPath    = $null
$script:StatusFile    = $null
$script:LatestFile    = $null
$script:JsonlFile     = $null
# UTF-8 without BOM, and "\n" line endings, so any program can read the files.
$script:Utf8NoBom     = New-Object System.Text.UTF8Encoding $false

# Turn a folder setting into a full path. Relative paths are relative to
# the script folder. Empty = the default subfolder next to the script.
function Resolve-OutputDir {
    param([string]$Dir, [string]$DefaultName)
    if (-not $Dir) { return (Join-Path $script:ScriptDir $DefaultName) }
    if ([System.IO.Path]::IsPathRooted($Dir)) { return $Dir }
    return (Join-Path $script:ScriptDir $Dir)
}

# ISO-8601 local time with the UTC offset, e.g. 2026-12-24T10:05:01-06:00
function Format-IsoTime {
    param([datetime]$Time = (Get-Date))
    return ([datetimeoffset]$Time).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
}

# Write text to a file safely: first write a .tmp file, then swap it into
# place in one step. A reader (like an OpenRGB app) therefore never sees a
# half-written file - it sees either the old version or the new one.
function Write-FileAtomic {
    param([string]$Target, [string]$Text)
    $tmp = $Target + '.tmp'
    [System.IO.File]::WriteAllText($tmp, $Text, $script:Utf8NoBom)

    $lastError = $null
    for ($attempt = 1; $attempt -le 10; $attempt++) {
        try {
            if ([System.IO.File]::Exists($Target)) {
                try {
                    # Replace keeps the swap atomic on Windows (NTFS).
                    [System.IO.File]::Replace($tmp, $Target, [NullString]::Value)
                } catch [System.PlatformNotSupportedException] {
                    # Other file systems: fall back to delete + rename.
                    [System.IO.File]::Delete($Target)
                    [System.IO.File]::Move($tmp, $Target)
                }
            } else {
                [System.IO.File]::Move($tmp, $Target)
            }
            return
        } catch {
            # The reader may have the file open for a moment. Wait and retry.
            $lastError = $_
            Start-Sleep -Milliseconds 30
        }
    }
    throw $lastError
}

# Create the state folder and write status.json (running: true).
function Initialize-AlertHook {
    $script:StatePath  = Resolve-OutputDir $StateDir 'state'
    $script:ExportPath = Resolve-OutputDir $ExportDir 'exports'
    try {
        if (-not (Test-Path -LiteralPath $script:StatePath -PathType Container)) {
            New-Item -ItemType Directory -Path $script:StatePath -Force -ErrorAction Stop | Out-Null
        }
        $script:StatePath  = (Resolve-Path -LiteralPath $script:StatePath).ProviderPath
        $script:StatusFile = Join-Path $script:StatePath 'status.json'
        $script:LatestFile = Join-Path $script:StatePath 'latest-alert.json'
        $script:JsonlFile  = Join-Path $script:StatePath 'alerts.jsonl'
        $script:HookOk = $true
        Write-StatusFile $true
    } catch {
        $script:HookOk = $false
        Write-Notice ('Alert hook folder unavailable (' + $script:StatePath + '): ' + $_.Exception.Message) 'Red'
        Add-RecentError 'HOOK' $_.Exception.Message
    }
}

# Build the "debug" section of status.json (read by the dashboard /api/debug).
function Get-DebugStatus {
    $all = @($script:RecentErrors.ToArray())
    if ($all.Count -gt 10) { $errs = @($all[($all.Count - 10)..($all.Count - 1)]) } else { $errs = $all }
    $recent = @($script:DebugRecent.ToArray())
    $webhookUrl = $WebhookUrl
    if ($DisableWebhook) { $webhookUrl = '' }
    return [ordered]@{
        debug_mode                = [bool]$script:DebugMode
        poll_count                = [int]$script:PollCount
        last_poll_ms              = [double]$script:LastPollMs
        poll_breakdown_ms         = [ordered]@{
            proc = [double]$script:PollBreakdown.proc
            net  = [double]$script:PollBreakdown.net
            svc  = [double]$script:PollBreakdown.svc
            reg  = [double]$script:PollBreakdown.reg
            evt  = [double]$script:PollBreakdown.evt
        }
        memory_mb                 = [double]$script:MemoryMb
        suppressed_noise_count    = [int]$script:SuppressedNoise
        suppressed_debounce_count = [int]$script:SuppressedDebounce
        keyword_hidden_count      = [int]$script:HiddenKeyword
        webhook_url               = [string]$webhookUrl
        webhook_sent              = [int]$script:WebhookSent
        webhook_failed            = [int]$script:WebhookFailed
        last_webhook_status       = [string]$script:LastWebhookStatus
        recent_errors             = [string[]]$errs
        recent_debug              = [string[]]$recent
        debug_log_file            = (Join-Path ([string]$script:DailyLogDir) ('syswatch-debug-' + (Get-Date -Format 'yyyy-MM-dd') + '.log'))
    }
}

# status.json tells other apps if SysWatch is running.
# v6.2: routine updates are throttled to about once every 10 seconds to
# cut SSD writes. It is still written immediately at start, on exit/stop,
# on Debug Mode changes, and when an alert fires (-Force).
# It also contains a "debug" section.
$script:StatusIntervalSec = 10
$script:LastStatusWriteAt = $null
$script:StatusWriteCount  = 0
function Write-StatusFile {
    param([bool]$Running, [switch]$Force)
    $script:StatusRunning = $Running
    if (-not $script:HookOk) { return }
    if ($Running -and -not $Force -and $null -ne $script:LastStatusWriteAt) {
        if (((Get-Date) - $script:LastStatusWriteAt).TotalSeconds -lt $script:StatusIntervalSec) { return }
    }
    try {
        $status = [ordered]@{
            schema_version    = $script:SchemaVersion
            source            = 'SysWatch'
            version           = $script:Version
            running           = $Running
            mode              = $script:RunMode
            pid               = $PID
            started_at        = (Format-IsoTime $script:StartedAt)
            updated_at        = (Format-IsoTime)
            watched_path      = $script:Path
            file_watcher      = [ordered]@{
                paused          = [bool]$script:FileWatchPaused
                folders         = @($script:WatchFolders)
                active_folders  = @($script:FileWatchActive)
                missing_folders = @($script:FileWatchMissing)
                watcher_count   = @($script:Watchers).Count
                rebuilds        = $script:FileWatchRebuilds
            }
            power_watch       = [ordered]@{
                system_events_subscribed = [bool]$script:PwrSystemEvents
                poll_interval_sec        = $script:PwrIntervalSec
                events_logged            = $script:PwrCount
            }
            latest_alert_file = $script:LatestFile
            alerts_log_file   = $script:JsonlFile
            alert_count       = $script:Alerts.Count
            disk_guard        = (Get-DiskGuardInfo)
            metrics           = $script:Metrics
            thresholds        = $script:ThrLatest   # v7.4: latest 5 s resource readings for threshold alerts
            ssd_optimization  = [ordered]@{
                csv_live_write      = $false
                live_log_format     = 'jsonl'
                flush_interval_sec  = $script:FlushIntervalSec
                flush_max_lines     = $script:FlushMaxLines
                status_interval_sec = $script:StatusIntervalSec
                flush_count         = $script:FlushCount
                batched_flushes     = $script:FlushCount
                flushed_lines       = $script:FlushedLines
                buffered_lines      = $script:JsonlBufferLines
                status_write_count  = ($script:StatusWriteCount + 1)
            }
            debug             = (Get-DebugStatus)
        }
        if (-not $Running) { $status['stopped_at'] = (Format-IsoTime) }
        $json = ConvertTo-Json -InputObject $status -Depth 6
        Write-FileAtomic $script:StatusFile ($json + "`n")
        $script:LastStatusWriteAt = Get-Date
        $script:StatusWriteCount++
    } catch {
        $script:StatusErrors++
        if ($script:StatusErrors -le 3) {
            Write-Notice ('Could not update status.json: ' + $_.Exception.Message) 'Red'
        }
        # Record without rewriting status.json (that could fail again).
        $line = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ' [STATUS] ' + $_.Exception.Message
        [void]$script:RecentErrors.Add($line)
        while ($script:RecentErrors.Count -gt 25) { $script:RecentErrors.RemoveAt(0) }
    }
}

# Decide the severity of a critical alert.
#   REG-ADD / REG-CHG -> critical      REG-DEL -> warning
#   EVT CRIT -> critical   ERROR -> error   WARN / INFO (7045...) -> warning
function Get-AlertSeverity {
    param([string]$Tag, [string]$Action)
    # v6.5: Live Watch Rule alerts use the severity chosen in the rule.
    if ($Tag -eq 'EVT' -and $Action -eq 'WATCHCRT') { return 'critical' }
    if ($Tag -eq 'EVT' -and $Action -eq 'WATCHERR') { return 'error' }
    if ($Tag -eq 'REG') {
        if ($Action -eq 'REG-DEL') { return 'warning' }
        return 'critical'
    }
    switch ($Action) {
        'CRIT'  { return 'critical' }
        'ERROR' { return 'error' }
        default { return 'warning' }
    }
}

# Build one alert object with the v3 alert schema (field order is kept).
function New-Alert {
    param(
        [string]$Category,
        [string]$Severity,
        [string]$Action,
        [string]$Detail,
        [datetime]$Time = (Get-Date)
    )
    $script:AlertSeq++
    $color = 'red'
    if ($Severity -eq 'warning') { $color = 'amber' }

    return [pscustomobject][ordered]@{
        schema_version  = $script:SchemaVersion
        alert_id        = ($Time.ToString('yyyyMMdd-HHmmss') + '-' + ('{0:D4}' -f $script:AlertSeq))
        timestamp       = (Format-IsoTime $Time)
        category        = $Category
        severity        = $Severity
        action          = $Action
        detail          = [string]$Detail
        suggested_color = $color
        source          = 'SysWatch'
    }
}

# Save one alert to latest-alert.json (atomic) and alerts.jsonl (append).
function Write-AlertHook {
    param($Alert)
    if (-not $script:HookOk) { return }
    try {
        $pretty  = ConvertTo-Json -InputObject $Alert -Depth 4
        $compact = ConvertTo-Json -InputObject $Alert -Depth 4 -Compress
        Write-FileAtomic $script:LatestFile ($pretty + "`n")
        [System.IO.File]::AppendAllText($script:JsonlFile, $compact + "`n", $script:Utf8NoBom)
    } catch {
        $script:HookErrors++
        # Warn a few times, then stay quiet so the screen is not flooded.
        if ($script:HookErrors -le 3) {
            Write-Notice ('Alert hook write failed: ' + $_.Exception.Message) 'Red'
        }
        Add-RecentError 'HOOK' $_.Exception.Message
    }
}

# Called from Write-Event for every REG and EVT event.
function Register-CriticalAlert {
    param([string]$Tag, [string]$Action, [string]$Detail, [datetime]$Time)
    if ($Tag -ne 'REG' -and $Tag -ne 'EVT') { return }
    $alert = New-Alert $Tag (Get-AlertSeverity $Tag $Action) $Action $Detail $Time
    [void]$script:Alerts.Add($alert)
    Write-AlertHook $alert
    Send-AlertWebhook $alert
    Write-DebugEntry -Component 'ALERT' -Message ('Critical alert ' + $alert.alert_id + ' [' + $alert.category + '] ' + $alert.action + ' (' + $alert.severity + ')')
    Write-StatusFile $script:StatusRunning -Force
}

# T hotkey (or -EmitTestAlert): write a clearly labeled fake alert so the
# alert hook can be tested on demand, e.g. by the OpenRGB app.
function Send-TestAlert {
    $now = Get-Date
    # Holding T down repeats the key: allow at most one test alert per second.
    if (($now - $script:LastTestAlert).TotalMilliseconds -lt 1000) { return }
    $script:LastTestAlert = $now

    $alert = New-Alert 'EVT' 'warning' 'TEST-ALERT' 'TEST ALERT from SysWatch - synthetic alert for testing the alert hook (not a real event)' $now
    [void]$script:Alerts.Add($alert)
    Write-AlertHook $alert
    Send-AlertWebhook $alert
    # v4: keep the test alert in the automatic daily log too.
    try { Write-DailyLog 'EVT' 'TEST-ALERT' $alert.detail $now } catch { Add-RecentError 'LOG' $_.Exception.Message }
    if ($script:HookOk) {
        Write-Notice ('Test alert ' + $alert.alert_id + ' written -> ' + $script:LatestFile) 'Yellow'
    } else {
        Write-Notice ('Test alert ' + $alert.alert_id + ' recorded in memory (alert hook folder unavailable).') 'Yellow'
    }
    Write-DebugEntry -Component 'ALERT' -Message ('Test alert ' + $alert.alert_id + ' written.')
    Write-StatusFile $script:StatusRunning -Force
}

# E hotkey (or -ExportOnExit): save all critical alerts of this session as
# JSON and CSV into the export folder.
function Export-Alerts {
    param([string]$Reason = '')
    if ($script:Alerts.Count -eq 0) {
        Write-Notice 'No critical [REG]/[EVT] alerts yet this session - nothing to export. (Press T to create a test alert.)'
        return
    }
    try {
        if (-not (Test-Path -LiteralPath $script:ExportPath -PathType Container)) {
            New-Item -ItemType Directory -Path $script:ExportPath -Force -ErrorAction Stop | Out-Null
        }
        $base = 'syswatch-alerts-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
        $jsonFile = Join-Path $script:ExportPath ($base + '.json')
        $csvFile  = Join-Path $script:ExportPath ($base + '.csv')
        # Same second as an earlier export? Add a suffix instead of overwriting.
        $n = 2
        while ((Test-Path -LiteralPath $jsonFile) -or (Test-Path -LiteralPath $csvFile)) {
            $jsonFile = Join-Path $script:ExportPath ($base + '-' + $n + '.json')
            $csvFile  = Join-Path $script:ExportPath ($base + '-' + $n + '.csv')
            $n++
        }

        $alerts = @($script:Alerts.ToArray())

        # JSON: one object describing the export, with an "alerts" list.
        $doc = [ordered]@{
            schema_version = $script:SchemaVersion
            source         = 'SysWatch'
            version        = $script:Version
            exported_at    = (Format-IsoTime)
            session_start  = (Format-IsoTime $script:StartedAt)
            alert_count    = $alerts.Count
            alerts         = $alerts
        }
        [System.IO.File]::WriteAllText($jsonFile, (ConvertTo-Json -InputObject $doc -Depth 5) + "`n", $script:Utf8NoBom)

        # CSV: header row + one row per alert (no "#TYPE" line, UTF-8).
        $csvLines = @($alerts | ConvertTo-Csv -NoTypeInformation)
        [System.IO.File]::WriteAllLines($csvFile, [string[]]$csvLines, $script:Utf8NoBom)

        $label = 'Exported '
        if ($Reason) { $label = $Reason + ': exported ' }
        Write-Notice ($label + $alerts.Count + ' critical alert(s):') 'Green'
        Write-Notice ('  JSON -> ' + $jsonFile) 'Green'
        Write-Notice ('  CSV  -> ' + $csvFile) 'Green'
    } catch {
        Write-Notice ('Export failed: ' + $_.Exception.Message) 'Red'
        Add-RecentError 'EXPORT' $_.Exception.Message
    }
}


# =====================================================================
#  8. PLAIN-ENGLISH EXPLANATIONS  (new in v4)
# =====================================================================
#
#  Every logged event gets a short sentence that explains, in everyday
#  English, what just happened. Beginners can read the "plain_english"
#  column in the daily logs and in the web dashboard.

# v6.7: plain-English NET sentence, e.g. "chrome (PID 1234) opened a connection to 1.2.3.4:443".
function Get-NetPlainEnglish {
    param([string]$Detail, [string]$Action)
    $d = $Detail
    $m = [regex]::Match($d, '^(.*?)\s+(\S+)\s+->\s+(\S+)')
    if ($m.Success) {
        $who = $m.Groups[1].Value.Trim()
        $remote = $m.Groups[3].Value.Trim()
        if ($Action -eq 'CLOSED') { return $who + ' closed a connection to ' + $remote }
        return $who + ' opened a connection to ' + $remote
    }
    $m = [regex]::Match($d, '^(.*?)\s+listening on\s+(\S+)')
    if ($m.Success) {
        $who = $m.Groups[1].Value.Trim()
        if ($Action -eq 'CLOSED') { return $who + ' stopped listening on ' + $m.Groups[2].Value.Trim() }
        return $who + ' is listening on ' + $m.Groups[2].Value.Trim()
    }
    if ($Action -eq 'CLOSED') { return 'A network connection was closed or stopped listening: ' + $d }
    return 'A program opened a network connection to another computer or website: ' + $d
}

function Get-PlainEnglishExplanation {
    param(
        [string]$Category,
        [string]$Action,
        [string]$Detail
    )
    $d = ''
    if ($Detail) { $d = ($Detail -replace '\s+', ' ').Trim() }
    $tag = ''
    if ($Category) { $tag = $Category.Trim().ToUpperInvariant() }
    $act = ''
    if ($Action) { $act = $Action.Trim().ToUpperInvariant() }

    switch ($tag) {
        'FILE' {
            switch ($act) {
                'CREATED'  { return 'A new file or folder was created: ' + $d }
                'MODIFIED' { return 'A file was changed (something wrote to it or saved it): ' + $d }
                'DELETED'  { return 'A file or folder was deleted or moved away: ' + $d }
                'RENAMED'  { return 'A file or folder was renamed or moved (old name -> new name): ' + $d }
            }
            return 'A file or folder changed (' + $act + '): ' + $d
        }
        'PROC' {
            switch ($act) {
                'STARTED' { return 'A program started running on your computer: ' + $d }
                'STOPPED' { return 'A program stopped running (it was closed or ended): ' + $d }
            }
            return 'A program changed (' + $act + '): ' + $d
        }
        'NET' {
            switch ($act) {
                'CONNECT' { return 'A program opened a network connection to another computer or website: ' + $d }
                'OPENED'  { return (Get-NetPlainEnglish $d 'OPENED') }
                'LISTEN'  { return 'A program started waiting for incoming network connections (it is listening on a port): ' + $d }
                'CLOSED'  { return (Get-NetPlainEnglish $d 'CLOSED') }
            }
            return 'A network connection changed (' + $act + '): ' + $d
        }
        'SVC' {
            if ($d -match '\binstalled\b') { return 'A new Windows service (a background program) was installed: ' + $d }
            if ($d -match '\bremoved\b')   { return 'A Windows service (a background program) was removed: ' + $d }
            if ($act -eq 'STARTED') { return 'A Windows service (a background program) started: ' + $d }
            if ($act -eq 'STOPPED') { return 'A Windows service (a background program) stopped: ' + $d }
            return 'A Windows service (a background program) changed its status: ' + $d
        }
        'DEV' {
            $kind = 'Device'
            $nm = $d
            $m = [regex]::Match($d, '^(.*?):\s+(.*?)\s+\[')
            if ($m.Success) { $kind = $m.Groups[1].Value; $nm = $m.Groups[2].Value }
            $label = $kind + ' device'
            if ($kind -eq 'Monitor') { $label = 'Monitor' }
            elseif ($kind -eq 'USB') { $label = 'USB device' }
            elseif ($kind -eq 'Device') { $label = 'Device' }
            if ($act -eq 'CONNECTED') { return $label + ' connected: ' + $nm + ' (' + $kind + ')' }
            if ($act -eq 'DISCONNECTED') {
                if ($kind -eq 'Monitor') { return 'Monitor or USB device disconnected: ' + $nm + ' (Monitor)' }
                return $label + ' disconnected: ' + $nm + ' (' + $kind + ')'
            }
            if ($act -eq 'STATUS') { return $label + ' changed status: ' + $d }
            return 'A device changed (' + $act + '): ' + $d
        }
        'REG' {
            switch ($act) {
                'REG-ADD' { return 'Something was added to Windows startup, so it will run automatically every time you sign in. Make sure you recognize it: ' + $d }
                'REG-CHG' { return 'An automatic startup entry was changed. This is worth checking if you did not install or update anything: ' + $d }
                'REG-DEL' { return 'An automatic startup entry was removed, so that program will no longer start with Windows: ' + $d }
            }
            return 'A Windows startup entry changed (' + $act + '): ' + $d
        }
        'EVT' {
            switch ($act) {
                'CRIT'       { return 'Windows recorded a CRITICAL problem, usually a serious failure that needs attention: ' + $d }
                'CRITICAL'   { return 'Windows recorded a CRITICAL problem, usually a serious failure that needs attention: ' + $d }
                'ERROR'      { return 'Windows recorded an error: a program or part of Windows failed at something: ' + $d }
                'WARN'       { return 'Windows recorded a warning: something may be wrong, but it is usually not urgent: ' + $d }
                'INFO'       { return 'Windows recorded an important system event, such as software or a service being installed or removed: ' + $d }
                'TEST-ALERT' { return 'This is only a test alert from SysWatch, used to check the alert hook and OpenRGB lights. Nothing actually happened.' }
                'REPEAT'     { return $d }
                'WATCH'      { return 'One of your Live Watch Rules matched: ' + $d }
                'WATCHERR'   { return 'One of your Live Watch Rules (severity: error) matched: ' + $d }
                'WATCHCRT'   { return 'One of your Live Watch Rules (severity: critical) matched: ' + $d }
                'SPIKE'      { if ($d) { return $d } ; return 'SysWatch noticed an unusual burst of activity.' }
                'THRESHOLD'  { if ($d) { return $d } ; return 'A resource stayed past its alert threshold.' }
                'NORMAL'     { if ($d) { return $d } ; return 'A resource went back to normal.' }
            }
            return 'Windows recorded an event (' + $act + '): ' + $d
        }
        'ERR' {
            if ($d) { return $d }
            return 'Windows recorded an error or crash.'
        }
        'PWR' {
            # v6.8: the detail already starts with a plain-English sentence.
            $pd = ($d -replace '\s+\[[^\]]*\]$', '').Trim()
            if ($pd) { return $pd }
            switch ($act) {
                'SLEEP'        { return 'PC went to sleep' }
                'WAKE'         { return 'PC woke up from sleep' }
                'LOGON'        { return 'User signed in to Windows' }
                'LOGOFF'       { return 'User signed out of Windows' }
                'LOCK'         { return 'Windows was locked' }
                'UNLOCK'       { return 'User signed in or unlocked Windows' }
                'POWER_STATUS' { return 'Power status changed' }
                'BOOT'         { return 'Windows started up (boot)' }
                'SHUTDOWN'     { return 'Windows is shutting down' }
            }
            return 'A power, sleep or sign-in event happened (' + $act + ').'
        }
        'SYS' {
            # v6.1: resource threshold alerts already carry a plain-English sentence.
            if ($d) { return $d }
            return 'SysWatch noticed a high resource usage alert (' + $act + ').'
        }
    }
    return 'A system event happened (' + $tag + ' ' + $act + '): ' + $d
}

# Severity for the daily log. REG/EVT use the same levels as the alerts.
function Get-EventSeverity {
    param([string]$Tag, [string]$Action, [string]$Detail)
    if ($Tag -eq 'REG' -or $Tag -eq 'EVT') {
        if ($Action -eq 'TEST-ALERT') { return 'warning' }
        # v6.1: the repeated-error summary is a warning, not an error itself.
        if ($Tag -eq 'EVT' -and $Action -eq 'REPEAT') { return 'warning' }
        # v6.5: Live Watch Rule alerts carry the rule's chosen severity.
        if ($Tag -eq 'EVT' -and $Action -eq 'WATCH') {
            if ($Detail -match '\[severity: (info|notice)\]') { return 'notice' }
            return 'warning'
        }
        if ($Tag -eq 'EVT' -and $Action -eq 'WATCHERR') { return 'error' }
        if ($Tag -eq 'EVT' -and $Action -eq 'WATCHCRT') { return 'critical' }
        if ($Tag -eq 'EVT' -and $Action -eq 'SPIKE') { return 'warning' }
        if ($Tag -eq 'EVT' -and $Action -eq 'THRESHOLD') { return 'warning' }
        if ($Tag -eq 'EVT' -and $Action -eq 'NORMAL') { return 'notice' }
        return (Get-AlertSeverity $Tag $Action)
    }
    if ($Tag -eq 'SYS') {
        if ($Action -like '*-CRIT') { return 'critical' }
        return 'warning'
    }
    if ($Tag -eq 'SVC') {
        if ($Detail -match '\binstalled\b' -or $Detail -match '\bremoved\b') { return 'notice' }
    }
    if ($Tag -eq 'FILE' -and $Action -eq 'DELETED') { return 'notice' }
    if ($Tag -eq 'NET' -and $Action -eq 'LISTEN') { return 'notice' }
    if ($Tag -eq 'DEV' -and $Action -eq 'DISCONNECTED') { return 'notice' }
    if ($Tag -eq 'PWR' -and ($Action -eq 'SLEEP' -or $Action -eq 'SHUTDOWN')) { return 'notice' }
    if ($Tag -eq 'ERR') {
        if ($Action -eq 'CRITICAL') { return 'critical' }
        if ($Action -eq 'WARN' -or $Action -eq 'REPEAT') { return 'warning' }
        return 'error'
    }
    return 'info'
}

# =====================================================================
#  9. AUTOMATIC DAILY LOGS (JSONL + CSV, rotating at midnight)  (new in v4)
# =====================================================================
#
#  Every event from all 6 streams is written automatically to one file
#  per day in the log folder:
#     logs\syswatch-YYYY-MM-DD.jsonl   one compact JSON object per line
#  Columns: timestamp, category, action, severity, detail, plain_english
#  After midnight the next event goes into the new day's file.
#  Files older than -RetentionDays are deleted at startup.
#
#  v6.2 SSD optimization:
#   - The redundant daily .csv copy is no longer written on every event.
#     JSONL is the single live log; the dashboard's Export CSV button
#     (/api/export?format=csv) builds a CSV from the JSONL on demand.
#     Older .csv logs that already exist are still counted and cleaned
#     up by the Disk-Space Guard.
#   - JSONL lines are collected in memory and written to disk in one
#     batch every ~4 seconds (or sooner if 50 lines are waiting), and
#     always flushed on a clean stop, so the SSD sees far fewer writes.

$script:DailyLogDir     = $null
$script:DailyLogOk      = $false
$script:DailyLogErrors  = 0
$script:DailyLogCount   = 0      # events written to the daily logs this session

# v6.2: in-memory buffer for batched JSONL writes.
$script:JsonlBuffer        = New-Object System.Text.StringBuilder
$script:JsonlBufferLines   = 0
$script:JsonlBufferDay     = ''
$script:FlushIntervalSec   = 4
$script:FlushMaxLines      = 50
$script:FlushCount         = 0      # batched disk writes this session
$script:FlushedLines       = 0      # lines actually written to disk
$script:LastFlushAt        = Get-Date
$script:CsvLiveWrite       = $false


# =====================================================================
#  v6: DISK-SPACE GUARD  (log retention + size cap)
# =====================================================================
#  Keeps the daily logs from silently filling the disk:
#    1. Log files dated before (today - RetentionDays) are deleted.
#    2. If all log files together are still bigger than MaxLogSizeMB,
#       the OLDEST dated log files are deleted first, one at a time,
#       until the total is under the limit.
#  Today's active log files (syswatch-YYYY-MM-DD.jsonl and
#  syswatch-debug-YYYY-MM-DD.log for today) are NEVER deleted.
#  Only files named exactly like SysWatch logs are ever considered.

$script:LastPrunedCount = 0
$script:LastPrunedBytes = [long]0
$script:LastPrunedAt    = ''

function Get-SysWatchLogFiles {
    param([string]$Dir)
    $list = New-Object System.Collections.ArrayList
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return ,$list }
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -File -ErrorAction SilentlyContinue)) {
        $m = [regex]::Match($f.Name, '^syswatch-(?:(\d{4}-\d{2}-\d{2})\.(?:jsonl|csv)|debug-(\d{4}-\d{2}-\d{2})\.log)$')
        if (-not $m.Success) { continue }
        $d = [datetime]::MinValue
        $ds = $(if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value })
        $ok = [datetime]::TryParseExact($ds, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture,
                                        [System.Globalization.DateTimeStyles]::None, [ref]$d)
        if (-not $ok) { continue }
        [void]$list.Add([pscustomobject]@{ File = $f; Name = $f.Name; Date = $ds; Length = [long]$f.Length })
    }
    return ,$list
}

function Invoke-LogRetention {
    param([string]$Dir, [int]$Days, [int]$MaxMB, [string]$Reason = 'manual')
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $cutoff = $(if ($Days -gt 0) { (Get-Date).Date.AddDays(-($Days - 1)).ToString('yyyy-MM-dd') } else { '0000-00-00' })
    $deleted = New-Object System.Collections.ArrayList
    $deletedBytes = [long]0
    $before = [long]0
    try {
        $files = Get-SysWatchLogFiles $Dir
        foreach ($f in $files) { $before += $f.Length }
        # Oldest date first, then by name.
        $sorted = @($files | Sort-Object -Property Date, Name)
        # Step 1: older than the retention window.
        $kept = New-Object System.Collections.ArrayList
        foreach ($f in $sorted) {
            if ($f.Date -lt $cutoff -and $f.Date -ne $today) {
                try {
                    Remove-Item -LiteralPath $f.File.FullName -Force -ErrorAction Stop
                    [void]$deleted.Add([ordered]@{ name = $f.Name; bytes = $f.Length; reason = 'older than ' + $Days + ' days' })
                    $deletedBytes += $f.Length
                    continue
                } catch { }
            }
            [void]$kept.Add($f)
        }
        # Step 2: size cap - oldest dated files first, never today's.
        $total = [long]0
        foreach ($f in $kept) { $total += $f.Length }
        $cap = [long]$MaxMB * 1MB
        foreach ($f in $kept) {
            if ($total -le $cap) { break }
            if ($f.Date -eq $today) { continue }
            try {
                Remove-Item -LiteralPath $f.File.FullName -Force -ErrorAction Stop
                [void]$deleted.Add([ordered]@{ name = $f.Name; bytes = $f.Length; reason = 'over the ' + $MaxMB + ' MB limit' })
                $deletedBytes += $f.Length
                $total -= $f.Length
            } catch { }
        }
    } catch {
        Add-RecentError 'LOG' ('Old log cleanup failed: ' + $_.Exception.Message)
    }
    $script:LastPrunedCount = $deleted.Count
    $script:LastPrunedBytes = $deletedBytes
    $script:LastPrunedAt = (Format-IsoTime)
    if ($deleted.Count -gt 0) {
        Write-DebugEntry -Component 'DISK' -Message ('Log cleanup (' + $Reason + '): removed ' + $deleted.Count + ' old log file(s), ' + [math]::Round($deletedBytes / 1MB, 2) + ' MB.')
    }
    return [ordered]@{
        deleted       = @($deleted.ToArray())
        deleted_count = $deleted.Count
        deleted_bytes = $deletedBytes
        before_bytes  = $before
        reason        = $Reason
    }
}

# v6.1: keep a saved Disk-Space Guard cap (for example 125 MB on a smaller SSD)
# across logger restarts. If -MaxLogSizeMB / -RetentionDays were NOT given on the
# command line and state\disk-guard.json has a valid positive value, use it.
function Import-SavedDiskGuard {
    try {
        $dir = Resolve-OutputDir $StateDir 'state'
        $file = Join-Path $dir 'disk-guard.json'
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return }
        $text = [System.IO.File]::ReadAllText($file)
        if (-not $text -or -not $text.Trim()) { return }
        $g = $text | ConvertFrom-Json
        if (-not $g) { return }
        $v = 0
        if (-not $script:MaxLogSizeExplicit -and $g.PSObject.Properties['max_mb']) {
            if ([int]::TryParse([string]$g.max_mb, [ref]$v) -and $v -ge 1) {
                Set-Variable -Name MaxLogSizeMB -Value $v -Scope Script
            }
        }
        $v = 0
        if (-not $script:RetentionExplicit -and $g.PSObject.Properties['retention_days']) {
            if ([int]::TryParse([string]$g.retention_days, [ref]$v) -and $v -ge 1 -and $v -le 36500) {
                Set-Variable -Name RetentionDays -Value $v -Scope Script
            }
        }
    } catch { }
}

# Save the guard settings + last cleanup result so the dashboard uses the same values.
function Save-DiskGuardSettings {
    try {
        if (-not $script:StatePath) { return }
        if (-not (Test-Path -LiteralPath $script:StatePath -PathType Container)) { return }
        $o = [ordered]@{
            retention_days     = $RetentionDays
            max_mb             = $MaxLogSizeMB
            last_pruned_count  = $script:LastPrunedCount
            last_pruned_bytes  = $script:LastPrunedBytes
            last_pruned_at     = $script:LastPrunedAt
        }
        Write-FileAtomic (Join-Path $script:StatePath 'disk-guard.json') ((ConvertTo-Json -InputObject $o -Depth 3) + [char]10)
    } catch { }
}

# Current disk usage of the daily logs (for status.json / the dashboard meter).
function Get-DiskGuardInfo {
    $used = [long]0
    $count = 0
    $dates = @{}
    try {
        foreach ($f in (Get-SysWatchLogFiles $script:DailyLogDir)) {
            $used += $f.Length
            $count++
            $dates[$f.Date] = $true
        }
    } catch { }
    $sortedDates = @($dates.Keys | Sort-Object)
    $oldest = ''
    $newest = ''
    if ($sortedDates.Count -gt 0) { $oldest = [string]$sortedDates[0]; $newest = [string]$sortedDates[$sortedDates.Count - 1] }
    $cap = [double]$MaxLogSizeMB * 1MB
    $pct = 0.0
    if ($cap -gt 0) { $pct = [math]::Round(100.0 * $used / $cap, 1) }
    $st = 'ok'
    if ($pct -ge 90) { $st = 'high' } elseif ($pct -ge 70) { $st = 'warn' }
    return [ordered]@{
        retention_days    = $RetentionDays
        max_mb            = $MaxLogSizeMB
        used_bytes        = $used
        used_mb           = [math]::Round($used / 1MB, 2)
        pct_used          = $pct
        file_count        = $count
        oldest_date       = $oldest
        newest_date       = $newest
        status            = $st
        last_pruned_count = $script:LastPrunedCount
        last_pruned_bytes = $script:LastPrunedBytes
    }
}

# Create the log folder and delete old daily log files.
function Initialize-DailyLogs {
    $script:DailyLogDir = Resolve-OutputDir $LogDir 'logs'
    try {
        if (-not (Test-Path -LiteralPath $script:DailyLogDir -PathType Container)) {
            New-Item -ItemType Directory -Path $script:DailyLogDir -Force -ErrorAction Stop | Out-Null
        }
        $script:DailyLogDir = (Resolve-Path -LiteralPath $script:DailyLogDir).ProviderPath
        $script:DailyLogOk = $true
    } catch {
        $script:DailyLogOk = $false
        Write-Host ('Daily log folder unavailable (' + $script:DailyLogDir + '): ' + $_.Exception.Message) -ForegroundColor Red
        Add-RecentError 'LOG' ('Daily log folder unavailable: ' + $_.Exception.Message)
        return
    }

    # v6: safe retention + size cap (never deletes today's active logs).
    [void](Invoke-RetentionLive -Reason 'startup')
    Save-DiskGuardSettings
}


# v6.2: write all buffered JSONL lines to disk in one append.
function Flush-DailyLogBuffer {
    if ($script:JsonlBufferLines -le 0) { $script:LastFlushAt = Get-Date; return }
    if (-not $script:DailyLogOk -or -not $script:DailyLogDir) { return }
    try {
        $day = $script:JsonlBufferDay
        if (-not $day) { $day = (Get-Date).ToString('yyyy-MM-dd') }
        $jsonl = Join-Path $script:DailyLogDir ('syswatch-' + $day + '.jsonl')
        [System.IO.File]::AppendAllText($jsonl, $script:JsonlBuffer.ToString(), $script:Utf8NoBom)
        $script:FlushCount++
        $script:FlushedLines += $script:JsonlBufferLines
        [void]$script:JsonlBuffer.Clear()
        $script:JsonlBufferLines = 0
        $script:JsonlBufferDay = ''
    } catch {
        $script:DailyLogErrors++
        if ($script:DailyLogErrors -le 3) {
            Write-Notice ('Daily log write failed: ' + $_.Exception.Message) 'Red'
        }
        Add-RecentError 'LOG' ('Daily log write failed: ' + $_.Exception.Message)
        # Drop the buffer only if it grows unreasonably (disk full / locked file).
        if ($script:JsonlBufferLines -gt 20000) {
            [void]$script:JsonlBuffer.Clear()
            $script:JsonlBufferLines = 0
            $script:JsonlBufferDay = ''
        }
    }
    $script:LastFlushAt = Get-Date
}

# v6.2: called often from the main loop; flushes when the interval passed
# or when enough lines are waiting.
function Update-DailyLogFlush {
    if ($script:JsonlBufferLines -le 0) { return }
    if ($script:JsonlBufferLines -ge $script:FlushMaxLines -or
        ((Get-Date) - $script:LastFlushAt).TotalSeconds -ge $script:FlushIntervalSec) {
        Flush-DailyLogBuffer
    }
}

# Queue one event for today's JSONL file (written in batches, v6.2).
function Write-DailyLog {
    param([string]$Tag, [string]$Action, [string]$Detail, [datetime]$Time, $Extra = $null)
    if (-not $script:DailyLogOk) { return }
    try {
        $day = (Get-Date).ToString('yyyy-MM-dd')     # today's date -> rotates at midnight
        # Day changed while lines were waiting: write them to the old day's file first.
        if ($script:JsonlBufferLines -gt 0 -and $script:JsonlBufferDay -and $script:JsonlBufferDay -ne $day) {
            Flush-DailyLogBuffer
        }

        $plain = Get-PlainEnglishExplanation $Tag $Action $Detail
        if ($Extra -and $Extra.Contains('plain_override') -and $Extra['plain_override']) { $plain = [string]$Extra['plain_override'] }
        $sev   = Get-EventSeverity $Tag $Action $Detail
        $stamp = Format-IsoTime $Time
        $det   = ''
        if ($Detail) { $det = [string]$Detail }

        $rec = [ordered]@{
            timestamp     = $stamp
            category      = $Tag
            action        = $Action
            severity      = $sev
            detail        = $det
            plain_english = $plain
        }
        if ($Extra) {
            if ($Extra.Contains('parent_pid') -and $null -ne $Extra['parent_pid']) { $rec['parent_pid'] = [int]$Extra['parent_pid'] }
            if ($Extra.Contains('parent_name') -and $Extra['parent_name']) { $rec['parent_name'] = [string]$Extra['parent_name'] }
            if ($Extra.Contains('command_line') -and $Extra['command_line']) { $rec['command_line'] = [string]$Extra['command_line'] }
            # v6.7: structured NET / DEV / SVC fields.
            foreach ($nk in @('pid', 'local_port', 'remote_port', 'suppressed')) {
                if ($Extra.Contains($nk) -and $null -ne $Extra[$nk]) { $rec[$nk] = [int]$Extra[$nk] }
            }
            foreach ($sk in @('process_name', 'local_addr', 'remote_addr', 'local_endpoint', 'remote_endpoint', 'connection_state',
                              'device_name', 'device_class', 'device_kind', 'instance_id', 'device_status', 'previous_status',
                              'service_name', 'display_name', 'previous_state', 'new_state',
                              'path', 'old_path', 'folder', 'power_source', 'power_action', 'event_id',
                              'err_source', 'err_label', 'what_to_try', 'raw_message', 'err_group', 'log_name', 'proc_link')) {
                if ($Extra.Contains($sk) -and $null -ne $Extra[$sk] -and [string]$Extra[$sk] -ne '') { $rec[$sk] = [string]$Extra[$sk] }
            }
        }
        $obj = [pscustomobject]$rec
        $line = ConvertTo-Json -InputObject $obj -Depth 3 -Compress
        [void]$script:JsonlBuffer.Append($line + "`n")
        $script:JsonlBufferLines++
        $script:JsonlBufferDay = $day
        $script:DailyLogCount++
        if ($script:JsonlBufferLines -ge $script:FlushMaxLines) { Flush-DailyLogBuffer }
    } catch {
        $script:DailyLogErrors++
        if ($script:DailyLogErrors -le 3) {
            Write-Notice ('Daily log write failed: ' + $_.Exception.Message) 'Red'
        }
        Add-RecentError 'LOG' ('Daily log write failed: ' + $_.Exception.Message)
    }
}

# =====================================================================
#  10. OPTIONAL WEBHOOK PUSH TO LIGHTER (OpenRGB)  (new in v4)
# =====================================================================
#
#  Besides writing state\latest-alert.json, each critical alert is also
#  POSTed to -WebhookUrl (default http://127.0.0.1:8742/api/alert).
#  If nothing is listening there, the POST fails silently within about
#  400 ms and SysWatch keeps running.

$script:WebhookSent   = 0
$script:WebhookFailed = 0
$script:LastWebhookStatus = 'Not sent yet'

function Send-AlertWebhook {
    param($Alert)
    if ($DisableWebhook -or -not $WebhookUrl) {
        $script:LastWebhookStatus = 'Disabled'
        if ($script:DebugMode) {
            Write-DebugEntry -Component 'WEBHOOK' -Message 'Webhook disabled (-DisableWebhook or empty -WebhookUrl) - alert not POSTed.'
        }
        return
    }
    $stream = $null
    $resp = $null
    try {
        $payload = [ordered]@{
            level           = $Alert.severity
            message         = ('[' + $Alert.category + '] ' + $Alert.action + ': ' + $Alert.detail)
            schema_version  = $Alert.schema_version
            alert_id        = $Alert.alert_id
            timestamp       = $Alert.timestamp
            category        = $Alert.category
            severity        = $Alert.severity
            action          = $Alert.action
            detail          = $Alert.detail
            suggested_color = $Alert.suggested_color
            source          = $Alert.source
        }
        $json  = ConvertTo-Json -InputObject $payload -Depth 4 -Compress
        $bytes = $script:Utf8NoBom.GetBytes($json)
        $req = [System.Net.HttpWebRequest][System.Net.WebRequest]::Create($WebhookUrl)
        $req.Method = 'POST'
        $req.ContentType = 'application/json; charset=utf-8'
        $req.Timeout = 400
        $req.ReadWriteTimeout = 400
        $req.KeepAlive = $false
        $req.Proxy = $null          # never go through a proxy for a local hook
        $req.ContentLength = $bytes.Length
        $stream = $req.GetRequestStream()
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Close()
        $stream = $null
        $resp = $req.GetResponse()
        $script:WebhookSent++
        $code = 0
        try { $code = [int]$resp.StatusCode } catch { $code = 0 }
        if ($code -gt 0) { $script:LastWebhookStatus = 'HTTP ' + $code } else { $script:LastWebhookStatus = 'HTTP OK' }
    } catch {
        # Lighter not running, timeout, refused: ignore silently (but remember why, for Debug Mode).
        $script:WebhookFailed++
        $inner = $_.Exception
        while ($inner.InnerException) { $inner = $inner.InnerException }
        if ($inner -is [System.Net.WebException] -and $inner.Response) {
            try {
                $script:LastWebhookStatus = 'HTTP ' + [int]$inner.Response.StatusCode + ' ' + [string]$inner.Response.StatusDescription
                $inner.Response.Close()
            } catch {
                $script:LastWebhookStatus = 'Failed: ' + $_.Exception.Message
            }
        } elseif ($inner -is [System.Net.WebException] -and ($inner.Status -eq [System.Net.WebExceptionStatus]::Timeout)) {
            $script:LastWebhookStatus = 'Timeout: ' + $inner.Message
        } else {
            $script:LastWebhookStatus = 'Refused/Offline: ' + $inner.Message
        }
    } finally {
        if ($stream) { try { $stream.Close() } catch { } }
        if ($resp)   { try { $resp.Close() } catch { } }
    }
    # Debug: always record the webhook result in the debug log; print it
    # in the terminal only when Debug Mode is ON.
    $hookOk = $script:LastWebhookStatus.StartsWith('HTTP 2')
    Write-DebugEntry -Component 'WEBHOOK' -Message ('POST ' + $WebhookUrl + ' -> ' + $script:LastWebhookStatus + '  (alert ' + $Alert.alert_id + ')') -IsError:(-not $hookOk)
}

# =====================================================================
#  11. LIVE WEB DASHBOARD (W key)  (new in v4)
# =====================================================================

$script:DashboardProcess = $null

# Does the dashboard answer on its status address?
function Test-DashboardUp {
    $resp = $null
    try {
        $req = [System.Net.HttpWebRequest][System.Net.WebRequest]::Create('http://127.0.0.1:' + $DashboardPort + '/api/status')
        $req.Method = 'GET'
        $req.Timeout = 700
        $req.ReadWriteTimeout = 700
        $req.Proxy = $null
        $resp = $req.GetResponse()
        return ([int]$resp.StatusCode -eq 200)
    } catch {
        return $false
    } finally {
        if ($resp) { try { $resp.Close() } catch { } }
    }
}

# Find the PowerShell program to start the dashboard with.
function Get-PowerShellExe {
    if ($env:SystemRoot) {
        $winPs = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        if (Test-Path -LiteralPath $winPs -PathType Leaf) { return $winPs }
    }
    $cmd = Get-Command pwsh -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return 'pwsh'
}

# Open a web address in the default browser.
function Open-WebAddress {
    param([string]$Url)
    try {
        if ($env:OS -eq 'Windows_NT') {
            Start-Process $Url | Out-Null
        } else {
            $opener = Get-Command xdg-open -ErrorAction SilentlyContinue
            if ($opener) { Start-Process -FilePath $opener.Source -ArgumentList $Url | Out-Null }
        }
    } catch { }
}

# W key: make sure viewer.ps1 is running, then open the dashboard.
function Open-Dashboard {
    $url = 'http://127.0.0.1:' + $DashboardPort + '/'
    try {
        if (-not (Test-DashboardUp)) {
            $viewer = Join-Path $script:ScriptDir 'viewer.ps1'
            if (-not (Test-Path -LiteralPath $viewer -PathType Leaf)) {
                Write-Notice ('Dashboard file not found: ' + $viewer) 'Red'
                return
            }
            $psExe = Get-PowerShellExe
            $viewerArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $viewer + '" -Port ' + $DashboardPort +
                          ' -LogDir "' + $script:DailyLogDir + '" -StateDir "' + $script:StatePath + '"'
            if ($env:OS -eq 'Windows_NT') {
                # Windows: run the dashboard server in a minimized window.
                $script:DashboardProcess = Start-Process -FilePath $psExe -ArgumentList $viewerArgs -WindowStyle Minimized -PassThru -ErrorAction Stop
            } else {
                # Linux/macOS PowerShell has no -WindowStyle.
                $script:DashboardProcess = Start-Process -FilePath $psExe -ArgumentList $viewerArgs -PassThru -ErrorAction Stop
            }
            Write-Notice ('Starting the live dashboard on ' + $url + ' ...') 'DarkCyan'
            # Wait up to ~5 seconds for it to answer.
            for ($i = 0; $i -lt 25; $i++) {
                Start-Sleep -Milliseconds 200
                if (Test-DashboardUp) { break }
            }
        }
        Open-WebAddress $url
        if (Test-DashboardUp) {
            Write-Notice ('Live dashboard: ' + $url + '  (opened in your browser)') 'Green'
        } else {
            Write-Notice ('Dashboard did not answer yet. Try opening ' + $url + ' in your browser in a moment.') 'Yellow'
        }
    } catch {
        Write-Notice ('Could not open the dashboard: ' + $_.Exception.Message + '  Try ' + $url) 'Red'
        Add-RecentError 'DASHBOARD' $_.Exception.Message
    }
}



# v5: -WithDashboard. Start viewer.ps1 hidden if the dashboard is not up.
# Never opens a browser. Failures are only recorded in the debug log.
function Start-DashboardHidden {
    try {
        if (Test-DashboardUp) {
            Write-DebugEntry -Component 'DASHBOARD' -Message ('Dashboard already running on port ' + $DashboardPort + '.')
            return
        }
        $viewer = Join-Path $script:ScriptDir 'viewer.ps1'
        if (-not (Test-Path -LiteralPath $viewer -PathType Leaf)) {
            Write-DebugEntry -Component 'DASHBOARD' -Message ('Dashboard file not found: ' + $viewer) -IsError
            return
        }
        $psExe = Get-PowerShellExe
        $viewerArgs = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $viewer + '" -Port ' + $DashboardPort +
                      ' -LogDir "' + $script:DailyLogDir + '" -StateDir "' + $script:StatePath + '"'
        if ($env:OS -eq 'Windows_NT') {
            [void](Start-Process -FilePath $psExe -ArgumentList $viewerArgs -WindowStyle Hidden -PassThru -ErrorAction Stop)
        } else {
            # Linux/macOS PowerShell has no -WindowStyle.
            $viewerArgs = $viewerArgs.Replace(' -WindowStyle Hidden', '')
            [void](Start-Process -FilePath $psExe -ArgumentList $viewerArgs -PassThru -ErrorAction Stop)
        }
        for ($i = 0; $i -lt 25; $i++) {
            Start-Sleep -Milliseconds 200
            if (Test-DashboardUp) { break }
        }
        if (Test-DashboardUp) {
            Write-DebugEntry -Component 'DASHBOARD' -Message ('Started the dashboard hidden on http://127.0.0.1:' + $DashboardPort + '/')
        } else {
            Write-DebugEntry -Component 'DASHBOARD' -Message ('Dashboard did not answer yet on port ' + $DashboardPort + '.') -IsError
        }
    } catch {
        Write-DebugEntry -Component 'DASHBOARD' -Message ('Could not start the dashboard: ' + $_.Exception.Message) -IsError
        Add-RecentError 'DASHBOARD' $_.Exception.Message
    }
}

# =====================================================================
#  12. DEBUG MODE  (-DebugMode, D key)
# =====================================================================
#
#  Debug Mode helps you (or whoever helps you) see what SysWatch itself is
#  doing inside:
#    - how long each poll cycle takes (PROC / NET / SVC / REG / EVT)
#    - how much memory (RAM) SysWatch uses
#    - which file events were hidden by the noise filter or the 500 ms debounce
#    - which events were hidden by the / keyword filter
#    - what happened when a critical alert was POSTed to Lighter (webhook)
#    - internal errors that SysWatch caught and continued after
#
#  Debug information is ALWAYS written to a daily debug log file:
#     logs\syswatch-debug-YYYY-MM-DD.log
#  When Debug Mode is ON (start with -DebugMode, or press D), the most
#  useful debug lines are also printed in the terminal feed as [DBG ] lines.
#  state\status.json also gets a "debug" section, which the dashboard reads.

$script:DebugMode        = [bool]$DebugMode
$script:DebugLogReady    = $false
$script:DebugLogFailed   = $false
$script:DebugFileOk      = $false
$script:DebugRecent      = New-Object System.Collections.ArrayList   # last 50 debug/error lines
$script:RecentErrors     = New-Object System.Collections.ArrayList   # last 25 caught errors
$script:PollCount        = 0
$script:LastPollMs       = 0.0
$script:PollBreakdown    = [ordered]@{ proc = 0.0; net = 0.0; svc = 0.0; reg = 0.0; evt = 0.0 }
$script:MemoryMb         = 0.0
$script:SuppressedNoise  = 0
$script:SuppressedDebounce = 0
$script:HiddenKeyword    = 0
$script:StatusRunning    = $true
$script:StatusErrors     = 0
$script:DebugSeen        = @{}       # repeated debug/error text -> last time it was recorded

# Remember one debug/error line in memory (newest at the end, max 50).
function Add-DebugRecent {
    param([string]$Line)
    [void]$script:DebugRecent.Add($Line)
    while ($script:DebugRecent.Count -gt 50) { $script:DebugRecent.RemoveAt(0) }
}

# Write one debug line:
#   - always to logs\syswatch-debug-YYYY-MM-DD.log (if the log folder exists)
#   - always kept in memory (last 50)
#   - printed in the terminal only when Debug Mode is ON
# -IsError:   print in DarkRed instead of DarkGray.
function Write-DebugEntry {
    param(
        [string]$Component,
        [string]$Message,
        [switch]$IsError
    )
    $now = Get-Date
    $msg = ''
    if ($Message) { $msg = ($Message -replace '\s+', ' ').Trim() }
    $fileLine = '[' + $now.ToString('yyyy-MM-dd HH:mm:ss.fff') + '] [DBG] [' + $Component + '] ' + $msg
    Add-DebugRecent $fileLine

    if ($script:DebugLogReady -and $script:DailyLogOk -and -not $script:DebugLogFailed) {
        try {
            $file = Join-Path $script:DailyLogDir ('syswatch-debug-' + $now.ToString('yyyy-MM-dd') + '.log')
            [System.IO.File]::AppendAllText($file, $fileLine + "`n", $script:Utf8NoBom)
            $script:DebugFileOk = $true
        } catch {
            # Cannot write the debug log: stop trying so we never loop or flood.
            $script:DebugLogFailed = $true
        }
    }

    if ($script:DebugMode -and -not $script:Headless) {
        $color = 'DarkGray'
        if ($IsError) { $color = 'DarkRed' }
        try {
            Write-Host ('[' + $now.ToString('HH:mm:ss') + '] ') -NoNewline -ForegroundColor DarkGray
            Write-Host '[DBG ] ' -NoNewline -ForegroundColor $color
            Write-Host ('[' + $Component + '] ') -NoNewline -ForegroundColor $color
            Write-Host (Limit-Text $msg 160) -ForegroundColor $color
        } catch { }
    }
}

# Should this repeated message be recorded again? The same message from the
# same component is recorded at most once per $Seconds. This stops a problem
# that repeats every poll (for example a watcher that is unavailable) from
# flooding the debug log and the recent error list.
function Test-DebugRepeat {
    param([string]$Key, [int]$Seconds = 60)
    $now = Get-Date
    if ($script:DebugSeen.ContainsKey($Key)) {
        if (($now - $script:DebugSeen[$Key]).TotalSeconds -lt $Seconds) { return $false }
    }
    $script:DebugSeen[$Key] = $now
    if ($script:DebugSeen.Count -gt 2000) { $script:DebugSeen = @{} }
    return $true
}

# Record an exception that SysWatch caught (and continued after).
# The same error is recorded at most once per minute.
function Add-RecentError {
    param([string]$Component, [string]$Message)
    $msg = ''
    if ($Message) { $msg = ($Message -replace '\s+', ' ').Trim() }
    if (-not (Test-DebugRepeat ('ERR|' + $Component + '|' + $msg) 60)) { return }
    $line = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ' [' + $Component + '] ' + $msg
    [void]$script:RecentErrors.Add($line)
    while ($script:RecentErrors.Count -gt 25) { $script:RecentErrors.RemoveAt(0) }
    Write-DebugEntry -Component $Component -Message ('ERROR: ' + $msg) -IsError
}

# D key: switch Debug Mode on or off while SysWatch is running.
function Switch-DebugMode {
    $script:DebugMode = -not $script:DebugMode
    if ($script:DebugMode) {
        Write-Notice 'Debug Mode ON - showing internal [DBG] lines (poll timing, hidden events, webhook results, errors). Press D to turn it off.' 'Cyan'
        Write-DebugEntry -Component 'DEBUG' -Message 'Debug Mode turned ON with the D key.'
    } else {
        Write-DebugEntry -Component 'DEBUG' -Message 'Debug Mode turned OFF with the D key.'
        Write-Notice ('Debug Mode OFF - debug lines are still saved to ' + (Join-Path $script:DailyLogDir 'syswatch-debug-YYYY-MM-DD.log')) 'Cyan'
    }
    Write-StatusFile $script:StatusRunning -Force
}

# How much RAM (MB) this PowerShell process is using right now.
function Get-MemoryMb {
    try {
        $p = [System.Diagnostics.Process]::GetCurrentProcess()
        $p.Refresh()
        return [math]::Round($p.WorkingSet64 / 1MB, 1)
    } catch {
        return 0.0
    }
}


# =====================================================================
#  v6.1: LIVE RESOURCE METRICS + THRESHOLD ALERT RULES
# =====================================================================
#  About every 15 seconds SysWatch takes a quick reading of CPU, RAM,
#  disk C: and (if an NVIDIA GPU is present) GPU usage, and saves it
#  under "metrics" in state\status.json for the dashboard.
#  If a reading crosses a threshold, one [SYS] warning/critical event is
#  written with a 1-sentence plain-English explanation. Each rule waits
#  5 minutes before it can alert again, so it never spams the log.

$script:Metrics = [ordered]@{
    cpu_pct       = $null
    ram_pct       = $null
    disk_used_pct = $null
    disk_free_gb  = $null
    gpu_pct       = $null
    gpu_temp_c    = $null
    sampled_at    = ''
}
$script:LastMetricSample = $null
$script:MetricIntervalSec = 15
$script:RuleCooldownSec = 300
$script:RuleLastAlert = @{}
$script:NvidiaSmiPath = $null
$script:NvidiaChecked = $false
$script:EvtErrorTimes = @{}      # "source|id" -> list of times
$script:EvtRepeatLast = @{}      # "source|id" -> last summary time

function Test-RuleCooldown {
    param([string]$Rule)
    $now = Get-Date
    if ($script:RuleLastAlert.ContainsKey($Rule)) {
        if (($now - $script:RuleLastAlert[$Rule]).TotalSeconds -lt $script:RuleCooldownSec) { return $false }
    }
    $script:RuleLastAlert[$Rule] = $now
    return $true
}

function Get-NvidiaSample {
    if (-not $script:NvidiaChecked) {
        $script:NvidiaChecked = $true
        try {
            $cmd = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
            if ($cmd) { $script:NvidiaSmiPath = $cmd.Source }
            elseif ($env:SystemRoot) {
                $p = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
                if (Test-Path -LiteralPath $p -PathType Leaf) { $script:NvidiaSmiPath = $p }
            }
        } catch { $script:NvidiaSmiPath = $null }
    }
    if (-not $script:NvidiaSmiPath) { return $null }
    $proc = $null
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:NvidiaSmiPath
        $psi.Arguments = '--query-gpu=utilization.gpu,temperature.gpu --format=csv,noheader,nounits'
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        if (-not $proc.WaitForExit(2000)) {
            try { $proc.Kill() } catch { }
            return $null
        }
        $out = $proc.StandardOutput.ReadToEnd()
        $first = @($out -split "\r?\n" | Where-Object { $_.Trim() })
        if ($first.Count -lt 1) { return $null }
        $parts = @(([string]$first[0]) -split ',')
        if ($parts.Count -lt 2) { return $null }
        $u = 0.0; $t = 0.0
        $res = @{ util = $null; temp = $null }
        if ([double]::TryParse($parts[0].Trim(), [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$u)) { $res.util = [math]::Round($u, 0) }
        if ([double]::TryParse($parts[1].Trim(), [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$t)) { $res.temp = [math]::Round($t, 0) }
        return $res
    } catch {
        return $null
    } finally {
        if ($proc) { try { $proc.Dispose() } catch { } }
    }
}

function Update-ResourceMetrics {
    $m = $script:Metrics
    # CPU
    try {
        $cpus = @(Get-CimInstance -ClassName Win32_Processor -Property LoadPercentage -ErrorAction Stop)
        $sum = 0.0; $n = 0
        foreach ($c in $cpus) {
            if ($null -ne $c.LoadPercentage) { $sum += [double]$c.LoadPercentage; $n++ }
        }
        if ($n -gt 0) { $m.cpu_pct = [math]::Round($sum / $n, 0) }
    } catch { }
    # RAM
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -Property TotalVisibleMemorySize, FreePhysicalMemory -ErrorAction Stop
        $total = [double]$os.TotalVisibleMemorySize
        $free = [double]$os.FreePhysicalMemory
        if ($total -gt 0) { $m.ram_pct = [math]::Round(100.0 * ($total - $free) / $total, 0) }
    } catch { }
    # Disk C:
    try {
        $drive = New-Object System.IO.DriveInfo 'C'
        if ($drive.IsReady -and $drive.TotalSize -gt 0) {
            $m.disk_used_pct = [math]::Round(100.0 * ($drive.TotalSize - $drive.AvailableFreeSpace) / $drive.TotalSize, 0)
            $m.disk_free_gb = [math]::Round($drive.AvailableFreeSpace / 1GB, 1)
        }
    } catch { }
    # GPU (optional)
    $g = Get-NvidiaSample
    if ($null -ne $g) {
        $m.gpu_pct = $g.util
        $m.gpu_temp_c = $g.temp
    } else {
        $m.gpu_pct = $null
        $m.gpu_temp_c = $null
    }
    $m.sampled_at = (Format-IsoTime)
    $script:LastMetricSample = Get-Date
    # v7.4: the v6.1 [SYS] CPU / memory / disk / GPU-usage warnings are merged into the
    # [EVT] THRESHOLD alerts, so only the GPU temperature warning is still written as [SYS].
    Test-GpuTemperatureRule
}

function Write-ThresholdAlert {
    param([string]$Rule, [string]$Action, [string]$Sentence)
    if (-not (Test-RuleCooldown $Rule)) { return }
    try {
        Write-Event 'SYS' $Action $Sentence (Get-Date)
        Write-StatusFile $script:StatusRunning -Force   # v6.2: alerts update status.json right away
        Write-DebugEntry -Component 'SYS' -Message ('Threshold alert ' + $Action + ': ' + $Sentence)
    } catch {
        Add-RecentError 'SYS' $_.Exception.Message
    }
}

# v7.4: GPU temperature is not covered by the THRESHOLD alerts, so it stays a [SYS] GPU-CRIT warning.
function Test-GpuTemperatureRule {
    $m = $script:Metrics
    if ($null -ne $m.gpu_temp_c -and [double]$m.gpu_temp_c -ge 88) {
        Write-ThresholdAlert 'gpu-temp' 'GPU-CRIT' ('The graphics card (GPU) is very hot at ' + $m.gpu_temp_c + ' C - check that the fans and vents are clear so it can cool down.')
    }
}

# v6.1 rules, kept only for reference. No longer called since v7.4 (merged into THRESHOLD).
function Test-ThresholdRules {
    $m = $script:Metrics
    if ($null -ne $m.cpu_pct) {
        $v = [double]$m.cpu_pct
        if ($v -ge 97) {
            Write-ThresholdAlert 'cpu' 'CPU-CRIT' ('The processor (CPU) is extremely busy at ' + $v + '% - your computer may feel slow or frozen until the busy program finishes or is closed.')
        } elseif ($v -ge 90) {
            Write-ThresholdAlert 'cpu' 'CPU-HIGH' ('The processor (CPU) is very busy at ' + $v + '% - a program is using almost all of its power, so apps may respond slowly.')
        }
    }
    if ($null -ne $m.ram_pct) {
        $v = [double]$m.ram_pct
        if ($v -ge 96) {
            Write-ThresholdAlert 'ram' 'RAM-CRIT' ('Memory (RAM) is almost full at ' + $v + '% - Windows may slow down a lot, so closing unused programs or browser tabs will help.')
        } elseif ($v -ge 90) {
            Write-ThresholdAlert 'ram' 'RAM-HIGH' ('Memory (RAM) usage is high at ' + $v + '% - many programs are open at once and the computer may start to slow down.')
        }
    }
    if ($null -ne $m.gpu_temp_c -and [double]$m.gpu_temp_c -ge 88) {
        Write-ThresholdAlert 'gpu-temp' 'GPU-CRIT' ('The graphics card (GPU) is very hot at ' + $m.gpu_temp_c + ' C - check that the fans and vents are clear so it can cool down.')
    } elseif ($null -ne $m.gpu_pct -and [double]$m.gpu_pct -ge 95) {
        Write-ThresholdAlert 'gpu' 'GPU-HIGH' ('The graphics card (GPU) is working at ' + $m.gpu_pct + '% - a game, video, or AI program is using almost all of it.')
    }
    if ($null -ne $m.disk_free_gb) {
        $freeGb = [double]$m.disk_free_gb
        $used = 0.0
        if ($null -ne $m.disk_used_pct) { $used = [double]$m.disk_used_pct }
        if ($freeGb -le 5) {
            Write-ThresholdAlert 'disk' 'DISK-CRIT' ('Drive C: is almost full with only ' + $freeGb + ' GB free - Windows and programs can fail when the disk runs out of space, so delete or move large files soon.')
        } elseif ($used -ge 90 -or $freeGb -le 15) {
            Write-ThresholdAlert 'disk' 'DISK-HIGH' ('Drive C: is getting full (' + $used + '% used, ' + $freeGb + ' GB free) - consider cleaning up files before space runs low.')
        }
    }
}

# v6.1: called for every new [EVT] ERROR / CRIT. If the same source + event ID
# shows up 3 or more times within 10 minutes, write one [EVT] REPEAT warning.
function Add-EventErrorSample {
    param($EventRecord)
    try {
        $src = [string]$EventRecord.ProviderName
        $id = [string]$EventRecord.Id
        $key = $src + '|' + $id
        $now = Get-Date
        $list = $null
        if ($script:EvtErrorTimes.ContainsKey($key)) { $list = $script:EvtErrorTimes[$key] } else { $list = New-Object System.Collections.ArrayList; $script:EvtErrorTimes[$key] = $list }
        [void]$list.Add($now)
        for ($i = $list.Count - 1; $i -ge 0; $i--) {
            if (($now - $list[$i]).TotalMinutes -gt 10) { $list.RemoveAt($i) }
        }
        if ($list.Count -lt 3) { return }
        if ($script:EvtRepeatLast.ContainsKey($key)) {
            if (($now - $script:EvtRepeatLast[$key]).TotalSeconds -lt $script:RuleCooldownSec) { return }
        }
        $script:EvtRepeatLast[$key] = $now
        $sentence = 'Windows recorded the same error (' + $src + ', event ID ' + $id + ') ' + $list.Count + ' times in the last 10 minutes - a problem that keeps repeating is worth checking, for example by restarting the program or looking it up by its event ID.'
        Write-Event 'EVT' 'REPEAT' $sentence $now
    } catch {
        Add-RecentError 'EVT' ('Repeated-error check failed: ' + $_.Exception.Message)
    }
}

# =====================================================================
#  MAIN PROGRAM
# =====================================================================

# Make sure the folder to watch exists.
if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Container)) {
    Write-Host "Folder not found: $Path" -ForegroundColor Red
    exit 1
}

try {
    # v6.8: watch the folders listed in state\watched-folders.json (defaults:
    # AI-Apps and Desktop). The state folder is resolved the same way as later.
    try {
        Initialize-WatchFolders
        [void](Read-WatchFolders -Force)
        Start-FileWatchers
    } catch {
        Write-Host "Could not start the file watchers: $($_.Exception.Message)" -ForegroundColor Red
        Add-RecentError 'FILE' ('Could not start the file watchers: ' + $_.Exception.Message)
    }

    if ($LogFile) {
        $logTarget = $LogFile
        if (-not [System.IO.Path]::IsPathRooted($logTarget)) {
            $logTarget = Join-Path (Get-Location).Path $logTarget
        }
        [void](Start-Logging $logTarget)
    }

    # v6.1: reuse the saved Disk-Space Guard cap unless it was given explicitly.
    Import-SavedDiskGuard
    # v4: automatic daily logs (create folder, prune old files).
    Initialize-DailyLogs
    $script:DebugLogReady = $true
    if ($DisableWebhook -or -not $WebhookUrl) { $script:LastWebhookStatus = 'Disabled' }
    $dbgStart = 'OFF'
    if ($script:DebugMode) { $dbgStart = 'ON' }
    Write-DebugEntry -Component 'START' -Message ('SysWatch ' + $script:Version + ' starting (PID ' + $PID + ', PowerShell ' + $PSVersionTable.PSVersion + ', Debug Mode ' + $dbgStart + ', poll ' + $PollMs + ' ms, watching ' + $Path + ')')
    # v3: set up the alert hook folder + status.json (running: true).
    Initialize-AlertHook
    Initialize-WatchRules   # v6.5: Live Watch Rules (state\watch-rules.json)
    Update-SpikeConfig -Force   # v7.4: Live Spike Alerts (optional state\spike-config.json)
    Update-ThresholdConfig -Force   # v7.4: Live Resource Threshold Alerts (state\thresholds.json)
    try { Initialize-PowerWatch } catch { Add-RecentError 'PWR' ('Power watch setup failed: ' + $_.Exception.Message) }   # v6.8
    # v6: now that the state folder exists, save the Disk-Space Guard settings.
    Save-DiskGuardSettings
    # Folders whose file changes we never report (our own output).
    $script:OwnDirs = @()
    foreach ($d in @($script:StatePath, $script:ExportPath, $script:DailyLogDir)) {
        if ($d) {
            $full = $d
            try { $full = [System.IO.Path]::GetFullPath($d) } catch { }
            $script:OwnDirs += ($full.TrimEnd('\', '/').ToLowerInvariant().Replace('/', '\') + '\')
        }
    }

    if (-not $script:Headless) { Clear-Host }
    Show-Header
    # v5: remember the stop-request file and clear an old one from a previous run.
    if ($script:StatePath) {
        $script:StopFlagFile = Join-Path $script:StatePath 'stop-background.flag'
        # v6: clear a stale stop request for terminal mode too (the dashboard can stop either mode).
        if (Test-Path -LiteralPath $script:StopFlagFile -PathType Leaf) {
            Remove-Item -LiteralPath $script:StopFlagFile -Force -ErrorAction SilentlyContinue
        }
    }
    if ($script:Headless) {
        Write-DebugEntry -Component 'START' -Message ('Background mode (headless) - logging quietly (PID ' + $PID + ').')
    }
    if ($WithDashboard) { Start-DashboardHidden }
    if ($script:HookOk) {
        Write-Notice ('Alert hook ON -> ' + $script:StatePath + '  (latest-alert.json, alerts.jsonl, status.json)') 'DarkCyan'
    }
    if ($script:DailyLogOk) {
        Write-Notice ('Auto-log ON -> ' + $script:DailyLogDir + '  (syswatch-YYYY-MM-DD.jsonl, kept ' + $RetentionDays + ' days)') 'DarkCyan'
    }
    if (-not $DisableWebhook) {
        Write-Notice ('Webhook: critical alerts are also POSTed to ' + $WebhookUrl + ' (silent if not running)') 'DarkCyan'
    }
    Write-Notice ('Press W to open the live web dashboard: http://127.0.0.1:' + $DashboardPort + '/') 'DarkCyan'
    if ($script:DebugMode) {
        Write-Notice ('Debug Mode ON - internal [DBG] lines are shown. Debug log: ' + (Join-Path $script:DailyLogDir 'syswatch-debug-YYYY-MM-DD.log') + '  (press D to toggle)') 'Cyan'
    } else {
        Write-Notice 'Press D to turn on Debug Mode (internal timing, hidden events, webhook results, errors).' 'DarkCyan'
    }
    if ($EmitTestAlert) { Send-TestAlert }
    Write-Notice 'Starting... taking first snapshots (processes, network, services, startup entries, event logs).'

    # Baseline snapshots: we only report CHANGES compared to these.
    # Each baseline is guarded so one failing source cannot stop the others.
    $prevProc = @{}
    try { $prevProc = Get-ProcessSnapshot; Initialize-ProcessMetaCache $prevProc } catch { Write-Notice ("Process snapshot failed: " + $_.Exception.Message) 'Red'; Add-RecentError 'PROC' ("Process snapshot failed: " + $_.Exception.Message) }
    $prevNet = $null
    try { $prevNet = Get-NetworkSnapshot } catch { Write-Notice ("Network snapshot failed: " + $_.Exception.Message) 'Red'; Add-RecentError 'NET' ("Network snapshot failed: " + $_.Exception.Message) }
    $prevSvc = @{}
    try { $prevSvc = Get-ServiceSnapshot } catch { Write-Notice ("Service snapshot failed: " + $_.Exception.Message) 'Red'; Add-RecentError 'SVC' ("Service snapshot failed: " + $_.Exception.Message) }
    # v6.7: baseline of present USB / monitor / HID / audio / Bluetooth / disk / network devices.
    $prevDev = $null
    try { $prevDev = Get-DeviceSnapshot; $script:LastDevCheck = Get-Date } catch { Write-Notice ("Device snapshot failed: " + $_.Exception.Message) 'Red'; Add-RecentError 'DEV' ("Device snapshot failed: " + $_.Exception.Message) }
    $prevReg = $null
    try { $prevReg = Get-StartupSnapshot } catch { Write-Notice ("Startup snapshot failed: " + $_.Exception.Message) 'Red'; Add-RecentError 'REG' ("Startup snapshot failed: " + $_.Exception.Message) }
    try { Initialize-ErrWatch } catch { Add-RecentError 'ERR' ('Error watch setup failed: ' + $_.Exception.Message) }
    try { Initialize-EventLogs } catch {
        $script:EvtBroken = $true
        Add-RecentError 'EVT' ('Event log monitoring unavailable: ' + $_.Exception.Message)
        Write-Notice 'Event log monitoring unavailable - continuing without it.' 'Red'
    }

    $regCount = 0
    if ($null -ne $prevReg) { $regCount = $prevReg.Count }
    $devCount = 0
    if ($null -ne $prevDev) { $devCount = $prevDev.Count }
    Write-Notice ('Watching. ' + $prevProc.Count + ' processes, ' + $prevSvc.Count + ' services, ' + $devCount + ' devices, ' +
                  $regCount + ' startup entries. Press H for help, Q to quit.')
    if ($script:Keyword) { Write-Notice ('Keyword filter: "' + $script:Keyword + '"') }

    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $lastPoll = $clock.ElapsedMilliseconds

    # The main loop: runs until Q is pressed (or Ctrl+C).
    while (-not $script:Quit) {
        # v5/v6: stop cleanly when asked (dashboard "Stop Live Logger" or
        # Toggle-AutoStart option 4). v6: works for background AND terminal mode.
        if ($script:StopFlagFile -and (Test-Path -LiteralPath $script:StopFlagFile -PathType Leaf)) {
            Write-DebugEntry -Component 'STOP' -Message 'Stop request found (stop-background.flag) - stopping SysWatch.'
            $script:Quit = $true
            break
        }
        if (-not $script:Headless) {
            Read-Hotkeys
        }
        Read-FileEvents
        # v6.8: power / sleep / wake / logon events (SystemEvents queue + 10 s System log poll).
        try { Read-PowerEvents } catch { Add-RecentError 'PWR' ('Power event check failed: ' + $_.Exception.Message) }

        if (($clock.ElapsedMilliseconds - $lastPoll) -ge $PollMs) {
            $lastPoll = $clock.ElapsedMilliseconds
            $script:PollCount++
            # Debug: time the whole poll cycle and each part of it.
            $cycleTimer = [System.Diagnostics.Stopwatch]::StartNew()
            $partTimer  = [System.Diagnostics.Stopwatch]::StartNew()

            # Refresh PID -> name lookup used by the network watcher.
            $newProc = Get-ProcessSnapshot
            $names = @{}
            foreach ($procId in $newProc.Keys) { $names[$procId] = $newProc[$procId].Name }
            $script:PidNames = $names

            try {
                Compare-Processes $prevProc $newProc
            } catch { Write-Notice ("Process check failed: " + $_.Exception.Message) 'Red'; Add-RecentError 'PROC' ("Process check failed: " + $_.Exception.Message) }
            $prevProc = $newProc
            $script:PollBreakdown.proc = [math]::Round($partTimer.Elapsed.TotalMilliseconds, 1)

            $partTimer.Restart()

            try {
                $newNet = Get-NetworkSnapshot
                Compare-Network $prevNet $newNet
                if ($null -ne $newNet) { $prevNet = $newNet }
            } catch { Write-Notice ("Network check failed: " + $_.Exception.Message) 'Red'; Add-RecentError 'NET' ("Network check failed: " + $_.Exception.Message) }
            $script:PollBreakdown.net = [math]::Round($partTimer.Elapsed.TotalMilliseconds, 1)

            $partTimer.Restart()

            try {
                $newSvc = Get-ServiceSnapshot
                Compare-Services $prevSvc $newSvc
                $prevSvc = $newSvc
            } catch { Write-Notice ("Service check failed: " + $_.Exception.Message) 'Red'; Add-RecentError 'SVC' ("Service check failed: " + $_.Exception.Message) }
            $script:PollBreakdown.svc = [math]::Round($partTimer.Elapsed.TotalMilliseconds, 1)

            # v6.7: USB & device plug/unplug check about every 4 seconds.
            try {
                if ($null -eq $script:LastDevCheck -or ((Get-Date) - $script:LastDevCheck).TotalSeconds -ge $script:DevIntervalSec) {
                    $script:LastDevCheck = Get-Date
                    $newDev = Get-DeviceSnapshot
                    if ($null -ne $newDev -and -not ($newDev.Count -eq 0 -and $null -ne $prevDev -and $prevDev.Count -gt 5)) {
                        if ($null -ne $prevDev) { Compare-Devices $prevDev $newDev }
                        $prevDev = $newDev
                    }
                }
            } catch { Write-Notice ("Device check failed: " + $_.Exception.Message) 'Red'; Add-RecentError 'DEV' ("Device check failed: " + $_.Exception.Message) }

            $partTimer.Restart()

            try {
                $newReg = Get-StartupSnapshot
                Compare-Startup $prevReg $newReg
                if ($null -ne $newReg) { $prevReg = $newReg }
            } catch { Write-Notice ("Startup check failed: " + $_.Exception.Message) 'Red'; Add-RecentError 'REG' ("Startup check failed: " + $_.Exception.Message) }
            $script:PollBreakdown.reg = [math]::Round($partTimer.Elapsed.TotalMilliseconds, 1)

            $partTimer.Restart()

            try {
                Read-EventLogs
            } catch { Write-Notice ("Event log check failed: " + $_.Exception.Message) 'Red'; Add-RecentError 'EVT' ("Event log check failed: " + $_.Exception.Message) }
            try { Read-ErrWatch } catch { Add-RecentError 'ERR' ('Windows error check failed: ' + $_.Exception.Message) }
            $script:PollBreakdown.evt = [math]::Round($partTimer.Elapsed.TotalMilliseconds, 1)

            # v6.1: resource readings about every 15 seconds (kept out of the fast poll path).
            try {
                if ($null -eq $script:LastMetricSample -or ((Get-Date) - $script:LastMetricSample).TotalSeconds -ge $script:MetricIntervalSec) {
                    Update-ResourceMetrics
                }
            } catch { Add-RecentError 'SYS' ('Resource sampling failed: ' + $_.Exception.Message) }

            $cycleTimer.Stop()
            $script:LastPollMs = [math]::Round($cycleTimer.Elapsed.TotalMilliseconds, 1)
            $script:MemoryMb = Get-MemoryMb

            # Debug: summary every 5 polls, or right away if a poll was slow (> 250 ms).
            $slowPoll = ($script:LastPollMs -gt 250)
            if ((($script:PollCount % 5) -eq 0) -or $slowPoll) {
                $pollText = 'Poll #' + $script:PollCount + ': ' + $script:LastPollMs + ' ms total' +
                    ' (PROC ' + $script:PollBreakdown.proc + ', NET ' + $script:PollBreakdown.net +
                    ', SVC ' + $script:PollBreakdown.svc + ', REG ' + $script:PollBreakdown.reg +
                    ', EVT ' + $script:PollBreakdown.evt + ' ms)  RAM ' + $script:MemoryMb + ' MB' +
                    '  hidden: noise ' + $script:SuppressedNoise + ', debounce ' + $script:SuppressedDebounce +
                    ', keyword ' + $script:HiddenKeyword
                if ($slowPoll) { $pollText += '  [SLOW poll > 250 ms]' }
                if ($script:DebugMode) {
                    Write-DebugEntry -Component 'POLL' -Message $pollText
                } elseif (($script:PollCount % 5) -eq 0) {
                    # Debug Mode off: keep a lighter record (every 5 polls) in the debug log file only.
                    $fileLine = '[' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff') + '] [DBG] [POLL] ' + $pollText
                    Add-DebugRecent $fileLine
                    if ($script:DailyLogOk -and -not $script:DebugLogFailed) {
                        try {
                            [System.IO.File]::AppendAllText((Join-Path $script:DailyLogDir ('syswatch-debug-' + (Get-Date -Format 'yyyy-MM-dd') + '.log')), $fileLine + "`n", $script:Utf8NoBom)
                            $script:DebugFileOk = $true
                        } catch { $script:DebugLogFailed = $true }
                    }
                }
            }
            # Keep status.json (with its debug section) fresh for the dashboard.
            # v6.2: Write-StatusFile throttles routine updates to every ~10 seconds.
            Write-StatusFile $true
        }

        # v6.5: reload Live Watch Rules only when watch-rules.json changed (checked every ~2 s).
        Update-WatchRules
        # v7.4: reload spike thresholds only when spike-config.json changed (checked every ~10 s).
        Update-SpikeConfig
        # v7.4: sample CPU / memory / disks / GPU about every 5 s and raise THRESHOLD / NORMAL alerts.
        Update-ThresholdAlerts
        # v6.8: rebuild the file watchers only when watched-folders.json changed (checked every ~2 s).
        Update-FileWatchers
        # v6.5: keep the 250 MB Disk-Space Guard working while the logger runs (every ~60 s).
        Update-DiskGuardLive

        # v6.2: batched JSONL writes (every ~4 seconds or 50 buffered lines).
        Update-DailyLogFlush

        # Short sleep keeps CPU usage low while staying responsive.
        Start-Sleep -Milliseconds 100
    }
}
finally {
    # Always runs: on Q, on Ctrl+C, or on an unexpected error.
    # v6.8: dispose every per-folder file watcher and the power subscriptions.
    try { Stop-FileWatchers } catch { }
    try { Stop-PowerWatch } catch { }
    foreach ($sub in $script:Subscribers) {
        if ($sub) { Unregister-Event -SubscriptionId $sub.SubscriptionId -ErrorAction SilentlyContinue }
    }
    # v3: optional export of critical alerts, then mark SysWatch stopped.
    if ($ExportOnExit -and $script:Alerts.Count -gt 0) {
        Export-Alerts 'Export on exit'
    }
    # v6.2: write any buffered events before marking SysWatch stopped.
    try { Flush-DailyLogBuffer } catch { }
    Write-DebugEntry -Component 'STOP' -Message ('SysWatch stopping after ' + $script:PollCount + ' polls and ' + $script:TotalEvents + ' events.')
    if ($script:HookOk) {
        Write-StatusFile $false -Force
    }
    if ($script:StopFlagFile) {
        Remove-Item -LiteralPath $script:StopFlagFile -Force -ErrorAction SilentlyContinue
    }
    if ($script:Logging -and $script:LogPath) {
        try {
            Add-Content -LiteralPath $script:LogPath -Encoding ASCII -Value (
                '=== SysWatch ' + $script:Version + ' log ended ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ===')
        } catch { }
    }
    Write-Host ''
    $countLine = ''
    foreach ($t in $script:Tags) { $countLine += $t + ' ' + $script:Counts[$t] + '  ' }
    Write-Notice ('Critical [REG]/[EVT] alerts this session: ' + $script:Alerts.Count) 'Gray'
    if ($script:DailyLogOk) {
        Write-Notice ('Daily logs: ' + $script:DailyLogCount + ' events written to ' + $script:DailyLogDir) 'Gray'
    }
    Write-Notice ('Session: ' + $script:TotalEvents + ' events in ' + (Format-Uptime ((Get-Date) - $script:StartedAt)) + '  (' + $countLine.TrimEnd() + ')') 'Gray'
    if ($script:DebugFileOk) {
        Write-Notice ('Debug log: ' + (Join-Path $script:DailyLogDir ('syswatch-debug-' + (Get-Date -Format 'yyyy-MM-dd') + '.log'))) 'Gray'
    }
    Write-Notice 'SysWatch stopped. Goodbye.' 'DarkCyan'
}
