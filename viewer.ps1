<#
.SYNOPSIS
    SysWatch v6.3 live web dashboard server (localhost only).

.DESCRIPTION
    Serves the beginner-friendly SysWatch dashboard at
    http://127.0.0.1:8750/ and a small read-only JSON API:

      GET /              the dashboard page (ui/index.html)
      GET /api/events    logged events for one day (from logs\syswatch-YYYY-MM-DD.jsonl)
                         ?limit=250&category=ALL&q=keyword&date=YYYY-MM-DD
      GET /api/status    SysWatch status, latest alert, today's log sizes
      GET /api/debug     Debug Mode info: the "debug" section of status.json and
                         the last lines of today's logs\syswatch-debug-YYYY-MM-DD.log
                         ?limit=100 (1-2000)
      GET /api/summary v6: plain-English "Today's Activity Summary" for one day
                         ?date=YYYY-MM-DD (cached; fast streaming scan)
      POST /api/logger/start  v6: start the background logger if none is running
      POST /api/logger/stop   v6: ask the running logger to stop cleanly
      POST /api/logs/prune    v6: run the safe log cleanup now (never today's logs)
      GET /api/export  v5: download the filtered events of one day as a file
                         ?format=csv|jsonl|json&date=YYYY-MM-DD&category=ALL&q=...&alerts_only=0|1
                         v6.3: ?search=... works like ?q=...; category may be PROC, NET, FILE, ALERTS, ...
                         (same filters as /api/events, up to 50,000 events)

    Safety:
      - Listens ONLY on 127.0.0.1 (this computer). Other computers cannot connect.
      - Mostly read-only. The only changes it can make (v6) are the three
        POST actions above, and only when the request comes from the
        dashboard on this computer (127.0.0.1 / localhost, same origin,
        with the X-SysWatch-Control header). It never accepts paths or
        commands from a request.

    Start it with Start-Dashboard.bat, or press W inside SysWatch.
    Stop it with Ctrl+C in its window.

    Works on Windows PowerShell 5.1 and PowerShell 7+. No installs needed.

.PARAMETER Port
    Port to listen on. Default: 8750.

.PARAMETER LogDir
    Folder with the daily logs. Default: the "logs" folder next to this script.

.PARAMETER StateDir
    Folder with status.json and latest-alert.json. Default: "state" next to this script.

.PARAMETER OpenBrowser
    Also open the dashboard in the default browser once it is running.
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 65535)]
    [int]$Port = 8750,
    [string]$LogDir = '',
    [string]$StateDir = '',
    [switch]$OpenBrowser,
    [int]$RetentionDays = 0,
    [int]$MaxLogSizeMB = 0
)

$script:Version = 'v6.3'
$scriptDir = $PSScriptRoot
if (-not $scriptDir) { $scriptDir = (Get-Location).Path }

function Resolve-Folder {
    param([string]$Dir, [string]$DefaultName)
    if (-not $Dir) { return (Join-Path $scriptDir $DefaultName) }
    if ([System.IO.Path]::IsPathRooted($Dir)) { return $Dir }
    return (Join-Path $scriptDir $Dir)
}

$LogPath   = Resolve-Folder $LogDir 'logs'
$StatePath = Resolve-Folder $StateDir 'state'
$IndexFile = Join-Path (Join-Path $scriptDir 'ui') 'index.html'
$Utf8      = New-Object System.Text.UTF8Encoding $false

# Read a whole file as UTF-8 text, allowing SysWatch to keep writing to it.
function Read-SharedText {
    param([string]$File)
    $fs = $null
    $sr = $null
    try {
        $fs = New-Object System.IO.FileStream($File, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read,
              ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)
        return $sr.ReadToEnd()
    } finally {
        if ($sr) { $sr.Dispose() } elseif ($fs) { $fs.Dispose() }
    }
}

# Read a JSON file into an object, or $null if missing/unreadable.
function Read-JsonFile {
    param([string]$File)
    try {
        if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return $null }
        $text = Read-SharedText $File
        if (-not $text -or -not $text.Trim()) { return $null }
        return ($text | ConvertFrom-Json)
    } catch {
        return $null
    }
}

# Dates (YYYY-MM-DD) that have a daily log, newest first.
function Get-LogDates {
    $dates = @{}
    if (Test-Path -LiteralPath $LogPath -PathType Container) {
        foreach ($f in @(Get-ChildItem -LiteralPath $LogPath -File -ErrorAction SilentlyContinue)) {
            if ($f.Name -match '^syswatch-(\d{4}-\d{2}-\d{2})\.(jsonl|csv)$') { $dates[$Matches[1]] = $true }
        }
    }
    return @($dates.Keys | Sort-Object -Descending)
}

# Read one day's JSONL log into a list of event objects (oldest first).
function Read-DayEvents {
    param([string]$Date)
    $list = New-Object System.Collections.ArrayList
    $file = Join-Path $LogPath ('syswatch-' + $Date + '.jsonl')
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return ,$list }
    try {
        $text = Read-SharedText $file
    } catch {
        return $list
    }
    foreach ($line in ($text -split "`n")) {
        $l = $line.Trim()
        if (-not $l) { continue }
        try {
            $e = $l | ConvertFrom-Json
            if ($e -and $e.PSObject.Properties['category']) { [void]$list.Add($e) }
        } catch {
            # Skip a broken or half-written line.
        }
    }
    return $list
}

function Get-QueryValue {
    param($Query, [string]$Name, [string]$Default)
    $v = $Query[$Name]
    if ($null -eq $v) { return $Default }
    return [string]$v
}

# Load and filter one day's events exactly like the dashboard list.
# Used by /api/events and (v5) /api/export. Newest first.
function Get-FilteredDay {
    param($Query, [int]$MaxLimit)
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $date = Get-QueryValue $Query 'date' $today
    if (-not $date -or $date -notmatch '^\d{4}-\d{2}-\d{2}$') { $date = $today }

    $limit = 250
    $limitText = Get-QueryValue $Query 'limit' '250'
    $parsedLimit = 0
    if ([int]::TryParse($limitText, [ref]$parsedLimit)) { $limit = $parsedLimit }
    if ($limit -lt 1) { $limit = 1 }
    if ($limit -gt $MaxLimit) { $limit = $MaxLimit }

    $category = (Get-QueryValue $Query 'category' 'ALL').Trim().ToUpperInvariant()
    if (-not $category) { $category = 'ALL' }
    $q = (Get-QueryValue $Query 'q' '').Trim().ToLowerInvariant()
    # v6.3: ?search= is accepted as another name for ?q= (used by Export Filtered links).
    if (-not $q) { $q = (Get-QueryValue $Query 'search' '').Trim().ToLowerInvariant() }
    $alertsOnlyText = (Get-QueryValue $Query 'alerts_only' '0').Trim().ToLowerInvariant()
    $alertsOnly = ($alertsOnlyText -eq '1' -or $alertsOnlyText -eq 'true' -or $alertsOnlyText -eq 'yes')

    $all = Read-DayEvents $date

    # Counts by category for the whole day.
    $counts = [ordered]@{ ALL = 0; FILE = 0; PROC = 0; NET = 0; SVC = 0; REG = 0; EVT = 0; SYS = 0; ALERTS = 0 }
    $critical = 0
    foreach ($e in $all) {
        $c = ([string]$e.category).ToUpperInvariant()
        $counts['ALL'] = $counts['ALL'] + 1
        if ($counts.Contains($c)) { $counts[$c] = $counts[$c] + 1 }
        if ($c -eq 'REG' -or $c -eq 'EVT') {
            $counts['ALERTS'] = $counts['ALERTS'] + 1
            $s = ([string]$e.severity).ToLowerInvariant()
            if ($s -eq 'critical' -or $s -eq 'error') { $critical++ }
        }
    }

    # Filter by category and keyword, keeping newest first.
    $matched = New-Object System.Collections.ArrayList
    for ($i = $all.Count - 1; $i -ge 0; $i--) {
        $e = $all[$i]
        $c = ([string]$e.category).ToUpperInvariant()
        if ($alertsOnly -and $c -ne 'REG' -and $c -ne 'EVT') { continue }
        if ($category -eq 'ALERTS' -or $category -eq 'ALERTS ONLY') {
            if ($c -ne 'REG' -and $c -ne 'EVT') { continue }
        } elseif ($category -ne 'ALL' -and $category -ne 'WATCHLIST') {
            if ($c -ne $category) { continue }
        }
        if ($q) {
            $hay = ([string]$e.timestamp + ' ' + $c + ' ' + [string]$e.action + ' ' + [string]$e.severity + ' ' +
                    [string]$e.detail + ' ' + [string]$e.plain_english).ToLowerInvariant()
            if (-not $hay.Contains($q)) { continue }
        }
        [void]$matched.Add($e)
    }
    return [ordered]@{
        date = $date; today = $today; limit = $limit; category = $category; query = $q
        alerts_only = $alertsOnly; all = $all; matched = $matched; counts = $counts; critical = $critical
    }
}

