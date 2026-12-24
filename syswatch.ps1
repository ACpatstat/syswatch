<#
.SYNOPSIS
    SysWatch v3 - a live, terminal-style monitor that shows changes on your
    Windows computer in real time.

.DESCRIPTION
    Watches six things at once and prints each change as a colored line:
      [FILE]  files created, modified, deleted or renamed under -Path
      [PROC]  programs (processes) starting and stopping
      [NET ]  network (TCP) connections opening and closing
      [SVC ]  Windows services changing status, installed or removed
      [REG ]  startup / auto-run entries added, changed or removed (registry + Startup folder)
      [EVT ]  new warnings and errors in the Application and System event logs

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

.EXAMPLE
    .\syswatch.ps1
    .\syswatch.ps1 -Path C:\Users\donta\Documents -IncludeAll
    .\syswatch.ps1 -Filter chrome -LogFile C:\Users\donta\syswatch.log
    .\syswatch.ps1 -ExportOnExit
    .\syswatch.ps1 -EmitTestAlert
#>
[CmdletBinding()]
param(
    [string]$Path = $env:USERPROFILE,
    [switch]$IncludeAll,
    [ValidateRange(100, 60000)]
    [int]$PollMs = 1000,
    [string]$LogFile,
    [string]$Filter = '',
    [string]$StateDir = '',
    [string]$ExportDir = '',
    [switch]$ExportOnExit,
    [switch]$EmitTestAlert
)

# =====================================================================
#  GLOBAL STATE
#  Variables that start with $script: are shared by the whole script,
#  so functions and the main loop can all read and change them.
# =====================================================================

$script:Version = 'v3'

# Which streams are switched on (hotkeys 1-6).
$script:Enabled = [ordered]@{
    'FILE' = $true; 'PROC' = $true; 'NET' = $true
    'SVC'  = $true; 'REG'  = $true; 'EVT' = $true
}
$script:Tags = @('FILE', 'PROC', 'NET', 'SVC', 'REG', 'EVT')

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
    '\node_modules\'
)
$script:NoiseExtensions = @('.tmp', '.log')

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
        'REG'  { return 'Red' }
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

