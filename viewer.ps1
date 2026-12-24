<#
.SYNOPSIS
    SysWatch v5 live web dashboard server (read-only, localhost only).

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
      GET /api/export  v5: download the filtered events of one day as a file
                         ?format=csv|json&date=YYYY-MM-DD&category=ALL&q=...&alerts_only=0|1
                         (same filters as /api/events, up to 50,000 events)

    Safety:
      - Listens ONLY on 127.0.0.1 (this computer). Other computers cannot connect.
      - Read-only: it never writes, changes or deletes any file.
      - Only GET requests are answered.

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
    [switch]$OpenBrowser
)

$script:Version = 'v5'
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
        return ,$list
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
    return ,$list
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
    $alertsOnlyText = (Get-QueryValue $Query 'alerts_only' '0').Trim().ToLowerInvariant()
    $alertsOnly = ($alertsOnlyText -eq '1' -or $alertsOnlyText -eq 'true' -or $alertsOnlyText -eq 'yes')

    $all = Read-DayEvents $date

    # Counts by category for the whole day.
    $counts = [ordered]@{ ALL = 0; FILE = 0; PROC = 0; NET = 0; SVC = 0; REG = 0; EVT = 0; ALERTS = 0 }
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
    if ($format -ne 'csv' -and $format -ne 'json') {
        Send-Text $Context 400 'Unknown format. Use format=csv or format=json.'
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
    return [ordered]@{
        viewer_version = $script:Version
        running        = $running
        run_mode       = $runMode
        auto_start_enabled = (Test-AutoStartEnabled)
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
    if ($req.HttpMethod -ne 'GET' -and $req.HttpMethod -ne 'HEAD') {
        Send-Text $Context 405 'Only GET is supported (this dashboard is read-only).'
        return
    }
    $path = $req.Url.AbsolutePath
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
        Send-Json $Context 200 (Get-EventsResponse $req.QueryString)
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
Write-Host '  Read-only and localhost-only. Press Ctrl+C to stop.' -ForegroundColor DarkGray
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