function Get-EventsResponse {
    param($Query)
    $f = Get-FilteredDay $Query 5000
    $date = $f.date; $today = $f.today; $limit = $f.limit; $category = $f.category; $q = $f.query
    $all = $f.all; $matched = $f.matched; $counts = $f.counts; $critical = $f.critical
    $events = @($matched | Select-Object -First $limit)

    return [ordered]@{
        date           = $date
        today          = $today
        dates          = @(Get-LogDates)
        category       = $category
        query          = $q
        limit          = $limit
        total_day      = $all.Count
        total_matching = $matched.Count
        returned       = $events.Count
        counts         = $counts
        critical_count = $critical
        events         = $events
        generated_at   = ([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
    }
}

# v5: turn one value into a safe CSV field.
function ConvertTo-CsvField {
    param($Value)
    if ($null -eq $Value) { return '' }
    # PowerShell 7 turns ISO timestamps into [datetime]; keep the original ISO text.
    if ($Value -is [datetime]) {
        $Value = ([datetimeoffset]$Value).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
    }
    $v = [string]$Value
    if ($v.IndexOfAny([char[]]@(',' , '"', "`r", "`n")) -ge 0 -or $v -ne $v.Trim()) {
        return '"' + $v.Replace('"', '""') + '"'
    }
    return $v
}

# v5: GET /api/export - download the filtered events of one day.
function Send-Export {
    param($Context, $Query)
    $format = (Get-QueryValue $Query 'format' 'csv').Trim().ToLowerInvariant()
    # v6.3: format=jsonl returns one JSON event per line (same filters as /api/events).
    if ($format -eq 'ndjson') { $format = 'jsonl' }
    if ($format -ne 'csv' -and $format -ne 'json' -and $format -ne 'jsonl') {
        Send-Text $Context 400 'Unknown format. Use format=csv, format=jsonl or format=json.'
        return
    }
    # Exports always allow up to 50,000 events unless a smaller limit is asked for.
    $q2 = @{}
    foreach ($k in $Query.AllKeys) { if ($k) { $q2[$k] = $Query[$k] } }
    if (-not $q2.ContainsKey('limit')) { $q2['limit'] = '50000' }
    $f = Get-FilteredDay $q2 50000
    $events = @($f.matched | Select-Object -First $f.limit)
    $name = 'syswatch-report-' + $f.date + '.' + $format

    if ($format -eq 'csv') {
        $sb = New-Object System.Text.StringBuilder
        [void]$sb.Append('timestamp,category,action,severity,detail,plain_english' + "`r`n")
        foreach ($e in $events) {
            $fields = @($e.timestamp, $e.category, $e.action, $e.severity, $e.detail, $e.plain_english)
            [void]$sb.Append((($fields | ForEach-Object { ConvertTo-CsvField $_ }) -join ','))
            [void]$sb.Append("`r`n")
        }
        $bytes = $Utf8.GetBytes($sb.ToString())
        $type = 'text/csv; charset=utf-8'
    } elseif ($format -eq 'jsonl') {
        # v6.3: JSON Lines - exactly one compact JSON event per line, newest first.
        $sb = New-Object System.Text.StringBuilder
        foreach ($e in $events) {
            [void]$sb.Append((ConvertTo-Json -InputObject $e -Depth 4 -Compress))
            [void]$sb.Append([char]10)
        }
        $bytes = $Utf8.GetBytes($sb.ToString())
        $type = 'application/x-ndjson; charset=utf-8'
    } else {
        $items = New-Object System.Collections.ArrayList
        foreach ($e in $events) { [void]$items.Add((ConvertTo-Json -InputObject $e -Depth 4 -Compress)) }
        $report = [ordered]@{
            report       = 'SysWatch filtered report'
            version      = $script:Version
            date         = $f.date
            category     = $f.category
            query        = $f.query
            alerts_only  = [bool]$f.alerts_only
            total_day    = $f.all.Count
            exported     = $events.Count
            generated_at = ([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
        }
        $head = (ConvertTo-Json -InputObject $report -Depth 3).TrimEnd()
        $head = $head.Substring(0, $head.LastIndexOf('}')).TrimEnd()
        $json = $head + ',' + "`n" + '    "events": [' + (($items.ToArray()) -join ',') + ']' + "`n" + '}' + "`n"
        $bytes = $Utf8.GetBytes($json)
        $type = 'application/json; charset=utf-8'
    }
    try { $Context.Response.Headers['Content-Disposition'] = 'attachment; filename="' + $name + '"' } catch { }
    Send-Response $Context 200 $type $bytes
}

function Get-FileSize {
    param([string]$File)
    try {
        if (Test-Path -LiteralPath $File -PathType Leaf) { return [long](New-Object System.IO.FileInfo $File).Length }
    } catch { }
    return [long]0
}

# v5: is the Auto-Start shortcut in this user's Startup folder?
function Get-StartupFolder {
    $dir = ''
    try { $dir = [Environment]::GetFolderPath('Startup') } catch { $dir = '' }
    if (-not $dir -and $env:APPDATA) {
        $dir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
    }
    return $dir
}

function Test-AutoStartEnabled {
    try {
        $dir = Get-StartupFolder
        if (-not $dir) { return $false }
        return [bool](Test-Path -LiteralPath (Join-Path $dir 'SysWatch-Background.lnk') -PathType Leaf)
    } catch {
        return $false
    }
}

function Get-StatusResponse {
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $jsonl = Join-Path $LogPath ('syswatch-' + $today + '.jsonl')
    $csv   = Join-Path $LogPath ('syswatch-' + $today + '.csv')
    $j = Get-FileSize $jsonl
    $c = Get-FileSize $csv
    $status = Read-JsonFile (Join-Path $StatePath 'status.json')
    $running = $false
    if ($status -and $status.PSObject.Properties['running']) { $running = [bool]$status.running }
    # v5: how SysWatch is running (background / terminal) and Auto-Start.
    $runMode = ''
    if ($status -and $status.PSObject.Properties['mode']) { $runMode = [string]$status.mode }
    # v6: verify the logger process is really alive.
    $ls = Get-LoggerState
    $resp = [ordered]@{
        viewer_version = $script:Version
        running        = $running
        run_mode       = $runMode
        auto_start_enabled = (Test-AutoStartEnabled)
        logger_running = $false
        logger_pid     = $null
        logger_stale_status = $false
        disk_guard     = $null
        metrics        = $null
        status         = $status
        latest_alert   = (Read-JsonFile (Join-Path $StatePath 'latest-alert.json'))
        today          = $today
        log_dir        = $LogPath
        state_dir      = $StatePath
        today_logs     = [ordered]@{
            jsonl_file  = $jsonl
            csv_file    = $csv
            jsonl_bytes = $j
            csv_bytes   = $c
            total_bytes = ($j + $c)
        }
        dates          = @(Get-LogDates)
    }
    $resp['running'] = [bool]$ls.running
    $resp['logger_running'] = [bool]$ls.running
    $resp['logger_pid'] = $ls.pid
    $resp['run_mode'] = [string]$ls.mode
    $resp['logger_stale_status'] = [bool]$ls.stale_status
    $resp['disk_guard'] = (Get-DiskGuardInfo)
    # v6.1: latest CPU / RAM / GPU / disk readings written by the logger.
    if ($status -and $status.PSObject.Properties['metrics']) { $resp['metrics'] = $status.metrics }
    # v6.2: SSD-optimization telemetry from the logger (csv_live_write, flush/status intervals).
    $resp['version'] = $script:Version
    $resp['csv_live_write'] = $false
    if ($status -and $status.PSObject.Properties['ssd_optimization']) { $resp['ssd_optimization'] = $status.ssd_optimization } else { $resp['ssd_optimization'] = $null }
    return $resp
}

# Last N lines of today's debug log (oldest first). Empty list if missing.
function Read-DebugTail {
    param([int]$Limit)
    $lines = New-Object System.Collections.ArrayList
    $file = Join-Path $LogPath ('syswatch-debug-' + (Get-Date).ToString('yyyy-MM-dd') + '.log')
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return ,@($lines.ToArray()) }
    try {
        $text = Read-SharedText $file
    } catch {
        return ,@($lines.ToArray())
    }
    $all = @($text -split "`n" | ForEach-Object { $_.TrimEnd("`r") } | Where-Object { $_.Trim() })
    $start = $all.Count - $Limit
    if ($start -lt 0) { $start = 0 }
    for ($i = $start; $i -lt $all.Count; $i++) { [void]$lines.Add([string]$all[$i]) }
    return ,@($lines.ToArray())
}

function Get-DebugResponse {
    param($Query)
    $limit = 100
    $parsedLimit = 0
    if ([int]::TryParse((Get-QueryValue $Query 'limit' '100'), [ref]$parsedLimit)) { $limit = $parsedLimit }
    if ($limit -lt 1) { $limit = 1 }
    if ($limit -gt 2000) { $limit = 2000 }

    $status = Read-JsonFile (Join-Path $StatePath 'status.json')
    $dbg = $null
    $running = $false
    if ($status) {
        if ($status.PSObject.Properties['debug']) { $dbg = $status.debug }
        if ($status.PSObject.Properties['running']) { $running = [bool]$status.running }
    }
    $file = Join-Path $LogPath ('syswatch-debug-' + (Get-Date).ToString('yyyy-MM-dd') + '.log')
    $tail = Read-DebugTail $limit
    return [ordered]@{
        status_debug    = $dbg
        syswatch_running = $running
        status_updated_at = $(if ($status -and $status.PSObject.Properties['updated_at']) { [string]$status.updated_at } else { '' })
        debug_log_file  = $file
        debug_log_bytes = (Get-FileSize $file)
        limit           = $limit
        debug_lines     = @($tail)
        generated_at    = ([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
    }
}

# =====================================================================
#  v6: LOGGER CONTROL, DISK-SPACE GUARD, TODAY'S ACTIVITY SUMMARY
# =====================================================================

$script:OnWindows = ($env:OS -eq 'Windows_NT')
$script:SummaryCache = @{}

function Get-Prop {
    param($Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    try {
        if ($Obj.PSObject.Properties[$Name]) { return $Obj.PSObject.Properties[$Name].Value }
    } catch { }
    return $null
}

# All running SysWatch LOGGER processes (powershell/pwsh running syswatch.ps1).
# Returns a list of @{ Pid; Mode }.
function Get-LoggerProcesses {
    $list = New-Object System.Collections.ArrayList
    try {
        if ($script:OnWindows) {
            $procs = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue)
            foreach ($p in $procs) {
                $cl = [string]$p.CommandLine
                if (-not $cl) { continue }
                if ($cl -notmatch '(?i)(^|[\\/"\s])syswatch\.ps1(["\s]|$)') { continue }
                if ($cl -match '(?i)viewer\.ps1') { continue }
                $mode = 'terminal'
                if ($cl -match '(?i)\s-Headless(\s|$)') { $mode = 'background' }
                [void]$list.Add([pscustomobject]@{ Pid = [int]$p.ProcessId; Mode = $mode; CommandLine = $cl })
            }
        } else {
            foreach ($d in @(Get-ChildItem -LiteralPath '/proc' -Directory -ErrorAction SilentlyContinue)) {
                $procId = 0
                if (-not [int]::TryParse($d.Name, [ref]$procId)) { continue }
                $cl = ''
                try { $cl = ([System.IO.File]::ReadAllText((Join-Path $d.FullName 'cmdline'))).Replace([string][char]0, ' ') } catch { continue }
                if ($cl -notmatch '(?i)(^|[\\/"\s])syswatch\.ps1(["\s]|$)') { continue }
                if ($cl -match '(?i)viewer\.ps1') { continue }
                if ($cl -notmatch '(?i)pwsh|powershell') { continue }
                $mode = 'terminal'
                if ($cl -match '(?i)\s-Headless(\s|$)') { $mode = 'background' }
                [void]$list.Add([pscustomobject]@{ Pid = $procId; Mode = $mode; CommandLine = $cl })
            }
        }
    } catch { }
    return $list
}

# Is this PID a live SysWatch logger? Returns the process entry or $null.
function Test-LoggerPid {
    param([int]$ProcId, $Known)
    if ($ProcId -le 0) { return $null }
    try {
        $alive = Get-Process -Id $ProcId -ErrorAction SilentlyContinue
        if (-not $alive) { return $null }
    } catch { return $null }
    $procs = $Known
    if ($null -eq $procs) { $procs = Get-LoggerProcesses }
    foreach ($p in $procs) { if ($p.Pid -eq $ProcId) { return $p } }
    return $null
}

# Decide if the logger is really running. Never reports a dead PID as running.
function Get-LoggerState {
    $status = Read-JsonFile (Join-Path $StatePath 'status.json')
    $procs = Get-LoggerProcesses
    $statusPid = 0
    $pv = Get-Prop $status 'pid'
    if ($null -ne $pv) { [void][int]::TryParse([string]$pv, [ref]$statusPid) }
    $claimed = [bool](Get-Prop $status 'running')
    $found = $null
    $verified = $false
    if ($statusPid -gt 0) {
        $found = Test-LoggerPid $statusPid $procs
        if ($found) { $verified = $true }
    }
    if (-not $found -and $procs.Count -gt 0 -and ($claimed -or $statusPid -le 0 -or -not $status)) {
        # status.json is missing/stale but a real SysWatch logger process exists.
        $found = $procs[0]
        $verified = $true
    }
    if (-not $found -and $procs.Count -gt 0 -and -not $claimed -and $statusPid -gt 0) {
        # status says stopped; only trust another live logger if it is a different PID
        # that started later (e.g. status.json belongs to an older, stopped run).
        foreach ($p in $procs) {
            if ($p.Pid -ne $statusPid) { $found = $p; $verified = $true; break }
        }
    }
    $running = [bool]$found
    $mode = 'stopped'
    $loggerPid = $null
    if ($running) {
        $loggerPid = [int]$found.Pid
        $m = [string](Get-Prop $status 'mode')
        if ($verified -and $statusPid -eq $loggerPid -and ($m -eq 'background' -or $m -eq 'terminal')) { $mode = $m }
        else { $mode = [string]$found.Mode }
    }
    $stale = $false
    if ($claimed -and -not $running) { $stale = $true }
    return [ordered]@{
        running = $running; pid = $loggerPid; mode = $mode; stale_status = $stale
        count = $procs.Count; status = $status
    }
}

function Get-PowerShellExeForLogger {
    if ($script:OnWindows) {
        $winPs = 'C:\WINDOWS\System32\WindowsPowerShell\v1.0\powershell.exe'
        if ($env:SystemRoot) {
            $alt = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            if (Test-Path -LiteralPath $alt -PathType Leaf) { return $alt }
        }
        if (Test-Path -LiteralPath $winPs -PathType Leaf) { return $winPs }
        $inHome = Join-Path $PSHOME 'powershell.exe'
        if (Test-Path -LiteralPath $inHome -PathType Leaf) { return $inHome }
    }
    try {
        $self = (Get-Process -Id $PID -ErrorAction Stop).Path
        if ($self) { return $self }
    } catch { }
    $cmd = Get-Command pwsh -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return 'pwsh'
}

function Start-LoggerFromDashboard {
    $st = Get-LoggerState
    if ($st.running) {
        return [ordered]@{ ok = $true; already_running = $true; started = $false; pid = $st.pid; run_mode = $st.mode
                           message = 'The live logger is already running.' }
    }
    $logger = Join-Path $scriptDir 'syswatch.ps1'
    if (-not (Test-Path -LiteralPath $logger -PathType Leaf)) {
        return [ordered]@{ ok = $false; error = 'syswatch.ps1 was not found next to viewer.ps1.' }
    }
    $flag = Join-Path $StatePath 'stop-background.flag'
    Remove-Item -LiteralPath $flag -Force -ErrorAction SilentlyContinue
    $exe = Get-PowerShellExeForLogger
    $loggerArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $logger + '" -Headless -LogDir "' + $LogPath + '" -StateDir "' + $StatePath + '"'
    if ($script:OnWindows) { $loggerArgs = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $logger + '" -Headless -LogDir "' + $LogPath + '" -StateDir "' + $StatePath + '"' }
    try {
        if ($script:OnWindows) {
            [void](Start-Process -FilePath $exe -ArgumentList $loggerArgs -WorkingDirectory $scriptDir -WindowStyle Hidden -ErrorAction Stop)
        } else {
            [void](Start-Process -FilePath $exe -ArgumentList $loggerArgs -WorkingDirectory $scriptDir -ErrorAction Stop)
        }
    } catch {
        return [ordered]@{ ok = $false; error = ('Could not start the logger: ' + $_.Exception.Message) }
    }
    # Wait up to ~3 s (plus a little) for the new logger to show up.
    $deadline = (Get-Date).AddSeconds(6)
    $st2 = Get-LoggerState
    while (-not $st2.running -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 250
        $st2 = Get-LoggerState
    }
    if ($st2.running) {
        return [ordered]@{ ok = $true; started = $true; already_running = $false; pid = $st2.pid; run_mode = $st2.mode
                           message = 'Live logger started in the background.' }
    }
    return [ordered]@{ ok = $false; started = $false; error = 'The logger was launched but has not reported that it is running yet. Wait a few seconds and refresh.' }
}

function Set-StatusFileStopped {
    $file = Join-Path $StatePath 'status.json'
    try {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return }
        $text = Read-SharedText $file
        if (-not $text) { return }
        $new = [regex]::Replace($text, '"running"(\s*:\s*)true', '"running"${1}false', 1)
        if ($new -ne $text) {
            $tmp = $file + '.viewer.tmp'
            [System.IO.File]::WriteAllText($tmp, $new, $Utf8)
            if ($script:OnWindows) {
                [System.IO.File]::Replace($tmp, $file, [NullString]::Value)
            } else {
                [System.IO.File]::Delete($file)
                [System.IO.File]::Move($tmp, $file)
            }
        }
    } catch {
        try { Remove-Item -LiteralPath ($file + '.viewer.tmp') -Force -ErrorAction SilentlyContinue } catch { }
    }
}

function Stop-LoggerFromDashboard {
    $st = Get-LoggerState
    $flag = Join-Path $StatePath 'stop-background.flag'
    if (-not $st.running) {
        Remove-Item -LiteralPath $flag -Force -ErrorAction SilentlyContinue
        if ($st.stale_status) { Set-StatusFileStopped }
        return [ordered]@{ ok = $true; stopped = $true; already_stopped = $true; message = 'The live logger was already stopped.' }
    }
    if (-not (Test-Path -LiteralPath $StatePath -PathType Container)) {
        New-Item -ItemType Directory -Path $StatePath -Force | Out-Null
    }
    # Ask every SysWatch logger to stop cleanly (they check this file every loop).
    [System.IO.File]::WriteAllText($flag, 'stop from dashboard ' + (Get-Date).ToString('s'))
    $targets = @(Get-LoggerProcesses | ForEach-Object { $_.Pid })
    $deadline = (Get-Date).AddSeconds(8)
    $left = @(Get-LoggerProcesses | ForEach-Object { $_ })
    while ($left.Count -gt 0 -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 250
        $left = @(Get-LoggerProcesses | ForEach-Object { $_ })
    }
    $forced = @()
    if ($left.Count -gt 0) {
        # Safe fallback: only end processes that are verified SysWatch loggers.
        foreach ($p in $left) {
            $check = Test-LoggerPid $p.Pid $null
            if ($check -and $targets -contains $p.Pid) {
                try { Stop-Process -Id $p.Pid -Force -ErrorAction Stop; $forced += $p.Pid } catch { }
            }
        }
        Start-Sleep -Milliseconds 500
        $left = @(Get-LoggerProcesses | ForEach-Object { $_ })
    }
    if ($left.Count -eq 0) {
        Remove-Item -LiteralPath $flag -Force -ErrorAction SilentlyContinue
        Set-StatusFileStopped
        $msg = 'Live logger stopped.'
        if ($forced.Count -gt 0) { $msg = 'Live logger stopped (it did not answer the polite stop request, so it was ended).' }
        return [ordered]@{ ok = $true; stopped = $true; already_stopped = $false; forced_pids = @($forced); message = $msg }
    }
    return [ordered]@{ ok = $false; stopped = $false; error = 'The logger did not stop yet. Wait a few seconds and try again.' }
}

# ---------------- Disk-Space Guard ----------------
function Get-GuardSettings {
    $days = 14
    $max = 250
    $lastCount = 0
    $lastBytes = [long]0
    $g = Read-JsonFile (Join-Path $StatePath 'disk-guard.json')
    if ($g) {
        $v = 0
        if ([int]::TryParse([string](Get-Prop $g 'retention_days'), [ref]$v) -and $v -ge 1) { $days = $v }
        $v = 0
        if ([int]::TryParse([string](Get-Prop $g 'max_mb'), [ref]$v) -and $v -ge 1) { $max = $v }
        $v = 0
        if ([int]::TryParse([string](Get-Prop $g 'last_pruned_count'), [ref]$v)) { $lastCount = $v }
        $lv = [long]0
        if ([long]::TryParse([string](Get-Prop $g 'last_pruned_bytes'), [ref]$lv)) { $lastBytes = $lv }
    }
    if ($RetentionDays -gt 0) { $days = $RetentionDays }
    if ($MaxLogSizeMB -gt 0) { $max = $MaxLogSizeMB }
    return [ordered]@{ days = $days; max = $max; last_count = $lastCount; last_bytes = $lastBytes }
}

function Get-SysWatchLogFiles {
    param([string]$Dir)
    $list = New-Object System.Collections.ArrayList
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return ,$list }
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -File -ErrorAction SilentlyContinue)) {
        $m = [regex]::Match($f.Name, '^syswatch-(debug-)?(\d{4}-\d{2}-\d{2})\.(jsonl|csv|log)$')
        if (-not $m.Success) { continue }
        $d = [datetime]::MinValue
        $ok = [datetime]::TryParseExact($m.Groups[2].Value, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture,
                                        [System.Globalization.DateTimeStyles]::None, [ref]$d)
        if (-not $ok) { continue }
        [void]$list.Add([pscustomobject]@{ FullName = $f.FullName; Name = $f.Name; Date = $m.Groups[2].Value; Length = [long]$f.Length })
    }
    return $list
}

function Get-DiskGuardInfo {
    $set = Get-GuardSettings
    $used = [long]0
    $count = 0
    $dates = @{}
    foreach ($f in (Get-SysWatchLogFiles $LogPath)) { $used += $f.Length; $count++; $dates[$f.Date] = $true }
    $sorted = @($dates.Keys | Sort-Object)
    $oldest = ''
    $newest = ''
    if ($sorted.Count -gt 0) { $oldest = [string]$sorted[0]; $newest = [string]$sorted[$sorted.Count - 1] }
    $cap = [double]$set.max * 1MB
    $pct = 0.0
    if ($cap -gt 0) { $pct = [math]::Round(100.0 * $used / $cap, 1) }
    $st = 'ok'
    if ($pct -ge 90) { $st = 'high' } elseif ($pct -ge 70) { $st = 'warn' }
    return [ordered]@{
        retention_days    = $set.days
        max_mb            = $set.max
        used_bytes        = $used
        used_mb           = [math]::Round($used / 1MB, 2)
        pct_used          = $pct
        file_count        = $count
        oldest_date       = $oldest
        newest_date       = $newest
        status            = $st
        last_pruned_count = $set.last_count
        last_pruned_bytes = $set.last_bytes
    }
}

# Same safe retention pass as syswatch.ps1. Never deletes today's active logs.
function Invoke-LogRetention {
    param([string]$Reason = 'dashboard')
    $set = Get-GuardSettings
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $cutoff = (Get-Date).Date.AddDays(-$set.days).ToString('yyyy-MM-dd')
    $deleted = New-Object System.Collections.ArrayList
    $deletedBytes = [long]0
    $before = [long]0
    $files = Get-SysWatchLogFiles $LogPath
    foreach ($f in $files) { $before += $f.Length }
    $sorted = @($files | Sort-Object -Property Date, Name)
    $kept = New-Object System.Collections.ArrayList
    foreach ($f in $sorted) {
        if ($f.Date -lt $cutoff -and $f.Date -ne $today) {
            try {
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                [void]$deleted.Add([ordered]@{ name = $f.Name; bytes = $f.Length; reason = 'older than ' + $set.days + ' days' })
                $deletedBytes += $f.Length
                continue
            } catch { }
        }
        [void]$kept.Add($f)
    }
    $total = [long]0
    foreach ($f in $kept) { $total += $f.Length }
    $cap = [long]$set.max * 1MB
    foreach ($f in $kept) {
        if ($total -le $cap) { break }
        if ($f.Date -eq $today) { continue }
        try {
            Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
            [void]$deleted.Add([ordered]@{ name = $f.Name; bytes = $f.Length; reason = 'over the ' + $set.max + ' MB limit' })
            $deletedBytes += $f.Length
            $total -= $f.Length
        } catch { }
    }
    try {
        if (-not (Test-Path -LiteralPath $StatePath -PathType Container)) { New-Item -ItemType Directory -Path $StatePath -Force | Out-Null }
        $o = [ordered]@{
            retention_days = $set.days; max_mb = $set.max
            last_pruned_count = $deleted.Count; last_pruned_bytes = $deletedBytes
            last_pruned_at = ([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
        }
        [System.IO.File]::WriteAllText((Join-Path $StatePath 'disk-guard.json'), ((ConvertTo-Json -InputObject $o -Depth 3) + [char]10), $Utf8)
    } catch { }
    $after = Get-DiskGuardInfo
    $msg = ''
    if ($deleted.Count -eq 0) {
        $oldExist = $false
        foreach ($f in $kept) { if ($f.Date -ne $today) { $oldExist = $true } }
        if (-not $oldExist) { $msg = "All clean - no old logs needed removal. Only today's active logs are here, and those are never deleted." }
        else { $msg = 'All clean - the older logs are within the ' + $set.days + '-day and ' + $set.max + ' MB limits.' }
    } else {
        $msg = 'Cleaned up ' + $deleted.Count + ' old log file(s), freeing ' + [math]::Round($deletedBytes / 1MB, 2) + " MB. Today's logs were not touched."
    }
    return [ordered]@{
        ok = $true
        deleted = @($deleted.ToArray())
        deleted_count = $deleted.Count
        deleted_bytes = $deletedBytes
        before_bytes = $before
        message = $msg
        disk_guard = $after
    }
}

# ---------------- Today's Activity Summary ----------------

# v6: fast summary scanner (compiled once; PowerShell 5.1 and 7+ both include the C# compiler).
$script:FastScanReady = $false
try {
    if (-not ('SysWatchSummaryScan' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;

public class SysWatchSummaryScan {
    public long Total, Critical, Warning, EvtErrors, StartupAdds;
    public Dictionary<string, long> ByCat = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
    public Dictionary<string, long> Apps = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
    public Dictionary<string, long> Folders = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);

    static string Field(string line, string name, ref int from) {
        string key = "\"" + name + "\"";
        int i = from > 0 && from < line.Length ? line.IndexOf(key, from, StringComparison.Ordinal) : -1;
        if (i < 0) i = line.IndexOf(key, StringComparison.Ordinal);
        if (i < 0) return null;
        int p = i + key.Length;
        while (p < line.Length && (line[p] == ' ' || line[p] == ':')) p++;
        if (p >= line.Length || line[p] != '"') { from = Math.Min(p, line.Length - 1); return ""; }
        int start = p + 1;
        int j = start;
        while (j < line.Length) {
            char c = line[j];
            if (c == '\\') { j += 2; continue; }
            if (c == '"') break;
            j++;
        }
        if (j > line.Length) j = line.Length;
        from = j;
        string v = line.Substring(start, j - start);
        if (v.IndexOf('\\') >= 0) v = v.Replace("\\\\", "\\").Replace("\\\"", "\"");
        return v;
    }

    static void Bump(Dictionary<string, long> d, string k) {
        if (string.IsNullOrEmpty(k)) return;
        long n;
        d.TryGetValue(k, out n);
        d[k] = n + 1;
    }

    static string Parent(string path) {
        if (string.IsNullOrEmpty(path)) return "";
        string p = path.TrimEnd('\\', '/');
        int k = p.LastIndexOfAny(new char[] { '\\', '/' });
        if (k <= 0) return p;
        string parent = p.Substring(0, k);
        if (parent.EndsWith(":")) parent += "\\";
        return parent;
    }

    static string[] SplitDoubleSpace(string s) {
        var parts = new List<string>();
        int i = 0;
        while (i < s.Length) {
            while (i < s.Length && char.IsWhiteSpace(s[i])) i++;
            if (i >= s.Length) break;
            int start = i;
            while (i < s.Length) {
                if (char.IsWhiteSpace(s[i]) && i + 1 < s.Length && char.IsWhiteSpace(s[i + 1])) break;
                i++;
            }
            parts.Add(s.Substring(start, i - start).Trim());
        }
        return parts.ToArray();
    }

    public static SysWatchSummaryScan Scan(string file) {
        var r = new SysWatchSummaryScan();
        using (var fs = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 65536))
        using (var sr = new StreamReader(fs, Encoding.UTF8, true, 65536)) {
            string line;
            while ((line = sr.ReadLine()) != null) {
                if (line.Length < 10) continue;
                int pos = 30;
                string cat = Field(line, "category", ref pos);
                if (string.IsNullOrEmpty(cat)) continue;
                cat = cat.ToUpperInvariant();
                r.Total++;
                Bump(r.ByCat, cat);
                string act = Field(line, "action", ref pos); if (act == null) act = "";
                act = act.ToUpperInvariant();
                string sev = Field(line, "severity", ref pos); if (sev == null) sev = "";
                sev = sev.ToLowerInvariant();
                if (sev == "critical") r.Critical++;
                else if (sev == "warning") r.Warning++;
                if (cat == "EVT" && (sev == "error" || sev == "critical" || act == "ERROR" || act == "CRITICAL")) r.EvtErrors++;
                if (cat == "REG" && sev == "critical") r.StartupAdds++;
                if (cat == "PROC" || cat == "NET" || cat == "EVT" || cat == "FILE") {
                    string detail = Field(line, "detail", ref pos); if (detail == null) detail = "";
                    if (cat == "FILE") {
                        string path = detail;
                        int arrow = path.IndexOf(" -> ", StringComparison.Ordinal);
                        if (arrow >= 0) path = path.Substring(arrow + 4);
                        Bump(r.Folders, Parent(path.Trim()));
                    } else {
                        string app = "";
                        if (cat == "PROC") {
                            int k = detail.IndexOf(" (PID ", StringComparison.Ordinal);
                            app = k >= 0 ? detail.Substring(0, k) : detail;
                        } else {
                            string[] parts = SplitDoubleSpace(detail);
                            if (cat == "EVT" && parts.Length >= 2) app = parts[1];
                            else if (parts.Length >= 1) app = parts[0];
                        }
                        app = app.Trim();
                        if (app.Length > 60) app = app.Substring(0, 60);
                        Bump(r.Apps, app);
                    }
                }
            }
        }
        return r;
    }
}
'@ -ErrorAction Stop
    }
    $script:FastScanReady = [bool]('SysWatchSummaryScan' -as [type])
} catch {
    $script:FastScanReady = $false
}

function Get-JsonStringField {
    param([string]$Line, [string]$Field)
    $m = [regex]::Match($Line, '"' + $Field + '"\s*:\s*"((?:[^"\\]|\\.)*)"')
    if (-not $m.Success) { return '' }
    $v = $m.Groups[1].Value
    if ($v.IndexOf('\') -ge 0) { $v = $v.Replace('\\', '\').Replace('\"', '"') }
    return $v
}

# Fast field reader: finds "field":" and returns the raw text up to the closing quote.
# SysWatch writes fields in a fixed order, so a start hint keeps this quick.
function Get-FastField {
    param([string]$Line, [string]$Needle, [int]$From = 0)
    # Needle is the field name, e.g. category. Accepts "category":"v" and "category": "v".
    if ($From -lt 0 -or $From -ge $Line.Length) { $From = 0 }
    $key = '"' + $Needle + '"'
    $i = $Line.IndexOf($key, $From, [System.StringComparison]::Ordinal)
    if ($i -lt 0 -and $From -gt 0) { $i = $Line.IndexOf($key, [System.StringComparison]::Ordinal) }
    if ($i -lt 0) { return $null }
    $p = $i + $key.Length
    while ($p -lt $Line.Length -and ($Line[$p] -eq ' ' -or $Line[$p] -eq ':')) { $p++ }
    if ($p -ge $Line.Length -or $Line[$p] -ne '"') {
        # Not a string value (or malformed): report position only.
        return ,@($p, '')
    }
    $p++
    $start = $p
    $j = $start
    while ($j -lt $Line.Length) {
        $c = $Line[$j]
        if ($c -eq '\') { $j += 2; continue }
        if ($c -eq '"') { break }
        $j++
    }
    if ($j -gt $Line.Length) { $j = $Line.Length }
    return ,@(($j), $Line.Substring($start, $j - $start))
}

function Get-ParentFolder {
    param([string]$Path)
    if (-not $Path) { return '' }
    $p = $Path.TrimEnd('\', '/')
    $k = $p.LastIndexOfAny([char[]]@('\', '/'))
    if ($k -le 0) { return $p }
    $parent = $p.Substring(0, $k)
    if ($parent.EndsWith(':')) { $parent = $parent + '\' }
    return $parent
}

function Get-TopCounts {
    param($Table, [int]$Top = 5)
    $out = New-Object System.Collections.ArrayList
    $items = @($Table.GetEnumerator() | Sort-Object -Property @{ Expression = 'Value'; Descending = $true }, @{ Expression = 'Key'; Descending = $false } | Select-Object -First $Top)
    foreach ($i in $items) { [void]$out.Add([ordered]@{ name = [string]$i.Key; count = [int]$i.Value }) }
    return ,@($out.ToArray())
}

function Add-Count {
    param($Table, [string]$Key)
    if (-not $Key) { return }
    if ($Table.ContainsKey($Key)) { $Table[$Key] = $Table[$Key] + 1 } else { $Table[$Key] = 1 }
}

function Get-SummaryResponse {
    param($Query)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $date = Get-QueryValue $Query 'date' $today
    if (-not $date -or $date -notmatch '^\d{4}-\d{2}-\d{2}$') { $date = $today }
    $file = Join-Path $LogPath ('syswatch-' + $date + '.jsonl')
    $len = [long]0
    $ticks = [long]0
    $exists = Test-Path -LiteralPath $file -PathType Leaf
    if ($exists) {
        try { $fi = New-Object System.IO.FileInfo $file; $len = $fi.Length; $ticks = $fi.LastWriteTimeUtc.Ticks } catch { }
    }
    $key = $date + '|' + $len + '|' + $ticks
    if ($script:SummaryCache.ContainsKey($key)) {
        $cached = $script:SummaryCache[$key]
        $copy = [ordered]@{}
        foreach ($k in $cached.Keys) { $copy[$k] = $cached[$k] }
        $copy['cached'] = $true
        $copy['scan_ms'] = [math]::Round($sw.Elapsed.TotalMilliseconds, 1)
        return $copy
    }

    $total = 0; $critical = 0; $warning = 0; $evtErrors = 0; $startupAdds = 0
    $byCat = [ordered]@{ FILE = 0; PROC = 0; NET = 0; SVC = 0; REG = 0; EVT = 0 }
    $apps = New-Object 'System.Collections.Generic.Dictionary[string,int]' ([System.StringComparer]::OrdinalIgnoreCase)
    $folders = New-Object 'System.Collections.Generic.Dictionary[string,int]' ([System.StringComparer]::OrdinalIgnoreCase)
    $nCat = 'category'
    $nAct = 'action'
    $nSev = 'severity'
    $nDet = 'detail'
    $fast = $null
    if ($exists -and $script:FastScanReady) {
        try { $fast = [SysWatchSummaryScan]::Scan($file) } catch { $fast = $null }
    }
    if ($null -ne $fast) {
        $total = [int]$fast.Total; $critical = [int]$fast.Critical; $warning = [int]$fast.Warning
        $evtErrors = [int]$fast.EvtErrors; $startupAdds = [int]$fast.StartupAdds
        foreach ($k in @($byCat.Keys)) { if ($fast.ByCat.ContainsKey($k)) { $byCat[$k] = [int]$fast.ByCat[$k] } }
        foreach ($kv in $fast.Apps.GetEnumerator()) { $apps[$kv.Key] = [int]$kv.Value }
        foreach ($kv in $fast.Folders.GetEnumerator()) { $folders[$kv.Key] = [int]$kv.Value }
    } elseif ($exists) {
        $fs = $null; $sr = $null
        try {
            $fs = New-Object System.IO.FileStream($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read,
                  ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete), 65536)
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true, 65536)
            while ($null -ne ($line = $sr.ReadLine())) {
                if ($line.Length -lt 10) { continue }
                $r = Get-FastField $line $nCat 30
                if ($null -eq $r) { continue }
                $cat = ([string]$r[1]).ToUpperInvariant()
                if (-not $cat) { continue }
                $pos = [int]$r[0]
                $total++
                if ($byCat.Contains($cat)) { $byCat[$cat] = $byCat[$cat] + 1 }
                $act = ''
                $r = Get-FastField $line $nAct $pos
                if ($null -ne $r) { $act = ([string]$r[1]).ToUpperInvariant(); $pos = [int]$r[0] }
                $sev = ''
                $r = Get-FastField $line $nSev $pos
                if ($null -ne $r) { $sev = ([string]$r[1]).ToLowerInvariant(); $pos = [int]$r[0] }
                if ($sev -eq 'critical') { $critical++ }
                elseif ($sev -eq 'warning') { $warning++ }
                if ($cat -eq 'EVT' -and ($sev -eq 'error' -or $sev -eq 'critical' -or $act -eq 'ERROR' -or $act -eq 'CRITICAL')) { $evtErrors++ }
                if ($cat -eq 'REG' -and $sev -eq 'critical') { $startupAdds++ }
                if ($cat -eq 'PROC' -or $cat -eq 'NET' -or $cat -eq 'EVT' -or $cat -eq 'FILE') {
                    $detail = ''
                    $r = Get-FastField $line $nDet $pos
                    if ($null -ne $r) { $detail = [string]$r[1] }
                    if ($detail.IndexOf('\') -ge 0) { $detail = $detail.Replace('\\', '\').Replace('\"', '"') }
                    if ($cat -eq 'FILE') {
                        $path = $detail
                        $arrow = $path.IndexOf(' -> ', [System.StringComparison]::Ordinal)
                        if ($arrow -ge 0) { $path = $path.Substring($arrow + 4) }
                        Add-Count $folders (Get-ParentFolder $path.Trim())
                    } else {
                        $app = ''
                        if ($cat -eq 'PROC') {
                            $k = $detail.IndexOf(' (PID ', [System.StringComparison]::Ordinal)
                            if ($k -ge 0) { $app = $detail.Substring(0, $k) } else { $app = $detail }
                        } else {
                            $parts = [regex]::Split($detail.Trim(), '\s{2,}')
                            if ($cat -eq 'EVT' -and $parts.Count -ge 2) { $app = $parts[1] }
                            elseif ($parts.Count -ge 1) { $app = $parts[0] }
                        }
                        $app = $app.Trim()
                        if ($app.Length -gt 60) { $app = $app.Substring(0, 60) }
                        Add-Count $apps $app
                    }
                }
            }
        } catch {
        } finally {
            if ($sr) { $sr.Dispose() } elseif ($fs) { $fs.Dispose() }
        }
        }

    $topApps = Get-TopCounts $apps 5
    $topFolders = Get-TopCounts $folders 5
    $level = 'green'; $label = 'All Quiet'; $why = ''
    $dayWord = 'today'
    if ($date -ne $today) { $dayWord = 'on ' + $date }
    if ($critical -gt 0) {
        $level = 'red'; $label = 'Action Needed'
        if ($startupAdds -gt 0) {
            $why = [string]$critical + ' critical alert(s) ' + $dayWord + ', including ' + $startupAdds + ' new or changed Windows startup entry(ies) - check that you recognize them.'
        } else {
            $why = [string]$critical + ' critical alert(s) ' + $dayWord + ' - open ALERTS ONLY to see what happened.'
        }
    } elseif ($warning -ge 5 -or $evtErrors -ge 3) {
        $level = 'amber'; $label = 'Worth a Look'
        if ($evtErrors -ge 3) { $why = 'Windows recorded ' + $evtErrors + ' error events ' + $dayWord + ', which is worth a quick look.' }
        else { $why = [string]$warning + ' warnings were logged ' + $dayWord + ', which is worth a quick look.' }
    } else {
        if ($total -eq 0) { $why = 'Nothing has been logged ' + $dayWord + ' yet.' }
        else { $why = 'No critical alerts and only ' + $warning + ' warning(s) ' + $dayWord + ' - normal activity.' }
    }
    $headline = $total.ToString('N0') + ' events ' + $dayWord
    if ($topApps.Count -gt 0) { $headline += ', most active app: ' + $topApps[0].name }
    if ($topFolders.Count -gt 0) { $headline += ', busiest folder: ' + $topFolders[0].name }
    $headline += '. ' + $critical + ' critical, ' + $warning + ' warnings.'

    $result = [ordered]@{
        date = $date
        today = $today
        log_file = $file
        log_exists = [bool]$exists
        log_bytes = $len
        total_events = $total
        critical_count = $critical
        warning_count = $warning
        evt_error_count = $evtErrors
        startup_alert_count = $startupAdds
        by_category = $byCat
        top_apps = @($topApps)
        busiest_folders = @($topFolders)
        health = [ordered]@{ level = $level; label = $label; explanation = $why }
        headline = $headline
        cached = $false
    }
    if ($script:SummaryCache.Count -gt 20) { $script:SummaryCache.Clear() }
    $script:SummaryCache[$key] = $result
    $copy = [ordered]@{}
    foreach ($k in $result.Keys) { $copy[$k] = $result[$k] }
    $copy['scan_ms'] = [math]::Round($sw.Elapsed.TotalMilliseconds, 1)
    return $copy
}


# =====================================================================
#  v6.1: NEEDS ATTENTION FEED + DIAGNOSTIC BUNDLE
# =====================================================================

# Read the last N lines of a text file by reading only its tail (fast on big logs).
function Read-TailLinesFast {
    param([string]$File, [int]$MaxLines, [int]$MaxBytes = 8388608)
    $result = New-Object System.Collections.ArrayList
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return ,@($result.ToArray()) }
    $fs = $null
    try {
        $fs = New-Object System.IO.FileStream($File, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read,
              ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
        $len = $fs.Length
        $take = [long]$MaxBytes
        if ($take -gt $len) { $take = $len }
        $startPos = $len - $take
        [void]$fs.Seek($startPos, [System.IO.SeekOrigin]::Begin)
        $buf = New-Object byte[] ([int]$take)
        $read = 0
        while ($read -lt $take) {
            $n = $fs.Read($buf, $read, [int]($take - $read))
            if ($n -le 0) { break }
            $read += $n
        }
        $text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $read)
        $lines = @($text -split "\n")
        # If we started mid-file, the first piece may be a partial line: drop it.
        $first = 0
        if ($startPos -gt 0) { $first = 1 }
        $clean = New-Object System.Collections.ArrayList
        for ($i = $first; $i -lt $lines.Count; $i++) {
            $l = ([string]$lines[$i]).TrimEnd([char]13)
            if ($l.Trim()) { [void]$clean.Add($l) }
        }
        $from = $clean.Count - $MaxLines
        if ($from -lt 0) { $from = 0 }
        for ($i = $from; $i -lt $clean.Count; $i++) { [void]$result.Add([string]$clean[$i]) }
    } catch {
    } finally {
        if ($fs) { $fs.Dispose() }
    }
    return $result.ToArray()
}

# Does this event deserve attention?
#   severity critical / warning, category SYS, Windows Event Log errors,
#   or the v6.1 repeated-error summary (action REPEAT).
function Test-NeedsAttention {
    param($Category, $Action, $Severity)
    $c = ([string]$Category).ToUpperInvariant()
    $a = ([string]$Action).ToUpperInvariant()
    $s = ([string]$Severity).ToLowerInvariant()
    if ($s -eq 'critical' -or $s -eq 'warning') { return $true }
    if ($c -eq 'SYS') { return $true }
    if ($c -eq 'EVT' -and ($s -eq 'error' -or $a -eq 'ERROR' -or $a -eq 'CRIT' -or $a -eq 'CRITICAL' -or $a -eq 'REPEAT')) { return $true }
    return $false
}


# v6.1: compiled scanner for the Needs Attention feed (fast on large daily logs).
$script:NeedsScanReady = $false
try {
    if (-not ('SysWatchNeedsScan' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;

public class SysWatchNeedsScan {
    public long Total, Alerts, Critical;
    public Dictionary<string, long> ByCat = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
    public List<string> Matched = new List<string>();

    static string Field(string line, string name) {
        string key = "\"" + name + "\"";
        int i = line.IndexOf(key, StringComparison.Ordinal);
        if (i < 0) return "";
        int p = i + key.Length;
        while (p < line.Length && (line[p] == ' ' || line[p] == ':')) p++;
        if (p >= line.Length || line[p] != '"') return "";
        int start = p + 1;
        int j = start;
        while (j < line.Length) {
            char c = line[j];
            if (c == '\\') { j += 2; continue; }
            if (c == '"') break;
            j++;
        }
        if (j > line.Length) j = line.Length;
        return line.Substring(start, j - start);
    }

    public static SysWatchNeedsScan Scan(string file, string query) {
        var r = new SysWatchNeedsScan();
        string q = string.IsNullOrEmpty(query) ? null : query.ToLowerInvariant();
        using (var fs = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 65536))
        using (var sr = new StreamReader(fs, Encoding.UTF8, true, 65536)) {
            string line;
            while ((line = sr.ReadLine()) != null) {
                if (line.Length < 10) continue;
                string cat = Field(line, "category");
                if (cat.Length == 0) continue;
                string c = cat.ToUpperInvariant();
                r.Total++;
                long n;
                r.ByCat.TryGetValue(c, out n);
                r.ByCat[c] = n + 1;
                string act = Field(line, "action").ToUpperInvariant();
                string sev = Field(line, "severity").ToLowerInvariant();
                if (c == "REG" || c == "EVT") {
                    r.Alerts++;
                    if (sev == "critical" || sev == "error") r.Critical++;
                }
                bool need = sev == "critical" || sev == "warning" || c == "SYS";
                if (!need && c == "EVT" && (sev == "error" || act == "ERROR" || act == "CRIT" || act == "CRITICAL" || act == "REPEAT")) need = true;
                if (!need) continue;
                if (q != null && line.ToLowerInvariant().IndexOf(q, StringComparison.Ordinal) < 0) continue;
                r.Matched.Add(line);
            }
        }
        return r;
    }
}
'@ -ErrorAction Stop
    }
    $script:NeedsScanReady = [bool]('SysWatchNeedsScan' -as [type])
} catch {
    $script:NeedsScanReady = $false
}

function Add-NeedsAttentionSlow {
    param([string]$File, [string]$Q, $Items, $Counts, [ref]$Critical)
    $file = $File; $q = $Q; $items = $Items; $counts = $Counts; $critical = 0
        $fs = $null
        $sr = $null
        try {
            $fs = New-Object System.IO.FileStream($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read,
                  ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete), 65536)
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true, 65536)
            while ($null -ne ($line = $sr.ReadLine())) {
                if ($line.Length -lt 10) { continue }
                $cat = Get-JsonStringField $line 'category'
                if ($null -eq $cat -or $cat -eq '') { continue }
                $c = $cat.ToUpperInvariant()
                $counts['ALL'] = $counts['ALL'] + 1
                if ($counts.Contains($c)) { $counts[$c] = $counts[$c] + 1 }
                $act = [string](Get-JsonStringField $line 'action')
                $sev = [string](Get-JsonStringField $line 'severity')
                if ($c -eq 'REG' -or $c -eq 'EVT') {
                    $counts['ALERTS'] = $counts['ALERTS'] + 1
                    $sl = $sev.ToLowerInvariant()
                    if ($sl -eq 'critical' -or $sl -eq 'error') { $critical++ }
                }
                if (-not (Test-NeedsAttention $c $act $sev)) { continue }
                if ($q -and -not $line.ToLowerInvariant().Contains($q)) { continue }
                [void]$items.Add($line)
            }
        } catch {
        } finally {
            if ($sr) { $sr.Dispose() } elseif ($fs) { $fs.Dispose() }
        }
        $Critical.Value = $critical
}

# Scan one day's log once (streaming) and return the Needs Attention events,
# newest first, plus counts by category.
function Get-NeedsAttentionDay {
    param([string]$Date, [string]$QueryText, [int]$Limit)
    $file = Join-Path $LogPath ('syswatch-' + $Date + '.jsonl')
    $items = New-Object System.Collections.ArrayList
    $counts = [ordered]@{ ALL = 0; FILE = 0; PROC = 0; NET = 0; SVC = 0; REG = 0; EVT = 0; SYS = 0; ALERTS = 0 }
    $critical = 0
    $q = ''
    if ($QueryText) { $q = $QueryText.ToLowerInvariant() }
    if ((Test-Path -LiteralPath $file -PathType Leaf) -and $script:NeedsScanReady) {
        try {
            $scan = [SysWatchNeedsScan]::Scan($file, $q)
            $counts['ALL'] = [long]$scan.Total
            foreach ($k in @($scan.ByCat.Keys)) {
                $ku = ([string]$k).ToUpperInvariant()
                if ($counts.Contains($ku)) { $counts[$ku] = [long]$scan.ByCat[$k] }
            }
            $counts['ALERTS'] = [long]$scan.Alerts
            $critical = [long]$scan.Critical
            foreach ($ln in $scan.Matched) { [void]$items.Add([string]$ln) }
        } catch {
            Add-NeedsAttentionSlow $file $q $items $counts ([ref]$critical)
        }
    } elseif (Test-Path -LiteralPath $file -PathType Leaf) {
        Add-NeedsAttentionSlow $file $q $items $counts ([ref]$critical)
    }
    $events = New-Object System.Collections.ArrayList
    $from = $items.Count - $Limit
    if ($from -lt 0) { $from = 0 }
    for ($i = $items.Count - 1; $i -ge $from; $i--) {
        try {
            $e = ([string]$items[$i]) | ConvertFrom-Json
            if ($e) { [void]$events.Add($e) }
        } catch { }
    }
    return [ordered]@{ events = $events; matching = $items.Count; counts = $counts; critical = $critical }
}

function Get-NeedsAttentionResponse {
    param($Query)
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $date = Get-QueryValue $Query 'date' $today
    if (-not $date -or $date -notmatch '^\d{4}-\d{2}-\d{2}$') { $date = $today }
    $limit = 300
    $parsedLimit = 0
    if ([int]::TryParse((Get-QueryValue $Query 'limit' '300'), [ref]$parsedLimit)) { $limit = $parsedLimit }
    if ($limit -lt 1) { $limit = 1 }
    if ($limit -gt 5000) { $limit = 5000 }
    $q = (Get-QueryValue $Query 'q' '').Trim()
    $r = Get-NeedsAttentionDay $date $q $limit
    $events = @($r.events.ToArray())
    return [ordered]@{
        date             = $date
        today            = $today
        dates            = @(Get-LogDates)
        category         = 'NEEDS'
        needs_attention  = $true
        query            = $q
        limit            = $limit
        total_day        = $r.counts['ALL']
        total_matching   = $r.matching
        needs_attention_count = $r.matching
        returned         = $events.Count
        counts           = $r.counts
        critical_count   = $r.critical
        events           = $events
        generated_at     = ([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
    }
}

function Add-ZipTextEntry {
    param($Zip, [string]$Name, [string]$Text)
    $entry = $Zip.CreateEntry($Name, [System.IO.Compression.CompressionLevel]::Optimal)
    $stream = $entry.Open()
    try {
        $bytes = $Utf8.GetBytes([string]$Text)
        $stream.Write($bytes, 0, $bytes.Length)
    } finally {
        $stream.Dispose()
    }
}

function ConvertTo-JsonArrayText {
    param($Items)
    $parts = New-Object System.Collections.ArrayList
    foreach ($i in @($Items)) {
        if ($null -eq $i) { continue }
        [void]$parts.Add((ConvertTo-Json -InputObject $i -Depth 6 -Compress))
    }
    return '[' + (($parts.ToArray()) -join (',' + [char]10)) + ']'
}

# GET /api/diagnostic-bundle : one zip with the key SysWatch information.
function Send-DiagnosticBundle {
    param($Context)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $stamp = (Get-Date).ToString('yyyy-MM-dd-HHmmss')
    $LF = [string][char]10
    $CRLF = [string][char]13 + [string][char]10
    $jsonl = Join-Path $LogPath ('syswatch-' + $today + '.jsonl')
    $debugFile = Join-Path $LogPath ('syswatch-debug-' + $today + '.log')

    $statusText = ConvertTo-Json -InputObject (Get-StatusResponse) -Depth 8
    $summaryText = ConvertTo-Json -InputObject (Get-SummaryResponse @{ date = $today }) -Depth 8

    $na = Get-NeedsAttentionDay $today '' 500
    $naEvents = @($na.events.ToArray())
    $naText = '{' + $LF + '  "date": "' + $today + '",' + $LF + '  "total_needs_attention": ' + $na.matching + ',' + $LF +
              '  "included": ' + $naEvents.Count + ',' + $LF + '  "events": ' + (ConvertTo-JsonArrayText $naEvents) + $LF + '}' + $LF

    $recent = @(Read-TailLinesFast $jsonl 1000)
    $recentText = ''
    if ($recent.Count -gt 0) { $recentText = ($recent -join $LF) + $LF }

    $debugLines = @(Read-TailLinesFast $debugFile 300)
    $debugText = 'No debug log for today.' + $LF
    if ($debugLines.Count -gt 0) { $debugText = ($debugLines -join $LF) + $LF }

    $readmeLines = @(
        ('SysWatch ' + $script:Version + ' Diagnostic Bundle'),
        ('Created: ' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ' (local time)'),
        '',
        'This zip file collects the most useful SysWatch information in one place,',
        'so you can look at it later or share it with someone helping you.',
        'Everything in it was read from this computer only.',
        '',
        'What is inside:',
        '  README-bundle.txt    - this guide.',
        '  status.json          - Is the logger running, the Disk-Space Guard settings,',
        '                         Auto-Start, and the latest CPU / RAM / GPU / disk readings (metrics).',
        '  summary.json         - Today''s Activity Summary: health verdict, alerts,',
        '                         top active apps and busiest folders.',
        '  needs-attention.json - Today''s items that may need a look (critical alerts,',
        '                         warnings, resource spikes, Windows errors), newest first,',
        '                         up to the latest 500. Each has a plain_english explanation.',
        '  recent-events.jsonl  - The last 1,000 events from today''s log, one JSON event per line.',
        '  debug-tail.log       - The last 300 lines of today''s SysWatch debug log (if it exists).',
        '',
        'Tip: open the .json files with Notepad or VS Code.'
    )
    $readme = ($readmeLines -join $CRLF) + $CRLF

    $ms = New-Object System.IO.MemoryStream
    $zip = New-Object System.IO.Compression.ZipArchive($ms, [System.IO.Compression.ZipArchiveMode]::Create, $true)
    try {
        Add-ZipTextEntry $zip 'README-bundle.txt' $readme
        Add-ZipTextEntry $zip 'status.json' ($statusText + $LF)
        Add-ZipTextEntry $zip 'summary.json' ($summaryText + $LF)
        Add-ZipTextEntry $zip 'needs-attention.json' $naText
        Add-ZipTextEntry $zip 'recent-events.jsonl' $recentText
        Add-ZipTextEntry $zip 'debug-tail.log' $debugText
    } finally {
        $zip.Dispose()
    }
    $bytes = $ms.ToArray()
    $ms.Dispose()
    $sw.Stop()
    try { $Context.Response.Headers['Content-Disposition'] = 'attachment; filename="syswatch-diagnostic-' + $stamp + '.zip"' } catch { }
    try { $Context.Response.Headers['X-SysWatch-Bundle-Ms'] = [string][math]::Round($sw.Elapsed.TotalMilliseconds, 0) } catch { }
    Send-Response $Context 200 'application/zip' $bytes
}

# Strict localhost check for the control (POST) endpoints.
function Test-LocalPostAllowed {
    param($Request)
    try {
        $remote = $Request.RemoteEndPoint
        if ($remote -and -not [System.Net.IPAddress]::IsLoopback($remote.Address)) { return $false }
    } catch { return $false }
    $hostHeader = [string]$Request.Headers['Host']
    if (-not $hostHeader) { $hostHeader = [string]$Request.UserHostName }
    $h = $hostHeader.Trim().ToLowerInvariant()
    $okHosts = @('127.0.0.1', 'localhost', ('127.0.0.1:' + $Port), ('localhost:' + $Port))
    if ($okHosts -notcontains $h) { return $false }
    $origin = [string]$Request.Headers['Origin']
    if ($origin) {
        $o = $origin.Trim().ToLowerInvariant()
        $okOrigins = @(('http://127.0.0.1:' + $Port), ('http://localhost:' + $Port))
        if ($okOrigins -notcontains $o) { return $false }
    }
    $site = [string]$Request.Headers['Sec-Fetch-Site']
    if ($site -and $site -ne 'same-origin' -and $site -ne 'none') { return $false }
    # Custom header: cross-site pages cannot send it without a CORS preflight, which we never allow.
    if ([string]$Request.Headers['X-SysWatch-Control'] -ne '1') { return $false }
    return $true
}

function Send-Response {
    param($Context, [int]$Code, [string]$ContentType, [byte[]]$Bytes)
    $res = $Context.Response
    try {
        $res.StatusCode = $Code
        $res.ContentType = $ContentType
        $res.Headers['Cache-Control'] = 'no-store'
        $res.Headers['X-Content-Type-Options'] = 'nosniff'
        $res.ContentLength64 = $Bytes.Length
        if ($Context.Request.HttpMethod -ne 'HEAD') {
            $res.OutputStream.Write($Bytes, 0, $Bytes.Length)
        }
    } finally {
        try { $res.OutputStream.Close() } catch { }
        try { $res.Close() } catch { }
    }
}

function Send-Json {
    param($Context, [int]$Code, $Object)
    $json = ConvertTo-Json -InputObject $Object -Depth 6 -Compress
    Send-Response $Context $Code 'application/json; charset=utf-8' ($Utf8.GetBytes($json))
}

function Send-Text {
    param($Context, [int]$Code, [string]$Text)
    Send-Response $Context $Code 'text/plain; charset=utf-8' ($Utf8.GetBytes($Text))
}

function Handle-Request {
    param($Context)
    $req = $Context.Request
    $path = $req.Url.AbsolutePath
    if ($req.HttpMethod -eq 'POST') {
        # v6 control endpoints (localhost dashboard only).
        $control = @('/api/logger/start', '/api/logger/stop', '/api/logs/prune')
        if ($control -notcontains $path) {
            Send-Text $Context 405 'POST is only supported for the logger and cleanup buttons.'
            return
        }
        if (-not (Test-LocalPostAllowed $req)) {
            Send-Json $Context 403 ([ordered]@{ ok = $false; error = 'Only the SysWatch dashboard on this computer may do this.' })
            return
        }
        if ($path -eq '/api/logger/start') {
            $r = Start-LoggerFromDashboard
        } elseif ($path -eq '/api/logger/stop') {
            $r = Stop-LoggerFromDashboard
        } else {
            $r = Invoke-LogRetention 'dashboard button'
        }
        $code = 200
        if (-not $r.ok) { $code = 500 }
        Send-Json $Context $code $r
        return
    }
    if ($req.HttpMethod -ne 'GET' -and $req.HttpMethod -ne 'HEAD') {
        Send-Text $Context 405 'Only GET is supported for this address.'
        return
    }
    if ($path -eq '/' -or $path -eq '/index.html') {
        if (-not (Test-Path -LiteralPath $IndexFile -PathType Leaf)) {
            Send-Text $Context 404 ('Dashboard page not found: ' + $IndexFile)
            return
        }
        $html = [System.IO.File]::ReadAllBytes($IndexFile)
        Send-Response $Context 200 'text/html; charset=utf-8' $html
        return
    }
    if ($path -eq '/api/events') {
        # v6.1: ?needs_attention=true (or category=NEEDS) returns only actionable items.
        $naText = ([string]$req.QueryString['needs_attention']).Trim().ToLowerInvariant()
        $catText = ([string]$req.QueryString['category']).Trim().ToUpperInvariant()
        if ($naText -eq 'true' -or $naText -eq '1' -or $naText -eq 'yes' -or $catText -eq 'NEEDS' -or $catText -eq 'NEEDS_ATTENTION') {
            Send-Json $Context 200 (Get-NeedsAttentionResponse $req.QueryString)
        } else {
            Send-Json $Context 200 (Get-EventsResponse $req.QueryString)
        }
        return
    }
    if ($path -eq '/api/needs-attention') {
        Send-Json $Context 200 (Get-NeedsAttentionResponse $req.QueryString)
        return
    }
    if ($path -eq '/api/diagnostic-bundle') {
        Send-DiagnosticBundle $Context
        return
    }
    if ($path -eq '/api/status') {
        Send-Json $Context 200 (Get-StatusResponse)
        return
    }
    if ($path -eq '/api/export') {
        Send-Export $Context $req.QueryString
        return
    }
    if ($path -eq '/api/summary') {
        Send-Json $Context 200 (Get-SummaryResponse $req.QueryString)
        return
    }
    if ($path -eq '/api/debug') {
        Send-Json $Context 200 (Get-DebugResponse $req.QueryString)
        return
    }
    if ($path -eq '/favicon.ico') {
        Send-Response $Context 204 'image/x-icon' ([byte[]]@())
        return
    }
    Send-Text $Context 404 'Not found.'
}

# ------------------------ start the server ------------------------
$prefix = 'http://127.0.0.1:' + $Port + '/'
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add($prefix)
try {
    $listener.Start()
} catch {
    Write-Host ('Could not start the dashboard on ' + $prefix) -ForegroundColor Red
    Write-Host ('  ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host '  Maybe it is already running, or another program uses this port. Try -Port 8751.' -ForegroundColor Yellow
    exit 1
}

Write-Host ''
Write-Host ('SysWatch ' + $script:Version + ' live dashboard running at ' + $prefix) -ForegroundColor Green
Write-Host ('  Logs : ' + $LogPath)
Write-Host ('  State: ' + $StatePath)
Write-Host '  Localhost-only. Press Ctrl+C to stop.' -ForegroundColor DarkGray
Write-Host ''

if ($OpenBrowser) {
    try {
        if ($env:OS -eq 'Windows_NT') { Start-Process $prefix | Out-Null }
        else {
            $opener = Get-Command xdg-open -ErrorAction SilentlyContinue
            if ($opener) { Start-Process -FilePath $opener.Source -ArgumentList $prefix | Out-Null }
        }
    } catch { }
}

try {
    while ($listener.IsListening) {
        # Wait in short slices so Ctrl+C is noticed quickly.
        $pending = $listener.GetContextAsync()
        while (-not $pending.AsyncWaitHandle.WaitOne(250)) { }
        $context = $null
        try {
            $context = $pending.GetAwaiter().GetResult()
        } catch {
            if (-not $listener.IsListening) { break }
            continue
        }
        try {
            Handle-Request $context
        } catch {
            try { $context.Response.Abort() } catch { }
        }
    }
}
finally {
    try { $listener.Stop() } catch { }
    try { $listener.Close() } catch { }
    Write-Host ''
    Write-Host 'SysWatch dashboard stopped.' -ForegroundColor DarkCyan
}