# Record one event: count it, log it, and show it (if allowed).
#   - Category toggles (1-6), the keyword filter (/) and Pause (P)
#     only affect what is SHOWN. The session counts include everything.
function Write-Event {
    param(
        [string]$Tag,       # FILE / PROC / NET / SVC / REG / EVT
        [string]$Action,    # CREATED, STARTED, CONNECT, ...
        [string]$Detail,
        [datetime]$Time = (Get-Date)
    )

    $script:Counts[$Tag] = $script:Counts[$Tag] + 1
    $script:TotalEvents++

    # v3: every [REG] and [EVT] event is a critical alert -> remember it
    # and write it to the alert hook files (independent of what is shown).
    if ($Tag -eq 'REG' -or $Tag -eq 'EVT') {
        try {
            Register-CriticalAlert $Tag $Action $Detail $Time
        } catch {
            # An alert problem must never stop the monitor.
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

    # The log keeps every event, even hidden or paused ones.
    if ($script:Logging -and $script:LogPath) {
        try {
            Add-Content -LiteralPath $script:LogPath -Encoding ASCII -Value (
                '[' + $stamp + '] [' + $line.Tag + '] ' + $line.Action + ' ' + $Detail)
        } catch {
            # If the log cannot be written, stop logging instead of crashing.
            $script:Logging = $false
            Write-Host "Logging failed: $($_.Exception.Message)" -ForegroundColor Red
        }
    }

    if (-not (Test-CategoryEnabled $Tag)) { return }
    if (-not (Test-KeywordMatch $Tag $Action $Detail)) { return }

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
    Write-Host ('[' + $Line.Stamp + '] ') -NoNewline -ForegroundColor DarkGray
    Write-Host ('[' + $Line.Tag + '] ')   -NoNewline -ForegroundColor $Line.TagColor
    Write-Host ($Line.Action + ' ')      -NoNewline -ForegroundColor $Line.ActionColor
    Write-Host $Line.Detail              -ForegroundColor Gray
}

# Small status message (not an event), e.g. "Files: OFF".
function Write-Notice {
    param([string]$Text, [string]$Color = 'DarkYellow')
    Write-Host ('[' + (Get-Date -Format 'HH:mm:ss') + '] ') -NoNewline -ForegroundColor DarkGray
    Write-Host ('** ' + $Text) -ForegroundColor $Color
}

# Draw the SysWatch v3 banner with settings and hotkeys.
function Show-Header {
    $bar = '+' + ('=' * 78) + '+'
    $inner = 78

    if ($script:ShowAll) { $noiseText = 'OFF' } else { $noiseText = 'ON' }
    if ($script:Keyword) { $kwText = '"' + $script:Keyword + '"' } else { $kwText = 'none' }
    if ($script:Logging) { $logText = 'ON' } else { $logText = 'OFF' }
    if ($script:Paused)  { $feedText = 'PAUSED' } else { $feedText = 'LIVE' }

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

    $status = 'Noise: ' + $noiseText + '  Keyword: ' + $kwText + '  Log: ' + $logText +
              '  Events: ' + $script:TotalEvents + '  Alerts: ' + $script:Alerts.Count +
              '  Feed: ' + $feedText + '  Poll: ' + $PollMs + 'ms'
    Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
    Write-Host (Limit-Text $status ($inner - 2)).PadRight($inner - 1) -NoNewline -ForegroundColor Gray
    Write-Host '|' -ForegroundColor DarkCyan

    if ($script:Logging -and $script:LogPath) {
        Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
        Write-Host ('Log file : ' + (Limit-Text $script:LogPath 64)).PadRight($inner - 1) -NoNewline -ForegroundColor Gray
        Write-Host '|' -ForegroundColor DarkCyan
    }

    Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
    Write-Host '1-6 streams I noise / find S summary H help P pause L log C clear Q quit'.PadRight($inner - 1) -NoNewline -ForegroundColor DarkGray
    Write-Host '|' -ForegroundColor DarkCyan
    Write-Host '| ' -NoNewline -ForegroundColor DarkCyan
    Write-Host 'v3 keys:  E export critical alerts (JSON + CSV)   T write test alert to hook'.PadRight($inner - 1) -NoNewline -ForegroundColor DarkGray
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
        'T            Write a TEST-ALERT to the alert hook files (test OpenRGB etc.)',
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
    # v3: never report our own alert hook (state) or export folders.
    foreach ($own in $script:OwnDirs) {
        if ($own -and ($lower.StartsWith($own) )) { return $true }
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

# Create the FileSystemWatcher and subscribe to its events.
# Without -Action, each event is placed in PowerShell's event queue.
# The main loop later takes them out with Get-Event, so all printing
# happens on one thread and lines never get mixed together.
function Start-FileWatcher {
    $resolved = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
    $script:Path = $resolved

    $w = New-Object System.IO.FileSystemWatcher
    $w.Path = $resolved
    $w.IncludeSubdirectories = $true
    $w.NotifyFilter = [System.IO.NotifyFilters]'FileName, DirectoryName, LastWrite, Size'
    # Bigger buffer = fewer lost events during bursts of changes (max 64 KB).
    $w.InternalBufferSize = 65536

    $script:Subscribers += Register-ObjectEvent -InputObject $w -EventName Created -SourceIdentifier 'SysWatch.Created'
    $script:Subscribers += Register-ObjectEvent -InputObject $w -EventName Changed -SourceIdentifier 'SysWatch.Changed'
    $script:Subscribers += Register-ObjectEvent -InputObject $w -EventName Deleted -SourceIdentifier 'SysWatch.Deleted'
    $script:Subscribers += Register-ObjectEvent -InputObject $w -EventName Renamed -SourceIdentifier 'SysWatch.Renamed'
    $script:Subscribers += Register-ObjectEvent -InputObject $w -EventName Error   -SourceIdentifier 'SysWatch.Error'

    $w.EnableRaisingEvents = $true
    $script:Watcher = $w
}

# Take all waiting file events out of the queue and print them.
function Read-FileEvents {
    $events = @(Get-Event | Where-Object { $script:FileEventIds -contains $_.SourceIdentifier } |
                Sort-Object EventIdentifier)
    foreach ($ev in $events) {
        try {
            $time = $ev.TimeGenerated
            if ($ev.SourceIdentifier -eq 'SysWatch.Error') {
                Write-Notice 'File watcher buffer overflow - some file events may have been missed.' 'Red'
                continue
            }

            $a = $ev.SourceEventArgs
            $full = $a.FullPath
            if (Test-NoisyPath $full) { continue }

            switch ($a.ChangeType.ToString()) {
                'Created' {
                    Add-FolderCount $full
                    Write-Event 'FILE' 'CREATED' $full $time
                }
                'Changed' {
                    # Debounce: programs often write a file several times in a
                    # row. Show at most one MODIFIED per file every 500 ms.
                    $key = $full.ToLowerInvariant()
                    $last = $script:LastChanged[$key]
                    if ($last -and (($time - $last).TotalMilliseconds -lt 500)) { continue }
                    $script:LastChanged[$key] = $time
                    Add-FolderCount $full
                    Write-Event 'FILE' 'MODIFIED' $full $time
                }
                'Deleted' {
                    Add-FolderCount $full
                    Write-Event 'FILE' 'DELETED' $full $time
                }
                'Renamed' {
                    if (Test-NoisyPath $a.OldFullPath) {
                        # Moved out of a noisy folder: show it as created.
                        Add-FolderCount $full
                        Write-Event 'FILE' 'CREATED' $full $time
                    } else {
                        Add-FolderCount $full
                        Write-Event 'FILE' 'RENAMED' ($a.OldFullPath + ' -> ' + $full) $time
                    }
                }
            }
        } catch {
            # One bad event should never stop the monitor.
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

function Compare-Processes {
    param($Old, $New)
    foreach ($procId in $New.Keys) {
        if (-not $Old.ContainsKey($procId)) {
            Write-Event 'PROC' 'STARTED' (Format-Process $New[$procId])
        }
    }
    foreach ($procId in $Old.Keys) {
        if (-not $New.ContainsKey($procId)) {
            Write-Event 'PROC' 'STOPPED' (Format-Process $Old[$procId])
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
        Write-Notice 'Network monitoring unavailable on this system - continuing without it.' 'Red'
        return $null
    }
}

function Format-Connection {
    param($Conn)
    $name = Get-ProcessNameById $Conn.ProcId
    if ($Conn.State -eq 'Listen' -or $Conn.State -eq 'LISTENING') {
        return $name + '  listening on ' + $Conn.Local
    }
    return $name + '  ' + $Conn.Local + ' -> ' + $Conn.Remote + '  (' + $Conn.State + ')'
}

function Compare-Network {
    param($Old, $New)
    if ($null -eq $Old -or $null -eq $New) { return }
    foreach ($key in $New.Keys) {
        if (-not $Old.ContainsKey($key)) {
            $action = 'CONNECT'
            if ($New[$key].State -eq 'Listen' -or $New[$key].State -eq 'LISTENING') { $action = 'LISTEN' }
            Write-Event 'NET' $action (Format-Connection $New[$key])
        }
    }
    foreach ($key in $Old.Keys) {
        if (-not $New.ContainsKey($key)) {
            Write-Event 'NET' 'CLOSED' (Format-Connection $Old[$key])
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

function Compare-Services {
    param($Old, $New)
    foreach ($name in $New.Keys) {
        $cur = $New[$name]
        if (-not $Old.ContainsKey($name)) {
            Write-Event 'SVC' 'SVC-CHG' ($cur.Display + '  installed (' + $cur.Status + ')')
        } elseif ($Old[$name].Status -ne $cur.Status) {
            Write-Event 'SVC' 'SVC-CHG' ($cur.Display + '  ' + $Old[$name].Status + ' -> ' + $cur.Status)
        }
    }
    foreach ($name in $Old.Keys) {
        if (-not $New.ContainsKey($name)) {
            Write-Event 'SVC' 'SVC-CHG' ($Old[$name].Display + '  removed')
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
                'Q' {
                    $script:Quit = $true
                }
            }
        }
    } catch {
        # No interactive console: keyboard controls are simply unavailable.
        $script:KeyboardOk = $false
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
    }
}

# status.json tells other apps if SysWatch is running.
function Write-StatusFile {
    param([bool]$Running)
    if (-not $script:HookOk) { return }
    try {
        $status = [ordered]@{
            schema_version    = $script:SchemaVersion
            source            = 'SysWatch'
            version           = $script:Version
            running           = $Running
            started_at        = (Format-IsoTime $script:StartedAt)
            updated_at        = (Format-IsoTime)
            watched_path      = $script:Path
            latest_alert_file = $script:LatestFile
            alerts_log_file   = $script:JsonlFile
            alert_count       = $script:Alerts.Count
        }
        if (-not $Running) { $status['stopped_at'] = (Format-IsoTime) }
        $json = ConvertTo-Json -InputObject $status -Depth 4
        Write-FileAtomic $script:StatusFile ($json + "`n")
    } catch {
        Write-Notice ('Could not update status.json: ' + $_.Exception.Message) 'Red'
    }
}

# Decide the severity of a critical alert.
#   REG-ADD / REG-CHG -> critical      REG-DEL -> warning
#   EVT CRIT -> critical   ERROR -> error   WARN / INFO (7045...) -> warning
function Get-AlertSeverity {
    param([string]$Tag, [string]$Action)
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
    }
}

# Called from Write-Event for every REG and EVT event.
function Register-CriticalAlert {
    param([string]$Tag, [string]$Action, [string]$Detail, [datetime]$Time)
    if ($Tag -ne 'REG' -and $Tag -ne 'EVT') { return }
    $alert = New-Alert $Tag (Get-AlertSeverity $Tag $Action) $Action $Detail $Time
    [void]$script:Alerts.Add($alert)
    Write-AlertHook $alert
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
    if ($script:HookOk) {
        Write-Notice ('Test alert ' + $alert.alert_id + ' written -> ' + $script:LatestFile) 'Yellow'
    } else {
        Write-Notice ('Test alert ' + $alert.alert_id + ' recorded in memory (alert hook folder unavailable).') 'Yellow'
    }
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
    try {
        Start-FileWatcher
    } catch {
        Write-Host "Could not start the file watcher on '$Path': $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }

    if ($LogFile) {
        $logTarget = $LogFile
        if (-not [System.IO.Path]::IsPathRooted($logTarget)) {
            $logTarget = Join-Path (Get-Location).Path $logTarget
        }
        [void](Start-Logging $logTarget)
    }

    # v3: set up the alert hook folder + status.json (running: true).
    Initialize-AlertHook
    # Folders whose file changes we never report (our own output).
    $script:OwnDirs = @()
    foreach ($d in @($script:StatePath, $script:ExportPath)) {
        if ($d) {
            $full = $d
            try { $full = [System.IO.Path]::GetFullPath($d) } catch { }
            $script:OwnDirs += ($full.TrimEnd('\', '/').ToLowerInvariant().Replace('/', '\') + '\')
        }
    }

    Clear-Host
    Show-Header
    if ($script:HookOk) {
        Write-Notice ('Alert hook ON -> ' + $script:StatePath + '  (latest-alert.json, alerts.jsonl, status.json)') 'DarkCyan'
    }
    if ($EmitTestAlert) { Send-TestAlert }
    Write-Notice 'Starting... taking first snapshots (processes, network, services, startup entries, event logs).'

    # Baseline snapshots: we only report CHANGES compared to these.
    # Each baseline is guarded so one failing source cannot stop the others.
    $prevProc = @{}
    try { $prevProc = Get-ProcessSnapshot } catch { Write-Notice ("Process snapshot failed: " + $_.Exception.Message) 'Red' }
    $prevNet = $null
    try { $prevNet = Get-NetworkSnapshot } catch { Write-Notice ("Network snapshot failed: " + $_.Exception.Message) 'Red' }
    $prevSvc = @{}
    try { $prevSvc = Get-ServiceSnapshot } catch { Write-Notice ("Service snapshot failed: " + $_.Exception.Message) 'Red' }
    $prevReg = $null
    try { $prevReg = Get-StartupSnapshot } catch { Write-Notice ("Startup snapshot failed: " + $_.Exception.Message) 'Red' }
    try { Initialize-EventLogs } catch {
        $script:EvtBroken = $true
        Write-Notice 'Event log monitoring unavailable - continuing without it.' 'Red'
    }

    $regCount = 0
    if ($null -ne $prevReg) { $regCount = $prevReg.Count }
    Write-Notice ('Watching. ' + $prevProc.Count + ' processes, ' + $prevSvc.Count + ' services, ' +
                  $regCount + ' startup entries. Press H for help, Q to quit.')
    if ($script:Keyword) { Write-Notice ('Keyword filter: "' + $script:Keyword + '"') }

    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $lastPoll = $clock.ElapsedMilliseconds

    # The main loop: runs until Q is pressed (or Ctrl+C).
    while (-not $script:Quit) {
        Read-Hotkeys
        Read-FileEvents

        if (($clock.ElapsedMilliseconds - $lastPoll) -ge $PollMs) {
            $lastPoll = $clock.ElapsedMilliseconds

            # Refresh PID -> name lookup used by the network watcher.
            $newProc = Get-ProcessSnapshot
            $names = @{}
            foreach ($procId in $newProc.Keys) { $names[$procId] = $newProc[$procId].Name }
            $script:PidNames = $names

            try {
                Compare-Processes $prevProc $newProc
            } catch { Write-Notice ("Process check failed: " + $_.Exception.Message) 'Red' }
            $prevProc = $newProc

            try {
                $newNet = Get-NetworkSnapshot
                Compare-Network $prevNet $newNet
                if ($null -ne $newNet) { $prevNet = $newNet }
            } catch { Write-Notice ("Network check failed: " + $_.Exception.Message) 'Red' }

            try {
                $newSvc = Get-ServiceSnapshot
                Compare-Services $prevSvc $newSvc
                $prevSvc = $newSvc
            } catch { Write-Notice ("Service check failed: " + $_.Exception.Message) 'Red' }

            try {
                $newReg = Get-StartupSnapshot
                Compare-Startup $prevReg $newReg
                if ($null -ne $newReg) { $prevReg = $newReg }
            } catch { Write-Notice ("Startup check failed: " + $_.Exception.Message) 'Red' }

            try {
                Read-EventLogs
            } catch { Write-Notice ("Event log check failed: " + $_.Exception.Message) 'Red' }
        }

        # Short sleep keeps CPU usage low while staying responsive.
        Start-Sleep -Milliseconds 100
    }
}
finally {
    # Always runs: on Q, on Ctrl+C, or on an unexpected error.
    if ($script:Watcher) {
        try { $script:Watcher.EnableRaisingEvents = $false } catch { }
    }
    foreach ($sub in $script:Subscribers) {
        if ($sub) { Unregister-Event -SubscriptionId $sub.SubscriptionId -ErrorAction SilentlyContinue }
    }
    foreach ($id in $script:FileEventIds) {
        Unregister-Event -SourceIdentifier $id -ErrorAction SilentlyContinue
        Get-Event -SourceIdentifier $id -ErrorAction SilentlyContinue | Remove-Event -ErrorAction SilentlyContinue
    }
    if ($script:Watcher) {
        try { $script:Watcher.Dispose() } catch { }
        $script:Watcher = $null
    }
    # v3: optional export of critical alerts, then mark SysWatch stopped.
    if ($ExportOnExit -and $script:Alerts.Count -gt 0) {
        Export-Alerts 'Export on exit'
    }
    if ($script:HookOk) {
        Write-StatusFile $false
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
    Write-Notice ('Session: ' + $script:TotalEvents + ' events in ' + (Format-Uptime ((Get-Date) - $script:StartedAt)) + '  (' + $countLine.TrimEnd() + ')') 'Gray'
    Write-Notice 'SysWatch stopped. Goodbye.' 'DarkCyan'
}
