<#
.SYNOPSIS
    SysWatch v7.4 live web dashboard server (localhost only).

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
                         v6.4: ?search=... works like ?q=...; category may be PROC, NET, FILE, ALERTS, ...
                         (same filters as /api/events, up to 50,000 events)
      GET /api/recent-summary  v6.4: Last 5 Minutes activity counts (apps started,
                         network events, file changes, alerts) - cached 4 seconds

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

$script:Version = 'v7.4'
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
    # v6.4: ?search= is accepted as another name for ?q= (used by Export Filtered links).
    if (-not $q) { $q = (Get-QueryValue $Query 'search' '').Trim().ToLowerInvariant() }
    $alertsOnlyText = (Get-QueryValue $Query 'alerts_only' '0').Trim().ToLowerInvariant()
    $alertsOnly = ($alertsOnlyText -eq '1' -or $alertsOnlyText -eq 'true' -or $alertsOnlyText -eq 'yes')

    $all = Read-DayEvents $date

    # Counts by category for the whole day.
    $counts = [ordered]@{ ALL = 0; FILE = 0; PROC = 0; NET = 0; SVC = 0; REG = 0; EVT = 0; SYS = 0; DEV = 0; ALERTS = 0 }
    if ($category -eq 'DEVICE' -or $category -eq 'DEVICES') { $category = 'DEV' }
    if ($category -eq 'SERVICE' -or $category -eq 'SERVICES') { $category = 'SVC' }
    if ($category -eq 'POWER' -or $category -eq 'LOGON') { $category = 'PWR' }
    if ($category -eq 'ERRORS' -or $category -eq 'ERROR' -or $category -eq 'CRASH') { $category = 'ERR' }
    if ($category -eq 'PROCESS' -or $category -eq 'PROCESSES') { $category = 'PROC' }
    if ($category -eq 'NETWORK') { $category = 'NET' }
    if ($category -eq 'FILES') { $category = 'FILE' }
    $critical = 0
    foreach ($e in $all) {
        $c = ([string]$e.category).ToUpperInvariant()
        $counts['ALL'] = $counts['ALL'] + 1
        if ($counts.Contains($c)) { $counts[$c] = $counts[$c] + 1 }
        if ($c -eq 'REG' -or $c -eq 'EVT' -or $c -eq 'SYS') {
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
        if ($alertsOnly -and $c -ne 'REG' -and $c -ne 'EVT' -and $c -ne 'SYS') { continue }
        if ($category -eq 'ALERTS' -or $category -eq 'ALERTS ONLY') {
            if ($c -ne 'REG' -and $c -ne 'EVT' -and $c -ne 'SYS') { continue }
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


# ---------------- v6.4: fast streaming export + Last 5 Minutes summary ----------------

# v6.4: compiled export / recent-activity scanner. Filtering, JSON decoding and
# CSV escaping all happen in compiled C#, so a 30,000-50,000 row filtered export
# finishes in well under a second instead of timing out.
$script:ExportScanReady = $false
try {
    if (-not ('SysWatchEngine66' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.Globalization;

public class SysWatchEngine66 {
    public byte[] Body = new byte[0];
    public int Rows = 0;
    public int Matched = 0;
    public int TotalDay = 0;
    public string Category = "ALL";

    // Last 5 minutes summary
    public long AppsStarted, NetEvents, FileChanges, Alerts, WindowEvents;
    public string OldestTs = "", NewestTs = "";

    static string Unescape(string s) {
        if (s.IndexOf('\\') < 0) return s;
        StringBuilder sb = new StringBuilder(s.Length);
        for (int i = 0; i < s.Length; i++) {
            char c = s[i];
            if (c != '\\' || i + 1 >= s.Length) { sb.Append(c); continue; }
            char n = s[++i];
            switch (n) {
                case '"': sb.Append('"'); break;
                case '\\': sb.Append('\\'); break;
                case '/': sb.Append('/'); break;
                case 'b': sb.Append('\b'); break;
                case 'f': sb.Append('\f'); break;
                case 'n': sb.Append('\n'); break;
                case 'r': sb.Append('\r'); break;
                case 't': sb.Append('\t'); break;
                case 'u':
                    if (i + 4 < s.Length) {
                        int code;
                        if (int.TryParse(s.Substring(i + 1, 4), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out code)) {
                            sb.Append((char)code);
                            i += 4;
                            break;
                        }
                    }
                    sb.Append(n);
                    break;
                default: sb.Append(n); break;
            }
        }
        return sb.ToString();
    }

    // Read known string fields of one flat JSON event line.
    // out fields: 0 timestamp, 1 category, 2 action, 3 severity, 4 detail, 5 plain_english, 6 parent_name, 7 command_line
    static bool ReadFields(string line, string[] f) {
        for (int k = 0; k < f.Length; k++) f[k] = "";
        int i = 0, n = line.Length;
        while (i < n && char.IsWhiteSpace(line[i])) i++;
        if (i >= n || line[i] != '{') return false;
        i++;
        bool hasCat = false;
        while (i < n) {
            while (i < n && (char.IsWhiteSpace(line[i]) || line[i] == ',')) i++;
            if (i >= n || line[i] == '}') break;
            if (line[i] != '"') return hasCat;
            int ks = ++i;
            while (i < n && line[i] != '"') { if (line[i] == '\\') i++; i++; }
            if (i >= n) return hasCat;
            string key = line.Substring(ks, i - ks);
            i++;
            while (i < n && char.IsWhiteSpace(line[i])) i++;
            if (i >= n || line[i] != ':') return hasCat;
            i++;
            while (i < n && char.IsWhiteSpace(line[i])) i++;
            if (i >= n) return hasCat;
            string val = null;
            if (line[i] == '"') {
                int vs = ++i;
                while (i < n && line[i] != '"') { if (line[i] == '\\') i++; i++; }
                if (i > n) i = n;
                val = Unescape(line.Substring(vs, Math.Min(i, n) - vs));
                i++;
            } else {
                int vs = i;
                while (i < n && line[i] != ',' && line[i] != '}') i++;
                val = line.Substring(vs, i - vs).Trim();
                if (val == "null") val = "";
            }
            int idx = -1;
            if (key == "timestamp") idx = 0;
            else if (key == "category") { idx = 1; hasCat = true; }
            else if (key == "action") idx = 2;
            else if (key == "severity") idx = 3;
            else if (key == "detail") idx = 4;
            else if (key == "plain_english") idx = 5;
            else if (key == "parent_name") idx = 6;
            else if (key == "command_line") idx = 7;
            if (idx >= 0 && idx < f.Length) f[idx] = val;
        }
        return hasCat;
    }

    public static string NormalizeCategory(string category) {
        string c = (category ?? "ALL").Trim().ToUpperInvariant();
        if (c.Length == 0) return "ALL";
        if (c == "PROCESS" || c == "PROCESSES") return "PROC";
        if (c == "NETWORK") return "NET";
        if (c == "FILES") return "FILE";
        if (c == "ALERT" || c == "ALERTS" || c == "ALERTS ONLY" || c == "ALERTSONLY" || c == "ALERTS_ONLY") return "ALERTS";
        if (c == "SERVICE" || c == "SERVICES") return "SVC";
        if (c == "DEV" || c == "DEVICE" || c == "DEVICES") return "DEV";
        if (c == "PWR" || c == "POWER" || c == "LOGON") return "PWR";
        if (c == "ERR" || c == "ERROR" || c == "ERRORS" || c == "CRASH") return "ERR";
        if (c == "EVENTS") return "EVT";
        if (c == "REGISTRY") return "REG";
        if (c == "SYSTEM") return "SYS";
        return c;
    }

    static void CsvField(StringBuilder sb, string v) {
        if (v == null) v = "";
        bool quote = v.IndexOfAny(new char[] { ',', '"', '\r', '\n' }) >= 0 || v != v.Trim();
        if (!quote) { sb.Append(v); return; }
        sb.Append('"');
        sb.Append(v.Replace("\"", "\"\""));
        sb.Append('"');
    }

    static StreamReader OpenShared(string file) {
        FileStream fs = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 65536);
        return new StreamReader(fs, Encoding.UTF8, true, 65536);
    }

    // Build a filtered export. format: csv | jsonl | json. Newest first, like v6.4.
    public static SysWatchEngine66 Build(string file, string format, string category, string query, bool alertsOnly, int limit, string date, string version, string generatedAt) {
        SysWatchEngine66 r = new SysWatchEngine66();
        string cat = NormalizeCategory(category);
        r.Category = cat;
        string q = string.IsNullOrEmpty(query) ? null : query.Trim().ToLowerInvariant();
        if (q != null && q.Length == 0) q = null;
        List<string> lines = new List<string>();
        List<string[]> fields = new List<string[]>();
        if (File.Exists(file)) {
            using (StreamReader sr = OpenShared(file)) {
                string line;
                string[] f = new string[8];
                while ((line = sr.ReadLine()) != null) {
                    string l = line.Trim();
                    if (l.Length == 0) continue;
                    if (!ReadFields(l, f)) continue;
                    r.TotalDay++;
                    string c = f[1].ToUpperInvariant();
                    if (alertsOnly && c != "REG" && c != "EVT" && c != "SYS") continue;
                    if (cat == "ALERTS") {
                        if (c != "REG" && c != "EVT" && c != "SYS") continue;
                    } else if (cat != "ALL" && cat != "WATCHLIST") {
                        if (c != cat) continue;
                    }
                    if (q != null) {
                        string hay = (f[0] + " " + c + " " + f[2] + " " + f[3] + " " + f[4] + " " + f[5] + " " + f[6] + " " + f[7]).ToLowerInvariant();
                        if (hay.IndexOf(q, StringComparison.Ordinal) < 0) continue;
                    }
                    lines.Add(l);
                    fields.Add((string[])f.Clone());
                }
            }
        }
        r.Matched = lines.Count;
        int take = limit;
        if (take > lines.Count) take = lines.Count;
        if (take < 0) take = 0;
        r.Rows = take;
        StringBuilder sb = new StringBuilder(Math.Max(256, take * 220));
        if (format == "csv") {
            sb.Append("timestamp,category,action,severity,detail,plain_english\r\n");
            for (int k = 0; k < take; k++) {
                string[] f = fields[lines.Count - 1 - k];
                for (int j = 0; j < 6; j++) {
                    if (j > 0) sb.Append(',');
                    CsvField(sb, f[j]);
                }
                sb.Append("\r\n");
            }
        } else if (format == "jsonl") {
            for (int k = 0; k < take; k++) {
                sb.Append(lines[lines.Count - 1 - k]);
                sb.Append('\n');
            }
        } else {
            sb.Append("{\n    \"report\": \"SysWatch filtered report\",\n");
            sb.Append("    \"version\": \"").Append(version).Append("\",\n");
            sb.Append("    \"date\": \"").Append(date).Append("\",\n");
            sb.Append("    \"category\": \"").Append(cat).Append("\",\n");
            sb.Append("    \"query\": \"").Append(JsonEsc(query ?? "")).Append("\",\n");
            sb.Append("    \"alerts_only\": ").Append(alertsOnly ? "true" : "false").Append(",\n");
            sb.Append("    \"total_day\": ").Append(r.TotalDay).Append(",\n");
            sb.Append("    \"exported\": ").Append(take).Append(",\n");
            sb.Append("    \"generated_at\": \"").Append(generatedAt).Append("\",\n");
            sb.Append("    \"events\": [");
            for (int k = 0; k < take; k++) {
                if (k > 0) sb.Append(',');
                sb.Append(lines[lines.Count - 1 - k]);
            }
            sb.Append("]\n}\n");
        }
        r.Body = new UTF8Encoding(false).GetBytes(sb.ToString());
        return r;
    }

    static string JsonEsc(string s) {
        return s.Replace("\\", "\\\\").Replace("\"", "\\\"");
    }

    static bool ParseTs(string s, out DateTimeOffset dto) {
        return DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.None, out dto);
    }

    // Count activity in the last N minutes by reading the tail of today's log backwards.
    public static SysWatchEngine66 Recent(string file, int minutes, DateTimeOffset now) {
        SysWatchEngine66 r = new SysWatchEngine66();
        if (!File.Exists(file)) return r;
        DateTimeOffset cutoff = now.AddMinutes(-minutes);
        byte[] data;
        long len;
        using (FileStream fs = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 65536)) {
            len = fs.Length;
            long take = Math.Min(len, 16L * 1024 * 1024);
            data = new byte[(int)take];
            fs.Seek(len - take, SeekOrigin.Begin);
            int read = 0;
            while (read < take) {
                int k = fs.Read(data, read, (int)take - read);
                if (k <= 0) break;
                read += k;
            }
            if (read < take) Array.Resize(ref data, read);
            if (take < len) {
                // started mid-file: drop the partial first line
                int nl = Array.IndexOf(data, (byte)'\n');
                if (nl >= 0) { byte[] d2 = new byte[data.Length - nl - 1]; Array.Copy(data, nl + 1, d2, 0, d2.Length); data = d2; }
            }
        }
        string text = Encoding.UTF8.GetString(data);
        string[] lines = text.Split('\n');
        string[] f = new string[6];
        bool newestSet = false;
        for (int i = lines.Length - 1; i >= 0; i--) {
            string l = lines[i].Trim();
            if (l.Length == 0) continue;
            if (!ReadFields(l, f)) continue;
            DateTimeOffset ts;
            if (!ParseTs(f[0], out ts)) continue;
            if (!newestSet) { r.NewestTs = f[0]; newestSet = true; }
            if (ts < cutoff) break;
            if (ts > now.AddMinutes(2)) continue;
            r.WindowEvents++;
            string c = f[1].ToUpperInvariant();
            string a = f[2].ToUpperInvariant();
            string s = f[3].ToLowerInvariant();
            if (c == "PROC" && (a == "STARTED" || a == "START" || a == "LAUNCH" || a == "LAUNCHED")) r.AppsStarted++;
            if (c == "NET") r.NetEvents++;
            if (c == "FILE") r.FileChanges++;
            if (c == "EVT" || c == "REG" || s == "warning" || s == "critical" || s == "error") r.Alerts++;
        }
        return r;
    }

    // v6.8: sub-second filtered /api/events query directly in compiled C#.
    public static SysWatchEngine66 QueryEvents(string file, string category, string query, string severity, bool alertsOnly, int limit, int offset, string date, string today, string[] dates, string generatedAt) {
        SysWatchEngine66 r = new SysWatchEngine66();
        string cat = NormalizeCategory(category);
        r.Category = cat;
        string q = string.IsNullOrEmpty(query) ? null : query.Trim().ToLowerInvariant();
        if (q != null && q.Length == 0) q = null;
        HashSet<string> sevSet = null;
        if (!string.IsNullOrEmpty(severity)) {
            string[] sp = severity.Split(',');
            for (int si = 0; si < sp.Length; si++) {
                string sv = sp[si].Trim().ToLowerInvariant();
                if (sv.Length > 0) {
                    if (sevSet == null) sevSet = new HashSet<string>();
                    sevSet.Add(sv);
                }
            }
        }
        long cAll = 0, cFile = 0, cProc = 0, cNet = 0, cSvc = 0, cReg = 0, cEvt = 0, cSys = 0, cDev = 0, cPwr = 0, cErr = 0, cAlerts = 0, cCrit = 0;
        List<string> matched = new List<string>();
        if (File.Exists(file)) {
            using (StreamReader sr = OpenShared(file)) {
                string line;
                string[] f = new string[8];
                while ((line = sr.ReadLine()) != null) {
                    string l = line.Trim();
                    if (l.Length == 0) continue;
                    if (!ReadFields(l, f)) continue;
                    cAll++;
                    string c = f[1].ToUpperInvariant();
                    string sv = f[3].ToLowerInvariant();
                    if (c == "FILE") cFile++;
                    else if (c == "PROC") cProc++;
                    else if (c == "NET") cNet++;
                    else if (c == "SVC") cSvc++;
                    else if (c == "REG") { cReg++; cAlerts++; if (sv == "critical" || sv == "error") cCrit++; }
                    else if (c == "EVT") { cEvt++; cAlerts++; if (sv == "critical" || sv == "error") cCrit++; }
                    else if (c == "SYS") { cSys++; cAlerts++; }
                    else if (c == "DEV") cDev++;
                    else if (c == "PWR") cPwr++;
                    else if (c == "ERR") cErr++;
                    if (alertsOnly && c != "REG" && c != "EVT" && c != "SYS") continue;
                    if (cat == "ALERTS") {
                        if (c != "REG" && c != "EVT" && c != "SYS") continue;
                    } else if (cat != "ALL" && cat != "WATCHLIST") {
                        if (c != cat) continue;
                    }
                    if (sevSet != null && !sevSet.Contains(sv)) continue;
                    if (q != null) {
                        string hay = (f[0] + " " + c + " " + f[2] + " " + sv + " " + f[4] + " " + f[5] + " " + f[6] + " " + f[7]).ToLowerInvariant();
                        if (hay.IndexOf(q, StringComparison.Ordinal) < 0) continue;
                    }
                    matched.Add(l);
                }
            }
        }
        r.TotalDay = (int)cAll;
        r.Matched = matched.Count;
        if (offset < 0) offset = 0;
        if (limit < 1) limit = 1;
        int startIdx = matched.Count - 1 - offset;
        int take = 0;
        if (startIdx >= 0) {
            take = Math.Min(limit, startIdx + 1);
        }
        r.Rows = take;
        StringBuilder sb = new StringBuilder(Math.Max(512, take * 240 + 512));
        sb.Append("{");
        sb.Append("\"date\":\"").Append(JsonEsc(date ?? "")).Append("\",");
        sb.Append("\"today\":\"").Append(JsonEsc(today ?? "")).Append("\",");
        sb.Append("\"dates\":[");
        if (dates != null) {
            for (int di = 0; di < dates.Length; di++) {
                if (di > 0) sb.Append(',');
                sb.Append('"').Append(JsonEsc(dates[di] ?? "")).Append('"');
            }
        }
        sb.Append("],");
        sb.Append("\"category\":\"").Append(JsonEsc(cat)).Append("\",");
        sb.Append("\"query\":\"").Append(JsonEsc(q ?? "")).Append("\",");
        sb.Append("\"severity\":\"").Append(JsonEsc(severity ?? "")).Append("\",");
        sb.Append("\"limit\":").Append(limit).Append(',');
        sb.Append("\"offset\":").Append(offset).Append(',');
        sb.Append("\"total_day\":").Append(cAll).Append(',');
        sb.Append("\"total_matching\":").Append(matched.Count).Append(',');
        sb.Append("\"returned\":").Append(take).Append(',');
        sb.Append("\"counts\":{");
        sb.Append("\"ALL\":").Append(cAll);
        sb.Append(",\"FILE\":").Append(cFile);
        sb.Append(",\"PROC\":").Append(cProc);
        sb.Append(",\"NET\":").Append(cNet);
        sb.Append(",\"SVC\":").Append(cSvc);
        sb.Append(",\"REG\":").Append(cReg);
        sb.Append(",\"EVT\":").Append(cEvt);
        sb.Append(",\"SYS\":").Append(cSys);
        sb.Append(",\"DEV\":").Append(cDev);
        sb.Append(",\"PWR\":").Append(cPwr);
        sb.Append(",\"ERR\":").Append(cErr);
        sb.Append(",\"ALERTS\":").Append(cAlerts);
        sb.Append("},");
        sb.Append("\"critical_count\":").Append(cCrit).Append(',');
        sb.Append("\"engine\":\"csharp-v7.4\",");
        sb.Append("\"generated_at\":\"").Append(JsonEsc(generatedAt ?? "")).Append("\",");
        sb.Append("\"events\":[");
        for (int k = 0; k < take; k++) {
            if (k > 0) sb.Append(',');
            sb.Append(matched[startIdx - k]);
        }
        sb.Append("]}");
        r.Body = new UTF8Encoding(false).GetBytes(sb.ToString());
        return r;
    }

    // v6.8: Last N minutes (default 10) broken into 1-minute buckets for the live timeline.
    public static SysWatchEngine66 Timeline(string file, int minutes, DateTimeOffset now, string generatedAt) {
        SysWatchEngine66 r = new SysWatchEngine66();
        if (minutes < 1) minutes = 10;
        if (minutes > 60) minutes = 60;
        DateTimeOffset endMin = new DateTimeOffset(now.Year, now.Month, now.Day, now.Hour, now.Minute, 0, now.Offset).AddMinutes(1);
        DateTimeOffset startWin = endMin.AddMinutes(-minutes);
        long[] bProc = new long[minutes];
        long[] bNet = new long[minutes];
        long[] bFile = new long[minutes];
        long[] bAlerts = new long[minutes];
        long[] bOther = new long[minutes];
        long[] bDev = new long[minutes];
        long[] bSvc = new long[minutes];
        long[] bPwr = new long[minutes];
        long[] bErr = new long[minutes];
        long[] bTotal = new long[minutes];
        if (File.Exists(file)) {
            byte[] data;
            long len;
            using (FileStream fs = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 65536)) {
                len = fs.Length;
                long take = Math.Min(len, 16L * 1024 * 1024);
                data = new byte[(int)take];
                fs.Seek(len - take, SeekOrigin.Begin);
                int read = 0;
                while (read < take) {
                    int k = fs.Read(data, read, (int)take - read);
                    if (k <= 0) break;
                    read += k;
                }
                if (read < take) Array.Resize(ref data, read);
                if (take < len) {
                    int nlIdx = Array.IndexOf(data, (byte)'\n');
                    if (nlIdx >= 0) { byte[] d2 = new byte[data.Length - nlIdx - 1]; Array.Copy(data, nlIdx + 1, d2, 0, d2.Length); data = d2; }
                }
            }
            string text = Encoding.UTF8.GetString(data);
            string[] lines = text.Split('\n');
            string[] f = new string[8];
            for (int i = lines.Length - 1; i >= 0; i--) {
                string l = lines[i].Trim();
                if (l.Length == 0) continue;
                if (!ReadFields(l, f)) continue;
                DateTimeOffset ts;
                if (!ParseTs(f[0], out ts)) continue;
                if (ts < startWin) break;
                if (ts >= endMin) continue;
                int b = (int)((ts - startWin).TotalMinutes);
                if (b < 0) b = 0;
                if (b >= minutes) b = minutes - 1;
                string c = f[1].ToUpperInvariant();
                string sv = f[3].ToLowerInvariant();
                bTotal[b]++;
                bool isAlert = (c == "EVT" || c == "REG" || sv == "warning" || sv == "critical" || sv == "error");
                if (isAlert) bAlerts[b]++;
                if (c == "PROC") bProc[b]++;
                else if (c == "NET") bNet[b]++;
                else if (c == "FILE") bFile[b]++;
                else if (c == "DEV") bDev[b]++;
                else if (c == "SVC") bSvc[b]++;
                else if (c == "PWR") bPwr[b]++;
                else if (c == "ERR") bErr[b]++;
                else if (!isAlert) bOther[b]++;
            }
        }
        long tProc = 0, tNet = 0, tFile = 0, tAlerts = 0, tOther = 0, tDev = 0, tSvc = 0, tPwr = 0, tErr = 0, tAll = 0;
        long peakCount = 0; string peakLabel = "";
        StringBuilder sb = new StringBuilder(2048);
        sb.Append("{\"window_minutes\":").Append(minutes).Append(",\"buckets\":[");
        for (int b = 0; b < minutes; b++) {
            DateTimeOffset bs = startWin.AddMinutes(b);
            DateTimeOffset be = bs.AddMinutes(1);
            string lbl = bs.ToString("HH:mm", CultureInfo.InvariantCulture);
            tProc += bProc[b]; tNet += bNet[b]; tFile += bFile[b]; tAlerts += bAlerts[b]; tOther += bOther[b]; tDev += bDev[b]; tSvc += bSvc[b]; tPwr += bPwr[b]; tErr += bErr[b]; tAll += bTotal[b];
            if (bTotal[b] > peakCount) { peakCount = bTotal[b]; peakLabel = lbl; }
            if (b > 0) sb.Append(',');
            sb.Append("{\"label\":\"").Append(lbl).Append("\",");
            sb.Append("\"start_iso\":\"").Append(bs.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture)).Append("\",");
            sb.Append("\"end_iso\":\"").Append(be.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture)).Append("\",");
            sb.Append("\"proc\":").Append(bProc[b]);
            sb.Append(",\"net\":").Append(bNet[b]);
            sb.Append(",\"file\":").Append(bFile[b]);
            sb.Append(",\"alerts\":").Append(bAlerts[b]);
            sb.Append(",\"dev\":").Append(bDev[b]);
            sb.Append(",\"svc\":").Append(bSvc[b]);
            sb.Append(",\"pwr\":").Append(bPwr[b]);
            sb.Append(",\"err\":").Append(bErr[b]);
            sb.Append(",\"other\":").Append(bOther[b]);
            sb.Append(",\"total\":").Append(bTotal[b]).Append('}');
        }
        string summary;
        if (tAll == 0) {
            summary = "Quiet in the last " + minutes + " minutes (0 events logged).";
        } else {
            summary = "Last " + minutes + " minutes: " + tAll + " events (" + tProc + " process, " + tNet + " network, " + tFile + " file, " + tDev + " device, " + tSvc + " service, " + tPwr + " power, " + tAlerts + " alerts)" +
                (peakLabel.Length > 0 ? ". Busiest minute: " + peakLabel + " (" + peakCount + " events)." : ".");
        }
        sb.Append("],\"totals\":{\"proc\":").Append(tProc).Append(",\"net\":").Append(tNet).Append(",\"file\":").Append(tFile);
        sb.Append(",\"alerts\":").Append(tAlerts).Append(",\"dev\":").Append(tDev).Append(",\"svc\":").Append(tSvc).Append(",\"pwr\":").Append(tPwr).Append(",\"err\":").Append(tErr).Append(",\"other\":").Append(tOther).Append(",\"total\":").Append(tAll).Append("},");
        sb.Append("\"peak_minute\":\"").Append(peakLabel).Append("\",\"peak_count\":").Append(peakCount).Append(',');
        sb.Append("\"summary\":\"").Append(JsonEsc(summary)).Append("\",");
        sb.Append("\"engine\":\"csharp-v7.4\",\"generated_at\":\"").Append(JsonEsc(generatedAt ?? "")).Append("\"}");
        r.Body = new UTF8Encoding(false).GetBytes(sb.ToString());
        return r;
    }


    // ---------------- v6.8: Record Session debug bundle ----------------
    public byte[] ZipBytes = new byte[0];
    public string SessionJsonl = "";
    public string SessionCsv = "";
    public string SessionSummaryTxt = "";
    public string SessionSummaryJson = "";
    public int SessionEvents = 0;
    public string SessionError = "";

    static string GetField(string line, string name) {
        string key = "\"" + name + "\":";
        int i = line.IndexOf(key, StringComparison.Ordinal);
        if (i < 0) return "";
        int p = i + key.Length;
        while (p < line.Length && line[p] == ' ') p++;
        if (p >= line.Length) return "";
        if (line[p] == '"') {
            int vs = ++p;
            while (p < line.Length && line[p] != '"') { if (line[p] == '\\') p++; p++; }
            if (p > line.Length) p = line.Length;
            return Unescape(line.Substring(vs, p - vs));
        }
        int st = p;
        while (p < line.Length && line[p] != ',' && line[p] != '}') p++;
        string v = line.Substring(st, p - st).Trim();
        return v == "null" ? "" : v;
    }

    static string LocalText(DateTimeOffset t) {
        return t.ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture) + " CT";
    }

    static string DurationText(TimeSpan d) {
        if (d.TotalSeconds < 0) d = TimeSpan.Zero;
        if (d.TotalHours >= 1) return ((int)d.TotalHours) + " h " + d.Minutes + " min " + d.Seconds + " s";
        if (d.TotalMinutes >= 1) return d.Minutes + " min " + d.Seconds + " s";
        return Math.Round(d.TotalSeconds, 1).ToString(CultureInfo.InvariantCulture) + " s";
    }

    static void BumpMap(Dictionary<string, long> m, string k) {
        if (string.IsNullOrEmpty(k)) return;
        long n; m.TryGetValue(k, out n); m[k] = n + 1;
    }

    static List<KeyValuePair<string, long>> TopOf(Dictionary<string, long> m, int n) {
        List<KeyValuePair<string, long>> l = new List<KeyValuePair<string, long>>(m);
        l.Sort(delegate(KeyValuePair<string, long> a, KeyValuePair<string, long> b) {
            int c = b.Value.CompareTo(a.Value);
            if (c != 0) return c;
            return string.Compare(a.Key, b.Key, StringComparison.OrdinalIgnoreCase);
        });
        if (l.Count > n) l = l.GetRange(0, n);
        return l;
    }

    static string ProcNameFromDetail(string detail) {
        if (string.IsNullOrEmpty(detail)) return "";
        int k = detail.IndexOf(" (PID ", StringComparison.Ordinal);
        string n = k >= 0 ? detail.Substring(0, k) : detail;
        return n.Trim();
    }

    // Slice every event with start <= timestamp <= end from the given daily JSONL files.
    public static SysWatchEngine66 SessionBundle(string[] files, string startIso, string endIso, string version, string generatedAt) {
        SysWatchEngine66 r = new SysWatchEngine66();
        DateTimeOffset start, end;
        if (!DateTimeOffset.TryParse(startIso, CultureInfo.InvariantCulture, DateTimeStyles.AssumeLocal, out start)) {
            r.SessionError = "Could not read the start time.";
            return r;
        }
        if (string.IsNullOrEmpty(endIso)) end = DateTimeOffset.Now;
        else if (!DateTimeOffset.TryParse(endIso, CultureInfo.InvariantCulture, DateTimeStyles.AssumeLocal, out end)) {
            r.SessionError = "Could not read the end time.";
            return r;
        }
        if (end < start) { DateTimeOffset tmp = start; start = end; end = tmp; }

        List<string> lines = new List<string>();
        List<string[]> fields = new List<string[]>();
        if (files != null) {
            foreach (string file in files) {
                if (string.IsNullOrEmpty(file) || !File.Exists(file)) continue;
                using (StreamReader sr = OpenShared(file)) {
                    string line;
                    string[] f = new string[8];
                    while ((line = sr.ReadLine()) != null) {
                        string l = line.Trim();
                        if (l.Length == 0) continue;
                        if (!ReadFields(l, f)) continue;
                        DateTimeOffset ts;
                        if (!ParseTs(f[0], out ts)) continue;
                        if (ts < start || ts > end) continue;
                        lines.Add(l);
                        fields.Add((string[])f.Clone());
                    }
                }
            }
        }
        r.SessionEvents = lines.Count;

        Dictionary<string, long> byCat = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        Dictionary<string, long> procs = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        Dictionary<string, long> netProcs = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        Dictionary<string, long> alertKinds = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        List<string> devices = new List<string>();
        List<string> services = new List<string>();
        long alerts = 0, procStarted = 0, procStopped = 0, netOpened = 0, netClosed = 0, devConn = 0, devDisc = 0;
        string[] csvCols = new string[] { "pid", "process_name", "parent_pid", "parent_name", "command_line",
            "local_endpoint", "remote_endpoint", "local_addr", "local_port", "remote_addr", "remote_port", "connection_state",
            "device_name", "device_class", "device_kind", "instance_id", "device_status",
            "service_name", "display_name", "previous_state", "new_state" };
        StringBuilder jsonl = new StringBuilder(lines.Count * 220 + 16);
        StringBuilder csv = new StringBuilder(lines.Count * 220 + 256);
        csv.Append("timestamp,category,action,severity,detail,plain_english");
        for (int c = 0; c < csvCols.Length; c++) { csv.Append(','); csv.Append(csvCols[c]); }
        csv.Append("\r\n");
        for (int i = 0; i < lines.Count; i++) {
            string l = lines[i];
            string[] f = fields[i];
            jsonl.Append(l).Append('\n');
            for (int j = 0; j < 6; j++) { if (j > 0) csv.Append(','); CsvField(csv, f[j]); }
            for (int c = 0; c < csvCols.Length; c++) { csv.Append(','); CsvField(csv, GetField(l, csvCols[c])); }
            csv.Append("\r\n");

            string cat = f[1].ToUpperInvariant();
            string act = f[2].ToUpperInvariant();
            string sev = f[3].ToLowerInvariant();
            BumpMap(byCat, cat);
            bool isAlert = (cat == "EVT" || cat == "REG" || sev == "warning" || sev == "critical" || sev == "error");
            if (isAlert) { alerts++; BumpMap(alertKinds, cat + " " + f[2] + ": " + (f[4].Length > 110 ? f[4].Substring(0, 110) + "..." : f[4])); }
            if (cat == "PROC") {
                if (act == "STARTED") procStarted++; else if (act == "STOPPED") procStopped++;
                BumpMap(procs, ProcNameFromDetail(f[4]));
            } else if (cat == "NET") {
                if (act == "OPENED" || act == "CONNECT") netOpened++; else if (act == "CLOSED") netClosed++;
                string pn = GetField(l, "process_name");
                if (pn.Length == 0) {
                    int k = f[4].IndexOf("  ", StringComparison.Ordinal);
                    pn = k > 0 ? f[4].Substring(0, k) : f[4];
                    int pp = pn.IndexOf(" (PID ", StringComparison.Ordinal);
                    if (pp > 0) pn = pn.Substring(0, pp);
                }
                BumpMap(netProcs, pn.Trim());
            } else if (cat == "DEV") {
                if (act == "CONNECTED") devConn++; else if (act == "DISCONNECTED") devDisc++;
                if (devices.Count < 40) devices.Add(f[0] + "  " + act + "  " + f[4]);
            } else if (cat == "SVC") {
                if (services.Count < 40) services.Add(f[0] + "  " + act + "  " + f[4]);
            }
        }
        r.SessionJsonl = jsonl.ToString();
        r.SessionCsv = csv.ToString();

        string[] order = new string[] { "PROC", "NET", "FILE", "DEV", "SVC", "EVT", "REG", "SYS" };
        StringBuilder t = new StringBuilder(4096);
        string crlf = "\r\n";
        t.Append("SysWatch ").Append(version).Append(" Recorded Session - Debug Bundle").Append(crlf);
        t.Append("================================================").Append(crlf).Append(crlf);
        t.Append("Session start : ").Append(LocalText(start)).Append("  (").Append(start.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture)).Append(")").Append(crlf);
        t.Append("Session end   : ").Append(LocalText(end)).Append("  (").Append(end.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture)).Append(")").Append(crlf);
        t.Append("Duration      : ").Append(DurationText(end - start)).Append(crlf);
        t.Append("Total events  : ").Append(lines.Count).Append(crlf).Append(crlf);
        if (lines.Count == 0) t.Append("Nothing was logged during this session.").Append(crlf).Append(crlf);
        else {
            t.Append("In plain English: between ").Append(start.ToLocalTime().ToString("HH:mm:ss", CultureInfo.InvariantCulture))
             .Append(" and ").Append(end.ToLocalTime().ToString("HH:mm:ss", CultureInfo.InvariantCulture)).Append(" CT, SysWatch recorded ")
             .Append(lines.Count).Append(" events: ").Append(procStarted).Append(" programs started, ").Append(procStopped).Append(" programs stopped, ")
             .Append(netOpened).Append(" network connections opened, ").Append(netClosed).Append(" closed, ")
             .Append(devConn).Append(" devices connected, ").Append(devDisc).Append(" disconnected, and ").Append(alerts).Append(" alerts.").Append(crlf).Append(crlf);
        }
        t.Append("Breakdown by category").Append(crlf).Append("---------------------").Append(crlf);
        StringBuilder cj = new StringBuilder();
        cj.Append('{');
        bool firstC = true;
        foreach (string c in order) {
            long n; byCat.TryGetValue(c, out n);
            t.Append("  ").Append(c.PadRight(6)).Append(n).Append(crlf);
            if (!firstC) cj.Append(',');
            cj.Append('"').Append(c).Append("\":").Append(n);
            firstC = false;
        }
        foreach (KeyValuePair<string, long> kv in byCat) {
            if (Array.IndexOf(order, kv.Key) >= 0) continue;
            t.Append("  ").Append(kv.Key.PadRight(6)).Append(kv.Value).Append(crlf);
            cj.Append(",\"").Append(JsonEsc(kv.Key)).Append("\":").Append(kv.Value);
        }
        cj.Append('}');
        List<KeyValuePair<string, long>> topP = TopOf(procs, 10);
        List<KeyValuePair<string, long>> topN = TopOf(netProcs, 10);
        List<KeyValuePair<string, long>> topA = TopOf(alertKinds, 10);
        t.Append(crlf).Append("Top processes (start/stop events)").Append(crlf).Append("---------------------------------").Append(crlf);
        if (topP.Count == 0) t.Append("  (none)").Append(crlf);
        foreach (KeyValuePair<string, long> kv in topP) t.Append("  ").Append(kv.Value.ToString().PadLeft(6)).Append("  ").Append(kv.Key).Append(crlf);
        t.Append(crlf).Append("Top processes by network events").Append(crlf).Append("-------------------------------").Append(crlf);
        if (topN.Count == 0) t.Append("  (none)").Append(crlf);
        foreach (KeyValuePair<string, long> kv in topN) t.Append("  ").Append(kv.Value.ToString().PadLeft(6)).Append("  ").Append(kv.Key).Append(crlf);
        t.Append(crlf).Append("Alerts (").Append(alerts).Append(")").Append(crlf).Append("---------------------").Append(crlf);
        if (topA.Count == 0) t.Append("  (none)").Append(crlf);
        foreach (KeyValuePair<string, long> kv in topA) t.Append("  ").Append(kv.Value.ToString().PadLeft(6)).Append("  ").Append(kv.Key).Append(crlf);
        t.Append(crlf).Append("Device plug / unplug events").Append(crlf).Append("---------------------------").Append(crlf);
        if (devices.Count == 0) t.Append("  (none)").Append(crlf);
        foreach (string d in devices) t.Append("  ").Append(d).Append(crlf);
        t.Append(crlf).Append("Service start / stop events").Append(crlf).Append("---------------------------").Append(crlf);
        if (services.Count == 0) t.Append("  (none)").Append(crlf);
        foreach (string d in services) t.Append("  ").Append(d).Append(crlf);
        t.Append(crlf).Append("Files in this bundle").Append(crlf).Append("--------------------").Append(crlf);
        t.Append("  session-summary.txt    this plain-English summary").Append(crlf);
        t.Append("  session-summary.json   the same summary as structured data").Append(crlf);
        t.Append("  session-events.jsonl   every event in the session, one JSON event per line").Append(crlf);
        t.Append("  session-events.csv     the same events as a spreadsheet (CSV)").Append(crlf);
        t.Append(crlf).Append("Generated ").Append(generatedAt ?? "").Append(" by SysWatch ").Append(version).Append(" on this computer only.").Append(crlf);
        r.SessionSummaryTxt = t.ToString();

        StringBuilder sj = new StringBuilder(2048);
        sj.Append("{\n  \"report\": \"SysWatch recorded session\",\n");
        sj.Append("  \"version\": \"").Append(JsonEsc(version ?? "")).Append("\",\n");
        sj.Append("  \"start\": \"").Append(start.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture)).Append("\",\n");
        sj.Append("  \"end\": \"").Append(end.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture)).Append("\",\n");
        sj.Append("  \"start_ct\": \"").Append(LocalText(start)).Append("\",\n");
        sj.Append("  \"end_ct\": \"").Append(LocalText(end)).Append("\",\n");
        sj.Append("  \"duration_seconds\": ").Append(Math.Round((end - start).TotalSeconds, 1).ToString(CultureInfo.InvariantCulture)).Append(",\n");
        sj.Append("  \"duration_text\": \"").Append(DurationText(end - start)).Append("\",\n");
        sj.Append("  \"total_events\": ").Append(lines.Count).Append(",\n");
        sj.Append("  \"by_category\": ").Append(cj.ToString()).Append(",\n");
        sj.Append("  \"processes_started\": ").Append(procStarted).Append(",\n");
        sj.Append("  \"processes_stopped\": ").Append(procStopped).Append(",\n");
        sj.Append("  \"network_opened\": ").Append(netOpened).Append(",\n");
        sj.Append("  \"network_closed\": ").Append(netClosed).Append(",\n");
        sj.Append("  \"devices_connected\": ").Append(devConn).Append(",\n");
        sj.Append("  \"devices_disconnected\": ").Append(devDisc).Append(",\n");
        sj.Append("  \"alerts\": ").Append(alerts).Append(",\n");
        Action<StringBuilder, List<KeyValuePair<string, long>>> dumpTop = delegate(StringBuilder sb2, List<KeyValuePair<string, long>> lst) {
            sb2.Append('[');
            for (int i = 0; i < lst.Count; i++) {
                if (i > 0) sb2.Append(", ");
                sb2.Append("{\"name\": \"").Append(JsonEsc(lst[i].Key)).Append("\", \"count\": ").Append(lst[i].Value).Append('}');
            }
            sb2.Append(']');
        };
        sj.Append("  \"top_processes\": "); dumpTop(sj, topP); sj.Append(",\n");
        sj.Append("  \"top_network_processes\": "); dumpTop(sj, topN); sj.Append(",\n");
        sj.Append("  \"top_alerts\": "); dumpTop(sj, topA); sj.Append(",\n");
        sj.Append("  \"generated_at\": \"").Append(JsonEsc(generatedAt ?? "")).Append("\"\n}\n");
        r.SessionSummaryJson = sj.ToString();

        return r;
    }

    // First timestamp in a log file.
    public static string FirstTimestamp(string file) {
        try {
            if (!File.Exists(file)) return "";
            using (StreamReader sr = OpenShared(file)) {
                string line;
                string[] f = new string[6];
                int guard = 0;
                while ((line = sr.ReadLine()) != null && guard < 50) {
                    guard++;
                    if (ReadFields(line.Trim(), f) && f[0].Length > 0) return f[0];
                }
            }
        } catch { }
        return "";
    }

    // Last timestamp in a log file (reads the tail).
    public static string LastTimestamp(string file) {
        try {
            if (!File.Exists(file)) return "";
            using (FileStream fs = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 65536)) {
                long len = fs.Length;
                long take = Math.Min(len, 256L * 1024);
                byte[] data = new byte[(int)take];
                fs.Seek(len - take, SeekOrigin.Begin);
                int read = 0;
                while (read < take) { int k = fs.Read(data, read, (int)take - read); if (k <= 0) break; read += k; }
                string[] lines = Encoding.UTF8.GetString(data, 0, read).Split('\n');
                string[] f = new string[6];
                for (int i = lines.Length - 1; i >= 0; i--) {
                    if (ReadFields(lines[i].Trim(), f) && f[0].Length > 0) return f[0];
                }
            }
        } catch { }
        return "";
    }

    // ---------------- v6.8: Daily Log Digest (last 24 hours) ----------------
    public string DigestJson = "";
    public string DigestText = "";
    public long DigestEvents = 0;
    public long DigestMs = 0;

    static void Bump(Dictionary<string, long> m, string k) {
        if (string.IsNullOrEmpty(k)) k = "(unknown)";
        long v;
        m.TryGetValue(k, out v);
        m[k] = v + 1;
    }

    static List<KeyValuePair<string, long>> TopN(Dictionary<string, long> m, int n) {
        List<KeyValuePair<string, long>> l = new List<KeyValuePair<string, long>>(m);
        l.Sort(delegate(KeyValuePair<string, long> a, KeyValuePair<string, long> b) {
            int c = b.Value.CompareTo(a.Value);
            if (c != 0) return c;
            return string.Compare(a.Key, b.Key, StringComparison.OrdinalIgnoreCase);
        });
        if (l.Count > n) l = l.GetRange(0, n);
        return l;
    }

    static string TopText(List<KeyValuePair<string, long>> l) {
        if (l.Count == 0) return "none";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < l.Count; i++) {
            if (i > 0) sb.Append(", ");
            sb.Append(l[i].Key).Append(" (").Append(l[i].Value).Append(")");
        }
        return sb.ToString();
    }

    static void AppendTopJson(StringBuilder sb, List<KeyValuePair<string, long>> l) {
        sb.Append('[');
        for (int i = 0; i < l.Count; i++) {
            if (i > 0) sb.Append(',');
            sb.Append("{\"name\":\"").Append(JsonEsc(l[i].Key)).Append("\",\"count\":").Append(l[i].Value).Append('}');
        }
        sb.Append(']');
    }

    static string NetAppFromDetail(string line, string detail) {
        string pn = GetField(line, "process_name");
        if (pn.Length > 0) return pn.Trim();
        if (string.IsNullOrEmpty(detail)) return "";
        int k = detail.IndexOf(" (PID ", StringComparison.Ordinal);
        if (k > 0) return detail.Substring(0, k).Trim();
        k = detail.IndexOf("  ", StringComparison.Ordinal);
        return (k > 0 ? detail.Substring(0, k) : detail).Trim();
    }

    static string HourLabel(DateTime t) {
        return t.ToString("h tt", CultureInfo.InvariantCulture);
    }

    // files: daily JSONL files (yesterday + today). storageText: plain-English storage line.
    public static SysWatchEngine66 DailyDigest(string[] files, DateTimeOffset now, string version, string storageText, string storageJson) {
        System.Diagnostics.Stopwatch sw = System.Diagnostics.Stopwatch.StartNew();
        SysWatchEngine66 r = new SysWatchEngine66();
        DateTimeOffset from = now.AddHours(-24);
        Dictionary<string, long> cats = new Dictionary<string, long>();
        string[] catOrder = new string[] { "PROC", "NET", "FILE", "DEV", "SVC", "PWR", "ERR", "EVT", "REG", "SYS" };
        foreach (string c0 in catOrder) cats[c0] = 0;
        Dictionary<string, long> procStarted = new Dictionary<string, long>();
        Dictionary<string, long> procAll = new Dictionary<string, long>();
        Dictionary<string, long> netApps = new Dictionary<string, long>();
        Dictionary<string, long> fileFolders = new Dictionary<string, long>();
        long[] hours = new long[24];
        DateTime[] hourStart = new DateTime[24];
        long total = 0, pStarted = 0, pStopped = 0, nOpened = 0, nClosed = 0;
        long fCreated = 0, fModified = 0, fDeleted = 0, fRenamed = 0;
        long dConn = 0, dDisc = 0, sStarted = 0, sStopped = 0, alerts = 0, pwr = 0;
        Dictionary<string, long> pwrKinds = new Dictionary<string, long>();
        long errCount = 0;
        Dictionary<string, long> errOffenders = new Dictionary<string, long>();
        List<string> errList = new List<string>();
        List<string> recentAlerts = new List<string>();
        List<string> recentAlertJson = new List<string>();
        List<string> pwrList = new List<string>();
        string oldest = "", newest = "";
        if (files != null) {
            foreach (string file in files) {
                if (string.IsNullOrEmpty(file) || !File.Exists(file)) continue;
                using (StreamReader sr = OpenShared(file)) {
                    string line;
                    string[] f = new string[8];
                    while ((line = sr.ReadLine()) != null) {
                        string l = line.Trim();
                        if (l.Length == 0) continue;
                        if (!ReadFields(l, f)) continue;
                        DateTimeOffset ts;
                        if (!ParseTs(f[0], out ts)) continue;
                        if (ts < from || ts > now.AddMinutes(5)) continue;
                        total++;
                        if (oldest.Length == 0) oldest = f[0];
                        newest = f[0];
                        string c = f[1].ToUpperInvariant();
                        string act = f[2].ToUpperInvariant();
                        string sv = f[3].ToLowerInvariant();
                        Bump(cats, c);
                        DateTime local = ts.LocalDateTime;
                        int hb = (int)Math.Floor((now.LocalDateTime - local).TotalHours);
                        hb = 23 - hb;
                        if (hb < 0) hb = 0;
                        if (hb > 23) hb = 23;
                        hours[hb]++;
                        hourStart[hb] = local;
                        bool isAlert = (c == "EVT" || c == "REG" || sv == "warning" || sv == "critical" || sv == "error");
                        if (c == "EVT" || c == "REG") {
                            alerts++;
                            recentAlerts.Add(f[0] + "  [" + c + "] " + f[2] + "  " + (f[4].Length > 140 ? f[4].Substring(0, 140) + "..." : f[4]));
                            recentAlertJson.Add("{\"timestamp\":\"" + JsonEsc(f[0]) + "\",\"category\":\"" + JsonEsc(c) + "\",\"action\":\"" + JsonEsc(f[2]) + "\",\"severity\":\"" + JsonEsc(sv) + "\",\"detail\":\"" + JsonEsc(f[4].Length > 200 ? f[4].Substring(0, 200) + "..." : f[4]) + "\",\"plain_english\":\"" + JsonEsc(f[5].Length > 240 ? f[5].Substring(0, 240) + "..." : f[5]) + "\"}");
                            if (recentAlerts.Count > 8) { recentAlerts.RemoveAt(0); recentAlertJson.RemoveAt(0); }
                        }
                        if (c == "PROC") {
                            string pn = ProcNameFromDetail(f[4]);
                            int sp = pn.IndexOf("  ", StringComparison.Ordinal);
                            if (sp > 0) pn = pn.Substring(0, sp).Trim();
                            Bump(procAll, pn);
                            if (act == "STARTED") { pStarted++; Bump(procStarted, pn); }
                            else if (act == "STOPPED") pStopped++;
                        } else if (c == "NET") {
                            if (act == "OPENED" || act == "CONNECT") nOpened++; else if (act == "CLOSED") nClosed++;
                            Bump(netApps, NetAppFromDetail(l, f[4]));
                        } else if (c == "FILE") {
                            if (act == "CREATED") fCreated++; else if (act == "MODIFIED") fModified++; else if (act == "DELETED") fDeleted++; else if (act == "RENAMED") fRenamed++;
                            string fo = GetField(l, "folder");
                            if (fo.Length == 0) {
                                string pth = f[4];
                                int arrow = pth.IndexOf(" -> ", StringComparison.Ordinal);
                                if (arrow >= 0) pth = pth.Substring(arrow + 4);
                                int bs = pth.LastIndexOf('\\');
                                fo = bs > 0 ? pth.Substring(0, bs) : pth;
                            }
                            Bump(fileFolders, fo);
                        } else if (c == "DEV") {
                            if (act == "CONNECTED") dConn++; else if (act == "DISCONNECTED") dDisc++;
                        } else if (c == "SVC") {
                            if (act == "STARTED") sStarted++; else if (act == "STOPPED") sStopped++;
                        } else if (c == "ERR") {
                            errCount++;
                            string off = f[4];
                            int cut = off.IndexOf("  [", StringComparison.Ordinal);
                            if (cut > 0) off = off.Substring(0, cut);
                            if (off.Length > 110) off = off.Substring(0, 110);
                            if (off.Length == 0) off = f[2];
                            Bump(errOffenders, off);
                            string pe = f[5];
                            if (pe.Length > 220) pe = pe.Substring(0, 220) + "...";
                            errList.Add(f[0] + "  " + pe);
                            if (errList.Count > 6) errList.RemoveAt(0);
                        } else if (c == "PWR") {
                            pwr++;
                            Bump(pwrKinds, act);
                            pwrList.Add(f[0] + "  " + f[2] + "  " + f[5]);
                            if (pwrList.Count > 8) pwrList.RemoveAt(0);
                        }
                    }
                }
            }
        }
        // busiest hour
        int best = -1; long bestN = 0;
        for (int h = 0; h < 24; h++) { if (hours[h] > bestN) { bestN = hours[h]; best = h; } }
        string busiest = "";
        if (best >= 0) {
            DateTime hs = now.LocalDateTime.AddHours(-(23 - best));
            hs = new DateTime(hs.Year, hs.Month, hs.Day, hs.Hour, 0, 0);
            busiest = hs.ToString("ddd ", CultureInfo.InvariantCulture) + HourLabel(hs) + " - " + HourLabel(hs.AddHours(1));
        }
        List<KeyValuePair<string, long>> topProc = TopN(procStarted.Count > 0 ? procStarted : procAll, 5);
        List<KeyValuePair<string, long>> topNet = TopN(netApps, 5);
        List<KeyValuePair<string, long>> topFolders = TopN(fileFolders, 3);
        long fileTotal = cats.ContainsKey("FILE") ? cats["FILE"] : 0;
        long devTotal = cats.ContainsKey("DEV") ? cats["DEV"] : 0;
        long svcTotal = cats.ContainsKey("SVC") ? cats["SVC"] : 0;

        StringBuilder o = new StringBuilder();
        o.Append("In the last 24 hours SysWatch recorded ").Append(total.ToString("N0", CultureInfo.InvariantCulture)).Append(" events.");
        if (total > 0 && busiest.Length > 0) o.Append(" The busiest hour was ").Append(busiest).Append(" with ").Append(bestN.ToString("N0", CultureInfo.InvariantCulture)).Append(" events.");
        o.Append(" Programs started ").Append(pStarted.ToString("N0", CultureInfo.InvariantCulture)).Append(" times and stopped ").Append(pStopped.ToString("N0", CultureInfo.InvariantCulture)).Append(" times");
        if (topProc.Count > 0) o.Append("; the programs started most often were ").Append(TopText(topProc));
        o.Append(". ");
        o.Append("Network connections opened ").Append(nOpened.ToString("N0", CultureInfo.InvariantCulture)).Append(" times and closed ").Append(nClosed.ToString("N0", CultureInfo.InvariantCulture)).Append(" times");
        if (topNet.Count > 0) o.Append("; the apps using the network most were ").Append(TopText(topNet));
        o.Append(". ");
        o.Append("There were ").Append(fileTotal.ToString("N0", CultureInfo.InvariantCulture)).Append(" file changes (")
         .Append(fCreated).Append(" created, ").Append(fModified).Append(" modified, ").Append(fRenamed).Append(" renamed, ").Append(fDeleted).Append(" deleted)");
        if (topFolders.Count > 0) o.Append(", mostly in ").Append(TopText(topFolders));
        o.Append(". ");
        o.Append("Devices connected ").Append(dConn).Append(" time(s) and disconnected ").Append(dDisc).Append(" time(s) (").Append(devTotal).Append(" device events). ");
        o.Append("Windows services changed ").Append(svcTotal).Append(" time(s) (").Append(sStarted).Append(" started, ").Append(sStopped).Append(" stopped). ");
        if (pwr > 0) {
            o.Append("There were ").Append(pwr).Append(" power, sleep or sign-in events (");
            List<KeyValuePair<string, long>> pk = TopN(pwrKinds, 9);
            for (int i = 0; i < pk.Count; i++) { if (i > 0) o.Append(", "); o.Append(pk[i].Value).Append(" ").Append(pk[i].Key.ToLowerInvariant()); }
            o.Append("). ");
        } else {
            o.Append("No sleep, wake, sign-in or power events were recorded. ");
        }
        o.Append(alerts == 0 ? "There were no alerts." : ("There were " + alerts + " alert(s) (warnings, errors or startup changes)."));
        if (errCount == 0) o.Append(" No Windows errors or crashes were recorded in the Errors stream.");
        else o.Append(" There were " + errCount + " Windows error or crash event(s) in the Errors stream.");
        string overview = o.ToString();

        string gen = now.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture);
        StringBuilder j = new StringBuilder(8192);
        j.Append("{\"ok\":true,\"version\":\"").Append(JsonEsc(version ?? "")).Append("\",\"engine\":\"csharp-v7.4\",");
        j.Append("\"generated_at\":\"").Append(gen).Append("\",");
        j.Append("\"window_start\":\"").Append(from.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture)).Append("\",");
        j.Append("\"window_end\":\"").Append(gen).Append("\",");
        j.Append("\"window_hours\":24,");
        j.Append("\"files\":[");
        if (files != null) { for (int i = 0; i < files.Length; i++) { if (i > 0) j.Append(','); j.Append('"').Append(JsonEsc(files[i] ?? "")).Append('"'); } }
        j.Append("],");
        j.Append("\"oldest_event\":\"").Append(JsonEsc(oldest)).Append("\",\"newest_event\":\"").Append(JsonEsc(newest)).Append("\",");
        j.Append("\"total_events\":").Append(total).Append(',');
        j.Append("\"busiest_hour\":\"").Append(JsonEsc(busiest)).Append("\",\"busiest_hour_events\":").Append(bestN).Append(',');
        j.Append("\"overview\":\"").Append(JsonEsc(overview)).Append("\",");
        j.Append("\"categories\":{");
        for (int i = 0; i < catOrder.Length; i++) { if (i > 0) j.Append(','); long v; cats.TryGetValue(catOrder[i], out v); j.Append('"').Append(catOrder[i]).Append("\":").Append(v); }
        foreach (KeyValuePair<string, long> kv in cats) { bool known = false; foreach (string c0 in catOrder) if (c0 == kv.Key) known = true; if (!known) j.Append(",\"").Append(JsonEsc(kv.Key)).Append("\":").Append(kv.Value); }
        j.Append("},");
        j.Append("\"activity\":{\"programs_started\":").Append(pStarted).Append(",\"programs_stopped\":").Append(pStopped);
        j.Append(",\"connections_opened\":").Append(nOpened).Append(",\"connections_closed\":").Append(nClosed);
        j.Append(",\"files_created\":").Append(fCreated).Append(",\"files_modified\":").Append(fModified).Append(",\"files_renamed\":").Append(fRenamed).Append(",\"files_deleted\":").Append(fDeleted);
        j.Append(",\"devices_connected\":").Append(dConn).Append(",\"devices_disconnected\":").Append(dDisc);
        j.Append(",\"services_started\":").Append(sStarted).Append(",\"services_stopped\":").Append(sStopped);
        j.Append(",\"power_events\":").Append(pwr).Append(",\"alerts\":").Append(alerts).Append("},");
        j.Append("\"top_processes\":"); AppendTopJson(j, topProc); j.Append(',');
        j.Append("\"top_network_apps\":"); AppendTopJson(j, topNet); j.Append(',');
        j.Append("\"top_file_folders\":"); AppendTopJson(j, topFolders); j.Append(',');
        j.Append("\"recent_alerts\":[");
        for (int i = recentAlertJson.Count - 1, k = 0; i >= 0; i--, k++) { if (k > 0) j.Append(','); j.Append(recentAlertJson[i]); }
        j.Append("],");
        j.Append("\"errors\":{\"count\":").Append(errCount).Append(",\"top\":"); AppendTopJson(j, TopN(errOffenders, 5)); j.Append(",\"recent\":[");
        for (int i = errList.Count - 1, k = 0; i >= 0; i--, k++) { if (k > 0) j.Append(','); j.Append('"').Append(JsonEsc(errList[i])).Append('"'); }
        j.Append("]},");
        j.Append("\"power_events\":[");
        for (int i = pwrList.Count - 1, k = 0; i >= 0; i--, k++) { if (k > 0) j.Append(','); j.Append('"').Append(JsonEsc(pwrList[i])).Append('"'); }
        j.Append("],");
        j.Append("\"hourly\":[");
        for (int h = 0; h < 24; h++) {
            DateTime hs = now.LocalDateTime.AddHours(-(23 - h));
            if (h > 0) j.Append(',');
            j.Append("{\"hour\":\"").Append(hs.ToString("MM-dd HH:00", CultureInfo.InvariantCulture)).Append("\",\"events\":").Append(hours[h]).Append('}');
        }
        j.Append("],");
        j.Append("\"storage\":").Append(string.IsNullOrEmpty(storageJson) ? "null" : storageJson).Append(',');
        sw.Stop();
        j.Append("\"generation_ms\":").Append(sw.ElapsedMilliseconds).Append('}');
        r.DigestJson = j.ToString();

        string nl = "\r\n";
        StringBuilder t = new StringBuilder(4096);
        t.Append("SysWatch ").Append(version).Append(" - Daily Log Digest (Last 24 Hours)").Append(nl);
        t.Append("=====================================================").Append(nl);
        t.Append("Generated : ").Append(LocalText(now)).Append(nl);
        t.Append("Window    : ").Append(LocalText(from)).Append("  to  ").Append(LocalText(now)).Append(nl).Append(nl);
        t.Append(overview).Append(nl).Append(nl);
        t.Append("Category breakdown").Append(nl);
        for (int i = 0; i < catOrder.Length; i++) { long v; cats.TryGetValue(catOrder[i], out v); t.Append("  ").Append(catOrder[i].PadRight(5)).Append(" ").Append(v.ToString("N0", CultureInfo.InvariantCulture)).Append(nl); }
        t.Append(nl).Append("Top 5 programs started").Append(nl);
        if (topProc.Count == 0) t.Append("  none").Append(nl);
        foreach (KeyValuePair<string, long> kv in topProc) t.Append("  ").Append(kv.Value.ToString().PadLeft(7)).Append("  ").Append(kv.Key).Append(nl);
        t.Append(nl).Append("Top 5 network apps").Append(nl);
        if (topNet.Count == 0) t.Append("  none").Append(nl);
        foreach (KeyValuePair<string, long> kv in topNet) t.Append("  ").Append(kv.Value.ToString().PadLeft(7)).Append("  ").Append(kv.Key).Append(nl);
        t.Append(nl).Append("Recent alerts (newest first)").Append(nl);
        if (recentAlerts.Count == 0) t.Append("  none").Append(nl);
        for (int i = recentAlerts.Count - 1; i >= 0; i--) t.Append("  ").Append(recentAlerts[i]).Append(nl);
        t.Append(nl).Append("Errors and crashes (newest first)").Append(nl);
        t.Append("  count: ").Append(errCount).Append(nl);
        foreach (KeyValuePair<string, long> kv in TopN(errOffenders, 5)) t.Append("  ").Append(kv.Value.ToString().PadLeft(7)).Append("  ").Append(kv.Key).Append(nl);
        for (int i = errList.Count - 1; i >= 0; i--) t.Append("  ").Append(errList[i]).Append(nl);
        t.Append(nl).Append("Power, sleep and sign-in events (newest first)").Append(nl);
        if (pwrList.Count == 0) t.Append("  none").Append(nl);
        for (int i = pwrList.Count - 1; i >= 0; i--) t.Append("  ").Append(pwrList[i]).Append(nl);
        t.Append(nl).Append("Storage and 250 MB rotation").Append(nl).Append("  ").Append(storageText ?? "").Append(nl);
        r.DigestText = t.ToString();
        r.DigestEvents = total;
        r.DigestMs = sw.ElapsedMilliseconds;
        return r;
    }

    // ---------------- v7.4: time range + multi-select categories ----------------
    public string RangeError = "";

    static string ReadAllShared(string file) {
        using (FileStream fs = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 20))
        using (StreamReader sr = new StreamReader(fs, Encoding.UTF8, true, 1 << 20)) {
            return sr.ReadToEnd();
        }
    }

    // Parse the category filter: "ALL", "NET", or a comma list like "PROC,NET".
    // Returns null for ALL. ALERTS means REG + EVT.
    static HashSet<string> ParseCategorySet(string category, out string normalized) {
        HashSet<string> set = new HashSet<string>();
        List<string> order = new List<string>();
        string raw = (category ?? "ALL");
        string[] parts = raw.Split(new char[] { ',', '|', ';', ' ' }, StringSplitOptions.RemoveEmptyEntries);
        bool all = parts.Length == 0;
        foreach (string p in parts) {
            string c = NormalizeCategory(p);
            if (c == "ALL" || c == "WATCHLIST") { all = true; break; }
            if (!set.Contains(c)) { set.Add(c); order.Add(c); }
        }
        if (all || set.Count == 0) { normalized = "ALL"; return null; }
        normalized = string.Join(",", order.ToArray());
        return set;
    }

    static bool CategoryMatches(HashSet<string> set, string c) {
        if (set == null) return true;
        if (set.Contains(c)) return true;
        if ((c == "REG" || c == "EVT" || c == "SYS") && set.Contains("ALERTS")) return true;
        return false;
    }

    static bool ParseBound(string s, out DateTimeOffset dto) {
        dto = DateTimeOffset.MinValue;
        if (string.IsNullOrEmpty(s)) return false;
        return DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.AssumeLocal, out dto);
    }

    class ScanResult {
        public List<string> Matched = new List<string>();
        public List<string[]> Fields = new List<string[]>();
        public long cAll, cFile, cProc, cNet, cSvc, cReg, cEvt, cSys, cDev, cPwr, cErr, cAlerts, cCrit;
        public string Oldest = "", Newest = "";
        public long MatchedTotal = 0;
    }

    // v7.4: byte-level helpers so a 150 MB daily log (360k lines) is scanned without
    // creating a string per line. Only the rows that are returned are decoded.
    static readonly byte[] KTimestamp = Encoding.ASCII.GetBytes("\"timestamp\":\"");
    static readonly byte[] KCategory = Encoding.ASCII.GetBytes("\"category\":\"");
    static readonly byte[] KSeverity = Encoding.ASCII.GetBytes("\"severity\":\"");

    static byte[] ReadAllBytesShared(string file) {
        using (FileStream fs = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 20)) {
            byte[] data = new byte[fs.Length];
            int off = 0;
            while (off < data.Length) {
                int k = fs.Read(data, off, data.Length - off);
                if (k <= 0) break;
                off += k;
            }
            if (off < data.Length) Array.Resize(ref data, off);
            return data;
        }
    }

    // Find a top-level "key":" value start within [s, e). Returns -1 if missing.
    static int FindKeyValue(byte[] d, int s, int e, byte[] key) {
        int limit = e - key.Length;
        for (int i = s; i <= limit; i++) {
            if (d[i] != (byte)'"') continue;
            bool m = true;
            for (int j = 1; j < key.Length; j++) {
                if (d[i + j] != key[j]) { m = false; break; }
            }
            if (m) return i + key.Length;
        }
        return -1;
    }

    static int Digit(byte b) { return (b >= (byte)'0' && b <= (byte)'9') ? b - (byte)'0' : -1; }

    // Parse "yyyy-MM-ddTHH:mm:ss" (+ optional fraction) + offset into UTC ticks. long.MinValue if bad.
    static long TsTicksUtc(byte[] d, int p, int e) {
        if (p < 0 || p + 19 > e) return long.MinValue;
        int[] v = new int[14];
        int[] idx = new int[] { 0, 1, 2, 3, 5, 6, 8, 9, 11, 12, 14, 15, 17, 18 };
        for (int k = 0; k < 14; k++) {
            int dg = Digit(d[p + idx[k]]);
            if (dg < 0) return long.MinValue;
            v[k] = dg;
        }
        int year = v[0] * 1000 + v[1] * 100 + v[2] * 10 + v[3];
        int mon = v[4] * 10 + v[5];
        int day = v[6] * 10 + v[7];
        int hh = v[8] * 10 + v[9];
        int mi = v[10] * 10 + v[11];
        int ss = v[12] * 10 + v[13];
        if (year < 1 || mon < 1 || mon > 12 || day < 1 || day > 31 || hh > 23 || mi > 59 || ss > 60) return long.MinValue;
        if (ss == 60) ss = 59;
        long ticks;
        try { ticks = new DateTime(year, mon, day, hh, mi, ss, DateTimeKind.Utc).Ticks; } catch { return long.MinValue; }
        int q = p + 19;
        if (q < e && d[q] == (byte)'.') { q++; while (q < e && Digit(d[q]) >= 0) q++; }
        if (q < e && (d[q] == (byte)'+' || d[q] == (byte)'-')) {
            if (q + 5 < e + 1 && q + 4 <= e) {
                int oh1 = Digit(d[q + 1]), oh2 = Digit(d[q + 2]);
                int om1 = (q + 4 < e) ? Digit(d[q + 4]) : -1, om2 = (q + 5 < e) ? Digit(d[q + 5]) : -1;
                if (oh1 >= 0 && oh2 >= 0 && om1 >= 0 && om2 >= 0) {
                    int offMin = (oh1 * 10 + oh2) * 60 + (om1 * 10 + om2);
                    if (d[q] == (byte)'+') ticks -= offMin * TimeSpan.TicksPerMinute;
                    else ticks += offMin * TimeSpan.TicksPerMinute;
                }
            }
        } else if (q < e && d[q] == (byte)'Z') {
            // UTC
        } else {
            ticks -= TimeZoneInfo.Local.GetUtcOffset(DateTime.Now).Ticks;
        }
        return ticks;
    }

    static string TsText(byte[] d, int p, int e) {
        if (p < 0) return "";
        int q = p;
        while (q < e && d[q] != (byte)'"') q++;
        return Encoding.UTF8.GetString(d, p, q - p);
    }

    static string CatText(byte[] d, int p, int e) {
        if (p < 0) return "";
        int q = p;
        while (q < e && d[q] != (byte)'"') q++;
        return Encoding.ASCII.GetString(d, p, q - p).ToUpperInvariant();
    }

    // Scan one or more daily JSONL files (oldest day first). Counts cover the time window
    // (before category / keyword filters). Matched lines are chronological.
    static ScanResult ScanRange(string[] files, HashSet<string> cats, string q, HashSet<string> sevSet, bool alertsOnly,
                                string sinceIso, string untilIso, bool keepFields, int keepLast) {
        ScanResult s = new ScanResult();
        long matchedTotal = 0;
        int ringPos = 0;
        bool ring = keepLast > 0;
        List<byte[]> datas = new List<byte[]>();
        List<int> refFile = new List<int>();
        List<int> refStart = new List<int>();
        List<int> refLen = new List<int>();
        DateTimeOffset since, until;
        bool hasSince = ParseBound(sinceIso, out since);
        bool hasUntil = ParseBound(untilIso, out until);
        long sinceTicks = hasSince ? since.UtcTicks : long.MinValue;
        long untilTicks = hasUntil ? until.UtcTicks : long.MaxValue;
        long stopTicks = hasUntil ? until.AddSeconds(5).UtcTicks : long.MaxValue;
        bool windowed = hasSince || hasUntil;
        bool pastEnd = false;
        byte[] qBytes = null;
        if (q != null) qBytes = Encoding.UTF8.GetBytes(q);
        if (files == null) return s;
        foreach (string file in files) {
            if (string.IsNullOrEmpty(file) || !File.Exists(file)) continue;
            if (pastEnd) break;
            byte[] d = ReadAllBytesShared(file);
            datas.Add(d);
            int n = d.Length;
            int start = 0;
            if (n >= 3 && d[0] == 0xEF && d[1] == 0xBB && d[2] == 0xBF) start = 3;
            while (start < n) {
                int nl = Array.IndexOf(d, (byte)'\n', start);
                if (nl < 0) nl = n;
                int end = nl;
                while (end > start && (d[end - 1] == (byte)'\r' || d[end - 1] == (byte)' ' || d[end - 1] == (byte)'\t')) end--;
                int ls = start;
                while (ls < end && (d[ls] == (byte)' ' || d[ls] == (byte)'\t')) ls++;
                start = nl + 1;
                if (end - ls < 2 || d[ls] != (byte)'{') continue;
                int tp = FindKeyValue(d, ls, end, KTimestamp);
                int cp = FindKeyValue(d, ls, end, KCategory);
                if (cp < 0) continue;
                long tt = long.MinValue;
                if (windowed) {
                    tt = TsTicksUtc(d, tp, end);
                    if (tt == long.MinValue) continue;
                    if (hasSince && tt < sinceTicks) continue;
                    if (hasUntil && tt > untilTicks) {
                        if (tt > stopTicks) { pastEnd = true; break; }
                        continue;
                    }
                }
                if (s.cAll == 0) s.Oldest = TsText(d, tp, end);
                s.Newest = TsText(d, tp, end);
                s.cAll++;
                string c = CatText(d, cp, end);
                int sp = FindKeyValue(d, ls, end, KSeverity);
                string sv = "";
                if (sp >= 0) {
                    int sq = sp;
                    while (sq < end && d[sq] != (byte)'"') sq++;
                    sv = Encoding.ASCII.GetString(d, sp, sq - sp).ToLowerInvariant();
                }
                if (c == "FILE") s.cFile++;
                else if (c == "PROC") s.cProc++;
                else if (c == "NET") s.cNet++;
                else if (c == "SVC") s.cSvc++;
                else if (c == "REG") { s.cReg++; s.cAlerts++; if (sv == "critical" || sv == "error") s.cCrit++; }
                else if (c == "EVT") { s.cEvt++; s.cAlerts++; if (sv == "critical" || sv == "error") s.cCrit++; }
                else if (c == "SYS") { s.cSys++; s.cAlerts++; }
                else if (c == "DEV") s.cDev++;
                else if (c == "PWR") s.cPwr++;
                else if (c == "ERR") s.cErr++;
                if (alertsOnly && c != "REG" && c != "EVT" && c != "SYS") continue;
                if (!CategoryMatches(cats, c)) continue;
                if (sevSet != null && !sevSet.Contains(sv)) continue;
                string l = null;
                if (q != null) {
                    l = Encoding.UTF8.GetString(d, ls, end - ls);
                    if (l.ToLowerInvariant().IndexOf(q, StringComparison.Ordinal) < 0) continue;
                }
                matchedTotal++;
                int fi = datas.Count - 1;
                if (!ring || refStart.Count < keepLast) {
                    refFile.Add(fi); refStart.Add(ls); refLen.Add(end - ls);
                } else {
                    refFile[ringPos] = fi; refStart[ringPos] = ls; refLen[ringPos] = end - ls;
                    ringPos++;
                    if (ringPos >= keepLast) ringPos = 0;
                }
            }
        }
        // Decode only the kept rows, back in chronological order.
        int keptN = refStart.Count;
        int rot = (ring && keptN == keepLast) ? ringPos : 0;
        for (int k = 0; k < keptN; k++) {
            int idx = (rot + k) % keptN; if (keptN == 0) break;
            s.Matched.Add(Encoding.UTF8.GetString(datas[refFile[idx]], refStart[idx], refLen[idx]));
        }
        if (keepFields) {
            s.Fields = new List<string[]>(s.Matched.Count);
            string[] f = new string[8];
            foreach (string l in s.Matched) {
                ReadFields(l, f);
                s.Fields.Add((string[])f.Clone());
            }
        }
        s.MatchedTotal = matchedTotal;
        return s;
    }

    static string NormQ(string query) {
        string q = string.IsNullOrEmpty(query) ? null : query.Trim().ToLowerInvariant();
        if (q != null && q.Length == 0) q = null;
        return q;
    }

    // v7.4: /api/events with time range and/or multi-select categories.
    public static SysWatchEngine66 QueryEventsRange(string[] files, string category, string query, string severity, bool alertsOnly,
            int limit, int offset, string date, string today, string[] dates, string generatedAt,
            string rangeName, string sinceIso, string untilIso, bool historical) {
        SysWatchEngine66 r = new SysWatchEngine66();
        string cat;
        HashSet<string> cats = ParseCategorySet(category, out cat);
        r.Category = cat;
        string q = NormQ(query);
        HashSet<string> sevSet = null;
        if (!string.IsNullOrEmpty(severity)) {
            foreach (string sp in severity.Split(',')) {
                string sv = sp.Trim().ToLowerInvariant();
                if (sv.Length > 0) {
                    if (sevSet == null) sevSet = new HashSet<string>();
                    sevSet.Add(sv);
                }
            }
        }
        ScanResult s = ScanRange(files, cats, q, sevSet, alertsOnly, sinceIso, untilIso, false, offset + limit);
        int matchedAll = (int)s.MatchedTotal;
        r.TotalDay = (int)s.cAll;
        r.Matched = matchedAll;
        if (offset < 0) offset = 0;
        if (limit < 1) limit = 1;
        int startIdx = s.Matched.Count - 1 - offset;
        int take = 0;
        if (startIdx >= 0) take = Math.Min(limit, startIdx + 1);
        r.Rows = take;
        StringBuilder sb = new StringBuilder(Math.Max(512, take * 240 + 900));
        sb.Append("{");
        sb.Append("\"date\":\"").Append(JsonEsc(date ?? "")).Append("\",");
        sb.Append("\"today\":\"").Append(JsonEsc(today ?? "")).Append("\",");
        sb.Append("\"dates\":[");
        if (dates != null) {
            for (int di = 0; di < dates.Length; di++) {
                if (di > 0) sb.Append(',');
                sb.Append('"').Append(JsonEsc(dates[di] ?? "")).Append('"');
            }
        }
        sb.Append("],");
        sb.Append("\"category\":\"").Append(JsonEsc(cat)).Append("\",");
        sb.Append("\"categories\":[");
        if (cats != null) {
            string[] cl = cat.Split(',');
            for (int ci = 0; ci < cl.Length; ci++) { if (ci > 0) sb.Append(','); sb.Append('"').Append(JsonEsc(cl[ci])).Append('"'); }
        }
        sb.Append("],");
        sb.Append("\"range\":\"").Append(JsonEsc(rangeName ?? "")).Append("\",");
        sb.Append("\"since\":\"").Append(JsonEsc(sinceIso ?? "")).Append("\",");
        sb.Append("\"until\":\"").Append(JsonEsc(untilIso ?? "")).Append("\",");
        sb.Append("\"historical\":").Append(historical ? "true" : "false").Append(',');
        sb.Append("\"files_scanned\":[");
        if (files != null) {
            bool first = true;
            foreach (string fp in files) {
                if (string.IsNullOrEmpty(fp) || !File.Exists(fp)) continue;
                if (!first) sb.Append(',');
                first = false;
                sb.Append('"').Append(JsonEsc(Path.GetFileName(fp))).Append('"');
            }
        }
        sb.Append("],");
        sb.Append("\"oldest_in_range\":\"").Append(JsonEsc(s.Oldest)).Append("\",");
        sb.Append("\"newest_in_range\":\"").Append(JsonEsc(s.Newest)).Append("\",");
        sb.Append("\"query\":\"").Append(JsonEsc(q ?? "")).Append("\",");
        sb.Append("\"severity\":\"").Append(JsonEsc(severity ?? "")).Append("\",");
        sb.Append("\"limit\":").Append(limit).Append(',');
        sb.Append("\"offset\":").Append(offset).Append(',');
        sb.Append("\"total_day\":").Append(s.cAll).Append(',');
        sb.Append("\"total_in_range\":").Append(s.cAll).Append(',');
        sb.Append("\"total_matching\":").Append(matchedAll).Append(',');
        sb.Append("\"returned\":").Append(take).Append(',');
        sb.Append("\"counts\":{");
        sb.Append("\"ALL\":").Append(s.cAll);
        sb.Append(",\"FILE\":").Append(s.cFile);
        sb.Append(",\"PROC\":").Append(s.cProc);
        sb.Append(",\"NET\":").Append(s.cNet);
        sb.Append(",\"SVC\":").Append(s.cSvc);
        sb.Append(",\"REG\":").Append(s.cReg);
        sb.Append(",\"EVT\":").Append(s.cEvt);
        sb.Append(",\"SYS\":").Append(s.cSys);
        sb.Append(",\"DEV\":").Append(s.cDev);
        sb.Append(",\"PWR\":").Append(s.cPwr);
        sb.Append(",\"ERR\":").Append(s.cErr);
        sb.Append(",\"ALERTS\":").Append(s.cAlerts);
        sb.Append("},");
        sb.Append("\"critical_count\":").Append(s.cCrit).Append(',');
        sb.Append("\"engine\":\"csharp-v7.4\",");
        sb.Append("\"generated_at\":\"").Append(JsonEsc(generatedAt ?? "")).Append("\",");
        sb.Append("\"events\":[");
        for (int k = 0; k < take; k++) {
            if (k > 0) sb.Append(',');
            sb.Append(s.Matched[startIdx - k]);
        }
        sb.Append("]}");
        r.Body = new UTF8Encoding(false).GetBytes(sb.ToString());
        return r;
    }

    // v7.4: /api/export with time range and/or multi-select categories. Newest first.
    public static SysWatchEngine66 BuildRange(string[] files, string format, string category, string query, bool alertsOnly, int limit,
            string date, string version, string generatedAt, string rangeName, string sinceIso, string untilIso) {
        SysWatchEngine66 r = new SysWatchEngine66();
        string cat;
        HashSet<string> cats = ParseCategorySet(category, out cat);
        r.Category = cat;
        string q = NormQ(query);
        ScanResult s = ScanRange(files, cats, q, null, alertsOnly, sinceIso, untilIso, format == "csv", limit);
        r.TotalDay = (int)s.cAll;
        r.Matched = (int)s.MatchedTotal;
        int take = limit;
        if (take > s.Matched.Count) take = s.Matched.Count;
        if (take < 0) take = 0;
        r.Rows = take;
        int last = s.Matched.Count - 1;
        StringBuilder sb = new StringBuilder(Math.Max(256, take * 220));
        if (format == "csv") {
            sb.Append("timestamp,category,action,severity,detail,plain_english\r\n");
            for (int k = 0; k < take; k++) {
                string[] f = s.Fields[last - k];
                for (int j = 0; j < 6; j++) {
                    if (j > 0) sb.Append(',');
                    CsvField(sb, f[j]);
                }
                sb.Append("\r\n");
            }
        } else if (format == "jsonl") {
            for (int k = 0; k < take; k++) {
                sb.Append(s.Matched[last - k]);
                sb.Append('\n');
            }
        } else {
            sb.Append("{\n    \"report\": \"SysWatch filtered report\",\n");
            sb.Append("    \"version\": \"").Append(version).Append("\",\n");
            sb.Append("    \"date\": \"").Append(JsonEsc(date ?? "")).Append("\",\n");
            sb.Append("    \"range\": \"").Append(JsonEsc(rangeName ?? "")).Append("\",\n");
            sb.Append("    \"since\": \"").Append(JsonEsc(sinceIso ?? "")).Append("\",\n");
            sb.Append("    \"until\": \"").Append(JsonEsc(untilIso ?? "")).Append("\",\n");
            sb.Append("    \"category\": \"").Append(JsonEsc(cat)).Append("\",\n");
            sb.Append("    \"query\": \"").Append(JsonEsc(query ?? "")).Append("\",\n");
            sb.Append("    \"alerts_only\": ").Append(alertsOnly ? "true" : "false").Append(",\n");
            sb.Append("    \"total_day\": ").Append(r.TotalDay).Append(",\n");
            sb.Append("    \"exported\": ").Append(take).Append(",\n");
            sb.Append("    \"generated_at\": \"").Append(generatedAt).Append("\",\n");
            sb.Append("    \"events\": [");
            for (int k = 0; k < take; k++) {
                if (k > 0) sb.Append(',');
                sb.Append(s.Matched[last - k]);
            }
            sb.Append("]\n}\n");
        }
        r.Body = new UTF8Encoding(false).GetBytes(sb.ToString());
        return r;
    }
}
'@ -ErrorAction Stop
    }
    $script:ExportScanReady = [bool]('SysWatchEngine66' -as [type])
} catch {
    $script:ExportScanReady = $false
}

# v6.4: write a byte array to the HTTP response in 64 KB chunks.
function Send-ChunkedBytes {
    param($Context, [int]$Code, [string]$ContentType, [byte[]]$Bytes)
    $res = $Context.Response
    try {
        $res.StatusCode = $Code
        $res.ContentType = $ContentType
        $res.Headers['Cache-Control'] = 'no-store'
        $res.Headers['X-Content-Type-Options'] = 'nosniff'
        $res.ContentLength64 = $Bytes.Length
        if ($Context.Request.HttpMethod -ne 'HEAD') {
            $chunk = 65536
            $off = 0
            while ($off -lt $Bytes.Length) {
                $n = [Math]::Min($chunk, $Bytes.Length - $off)
                $res.OutputStream.Write($Bytes, $off, $n)
                $off += $n
            }
        }
    } finally {
        try { $res.OutputStream.Close() } catch { }
        try { $res.Close() } catch { }
    }
}


# =====================================================================
#  v7.4: TIME RANGE + MULTI-SELECT CATEGORIES
# =====================================================================
#  /api/events and /api/export accept:
#    range=15m | 1h | today | yesterday | custom   (custom uses since / until)
#    since=<ISO or yyyy-MM-ddTHH:mm>  until=<ISO or yyyy-MM-ddTHH:mm>
#    category=PROC,NET,...   (comma list; ALERTS = REG + EVT)
#  Without range/since/until/multi category the old single-day path is used.

function ConvertTo-RangeTime {
    param([string]$Text)
    if (-not $Text) { return $null }
    $t = $Text.Trim()
    if (-not $t) { return $null }
    $dto = [datetimeoffset]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AssumeLocal
    if ([datetimeoffset]::TryParse($t, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$dto)) { return $dto }
    $n = 0L
    if ($t -match '^\d{10,13}$' -and [long]::TryParse($t, [ref]$n)) {
        try {
            if ($t.Length -ge 13) { return [datetimeoffset]::FromUnixTimeMilliseconds($n).ToLocalTime() }
            return [datetimeoffset]::FromUnixTimeSeconds($n).ToLocalTime()
        } catch { return $null }
    }
    return $null
}

function Format-RangeIso {
    param($Dto)
    if ($null -eq $Dto) { return '' }
    return ([datetimeoffset]$Dto).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
}

# Returns $null when the request does not use v7.4 range / multi-category features.
# Otherwise: active, range, since, until (DateTimeOffset or $null), since_iso, until_iso,
#            historical, files, date, multi, error
function Resolve-EventRange {
    param($Query)
    $rangeRaw = (Get-QueryValue $Query 'range' '').Trim().ToLowerInvariant()
    $sinceRaw = (Get-QueryValue $Query 'since' '').Trim()
    if (-not $sinceRaw) { $sinceRaw = (Get-QueryValue $Query 'from' '').Trim() }
    $untilRaw = (Get-QueryValue $Query 'until' '').Trim()
    if (-not $untilRaw) { $untilRaw = (Get-QueryValue $Query 'to' '').Trim() }
    $catRaw = (Get-QueryValue $Query 'category' 'ALL').Trim().ToUpperInvariant()
    $multi = ($catRaw -match '[,|;]')
    if (-not $rangeRaw -and -not $sinceRaw -and -not $untilRaw -and -not $multi) { return $null }

    $now = [datetimeoffset](Get-Date)
    $todayStart = [datetimeoffset]::new($now.Year, $now.Month, $now.Day, 0, 0, 0, $now.Offset)
    $range = $rangeRaw
    if ($range -eq 'last15' -or $range -eq 'last15m' -or $range -eq '15min' -or $range -eq 'last-15-min') { $range = '15m' }
    if ($range -eq 'hour' -or $range -eq 'last1h' -or $range -eq '60m' -or $range -eq 'last-hour') { $range = '1h' }
    if ($range -eq 'live' -or $range -eq 'all' -or $range -eq 'day') { $range = '' }
    if (-not $range -and ($sinceRaw -or $untilRaw)) { $range = 'custom' }

    $since = $null; $until = $null; $err = ''
    $hist = $false
    switch ($range) {
        '15m' { $since = $now.AddMinutes(-15); $until = $null }
        '1h'  { $since = $now.AddHours(-1); $until = $null }
        'today' { $since = $todayStart; $until = $null }
        'yesterday' { $since = $todayStart.AddDays(-1); $until = $todayStart.AddSeconds(-1); $hist = $true }
        'custom' {
            if ($sinceRaw) {
                $since = ConvertTo-RangeTime $sinceRaw
                if ($null -eq $since) { $err = 'Could not read the start time (since). Use a date and time like 2026-12-28T09:00.' }
            }
            if ($untilRaw) {
                $until = ConvertTo-RangeTime $untilRaw
                if ($null -eq $until) { $err = 'Could not read the end time (until). Use a date and time like 2026-12-28T10:00.' }
                elseif ($untilRaw -match '^\d{4}-\d{2}-\d{2}$') { $until = $until.AddDays(1).AddSeconds(-1) }
                elseif ($untilRaw -match 'T\d{2}:\d{2}$' -or $untilRaw -match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$') { $until = $until.AddSeconds(59) }
            }
            if ($null -ne $since -and $null -ne $until -and $until -lt $since) { $tmp = $since; $since = $until; $until = $tmp }
            if ($null -ne $until -and $until -lt $now.AddMinutes(-1)) { $hist = $true }
            if ($null -eq $since -and $null -eq $until -and -not $err) { $range = '' }
        }
        '' { }
        default { $err = 'Unknown range. Use range=15m, 1h, today, yesterday or custom (with since / until).' }
    }

    $today = $now.ToString('yyyy-MM-dd')
    $files = New-Object System.Collections.ArrayList
    $dateLabel = $today
    if ($range) {
        # Pick the daily files that can hold events in [since, until].
        $firstDay = $todayStart
        if ($null -ne $since) { $firstDay = [datetimeoffset]::new($since.Year, $since.Month, $since.Day, 0, 0, 0, $since.Offset) }
        else {
            $datesAll = @(Get-LogDates)
            if ($datesAll.Count -gt 0) {
                $od = [datetime]::ParseExact($datesAll[$datesAll.Count - 1], 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
                $firstDay = [datetimeoffset]::new($od.Year, $od.Month, $od.Day, 0, 0, 0, $now.Offset)
            }
        }
        $lastDay = $todayStart
        if ($null -ne $until -and $until -lt $todayStart) { $lastDay = [datetimeoffset]::new($until.Year, $until.Month, $until.Day, 0, 0, 0, $until.Offset) }
        # A daily file is named by the day it was written; include one neighbour day on each
        # side so events written right around midnight are not missed (time filter still applies).
        # Daily files are named by the day they were written, and a new day's file can start
        # with a few events stamped just before midnight, so include the day after the range end.
        # The scan stops early once timestamps pass 'until', so that extra file costs almost nothing.
        $d = $firstDay
        $end = $lastDay.AddDays(1)
        if ($end -gt $todayStart) { $end = $todayStart }
        $guard = 0
        while ($d -le $end -and $guard -lt 400) {
            $f = Join-Path $LogPath ('syswatch-' + $d.ToString('yyyy-MM-dd') + '.jsonl')
            if (Test-Path -LiteralPath $f -PathType Leaf) { [void]$files.Add($f) }
            $d = $d.AddDays(1)
            $guard++
        }
        if ($null -ne $since) { $dateLabel = $since.ToString('yyyy-MM-dd') }
    } else {
        # Multi-select categories on one day (the normal date picker).
        $date = Get-QueryValue $Query 'date' $today
        if (-not $date -or $date -notmatch '^\d{4}-\d{2}-\d{2}$') { $date = $today }
        $dateLabel = $date
        $dd = [datetime]::ParseExact($date, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
        foreach ($off in @(-1, 0, 1)) {
            $f = Join-Path $LogPath ('syswatch-' + $dd.AddDays($off).ToString('yyyy-MM-dd') + '.jsonl')
            if ($off -eq 0) { if (Test-Path -LiteralPath $f -PathType Leaf) { [void]$files.Add($f) }; continue }
        }
        # Only the chosen day: keep old single-day semantics for multi-select without a range.
        $files = New-Object System.Collections.ArrayList
        [void]$files.Add((Join-Path $LogPath ('syswatch-' + $date + '.jsonl')))
        if ($date -ne $today) { $hist = $true }
    }
    return [ordered]@{
        active = $true; range = $range; since = $since; until = $until
        since_iso = (Format-RangeIso $since); until_iso = (Format-RangeIso $until)
        historical = $hist; files = [string[]]@($files.ToArray()); date = $dateLabel; multi = $multi; error = $err
    }
}

# v6.8: fast C#-powered /api/events handler (falls back to Get-EventsResponse only if C# failed to load).
function Send-EventsFast {
    param($Context, $Query)
    if ($script:ExportScanReady) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $today = (Get-Date).ToString('yyyy-MM-dd')
        $date = Get-QueryValue $Query 'date' $today
        if (-not $date -or $date -notmatch '^\d{4}-\d{2}-\d{2}$') { $date = $today }
        $limit = 250
        $parsedLimit = 0
        if ([int]::TryParse((Get-QueryValue $Query 'limit' '250'), [ref]$parsedLimit)) { $limit = $parsedLimit }
        if ($limit -lt 1) { $limit = 1 }
        if ($limit -gt 5000) { $limit = 5000 }
        $offset = 0
        $parsedOffset = 0
        if ([int]::TryParse((Get-QueryValue $Query 'offset' '0'), [ref]$parsedOffset)) { $offset = $parsedOffset }
        if ($offset -lt 0) { $offset = 0 }
        $category = (Get-QueryValue $Query 'category' 'ALL').Trim().ToUpperInvariant()
        if (-not $category) { $category = 'ALL' }
        $q = (Get-QueryValue $Query 'q' '').Trim()
        if (-not $q) { $q = (Get-QueryValue $Query 'search' '').Trim() }
        $sev = (Get-QueryValue $Query 'severity' '').Trim()
        $alertsOnlyText = (Get-QueryValue $Query 'alerts_only' '0').Trim().ToLowerInvariant()
        $alertsOnly = ($alertsOnlyText -eq '1' -or $alertsOnlyText -eq 'true' -or $alertsOnlyText -eq 'yes')
        $file = Join-Path $LogPath ('syswatch-' + $date + '.jsonl')
        $dates = [string[]]@(Get-LogDates)
        $gen = ([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
        # v7.4: time range and/or multi-select categories.
        $rg = $null
        try { $rg = Resolve-EventRange $Query } catch { $rg = $null }
        if ($null -ne $rg) {
            if ($rg.error) {
                Send-Json $Context 400 ([ordered]@{ ok = $false; error = [string]$rg.error })
                return
            }
            try {
                $r = [SysWatchEngine66]::QueryEventsRange([string[]]$rg.files, $category, $q, $sev, $alertsOnly, $limit, $offset, [string]$rg.date, $today, $dates, $gen, [string]$rg.range, [string]$rg.since_iso, [string]$rg.until_iso, [bool]$rg.historical)
                $sw.Stop()
                try { $Context.Response.Headers['X-SysWatch-Events-Engine'] = 'csharp-v7.4' } catch { }
                try { $Context.Response.Headers['X-SysWatch-Events-Ms'] = [string][math]::Round($sw.Elapsed.TotalMilliseconds, 0) } catch { }
                Send-Response $Context 200 'application/json; charset=utf-8' ([byte[]]$r.Body)
                return
            } catch {
                Send-Json $Context 500 ([ordered]@{ ok = $false; error = ('Range query failed: ' + $_.Exception.Message) })
                return
            }
        }
        try {
            $r = [SysWatchEngine66]::QueryEvents($file, $category, $q, $sev, $alertsOnly, $limit, $offset, $date, $today, $dates, $gen)
            $sw.Stop()
            try { $Context.Response.Headers['X-SysWatch-Events-Engine'] = 'csharp-v7.4' } catch { }
            try { $Context.Response.Headers['X-SysWatch-Events-Ms'] = [string][math]::Round($sw.Elapsed.TotalMilliseconds, 0) } catch { }
            Send-Response $Context 200 'application/json; charset=utf-8' ([byte[]]$r.Body)
            return
        } catch { }
    }
    Send-Json $Context 200 (Get-EventsResponse $Query)
}

# v6.8: Last 10 Minutes Live Timeline (1-minute buckets, cached 5 seconds).
$script:TimelineCacheBytes = $null
$script:TimelineCacheAt = [datetime]::MinValue
function Send-TimelineResponse {
    param($Context)
    $now = Get-Date
    if ($script:TimelineCacheBytes -and ($now - $script:TimelineCacheAt).TotalSeconds -lt 5) {
        Send-Response $Context 200 'application/json; charset=utf-8' $script:TimelineCacheBytes
        return
    }
    $today = $now.ToString('yyyy-MM-dd')
    $file = Join-Path $LogPath ('syswatch-' + $today + '.jsonl')
    $gen = ([datetimeoffset]$now).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
    if ($script:ExportScanReady) {
        try {
            $r = [SysWatchEngine66]::Timeline($file, 10, [datetimeoffset]$now, $gen)
            $script:TimelineCacheBytes = [byte[]]$r.Body
            $script:TimelineCacheAt = $now
            Send-Response $Context 200 'application/json; charset=utf-8' $script:TimelineCacheBytes
            return
        } catch { }
    }
    Send-Json $Context 200 ([ordered]@{ window_minutes = 10; buckets = @(); totals = [ordered]@{ proc = 0; net = 0; file = 0; alerts = 0; dev = 0; svc = 0; other = 0; total = 0 }; summary = 'Timeline unavailable.'; engine = 'fallback'; generated_at = $gen })
}

# v6.8: Top Resource Hogs Right Now (Top 5 CPU and Top 5 RAM, cached 5 seconds).
$script:TopProcCache = $null
$script:TopProcCacheAt = [datetime]::MinValue
$script:PrevProcCpu = @{}
$script:PrevProcCpuAt = [datetime]::MinValue
function Get-TopProcessesResponse {
    $now = Get-Date
    if ($script:TopProcCache -and ($now - $script:TopProcCacheAt).TotalSeconds -lt 5) { return $script:TopProcCache }
    $cores = [Environment]::ProcessorCount
    if ($cores -lt 1) { $cores = 1 }
    # On the very first request, take a short baseline so live CPU% is populated immediately.
    if ($script:PrevProcCpu.Count -eq 0) {
        $seed = @{}
        foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
            try { $seed[[int]$p.Id] = [double]$p.TotalProcessorTime.TotalSeconds } catch { }
        }
        $script:PrevProcCpu = $seed
        $script:PrevProcCpuAt = Get-Date
        Start-Sleep -Milliseconds 200
        $now = Get-Date
    }
    $elapsed = ($now - $script:PrevProcCpuAt).TotalSeconds
    if ($elapsed -lt 0.1) { $elapsed = 0.1 }
    $nextCpu = @{}
    $rows = New-Object System.Collections.ArrayList
    $procs = @(Get-Process -ErrorAction SilentlyContinue)
    foreach ($p in $procs) {
        $procId = [int]$p.Id
        if ($procId -eq 0) { continue }
        $cpuSec = 0.0
        try { $cpuSec = [double]$p.TotalProcessorTime.TotalSeconds } catch { $cpuSec = 0.0 }
        $nextCpu[$procId] = $cpuSec
        $cpuPct = 0.0
        if ($script:PrevProcCpu.ContainsKey($procId)) {
            $delta = $cpuSec - [double]$script:PrevProcCpu[$procId]
            if ($delta -gt 0) {
                $cpuPct = [math]::Round(($delta / ($elapsed * $cores)) * 100.0, 1)
                if ($cpuPct -gt 100.0) { $cpuPct = 100.0 }
            }
        }
        $ramMb = [math]::Round(([double]$p.WorkingSet64 / 1MB), 1)
        [void]$rows.Add([pscustomobject][ordered]@{
            pid     = $procId
            name    = [string]$p.ProcessName
            cpu_pct = $cpuPct
            cpu_sec = [math]::Round($cpuSec, 1)
            ram_mb  = $ramMb
        })
    }
    $script:PrevProcCpu = $nextCpu
    $script:PrevProcCpuAt = $now
    $topCpu = @($rows | Sort-Object -Property @{Expression='cpu_pct';Descending=$true}, @{Expression='cpu_sec';Descending=$true} | Select-Object -First 5)
    $topRam = @($rows | Sort-Object -Property @{Expression='ram_mb';Descending=$true} | Select-Object -First 5)
    $out = [ordered]@{
        top_cpu         = $topCpu
        top_ram         = $topRam
        processor_count = $cores
        total_processes = $procs.Count
        cache_sec       = 5
        sampled_at      = ([datetimeoffset]$now).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
    }
    $script:TopProcCache = $out
    $script:TopProcCacheAt = $now
    return $out
}

# v6.4: Last 5 Minutes live activity summary (cached for 4 seconds).
$script:RecentCache = $null
$script:RecentCacheAt = [datetime]::MinValue
function Get-RecentSummary {
    $now = Get-Date
    if ($script:RecentCache -and ($now - $script:RecentCacheAt).TotalSeconds -lt 4) { return $script:RecentCache }
    $today = $now.ToString('yyyy-MM-dd')
    $file = Join-Path $LogPath ('syswatch-' + $today + '.jsonl')
    $apps = [long]0; $net = [long]0; $files = [long]0; $alerts = [long]0; $win = [long]0
    if ($script:ExportScanReady) {
        try {
            $r = [SysWatchEngine66]::Recent($file, 5, [datetimeoffset]$now)
            $apps = [long]$r.AppsStarted; $net = [long]$r.NetEvents; $files = [long]$r.FileChanges
            $alerts = [long]$r.Alerts; $win = [long]$r.WindowEvents
        } catch { }
    }
    $sentence = 'In the last 5 minutes: ' + $apps + ' app' + $(if ($apps -eq 1) { '' } else { 's' }) + ' started, ' +
        $net + ' network connection event' + $(if ($net -eq 1) { '' } else { 's' }) + ', ' +
        $files + ' file change' + $(if ($files -eq 1) { '' } else { 's' }) + ', and ' +
        $alerts + ' alert' + $(if ($alerts -eq 1) { '' } else { 's' }) + '.'
    if ($win -eq 0) { $sentence = 'Nothing was logged in the last 5 minutes. Your computer has been quiet.' }
    $out = [ordered]@{
        window_minutes = 5
        apps_started   = $apps
        network        = $net
        file_changes   = $files
        alerts         = $alerts
        total_events   = $win
        sentence       = $sentence
        alerts_rule    = 'alerts = Windows Event Log (EVT) and startup-entry (REG) events, plus any warning, error or critical event'
        generated_at   = ([datetimeoffset]$now).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
    }
    $script:RecentCache = $out
    $script:RecentCacheAt = $now
    return $out
}

# v6.4: oldest / newest log timestamps and automatic rotation status for the Storage badge.
$script:SpanCache = $null
$script:SpanCacheAt = [datetime]::MinValue
function Get-LogSpanInfo {
    param([bool]$LoggerRunning)
    $now = Get-Date
    if ($script:SpanCache -and ($now - $script:SpanCacheAt).TotalSeconds -lt 10 -and $script:SpanCache.logger_running -eq $LoggerRunning) { return $script:SpanCache }
    $g = Get-DiskGuardInfo
    $jsonl = @()
    if (Test-Path -LiteralPath $LogPath -PathType Container) {
        $jsonl = @(Get-ChildItem -LiteralPath $LogPath -File -Filter 'syswatch-*.jsonl' -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^syswatch-\d{4}-\d{2}-\d{2}\.jsonl$' } | Sort-Object Name)
    }
    $oldestTs = ''
    $newestTs = ''
    if ($jsonl.Count -gt 0 -and $script:ExportScanReady) {
        $oldestTs = [SysWatchEngine66]::FirstTimestamp($jsonl[0].FullName)
        $newestTs = [SysWatchEngine66]::LastTimestamp($jsonl[$jsonl.Count - 1].FullName)
    }
    $lastAt = ''
    $dg = Read-JsonFile (Join-Path $StatePath 'disk-guard.json')
    if ($dg) { $lastAt = [string](Get-Prop $dg 'last_pruned_at') }
    $pruneText = ''
    if ([int]$g.last_pruned_count -gt 0) {
        $pruneText = 'Last cleanup removed ' + $g.last_pruned_count + ' old log file(s), freeing ' + [math]::Round([double]$g.last_pruned_bytes / 1MB, 2) + ' MB'
    } else {
        $pruneText = 'Last cleanup check removed nothing (logs were within the limits)'
    }
    if ($lastAt) { $pruneText += ' at ' + $lastAt + ' CT' } 
    $pruneText += '.'
    $state = 'standby'
    if ($LoggerRunning) { $state = 'active' }
    if ([int]$g.retention_days -le 0) {
        $rot = 'Automatic ' + $g.max_mb + ' MB safe rotation is ' + $state + ': keep-days is off, so old days are removed only when the folder passes ' + $g.max_mb + ' MB. Today''s logs are never deleted.'
    } else {
        $rot = 'Automatic ' + $g.max_mb + ' MB safe rotation is ' + $state + ': logs outside the last ' + $g.retention_days +
            ' days, or the oldest logs when the folder passes ' + $g.max_mb + ' MB, are removed. Today''s logs are never deleted.'
    }
    $out = [ordered]@{
        logger_running      = $LoggerRunning
        oldest_timestamp    = $oldestTs
        newest_timestamp    = $newestTs
        oldest_date         = $g.oldest_date
        newest_date         = $g.newest_date
        timezone_label      = 'CT'
        used_mb             = $g.used_mb
        max_mb              = $g.max_mb
        pct_used            = $g.pct_used
        retention_days      = $g.retention_days
        rotation_status     = $state
        rotation_text       = $rot
        last_pruned_at      = $lastAt
        last_pruned_count   = $g.last_pruned_count
        last_pruned_bytes   = $g.last_pruned_bytes
        last_prune_text     = $pruneText
    }
    $script:SpanCache = $out
    $script:SpanCacheAt = $now
    return $out
}

# v5: GET /api/export - download the filtered events of one day.
function Send-Export {
    param($Context, $Query)
    $format = (Get-QueryValue $Query 'format' 'csv').Trim().ToLowerInvariant()
    # v6.4: format=jsonl returns one JSON event per line (same filters as /api/events).
    if ($format -eq 'ndjson') { $format = 'jsonl' }
    if ($format -ne 'csv' -and $format -ne 'json' -and $format -ne 'jsonl') {
        Send-Text $Context 400 'Unknown format. Use format=csv, format=jsonl or format=json.'
        return
    }
    if ($script:ExportScanReady) {
        # v6.4: compiled C# filtering + CSV escaping, written out in 64 KB chunks.
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $today = (Get-Date).ToString('yyyy-MM-dd')
        $date = Get-QueryValue $Query 'date' $today
        if (-not $date -or $date -notmatch '^\d{4}-\d{2}-\d{2}$') { $date = $today }
        $limit = 50000
        $limitText = Get-QueryValue $Query 'limit' '50000'
        $parsedLimit = 0
        if ([int]::TryParse($limitText, [ref]$parsedLimit)) { $limit = $parsedLimit }
        if ($limit -lt 1) { $limit = 1 }
        if ($limit -gt 50000) { $limit = 50000 }
        $category = (Get-QueryValue $Query 'category' 'ALL').Trim().ToUpperInvariant()
        if (-not $category) { $category = 'ALL' }
        $q = (Get-QueryValue $Query 'q' '').Trim().ToLowerInvariant()
        if (-not $q) { $q = (Get-QueryValue $Query 'search' '').Trim().ToLowerInvariant() }
        $alertsOnlyText = (Get-QueryValue $Query 'alerts_only' '0').Trim().ToLowerInvariant()
        $alertsOnly = ($alertsOnlyText -eq '1' -or $alertsOnlyText -eq 'true' -or $alertsOnlyText -eq 'yes')
        $file = Join-Path $LogPath ('syswatch-' + $date + '.jsonl')
        $gen = ([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
        # v7.4: time range and/or multi-select categories.
        $rg = $null
        try { $rg = Resolve-EventRange $Query } catch { $rg = $null }
        if ($null -ne $rg -and $rg.error) {
            Send-Text $Context 400 ([string]$rg.error)
            return
        }
        $done = $false
        try {
            if ($null -ne $rg) {
                $r = [SysWatchEngine66]::BuildRange([string[]]$rg.files, $format, $category, $q, $alertsOnly, $limit, [string]$rg.date, $script:Version, $gen, [string]$rg.range, [string]$rg.since_iso, [string]$rg.until_iso)
                if ($rg.range) { $date = ([string]$rg.range) }
            } else {
                $r = [SysWatchEngine66]::Build($file, $format, $category, $q, $alertsOnly, $limit, $date, $script:Version, $gen)
            }
            $done = $true
        } catch {
            $done = $false
        }
        if ($done) {
            if ($format -eq 'csv') { $type = 'text/csv; charset=utf-8' }
            elseif ($format -eq 'jsonl') { $type = 'application/x-ndjson; charset=utf-8' }
            else { $type = 'application/json; charset=utf-8' }
            $name = 'syswatch-report-' + $date + '.' + $format
            $sw.Stop()
            try { $Context.Response.Headers['Content-Disposition'] = 'attachment; filename="' + $name + '"' } catch { }
            try { $Context.Response.Headers['X-SysWatch-Export-Rows'] = [string]$r.Rows } catch { }
            try { $Context.Response.Headers['X-SysWatch-Export-Matched'] = [string]$r.Matched } catch { }
            try { $Context.Response.Headers['X-SysWatch-Export-Ms'] = [string][math]::Round($sw.Elapsed.TotalMilliseconds, 0) } catch { }
            try { $Context.Response.Headers['X-SysWatch-Export-Engine'] = 'csharp-v7.4' } catch { }
            Send-ChunkedBytes $Context 200 $type ([byte[]]$r.Body)
            return
        }
    }
    Send-ExportSlow $Context $Query
}

function Send-ExportSlow {
    param($Context, $Query)
    $format = (Get-QueryValue $Query 'format' 'csv').Trim().ToLowerInvariant()
    # v6.4: format=jsonl returns one JSON event per line (same filters as /api/events).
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
        # v6.4: JSON Lines - exactly one compact JSON event per line, newest first.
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
    # v6.4: Last 5 Minutes summary + log span / rotation details for the dashboard.
    try { $resp['recent_5min'] = Get-RecentSummary } catch { $resp['recent_5min'] = $null }
    try {
        $span = Get-LogSpanInfo ([bool]$ls.running)
        $resp['log_span'] = $span
        $resp['oldest_log_timestamp'] = $span.oldest_timestamp
        $resp['newest_log_timestamp'] = $span.newest_timestamp
        $resp['rotation'] = [ordered]@{
            status = $span.rotation_status; text = $span.rotation_text
            retention_days = $span.retention_days; max_mb = $span.max_mb
            last_pruned_at = $span.last_pruned_at; last_pruned_count = $span.last_pruned_count
            last_prune_text = $span.last_prune_text
        }
        if ($resp['disk_guard']) {
            $resp['disk_guard']['oldest_timestamp'] = $span.oldest_timestamp
            $resp['disk_guard']['newest_timestamp'] = $span.newest_timestamp
            $resp['disk_guard']['last_pruned_at'] = $span.last_pruned_at
            $resp['disk_guard']['rotation_status'] = $span.rotation_status
        }
    } catch { }
    $resp['export_engine'] = $(if ($script:ExportScanReady) { 'csharp-v7.4' } else { 'powershell' })
    # v7.4: plain-English log storage line for the dashboard.
    try {
        $g = $resp['disk_guard']
        if ($g) {
            $usedTxt = ([double]$g.used_mb).ToString('0.#', [System.Globalization.CultureInfo]::InvariantCulture)
            $line = 'Log storage: ' + $usedTxt + ' MB of ' + [string]$g.max_mb + ' MB used (' + [string][math]::Round([double]$g.pct_used, 0) + '%).'
            if ($g.oldest_date) {
                try {
                    $od = [datetime]::ParseExact([string]$g.oldest_date, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
                    $line += ' Oldest day kept: ' + $od.ToString('MMM d', [System.Globalization.CultureInfo]::InvariantCulture) + '.'
                } catch { }
            }
            $resp['log_storage_line'] = $line
            $g['log_storage_line'] = $line
        }
    } catch { }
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


# =====================================================================
#  v7.4: LOG STORAGE SETTINGS  (state\retention.json)
# =====================================================================
#  keep_days: 0 = off, otherwise 1..3650. max_mb: 50..2000 (default 250).
#  Whichever limit is stricter wins. Today's active logs are never deleted.
#  Only SysWatch's own dated files directly in its logs folder are eligible:
#    syswatch-YYYY-MM-DD.jsonl, syswatch-YYYY-MM-DD.csv, syswatch-debug-YYYY-MM-DD.log

function Get-RetentionFile { return (Join-Path $StatePath 'retention.json') }

function Read-RetentionSettings {
    $s = [ordered]@{ keep_days = 0; max_mb = 250; saved = $false }
    try {
        $f = Get-RetentionFile
        if (Test-Path -LiteralPath $f -PathType Leaf) {
            $d = [System.IO.File]::ReadAllText($f) | ConvertFrom-Json
            $v = 0
            if ($d -and $d.PSObject.Properties['keep_days'] -and [int]::TryParse([string]$d.keep_days, [ref]$v) -and $v -ge 0 -and $v -le 3650) { $s.keep_days = $v }
            $v = 0
            if ($d -and $d.PSObject.Properties['max_mb'] -and [int]::TryParse([string]$d.max_mb, [ref]$v) -and $v -ge 50 -and $v -le 2000) { $s.max_mb = $v }
            $s.saved = $true
        }
    } catch { }
    return $s
}

function Save-RetentionSettings {
    param([int]$KeepDays, [int]$MaxMb)
    if (-not (Test-Path -LiteralPath $StatePath -PathType Container)) { New-Item -ItemType Directory -Path $StatePath -Force | Out-Null }
    $o = [ordered]@{ keep_days = $KeepDays; max_mb = $MaxMb; updated_at = ([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture) }
    $tmp = (Get-RetentionFile) + '.tmp'
    [System.IO.File]::WriteAllText($tmp, ((ConvertTo-Json -InputObject $o -Depth 3) + [char]10), $Utf8)
    Move-Item -LiteralPath $tmp -Destination (Get-RetentionFile) -Force
}

function Get-RetentionKeepText {
    param([int]$KeepDays)
    if ($KeepDays -le 0) { return 'Keep-days is off: old days are removed only when the MB cap is passed.' }
    return 'Keep the last ' + $KeepDays + ' day(s) of logs (today plus the ' + ($KeepDays - 1) + ' day(s) before it); older days are removed.'
}

# Resolve an optional test-only logs folder. Returns $null when not requested,
# or an error string. Only a direct subfolder of <app>\_rettest is allowed.
function Resolve-RetentionTestDir {
    param([string]$Raw)
    if (-not $Raw) { return $null }
    if ($Raw -match '(^|[\\/])\.\.([\\/]|$)' -or $Raw -match '[\*\?"]' -or $Raw -match '(?i)onedrive') { return 'ERR:The test logs folder is not allowed.' }
    $appRoot = $PSScriptRoot
    $base = [System.IO.Path]::GetFullPath((Join-Path $appRoot '_rettest')).TrimEnd('\')
    try {
        $full = if ([System.IO.Path]::IsPathRooted($Raw)) { [System.IO.Path]::GetFullPath($Raw) } else { [System.IO.Path]::GetFullPath((Join-Path $appRoot $Raw)) }
    } catch { return 'ERR:The test logs folder is not allowed.' }
    $full = $full.TrimEnd('\')
    if (-not $full.StartsWith($base + '\', [System.StringComparison]::OrdinalIgnoreCase)) { return 'ERR:The test logs folder must be inside the _rettest sandbox.' }
    if (-not (Test-Path -LiteralPath $full -PathType Container)) { return 'ERR:The test logs folder does not exist.' }
    foreach ($p in @($base, $full)) {
        $it = Get-Item -LiteralPath $p -Force
        if (($it.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return 'ERR:Linked folders are not allowed for the test logs folder.' }
    }
    return $full
}

function Get-RetentionLogFiles {
    param([string]$Dir)
    $list = New-Object System.Collections.ArrayList
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return ,$list }
    $rootFull = [System.IO.Path]::GetFullPath($Dir).TrimEnd('\')
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -File -ErrorAction SilentlyContinue)) {
        if (($f.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
        $m = [regex]::Match($f.Name, '^syswatch-(?:(\d{4}-\d{2}-\d{2})\.(?:jsonl|csv)|debug-(\d{4}-\d{2}-\d{2})\.log)$')
        if (-not $m.Success) { continue }
        $ds = if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }
        $d = [datetime]::MinValue
        if (-not [datetime]::TryParseExact($ds, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { continue }
        $parent = [System.IO.Path]::GetFullPath((Split-Path -Parent $f.FullName)).TrimEnd('\')
        if (-not $parent.Equals($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        [void]$list.Add([pscustomobject]@{ FullName = $f.FullName; Name = $f.Name; Date = $ds; Length = [long]$f.Length })
    }
    return ,$list
}

# Work out which files a setting would remove. Deletes nothing.
function Get-RetentionPlan {
    param([string]$Dir, [int]$KeepDays, [int]$MaxMb)
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $files = @(Get-RetentionLogFiles $Dir | ForEach-Object { $_ } | Sort-Object -Property Date, Name)
    $remove = New-Object System.Collections.ArrayList
    $kept = New-Object System.Collections.ArrayList
    if ($KeepDays -gt 0) {
        $cutoff = (Get-Date).Date.AddDays(-($KeepDays - 1)).ToString('yyyy-MM-dd')
        foreach ($f in $files) {
            if ($f.Date -lt $cutoff -and $f.Date -ne $today) { $f | Add-Member -NotePropertyName Reason -NotePropertyValue ('older than the last ' + $KeepDays + ' day(s)') -Force; [void]$remove.Add($f) }
            else { [void]$kept.Add($f) }
        }
    } else {
        foreach ($f in $files) { [void]$kept.Add($f) }
    }
    $total = [long]0
    foreach ($f in $kept) { $total += $f.Length }
    $cap = [long]$MaxMb * 1MB
    $still = New-Object System.Collections.ArrayList
    foreach ($f in $kept) {
        if ($total -gt $cap -and $f.Date -ne $today) {
            $f | Add-Member -NotePropertyName Reason -NotePropertyValue ('over the ' + $MaxMb + ' MB cap') -Force
            [void]$remove.Add($f)
            $total -= $f.Length
        } else { [void]$still.Add($f) }
    }
    return [ordered]@{ files = $files; remove = @($remove.ToArray()); kept = @($still.ToArray()); today = $today }
}

function Get-RetentionDaysSummary {
    param($Plan)
    $byDay = [ordered]@{}
    foreach ($f in @($Plan.remove | Sort-Object Date, Name)) {
        if (-not $byDay.Contains($f.Date)) { $byDay[$f.Date] = [ordered]@{ date = $f.Date; bytes = [long]0; files = @() } }
        $byDay[$f.Date].bytes += $f.Length
        $byDay[$f.Date].files += $f.Name
    }
    $days = @($byDay.Values | ForEach-Object { [ordered]@{ date = $_.date; mb = [math]::Round($_.bytes / 1MB, 2); files = @($_.files) } })
    $bytes = [long]0
    foreach ($f in @($Plan.remove)) { $bytes += $f.Length }
    return [ordered]@{ days = $days; bytes = $bytes }
}

function Format-RetentionDay {
    param([string]$Date)
    try { return ([datetime]::ParseExact($Date, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)).ToString('MMM d', [System.Globalization.CultureInfo]::InvariantCulture) } catch { return $Date }
}

function Get-RetentionPreviewText {
    param($Summary)
    $n = @($Summary.days).Count
    if ($n -eq 0) { return 'This would remove nothing. All kept days fit these settings.' }
    $first = Format-RetentionDay $Summary.days[0].date
    $last = Format-RetentionDay $Summary.days[$n - 1].date
    $range = if ($n -eq 1) { $first } elseif ($first.Split(' ')[0] -eq $last.Split(' ')[0]) { $first + '-' + $last.Split(' ')[1] } else { $first + ' - ' + $last }
    $mb = [math]::Round($Summary.bytes / 1MB, 1)
    $word = if ($n -eq 1) { 'day' } else { 'days' }
    return 'This would remove ' + $n + ' ' + $word + ' (' + $range + '), about ' + $mb + ' MB.'
}

function Invoke-RetentionCleanup {
    param([string]$Dir, [int]$KeepDays, [int]$MaxMb)
    $plan = Get-RetentionPlan -Dir $Dir -KeepDays $KeepDays -MaxMb $MaxMb
    $rootFull = [System.IO.Path]::GetFullPath($Dir).TrimEnd('\')
    $deleted = New-Object System.Collections.ArrayList
    $bytes = [long]0
    foreach ($f in @($plan.remove)) {
        # Re-check right before deleting: strict name, directly in the folder, not today, not a link.
        if ($f.Name -notmatch '^syswatch-(?:\d{4}-\d{2}-\d{2}\.(?:jsonl|csv)|debug-\d{4}-\d{2}-\d{2}\.log)$') { continue }
        if ($f.Date -eq $plan.today) { continue }
        $parent = [System.IO.Path]::GetFullPath((Split-Path -Parent $f.FullName)).TrimEnd('\')
        if (-not $parent.Equals($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        try {
            $it = Get-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
            if (($it.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
            Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
            [void]$deleted.Add([ordered]@{ name = $f.Name; bytes = $f.Length; reason = $f.Reason })
            $bytes += $f.Length
        } catch { }
    }
    return [ordered]@{ deleted = @($deleted.ToArray()); deleted_count = $deleted.Count; deleted_bytes = $bytes }
}

function Get-StorageResponse {
    $set = Read-RetentionSettings
    $files = @(Get-RetentionLogFiles $LogPath | ForEach-Object { $_ })
    $byDay = [ordered]@{}
    $used = [long]0
    foreach ($f in @($files | Sort-Object Date, Name)) {
        $used += $f.Length
        if (-not $byDay.Contains($f.Date)) { $byDay[$f.Date] = [long]0 }
        $byDay[$f.Date] += $f.Length
    }
    $days = @($byDay.Keys | ForEach-Object { [ordered]@{ date = $_; label = (Format-RetentionDay $_); mb = [math]::Round($byDay[$_] / 1MB, 2) } })
    $oldest = ''; $newest = ''
    if ($days.Count -gt 0) { $oldest = $days[0].date; $newest = $days[$days.Count - 1].date }
    $cap = [double]$set.max_mb
    $pct = if ($cap -gt 0) { [math]::Round(100.0 * ($used / 1MB) / $cap, 1) } else { 0 }
    # Rate: today's logs extrapolated to a full day once at least 1 hour has passed; otherwise the newest full day.
    $now = Get-Date
    $today = $now.ToString('yyyy-MM-dd')
    $rate = 0.0
    $rateFrom = ''
    $elapsedH = ($now - $now.Date).TotalHours
    if ($byDay.Contains($today) -and $elapsedH -ge 1) {
        $rate = ($byDay[$today] / 1MB) * 24.0 / $elapsedH
        $rateFrom = 'today so far'
    } else {
        $prev = @($byDay.Keys | Where-Object { $_ -ne $today })
        if ($prev.Count -gt 0) { $rate = $byDay[$prev[$prev.Count - 1]] / 1MB; $rateFrom = 'the last full day' }
    }
    $est = ''
    if ($rate -gt 0.01) {
        $hold = $cap / $rate
        $holdTxt = if ($hold -ge 10) { [string][math]::Round($hold, 0) } else { $hold.ToString('0.#', [System.Globalization.CultureInfo]::InvariantCulture) }
        $est = "At today's rate (~" + [math]::Round($rate, 0) + ' MB/day, from ' + $rateFrom + '), ' + [int]$cap + ' MB holds about ' + $holdTxt + ' day(s).'
        if ($set.keep_days -gt 0 -and $set.keep_days -lt $hold) { $est += ' The keep-days setting (' + $set.keep_days + ') removes older days sooner.' }
    } else {
        $est = 'Not enough log data yet to estimate how many days fit.'
    }
    $keepTxt = if ($set.keep_days -gt 0) { 'keeping the last ' + $set.keep_days + ' day(s)' } else { 'keep-days off' }
    return [ordered]@{
        ok = $true
        version = $script:Version
        used_mb = [math]::Round($used / 1MB, 2)
        used_bytes = $used
        max_mb = $set.max_mb
        pct_used = $pct
        days = $days
        oldest_date = $oldest
        newest_date = $newest
        rate_mb_per_day = [math]::Round($rate, 1)
        estimate = $est
        headline = 'Log storage: ' + ([math]::Round($used / 1MB, 1)).ToString('0.#', [System.Globalization.CultureInfo]::InvariantCulture) + ' MB of ' + $set.max_mb + ' MB used (' + [math]::Round($pct, 0) + '%).'
        retention = [ordered]@{
            keep_days = $set.keep_days
            max_mb = $set.max_mb
            saved = $set.saved
            keep_days_text = (Get-RetentionKeepText $set.keep_days)
            max_mb_text = 'When all logs together pass ' + $set.max_mb + ' MB, the oldest days are removed first. Allowed: 50 to 2000 MB.'
            rule_text = 'Whichever limit is stricter wins. Today''s active log is never deleted. Settings are saved in state\retention.json. (' + $keepTxt + ', cap ' + $set.max_mb + ' MB)'
        }
    }
}

function Invoke-RetentionChange {
    param([string]$Body)
    $req = $null
    try { if ($Body -and $Body.Trim()) { $req = $Body | ConvertFrom-Json } } catch { $req = $null }
    if ($null -eq $req) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Send a JSON body, for example {"op":"preview","keep_days":7,"max_mb":250}.' } } }
    $op = ([string](Get-Prop $req 'op')).Trim().ToLowerInvariant()
    if (@('preview', 'confirm', 'reset') -notcontains $op) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Unknown op. Use preview, confirm or reset.' } } }

    $dir = $LogPath
    $testDir = $false
    $rawTest = Get-Prop $req 'logs_dir'
    if ($null -ne $rawTest -and [string]$rawTest -ne '') {
        $rt = Resolve-RetentionTestDir ([string]$rawTest)
        if (-not $rt -or $rt.StartsWith('ERR:')) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = $(if ($rt) { $rt.Substring(4) } else { 'The test logs folder is not allowed.' }) } } }
        $dir = $rt
        $testDir = $true
    }

    $cur = Read-RetentionSettings
    if ($op -eq 'reset') {
        $keep = 0; $max = 250
    } else {
        $keep = [int]$cur.keep_days; $max = [int]$cur.max_mb
        $pk = Get-Prop $req 'keep_days'
        if ($null -ne $pk) {
            $ks = ([string]$pk).Trim().ToLowerInvariant()
            if ($ks -eq 'off' -or $ks -eq '0' -or $ks -eq '') { $keep = 0 }
            else {
                $v = 0
                if ($pk -is [bool] -or -not [int]::TryParse($ks, [ref]$v) -or $v -lt 1 -or $v -gt 3650) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'keep_days must be "off" or a whole number from 1 to 3650.' } } }
                $keep = $v
            }
        }
        $pm = Get-Prop $req 'max_mb'
        if ($null -ne $pm) {
            $v = 0
            if ($pm -is [bool] -or -not [int]::TryParse(([string]$pm).Trim(), [ref]$v) -or $v -lt 50 -or $v -gt 2000) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'max_mb must be a whole number from 50 to 2000.' } } }
            $max = $v
        }
    }

    $plan = Get-RetentionPlan -Dir $dir -KeepDays $keep -MaxMb $max
    $sum = Get-RetentionDaysSummary $plan
    $settings = [ordered]@{ keep_days = $keep; max_mb = $max; keep_days_text = (Get-RetentionKeepText $keep) }
    if ($op -eq 'preview') {
        return [ordered]@{ code = 200; body = [ordered]@{
            ok = $true; op = 'preview'; settings = $settings; test_folder = $testDir
            would_remove_days = @($sum.days); would_remove_day_count = @($sum.days).Count
            would_remove_files = @($plan.remove | ForEach-Object { $_.Name })
            would_remove_mb = [math]::Round($sum.bytes / 1MB, 2)
            message = (Get-RetentionPreviewText $sum)
            note = 'Preview only: nothing was saved or deleted.'
        } }
    }
    # confirm / reset: save (real settings only) and clean up.
    if (-not $testDir) {
        try { Save-RetentionSettings -KeepDays $keep -MaxMb $max } catch { return [ordered]@{ code = 500; body = [ordered]@{ ok = $false; error = ('Could not save the retention settings: ' + $_.Exception.Message) } } }
    }
    $res = Invoke-RetentionCleanup -Dir $dir -KeepDays $keep -MaxMb $max
    $msg = if ($res.deleted_count -eq 0) { 'Settings saved. Nothing needed to be removed.' } else { 'Settings saved. Removed ' + $res.deleted_count + ' old log file(s), freeing ' + [math]::Round($res.deleted_bytes / 1MB, 2) + " MB. Today's logs were not touched." }
    if ($testDir) { $msg = $msg -replace '^Settings saved\. ', 'Test folder: settings were not saved. ' }
    return [ordered]@{ code = 200; body = [ordered]@{
        ok = $true; op = $op; settings = $settings; test_folder = $testDir
        deleted = @($res.deleted); deleted_count = $res.deleted_count; deleted_mb = [math]::Round($res.deleted_bytes / 1MB, 2)
        message = $msg
        storage = $(if ($testDir) { $null } else { Get-StorageResponse })
    } }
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
    # v7.4: the saved Log Storage Settings win. keep_days 0 = off (no age limit).
    $rs = Read-RetentionSettings
    $days = [int]$rs.keep_days
    $max = [int]$rs.max_mb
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
    $cutoff = $(if ([int]$set.days -gt 0) { (Get-Date).Date.AddDays(-([int]$set.days - 1)).ToString('yyyy-MM-dd') } else { '0000-00-00' })
    $deleted = New-Object System.Collections.ArrayList
    $deletedBytes = [long]0
    $before = [long]0
    $files = Get-RetentionLogFiles $LogPath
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

# v7.4: Alert Episodes Timeline engine (compiled once).
$script:EpisodesReady = $false
try {
    if (-not ('SysWatchEpisodes72' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.Globalization;
using System.Diagnostics;

// v7.4: Alert Episodes Timeline. Groups THRESHOLD/NORMAL alerts, SPIKE alerts and
// legacy [SYS] resource warnings into episodes. Read-only scan of the JSONL logs.
public static class SysWatchEpisodes72 {
    class Ev {
        public DateTimeOffset T;
        public string Ts, Cat, Act, Detail, Line;
        public int Kind; // 0 threshold, 1 normal, 2 spike, 3 legacy sys, 4 windows error
        public string Key, Metric;
    }
    class Ep {
        public string Kind, Metric, Key;
        public DateTimeOffset Start, End, PeakAt, Last;
        public bool HasEnd, Ongoing;
        public double Peak = double.NaN;
        public string PeakUnit = "";
        public bool PeakLow; // disk: lower free space is worse
        public List<string> Programs = new List<string>();
        public List<Ev> Events = new List<Ev>();
        public int Alerts, Bursts;
        public string Label;
    }

    static readonly byte[] PAct = Encoding.ASCII.GetBytes("\"action\":\"");
    static readonly byte[] PSys = Encoding.ASCII.GetBytes("\"category\":\"SYS\"");
    static readonly byte[] PErr = Encoding.ASCII.GetBytes("\"category\":\"ERR\"");
    static readonly byte[] AThr = Encoding.ASCII.GetBytes("THRESHOLD\"");
    static readonly byte[] ANor = Encoding.ASCII.GetBytes("NORMAL\"");
    static readonly byte[] ASpk = Encoding.ASCII.GetBytes("SPIKE\"");

    public static string Build(string[] files, string sinceIso, string untilIso, string nowIso, string range, string version, int spikeDedupeSec) {
        Stopwatch sw = Stopwatch.StartNew();
        DateTimeOffset now = ParseIso(nowIso, DateTimeOffset.Now);
        DateTimeOffset since = string.IsNullOrEmpty(sinceIso) ? DateTimeOffset.MinValue : ParseIso(sinceIso, DateTimeOffset.MinValue);
        DateTimeOffset until = string.IsNullOrEmpty(untilIso) ? DateTimeOffset.MaxValue : ParseIso(untilIso, DateTimeOffset.MaxValue);
        List<Ev> evs = new List<Ev>();
        long bytes = 0;
        if (files != null) {
            foreach (string f in files) {
                if (string.IsNullOrEmpty(f) || !File.Exists(f)) continue;
                byte[] b = ReadAll(f);
                bytes += b.Length;
                Scan(b, evs);
            }
        }
        evs.Sort(delegate(Ev x, Ev y) { return x.T.CompareTo(y.T); });

        List<Ep> all = new List<Ep>();
        Dictionary<string, Ep> open = new Dictionary<string, Ep>();
        Dictionary<string, Ep> lastSpike = new Dictionary<string, Ep>();
        Dictionary<string, Ep> lastLegacy = new Dictionary<string, Ep>();
        Dictionary<string, Ep> lastErr = new Dictionary<string, Ep>();
        foreach (Ev e in evs) {
            if (e.Kind == 0) {
                Ep ep;
                if (open.TryGetValue(e.Key, out ep)) {
                    bool reminder = e.Detail.StartsWith("Still ", StringComparison.Ordinal);
                    if (!reminder) {
                        // A fresh alert while one is open: the earlier one ended without a NORMAL (e.g. logger restart).
                        ep.End = ep.Last; ep.HasEnd = true; ep.Ongoing = false;
                        ep = null;
                    }
                }
                if (ep == null) {
                    ep = new Ep();
                    ep.Kind = "threshold"; ep.Key = e.Key; ep.Metric = e.Metric;
                    ep.Start = e.T;
                    double held = HeldSeconds(e.Detail);
                    if (held > 0) ep.Start = e.T.AddSeconds(-held);
                    ep.PeakLow = e.Metric.StartsWith("disk:", StringComparison.Ordinal);
                    ep.Label = ThresholdLabel(e.Metric);
                    open[e.Key] = ep;
                    all.Add(ep);
                }
                ep.Last = e.T; ep.Alerts++;
                ep.Events.Add(e);
                AddThresholdValue(ep, e);
                AddPrograms(ep, e.Detail);
            } else if (e.Kind == 1) {
                Ep ep;
                if (open.TryGetValue(e.Key, out ep)) {
                    ep.End = e.T; ep.HasEnd = true; ep.Ongoing = false;
                    ep.Events.Add(e);
                    open.Remove(e.Key);
                }
            } else if (e.Kind == 2) {
                Ep ep;
                double spikeMergeSec = spikeDedupeSec + 120;
                // Service restarts are detected over a 10-minute window; treat repeated
                // restart alerts for the same service within 30 minutes as one episode.
                if (e.Key.StartsWith("spike:svc:", StringComparison.Ordinal)) spikeMergeSec = Math.Max(spikeMergeSec, 1800);
                if (lastSpike.TryGetValue(e.Key, out ep) && (e.T - ep.Last).TotalSeconds <= spikeMergeSec) {
                    ep.Last = e.T; ep.End = e.T;
                } else {
                    ep = new Ep();
                    ep.Kind = "spike"; ep.Key = e.Key; ep.Metric = e.Metric;
                    ep.Start = e.T; ep.End = e.T; ep.Last = e.T; ep.HasEnd = true;
                    ep.Label = e.Metric;
                    lastSpike[e.Key] = ep;
                    all.Add(ep);
                }
                ep.Alerts++;
                ep.Bursts += 1 + GroupedBursts(e.Detail);
                ep.Events.Add(e);
                double v = SpikeCount(e.Detail);
                if (!double.IsNaN(v) && (double.IsNaN(ep.Peak) || v > ep.Peak)) { ep.Peak = v; ep.PeakAt = e.T; ep.PeakUnit = "count"; }
                AddSpikeProgram(ep, e.Detail);
            } else if (e.Kind == 4) {
                Ep ep;
                if (lastErr.TryGetValue(e.Key, out ep) && (e.T - ep.Last).TotalSeconds <= 1800) {
                    ep.Last = e.T; ep.End = e.T;
                } else {
                    ep = new Ep();
                    ep.Kind = "error"; ep.Key = e.Key; ep.Metric = e.Metric;
                    ep.Start = e.T; ep.End = e.T; ep.Last = e.T; ep.HasEnd = true;
                    ep.Label = e.Metric;
                    lastErr[e.Key] = ep;
                    all.Add(ep);
                }
                ep.Alerts++;
                ep.Events.Add(e);
                if (e.Act != "REPEAT" && !ep.Programs.Contains(e.Metric) && ep.Programs.Count < 3) ep.Programs.Add(e.Metric);
            } else if (e.Kind == 3) {
                Ep ep;
                if (lastLegacy.TryGetValue(e.Key, out ep) && (e.T - ep.Last).TotalSeconds <= 900) {
                    ep.Last = e.T; ep.End = e.T;
                } else {
                    ep = new Ep();
                    ep.Kind = "legacy"; ep.Key = e.Key; ep.Metric = e.Metric;
                    ep.Start = e.T; ep.End = e.T; ep.Last = e.T; ep.HasEnd = true;
                    ep.Label = "Legacy " + e.Act;
                    ep.PeakLow = e.Act.StartsWith("DISK", StringComparison.Ordinal);
                    lastLegacy[e.Key] = ep;
                    all.Add(ep);
                }
                ep.Alerts++;
                ep.Events.Add(e);
                double v = FirstNumber(e.Detail);
                if (!double.IsNaN(v) && (double.IsNaN(ep.Peak) || (ep.PeakLow ? v < ep.Peak : v > ep.Peak))) { ep.Peak = v; ep.PeakAt = e.T; ep.PeakUnit = e.Detail.IndexOf('%') >= 0 ? "%" : ""; }
            }
        }
        foreach (KeyValuePair<string, Ep> kv in open) {
            Ep ep = kv.Value;
            // Still open if the last alert is recent (re-alert every 15 min); otherwise it ended without a NORMAL.
            if ((now - ep.Last).TotalMinutes <= 20) { ep.Ongoing = true; ep.HasEnd = false; }
            else { ep.End = ep.Last; ep.HasEnd = true; }
        }

        // Keep episodes that overlap the requested window.
        List<Ep> sel = new List<Ep>();
        foreach (Ep ep in all) {
            DateTimeOffset end = ep.Ongoing ? now : ep.End;
            if (end < since || ep.Start > until) continue;
            sel.Add(ep);
        }
        sel.Sort(delegate(Ep x, Ep y) { return y.Start.CompareTo(x.Start); });

        StringBuilder sb = new StringBuilder();
        sb.Append("{\"ok\":true,\"version\":\"").Append(Esc(version)).Append("\",\"engine\":\"csharp-v7.4\",\"range\":\"").Append(Esc(range ?? "")).Append("\"");
        sb.Append(",\"since\":\"").Append(Esc(sinceIso ?? "")).Append("\",\"until\":\"").Append(Esc(untilIso ?? "")).Append("\"");
        int ongoing = 0, thr = 0, spk = 0, leg = 0, errc = 0;
        Ep longest = null; double longestSec = -1;
        foreach (Ep ep in sel) {
            if (ep.Ongoing) ongoing++;
            if (ep.Kind == "threshold") thr++; else if (ep.Kind == "spike") spk++; else if (ep.Kind == "error") errc++; else leg++;
            double d = Duration(ep, now);
            if (ep.Kind == "threshold" && d > longestSec) { longestSec = d; longest = ep; }
        }
        if (longest == null) foreach (Ep ep in sel) { double d = Duration(ep, now); if (d > longestSec) { longestSec = d; longest = ep; } }
        sb.Append(",\"count\":").Append(sel.Count).Append(",\"ongoing\":").Append(ongoing);
        sb.Append(",\"threshold_episodes\":").Append(thr).Append(",\"spike_episodes\":").Append(spk).Append(",\"legacy_episodes\":").Append(leg).Append(",\"error_episodes\":").Append(errc);
        sb.Append(",\"longest\":").Append(longest == null ? "null" : Obj(longest, now, false));
        sb.Append(",\"episodes\":[");
        for (int i = 0; i < sel.Count; i++) { if (i > 0) sb.Append(','); sb.Append(Obj(sel[i], now, true)); }
        sb.Append("]");
        sb.Append(",\"scanned_bytes\":").Append(bytes).Append(",\"alert_events\":").Append(evs.Count);
        sb.Append(",\"scan_ms\":").Append(sw.ElapsedMilliseconds).Append(",\"generated_at\":\"").Append(now.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture)).Append("\"}");
        return sb.ToString();
    }

    static double Duration(Ep ep, DateTimeOffset now) {
        DateTimeOffset end = ep.Ongoing ? now : ep.End;
        double d = (end - ep.Start).TotalSeconds;
        return d < 0 ? 0 : d;
    }

    static string Obj(Ep ep, DateTimeOffset now, bool withEvents) {
        StringBuilder sb = new StringBuilder();
        double dur = Duration(ep, now);
        sb.Append("{\"id\":\"").Append(Esc(ep.Kind + "-" + ep.Key + "-" + ep.Start.ToString("yyyyMMdd'T'HHmmss", CultureInfo.InvariantCulture))).Append("\"");
        sb.Append(",\"kind\":\"").Append(ep.Kind).Append("\",\"metric\":\"").Append(Esc(ep.Metric)).Append("\",\"key\":\"").Append(Esc(ep.Key)).Append("\"");
        sb.Append(",\"label\":\"").Append(Esc(ep.Label ?? ep.Metric)).Append("\"");
        sb.Append(",\"start\":\"").Append(Iso(ep.Start)).Append("\"");
        sb.Append(",\"end\":").Append(ep.Ongoing ? "null" : "\"" + Iso(ep.End) + "\"");
        sb.Append(",\"ongoing\":").Append(ep.Ongoing ? "true" : "false");
        sb.Append(",\"duration_sec\":").Append(((long)Math.Round(dur)).ToString(CultureInfo.InvariantCulture));
        sb.Append(",\"duration_text\":\"").Append(Esc(DurText(dur))).Append("\"");
        if (double.IsNaN(ep.Peak)) sb.Append(",\"peak\":null,\"peak_at\":null,\"peak_unit\":\"\"");
        else sb.Append(",\"peak\":").Append(ep.Peak.ToString("0.##", CultureInfo.InvariantCulture)).Append(",\"peak_at\":\"").Append(Iso(ep.PeakAt)).Append("\",\"peak_unit\":\"").Append(Esc(ep.PeakUnit)).Append("\"");
        sb.Append(",\"peak_is_low\":").Append(ep.PeakLow ? "true" : "false");
        sb.Append(",\"alerts\":").Append(ep.Alerts).Append(",\"bursts\":").Append(ep.Bursts);
        sb.Append(",\"programs\":[");
        for (int i = 0; i < ep.Programs.Count && i < 3; i++) { if (i > 0) sb.Append(','); sb.Append('"').Append(Esc(ep.Programs[i])).Append('"'); }
        sb.Append("]");
        sb.Append(",\"summary\":\"").Append(Esc(Summary(ep, now))).Append("\"");
        sb.Append(",\"event_timestamps\":[");
        for (int i = 0; i < ep.Events.Count; i++) { if (i > 0) sb.Append(','); sb.Append('"').Append(Esc(ep.Events[i].Ts)).Append('"'); }
        sb.Append("]");
        if (withEvents) {
            sb.Append(",\"events\":[");
            for (int i = 0; i < ep.Events.Count; i++) { if (i > 0) sb.Append(','); sb.Append(ep.Events[i].Line); }
            sb.Append("]");
        }
        sb.Append("}");
        return sb.ToString();
    }

    static string Summary(Ep ep, DateTimeOffset now) {
        double dur = Duration(ep, now);
        string when = PartOfDay(ep.Start);
        string progs = "";
        if (ep.Programs.Count > 0) progs = ", mostly from " + ep.Programs[0];
        string peak = "";
        if (!double.IsNaN(ep.Peak)) {
            if (ep.PeakUnit == "%") peak = ", peaking at " + ep.Peak.ToString("0.#", CultureInfo.InvariantCulture) + "%";
            else if (ep.PeakUnit == "GB") peak = ", lowest free space " + ep.Peak.ToString("0.#", CultureInfo.InvariantCulture) + " GB";
        }
        if (ep.Kind == "threshold") {
            string name = ep.Label;
            if (ep.Ongoing) return name + " has been " + (ep.PeakLow ? "low" : "high") + " for " + DurText(dur) + " and is still ongoing" + progs + peak + ".";
            if (ep.PeakLow) return name + " stayed low for " + DurText(dur) + " " + when + peak + ".";
            return name + " stayed high for " + DurText(dur) + " " + when + progs + peak + ".";
        }
        if (ep.Kind == "spike") {
            string n = ep.Bursts > 1 ? ep.Bursts + " bursts" : "1 burst";
            string pk = double.IsNaN(ep.Peak) ? "" : ", largest " + ep.Peak.ToString("0", CultureInfo.InvariantCulture);
            string at = "at " + ep.Start.ToString("h:mm tt", CultureInfo.InvariantCulture);
            if (ep.End.ToString("h:mm tt", CultureInfo.InvariantCulture) != ep.Start.ToString("h:mm tt", CultureInfo.InvariantCulture) && dur >= 60)
                at = "from " + ep.Start.ToString("h:mm tt", CultureInfo.InvariantCulture) + " to " + ep.End.ToString("h:mm tt", CultureInfo.InvariantCulture);
            return "Spike: " + ep.Label + " " + at + " - " + n + " " + when + pk + ".";
        }
        if (ep.Kind == "error") {
            string times = ep.Alerts > 1 ? ep.Alerts + " times" : "once";
            string at = "at " + ep.Start.ToString("h:mm tt", CultureInfo.InvariantCulture);
            if (ep.Alerts > 1 && ep.End.ToString("h:mm tt", CultureInfo.InvariantCulture) != ep.Start.ToString("h:mm tt", CultureInfo.InvariantCulture))
                at = "from " + ep.Start.ToString("h:mm tt", CultureInfo.InvariantCulture) + " to " + ep.End.ToString("h:mm tt", CultureInfo.InvariantCulture);
            return ep.Label + " happened " + times + " " + at + " " + when + ".";
        }
        return "Legacy resource warning (" + ep.Metric + ") " + when + (ep.Alerts > 1 ? ", " + ep.Alerts + " times" : "") + peak + ".";
    }

    static string PartOfDay(DateTimeOffset t) {
        int h = t.Hour;
        bool today = t.Date == DateTime.Today;
        bool yday = t.Date == DateTime.Today.AddDays(-1);
        string day = today ? "today" : (yday ? "yesterday" : "on " + t.ToString("MMM d", CultureInfo.InvariantCulture));
        string part = h < 5 ? "overnight" : (h < 12 ? "morning" : (h < 17 ? "afternoon" : (h < 21 ? "evening" : "night")));
        if (today) return (part == "overnight" ? "overnight" : "this " + part);
        if (yday) return (part == "overnight" ? "overnight yesterday" : "yesterday " + part);
        return day + (part == "overnight" ? " overnight" : " in the " + part);
    }

    static string DurText(double sec) {
        long s = (long)Math.Round(sec);
        if (s < 60) return s + (s == 1 ? " second" : " seconds");
        long m = s / 60;
        if (m < 60) return m + (m == 1 ? " minute" : " minutes");
        long h = m / 60; long mm = m % 60;
        return h + (h == 1 ? " hour" : " hours") + (mm > 0 ? " " + mm + (mm == 1 ? " minute" : " minutes") : "");
    }

    static string ThresholdLabel(string metric) {
        if (metric == "cpu") return "CPU";
        if (metric == "mem") return "Memory";
        if (metric == "gpu") return "GPU";
        if (metric.StartsWith("disk:", StringComparison.Ordinal)) return "Disk " + metric.Substring(5) + " free space";
        return metric;
    }

    static void AddThresholdValue(Ep ep, Ev e) {
        string d = e.Detail;
        int i = d.IndexOf("(now ", StringComparison.Ordinal);
        if (i < 0) i = d.IndexOf(", now ", StringComparison.Ordinal);
        if (i < 0) return;
        int j = d.IndexOf("now ", i, StringComparison.Ordinal) + 4;
        double v; string unit;
        if (!ReadNumber(d, j, out v, out unit)) return;
        if (double.IsNaN(ep.Peak) || (ep.PeakLow ? v < ep.Peak : v > ep.Peak)) { ep.Peak = v; ep.PeakAt = e.T; ep.PeakUnit = unit; }
    }

    static bool ReadNumber(string s, int i, out double v, out string unit) {
        v = double.NaN; unit = "";
        int st = i;
        while (i < s.Length && (char.IsDigit(s[i]) || s[i] == '.')) i++;
        if (i == st) return false;
        if (!double.TryParse(s.Substring(st, i - st), NumberStyles.Float, CultureInfo.InvariantCulture, out v)) return false;
        if (i < s.Length && s[i] == '%') unit = "%";
        else if (i + 2 < s.Length && s[i] == ' ' && s[i + 1] == 'G' && s[i + 2] == 'B') unit = "GB";
        return true;
    }

    static double HeldSeconds(string d) {
        int i = d.IndexOf("high for ", StringComparison.Ordinal);
        int k = 9;
        if (i < 0) { i = d.IndexOf("low for ", StringComparison.Ordinal); k = 8; }
        if (i < 0) return 0;
        return ParseDuration(d, i + k);
    }

    static double ParseDuration(string d, int i) {
        double total = 0;
        while (i < d.Length) {
            while (i < d.Length && d[i] == ' ') i++;
            int st = i;
            while (i < d.Length && char.IsDigit(d[i])) i++;
            if (i == st) break;
            double n = double.Parse(d.Substring(st, i - st), CultureInfo.InvariantCulture);
            while (i < d.Length && d[i] == ' ') i++;
            if (i < d.Length && d[i] == 'h') { total += n * 3600; while (i < d.Length && d[i] != ' ') i++; }
            else if (i < d.Length && d[i] == 'm') { total += n * 60; while (i < d.Length && d[i] != ' ') i++; }
            else if (i < d.Length && d[i] == 's') { total += n; break; }
            else break;
        }
        return total;
    }

    static void AddPrograms(Ep ep, string d) {
        int i = d.IndexOf("Top program: ", StringComparison.Ordinal);
        if (i < 0) return;
        i += 13;
        int end = d.IndexOf(". ", i, StringComparison.Ordinal);
        if (end < 0) end = d.Length;
        string seg = d.Substring(i, end - i).TrimEnd('.');
        string[] parts = seg.Split(new string[] { "; second: ", "; third: " }, StringSplitOptions.RemoveEmptyEntries);
        foreach (string p in parts) {
            string name = p.Trim();
            int par = name.LastIndexOf(" (", StringComparison.Ordinal);
            if (par > 0) name = name.Substring(0, par);
            if (name.Length > 0 && !ep.Programs.Contains(name) && ep.Programs.Count < 3) ep.Programs.Add(name);
        }
    }

    static void AddSpikeProgram(Ep ep, string d) {
        if (!d.StartsWith("SPIKE: ", StringComparison.Ordinal)) return;
        int op = d.IndexOf(" opened ", StringComparison.Ordinal);
        if (op > 7) {
            string name = d.Substring(7, op - 7).Trim();
            if (name.Length > 0 && !ep.Programs.Contains(name) && ep.Programs.Count < 3) ep.Programs.Add(name);
        }
    }

    static int GroupedBursts(string d) {
        int i = d.IndexOf(" more burst(s)", StringComparison.Ordinal);
        if (i < 0) return 0;
        int j = i - 1;
        while (j >= 0 && char.IsDigit(d[j])) j--;
        int n;
        if (int.TryParse(d.Substring(j + 1, i - j - 1), out n)) return n;
        return 0;
    }

    static double SpikeCount(string d) {
        if (!d.StartsWith("SPIKE: ", StringComparison.Ordinal)) return double.NaN;
        // service: ... "name" started or stopped N times; others: SPIKE: N ...
        int q = d.IndexOf("\" started or stopped ", StringComparison.Ordinal);
        if (q > 0) return FirstNumber(d.Substring(q));
        return FirstNumber(d.Substring(7));
    }

    static double FirstNumber(string s) {
        for (int i = 0; i < s.Length; i++) {
            if (char.IsDigit(s[i]) && (i == 0 || !char.IsLetter(s[i - 1]))) {
                double v; string u;
                if (ReadNumber(s, i, out v, out u)) return v;
            }
        }
        return double.NaN;
    }

    static byte[] ReadAll(string f) {
        using (FileStream fs = new FileStream(f, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) {
            byte[] b = new byte[fs.Length];
            int off = 0, n;
            while (off < b.Length && (n = fs.Read(b, off, b.Length - off)) > 0) off += n;
            return b;
        }
    }

    static bool Match(byte[] b, int i, int end, byte[] p) {
        if (i + p.Length > end) return false;
        for (int j = 0; j < p.Length; j++) if (b[i + j] != p[j]) return false;
        return true;
    }

    static void Scan(byte[] b, List<Ev> outEvs) {
        int lineStart = 0;
        int i = 0;
        int found = 0; // 1 thr, 2 nor, 3 spk, 4 sys, 5 err
        while (i <= b.Length) {
            if (i == b.Length || b[i] == 10) {
                if (found != 0 && i > lineStart) {
                    int end = i;
                    if (end > lineStart && b[end - 1] == 13) end--;
                    Ev e = ParseLine(b, lineStart, end, found);
                    if (e != null) outEvs.Add(e);
                }
                found = 0;
                lineStart = i + 1;
                i++;
                continue;
            }
            if (found == 0 && b[i] == (byte)'"') {
                if (Match(b, i, b.Length, PAct)) {
                    int k = i + PAct.Length;
                    if (Match(b, k, b.Length, AThr)) found = 1;
                    else if (Match(b, k, b.Length, ANor)) found = 2;
                    else if (Match(b, k, b.Length, ASpk)) found = 3;
                } else if (Match(b, i, b.Length, PSys)) found = 4;
                else if (Match(b, i, b.Length, PErr)) found = 5;
            }
            i++;
        }
    }

    static string Field(string line, string name) {
        string k = "\"" + name + "\":\"";
        int i = line.IndexOf(k, StringComparison.Ordinal);
        if (i < 0) return "";
        i += k.Length;
        StringBuilder sb = new StringBuilder();
        while (i < line.Length) {
            char c = line[i];
            if (c == '\\' && i + 1 < line.Length) {
                char n = line[i + 1];
                if (n == 'n') sb.Append('\n'); else if (n == 't') sb.Append('\t'); else if (n == 'u' && i + 5 < line.Length) { int cp; if (int.TryParse(line.Substring(i + 2, 4), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out cp)) sb.Append((char)cp); i += 4; } else sb.Append(n);
                i += 2; continue;
            }
            if (c == '"') break;
            sb.Append(c); i++;
        }
        return sb.ToString();
    }

    static Ev ParseLine(byte[] b, int start, int end, int found) {
        string line = Encoding.UTF8.GetString(b, start, end - start);
        Ev e = new Ev();
        e.Line = line;
        e.Ts = Field(line, "timestamp");
        e.Cat = Field(line, "category").ToUpperInvariant();
        e.Act = Field(line, "action").ToUpperInvariant();
        e.Detail = Field(line, "detail");
        DateTimeOffset t;
        if (!DateTimeOffset.TryParse(e.Ts, CultureInfo.InvariantCulture, DateTimeStyles.None, out t)) return null;
        e.T = t;
        if (e.Cat == "EVT" && e.Act == "THRESHOLD") e.Kind = 0;
        else if (e.Cat == "EVT" && e.Act == "NORMAL") e.Kind = 1;
        else if (e.Cat == "EVT" && e.Act == "SPIKE") e.Kind = 2;
        else if (e.Cat == "SYS") e.Kind = 3;
        else if (e.Cat == "ERR") e.Kind = 4;
        else return null;
        string d = e.Detail;
        if (e.Kind == 0 || e.Kind == 1) {
            string body = d;
            if (body.StartsWith("Still high: ", StringComparison.Ordinal)) body = body.Substring(12);
            else if (body.StartsWith("Still low: ", StringComparison.Ordinal)) body = body.Substring(11);
            if (body.StartsWith("CPU ", StringComparison.Ordinal)) { e.Metric = "cpu"; }
            else if (body.StartsWith("Memory ", StringComparison.Ordinal)) { e.Metric = "mem"; }
            else if (body.StartsWith("GPU ", StringComparison.Ordinal)) { e.Metric = "gpu"; }
            else if (body.StartsWith("Disk ", StringComparison.Ordinal) && body.Length > 7) { e.Metric = "disk:" + body.Substring(5, 2).ToUpperInvariant(); }
            else if (body.Length > 2 && body[1] == ':') { e.Metric = "disk:" + body.Substring(0, 2).ToUpperInvariant(); }
            else return null;
            e.Key = e.Metric;
        } else if (e.Kind == 2) {
            string m, key;
            SpikeKey(d, out key, out m);
            e.Key = key; e.Metric = m;
        } else if (e.Kind == 4) {
            string g = Field(line, "err_group");
            if (g.Length == 0) g = Field(line, "err_source") + ":" + Field(line, "event_id");
            if (g.Length == 0) g = "err";
            e.Key = g;
            string lab = Field(line, "err_label");
            string pn = Field(line, "process_name");
            if (g.StartsWith("app:", StringComparison.Ordinal) && pn.Length > 0) e.Metric = pn;
            else if (lab.Length > 0) e.Metric = lab + " (" + Field(line, "err_source") + " " + Field(line, "event_id") + ")";
            else e.Metric = "Windows error";
        } else {
            if (!(e.Act.StartsWith("CPU", StringComparison.Ordinal) || e.Act.StartsWith("RAM", StringComparison.Ordinal) || e.Act.StartsWith("DISK", StringComparison.Ordinal) || e.Act.StartsWith("GPU", StringComparison.Ordinal))) return null;
            e.Metric = e.Act; e.Key = "sys:" + e.Act;
        }
        return e;
    }

    static void SpikeKey(string d, out string key, out string metric) {
        string body = d.StartsWith("SPIKE: ", StringComparison.Ordinal) ? d.Substring(7) : d;
        int q1 = body.IndexOf("the Windows service \"", StringComparison.Ordinal);
        if (q1 == 0) {
            int s = 21;
            int q2 = body.IndexOf('"', s);
            string svc = q2 > s ? body.Substring(s, q2 - s) : "?";
            key = "spike:svc:" + svc; metric = "service " + svc + " restarting";
            return;
        }
        int op = body.IndexOf(" opened ", StringComparison.Ordinal);
        if (op > 0 && body.IndexOf("network connections", StringComparison.Ordinal) > 0) {
            string p = body.Substring(0, op);
            key = "spike:net:" + p; metric = p + " opening many network connections";
            return;
        }
        if (body.IndexOf("file changes", StringComparison.Ordinal) > 0) { key = "spike:file"; metric = "file changes in the watched folders"; return; }
        if (body.IndexOf("programs started", StringComparison.Ordinal) > 0) { key = "spike:proc"; metric = "many programs starting"; return; }
        key = "spike:other"; metric = "unusual burst of activity";
    }

    static DateTimeOffset ParseIso(string s, DateTimeOffset def) {
        DateTimeOffset t;
        if (DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.None, out t)) return t;
        return def;
    }
    static string Iso(DateTimeOffset t) { return t.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture); }
    static string Esc(string s) {
        if (string.IsNullOrEmpty(s)) return "";
        StringBuilder sb = new StringBuilder(s.Length + 8);
        foreach (char c in s) {
            if (c == '"') sb.Append("\\\"");
            else if (c == '\\') sb.Append("\\\\");
            else if (c < 32 || c > 126) sb.Append("\\u").Append(((int)c).ToString("x4"));
            else sb.Append(c);
        }
        return sb.ToString();
    }
}
'@
    }
    $script:EpisodesReady = [bool]('SysWatchEpisodes72' -as [type])
} catch {
    $script:EpisodesReady = $false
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
    if (-not $q) { $q = (Get-QueryValue $Query 'search' '').Trim() }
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

# =====================================================================
#  v6.5: LIVE WATCH RULES API  (state\watch-rules.json)
# =====================================================================
#  GET  /api/watch-rules   list the saved rules
#  POST /api/watch-rules   add / update / toggle / delete a rule
#       (localhost dashboard only, needs the X-SysWatch-Control: 1 header)
#  The logger re-reads this file only when its LastWriteTimeUtc changes.

function Get-WatchRulesFile { return (Join-Path $StatePath 'watch-rules.json') }

function ConvertTo-JsonAsciiString {
    param([string]$s)
    if ($null -eq $s) { return '""' }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $s.ToCharArray()) {
        $c = [int]$ch
        if ($ch -eq '"') { [void]$sb.Append('\"') }
        elseif ($ch -eq '\') { [void]$sb.Append('\\') }
        elseif ($c -lt 32 -or $c -gt 126) { [void]$sb.Append(('\u{0:x4}' -f $c)) }
        else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function ConvertTo-CleanText {
    param([string]$s, [int]$Max)
    if ($null -eq $s) { return '' }
    $t = ($s -replace '[\x00-\x1f\x7f]', ' ').Trim()
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max) }
    return $t
}

function Get-WatchRuleType {
    param([string]$t)
    $x = ([string]$t).Trim().ToLowerInvariant()
    if ($x -eq 'app' -or $x -eq 'process') { return 'process' }
    if ($x -eq 'folder' -or $x -eq 'file') { return 'folder' }
    if ($x -eq 'host' -or $x -eq 'outbound' -or $x -eq 'outbound_host' -or $x -eq 'outbound host') { return 'host' }
    return ''
}

# Read the rules as a list of ordered objects. Seeds an empty file if missing.
function Read-WatchRules {
    $file = Get-WatchRulesFile
    $list = New-Object System.Collections.ArrayList
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        try { Save-WatchRules @() } catch { }
        return ,$list
    }
    $doc = Read-JsonFile $file
    if ($null -eq $doc) { return ,$list }
    $raw = $doc
    if (-not ($doc -is [System.Array]) -and $doc.PSObject.Properties['rules']) { $raw = $doc.rules }
    foreach ($r in @($raw)) {
        if ($null -eq $r) { continue }
        $type = Get-WatchRuleType ([string](Get-Prop $r 'type'))
        $match = ConvertTo-CleanText ([string](Get-Prop $r 'match')) 200
        if (-not $type -or -not $match) { continue }
        $enabled = $true
        $en = Get-Prop $r 'enabled'
        if ($null -ne $en) { $enabled = [bool]$en }
        $sev = ([string](Get-Prop $r 'severity')).Trim().ToLowerInvariant()
        if (@('info', 'notice', 'warning', 'error', 'critical') -notcontains $sev) { $sev = 'warning' }
        $name = ConvertTo-CleanText ([string](Get-Prop $r 'name')) 80
        if (-not $name) { $name = $match }
        $id = ConvertTo-CleanText ([string](Get-Prop $r 'id')) 60
        if (-not $id) { $id = 'wr-' + [guid]::NewGuid().ToString('N').Substring(0, 10) }
        [void]$list.Add([ordered]@{
            id = $id; name = $name; type = $type; match = $match; severity = $sev; enabled = $enabled
            created_at = [string](Get-Prop $r 'created_at')
        })
    }
    return ,$list
}

function Save-WatchRules {
    param($Rules)
    if (-not (Test-Path -LiteralPath $StatePath -PathType Container)) { New-Item -ItemType Directory -Path $StatePath -Force | Out-Null }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('{' + [char]10 + '  "version": 1,' + [char]10 + '  "rules": [')
    $arr = @($Rules)
    for ($i = 0; $i -lt $arr.Count; $i++) {
        $r = $arr[$i]
        if ($i -gt 0) { [void]$sb.Append(',') }
        [void]$sb.Append([char]10 + '    { ')
        [void]$sb.Append('"id": ' + (ConvertTo-JsonAsciiString ([string]$r.id)))
        [void]$sb.Append(', "name": ' + (ConvertTo-JsonAsciiString ([string]$r.name)))
        [void]$sb.Append(', "type": ' + (ConvertTo-JsonAsciiString ([string]$r.type)))
        [void]$sb.Append(', "match": ' + (ConvertTo-JsonAsciiString ([string]$r.match)))
        [void]$sb.Append(', "severity": ' + (ConvertTo-JsonAsciiString ([string]$r.severity)))
        [void]$sb.Append(', "enabled": ' + $(if ([bool]$r.enabled) { 'true' } else { 'false' }))
        if ($r.created_at) { [void]$sb.Append(', "created_at": ' + (ConvertTo-JsonAsciiString ([string]$r.created_at))) }
        [void]$sb.Append(' }')
    }
    if ($arr.Count -gt 0) { [void]$sb.Append([char]10 + '  ') }
    [void]$sb.Append(']' + [char]10 + '}' + [char]10)
    $file = Get-WatchRulesFile
    $tmp = $file + '.tmp'
    [System.IO.File]::WriteAllText($tmp, $sb.ToString(), $Utf8)
    for ($attempt = 1; $attempt -le 10; $attempt++) {
        try {
            if ([System.IO.File]::Exists($file)) {
                try { [System.IO.File]::Replace($tmp, $file, [NullString]::Value) }
                catch [System.PlatformNotSupportedException] { [System.IO.File]::Delete($file); [System.IO.File]::Move($tmp, $file) }
            } else {
                [System.IO.File]::Move($tmp, $file)
            }
            return
        } catch {
            if ($attempt -eq 10) { throw }
            Start-Sleep -Milliseconds 30
        }
    }
}

function Get-WatchRulesResponse {
    $rules = Read-WatchRules
    $on = 0
    foreach ($r in $rules) { if ($r.enabled) { $on++ } }
    return [ordered]@{
        ok = $true; version = $script:Version; file = (Get-WatchRulesFile)
        count = $rules.Count; enabled_count = $on; rules = @($rules.ToArray())
        types = @('process', 'folder', 'host')
    }
}

function Read-RequestBody {
    param($Request)
    if ($Request.ContentLength64 -gt 65536) { throw 'Request too large.' }
    $enc = $Request.ContentEncoding
    if (-not $enc) { $enc = [System.Text.Encoding]::UTF8 }
    $reader = New-Object System.IO.StreamReader($Request.InputStream, $enc)
    try { return $reader.ReadToEnd() } finally { $reader.Close() }
}

# Apply one change: op = add | update | toggle | delete.
function Invoke-WatchRulesChange {
    param([string]$Body)
    $req = $null
    try { if ($Body -and $Body.Trim()) { $req = $Body | ConvertFrom-Json } } catch { $req = $null }
    if ($null -eq $req) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Send a JSON body, for example {"op":"add","rule":{...}}.' } } }
    $op = ([string](Get-Prop $req 'op')).Trim().ToLowerInvariant()
    if (-not $op) { $op = ([string](Get-Prop $req 'action')).Trim().ToLowerInvariant() }
    if (@('add', 'update', 'toggle', 'delete', 'remove') -notcontains $op) {
        return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Unknown op. Use add, update, toggle or delete.' } }
    }
    $rules = Read-WatchRules
    $src = Get-Prop $req 'rule'
    if ($null -eq $src) { $src = $req }
    $id = ConvertTo-CleanText ([string](Get-Prop $req 'id')) 60
    if (-not $id) { $id = ConvertTo-CleanText ([string](Get-Prop $src 'id')) 60 }
    $changed = $null

    if ($op -eq 'add') {
        if ($rules.Count -ge 100) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'You already have 100 watch rules. Delete one first.' } } }
        $type = Get-WatchRuleType ([string](Get-Prop $src 'type'))
        $match = ConvertTo-CleanText ([string](Get-Prop $src 'match')) 200
        if (-not $type) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Choose a rule type: process (app starts), folder (folder changes) or host (outbound host).' } } }
        if (-not $match) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Type the text to match, for example notepad, Downloads or 443.' } } }
        $sev = ([string](Get-Prop $src 'severity')).Trim().ToLowerInvariant()
        if (-not $sev) { $sev = 'warning' }
        if (@('info', 'notice', 'warning', 'error', 'critical') -notcontains $sev) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Severity must be info, notice, warning, error or critical.' } } }
        $name = ConvertTo-CleanText ([string](Get-Prop $src 'name')) 80
        if (-not $name) { $name = $match }
        $enabled = $true
        $en = Get-Prop $src 'enabled'
        if ($null -ne $en) { $enabled = [bool]$en }
        $changed = [ordered]@{
            id = 'wr-' + [guid]::NewGuid().ToString('N').Substring(0, 10); name = $name; type = $type; match = $match
            severity = $sev; enabled = $enabled
            created_at = ([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
        }
        [void]$rules.Add($changed)
    } else {
        if (-not $id) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Give the id of the rule.' } } }
        $idx = -1
        for ($i = 0; $i -lt $rules.Count; $i++) { if ([string]$rules[$i].id -eq $id) { $idx = $i; break } }
        if ($idx -lt 0) { return [ordered]@{ code = 404; body = [ordered]@{ ok = $false; error = 'No watch rule has that id.' } } }
        $cur = $rules[$idx]
        if ($op -eq 'delete' -or $op -eq 'remove') {
            $changed = $cur
            $rules.RemoveAt($idx)
        } elseif ($op -eq 'toggle') {
            $en = Get-Prop $req 'enabled'
            if ($null -eq $en) { $en = Get-Prop $src 'enabled' }
            if ($null -ne $en -and $req -ne $src) { $cur.enabled = [bool]$en }
            elseif ($null -ne (Get-Prop $req 'enabled')) { $cur.enabled = [bool](Get-Prop $req 'enabled') }
            else { $cur.enabled = -not [bool]$cur.enabled }
            $changed = $cur
        } else {
            $t = Get-Prop $src 'type'
            if ($null -ne $t) {
                $nt = Get-WatchRuleType ([string]$t)
                if (-not $nt) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Rule type must be process, folder or host.' } } }
                $cur.type = $nt
            }
            $m = Get-Prop $src 'match'
            if ($null -ne $m) {
                $nm = ConvertTo-CleanText ([string]$m) 200
                if (-not $nm) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'The match text cannot be empty.' } } }
                $cur.match = $nm
            }
            $n = Get-Prop $src 'name'
            if ($null -ne $n) { $nn = ConvertTo-CleanText ([string]$n) 80; if ($nn) { $cur.name = $nn } }
            $sv = Get-Prop $src 'severity'
            if ($null -ne $sv) {
                $ns = ([string]$sv).Trim().ToLowerInvariant()
                if (@('info', 'notice', 'warning', 'error', 'critical') -notcontains $ns) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Severity must be info, notice, warning, error or critical.' } } }
                $cur.severity = $ns
            }
            $en = Get-Prop $src 'enabled'
            if ($null -ne $en) { $cur.enabled = [bool]$en }
            $changed = $cur
        }
    }
    try {
        Save-WatchRules $rules
    } catch {
        return [ordered]@{ code = 500; body = [ordered]@{ ok = $false; error = ('Could not save watch-rules.json: ' + $_.Exception.Message) } }
    }
    $resp = Get-WatchRulesResponse
    $resp['op'] = $op
    $resp['rule'] = $changed
    $resp['message'] = 'Watch rule ' + $(if ($op -eq 'remove') { 'delete' } else { $op }) + ' saved. The logger picks it up within a few seconds.'
    return [ordered]@{ code = 200; body = $resp }
}

# v6.8: GET /api/session-bundle?start=<iso>&end=<iso>&format=zip|jsonl|csv
# Record Session debug bundle: every event between start and end, sliced by the compiled C# engine.
function Get-SessionLogFiles {
    param([datetimeoffset]$Start, [datetimeoffset]$End)
    $files = New-Object System.Collections.ArrayList
    if (-not (Test-Path -LiteralPath $LogPath -PathType Container)) { return @() }
    $d = $Start.ToLocalTime().Date
    $last = $End.ToLocalTime().Date
    while ($d -le $last) {
        $f = Join-Path $LogPath ('syswatch-' + $d.ToString('yyyy-MM-dd') + '.jsonl')
        if (Test-Path -LiteralPath $f -PathType Leaf) { [void]$files.Add($f) }
        $d = $d.AddDays(1)
    }
    return [string[]]$files.ToArray()
}

function Send-SessionBundle {
    param($Context, $Query)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $startText = (Get-QueryValue $Query 'start' '').Trim()
    $endText = (Get-QueryValue $Query 'end' '').Trim()
    $format = (Get-QueryValue $Query 'format' 'zip').Trim().ToLowerInvariant()
    if (-not $format) { $format = 'zip' }
    if ($format -ne 'zip' -and $format -ne 'jsonl' -and $format -ne 'csv') {
        Send-Json $Context 400 ([ordered]@{ ok = $false; error = 'format must be zip, jsonl or csv.' })
        return
    }
    $start = [datetimeoffset]::MinValue
    if (-not $startText -or -not [datetimeoffset]::TryParse($startText, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeLocal, [ref]$start)) {
        Send-Json $Context 400 ([ordered]@{ ok = $false; error = 'Missing or invalid start time. Use ?start=<ISO time>&end=<ISO time>.' })
        return
    }
    $end = [datetimeoffset](Get-Date)
    if ($endText) {
        if (-not [datetimeoffset]::TryParse($endText, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeLocal, [ref]$end)) {
            Send-Json $Context 400 ([ordered]@{ ok = $false; error = 'Invalid end time. Use an ISO time such as 2026-12-28T11:20:00-06:00.' })
            return
        }
    }
    if ($end -lt $start) { $tmp = $start; $start = $end; $end = $tmp }
    if (-not $script:ExportScanReady) {
        Send-Json $Context 500 ([ordered]@{ ok = $false; error = 'The compiled C# engine is not available.' })
        return
    }
    $files = [string[]]@(Get-SessionLogFiles $start $end)
    $gen = ([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
    $r = [SysWatchEngine66]::SessionBundle($files, $start.ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture), $end.ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture), $script:Version, $gen)
    if ($r.SessionError) {
        Send-Json $Context 400 ([ordered]@{ ok = $false; error = [string]$r.SessionError })
        return
    }
    $stamp = $start.ToLocalTime().ToString('yyyy-MM-dd-HHmmss')
    $sw.Stop()
    try { $Context.Response.Headers['X-SysWatch-Session-Events'] = [string]$r.SessionEvents } catch { }
    try { $Context.Response.Headers['X-SysWatch-Session-Ms'] = [string][math]::Round($sw.Elapsed.TotalMilliseconds, 0) } catch { }
    try { $Context.Response.Headers['X-SysWatch-Session-Engine'] = 'csharp-v7.4' } catch { }
    if ($format -eq 'jsonl') {
        try { $Context.Response.Headers['Content-Disposition'] = 'attachment; filename="syswatch-session-' + $stamp + '.jsonl"' } catch { }
        Send-ChunkedBytes $Context 200 'application/x-ndjson; charset=utf-8' ($Utf8.GetBytes([string]$r.SessionJsonl))
        return
    }
    if ($format -eq 'csv') {
        try { $Context.Response.Headers['Content-Disposition'] = 'attachment; filename="syswatch-session-' + $stamp + '.csv"' } catch { }
        Send-ChunkedBytes $Context 200 'text/csv; charset=utf-8' ($Utf8.GetBytes([string]$r.SessionCsv))
        return
    }
    try { $Context.Response.Headers['Content-Disposition'] = 'attachment; filename="syswatch-session-' + $stamp + '.zip"' } catch { }
    # Zip the four session files (the C# engine already sliced and formatted them).
    Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
    $ms = New-Object System.IO.MemoryStream
    $zip = New-Object System.IO.Compression.ZipArchive($ms, [System.IO.Compression.ZipArchiveMode]::Create, $true)
    try {
        Add-ZipTextEntry $zip 'session-summary.txt' ([string]$r.SessionSummaryTxt)
        Add-ZipTextEntry $zip 'session-summary.json' ([string]$r.SessionSummaryJson)
        Add-ZipTextEntry $zip 'session-events.jsonl' ([string]$r.SessionJsonl)
        Add-ZipTextEntry $zip 'session-events.csv' ([string]$r.SessionCsv)
    } finally {
        $zip.Dispose()
    }
    $bytes = $ms.ToArray()
    $ms.Dispose()
    Send-ChunkedBytes $Context 200 'application/zip' ([byte[]]$bytes)
}


# =====================================================================
#  v6.8: WATCHED FOLDERS API  (state\watched-folders.json)
# =====================================================================
#  GET  /api/watched-folders   list the watched folders + paused flag
#  POST /api/watched-folders   op = add | remove | pause | resume | toggle | set_paused | reset
#       (localhost dashboard only, needs the X-SysWatch-Control: 1 header)
#  The logger re-reads this file only when its LastWriteTimeUtc changes.

function Get-WatchedFoldersFile { return (Join-Path $StatePath 'watched-folders.json') }

function Get-DefaultWatchedFolders {
    $profile = $env:USERPROFILE
    if (-not $profile) { $profile = 'C:\Users\donta' }
    return @((Join-Path $profile 'AI-Apps'), (Join-Path $profile 'Desktop'))
}

function Test-OneDrivePathText {
    param([string]$P)
    if (-not $P) { return $false }
    return ($P.ToLowerInvariant().Replace('/', '\') -match '\\onedrive[^\\]*(\\|$)')
}

function Read-WatchedFolders {
    $file = Get-WatchedFoldersFile
    $folders = $null
    $paused = $false
    if (Test-Path -LiteralPath $file -PathType Leaf) {
        try {
            $text = Read-SharedText $file
            if ($text -and $text.Trim()) {
                $doc = $text | ConvertFrom-Json
                if ($null -ne $doc.paused) { $paused = [bool]$doc.paused }
                $folders = @()
                foreach ($f in @($doc.folders)) {
                    $p = ([string]$f).Trim()
                    if ($p -and ($folders -notcontains $p)) { $folders += $p }
                }
            }
        } catch { $folders = $null }
    }
    if ($null -eq $folders) {
        $folders = @(Get-DefaultWatchedFolders)
        try { Save-WatchedFolders -Folders $folders -Paused $false } catch { }
        $paused = $false
    }
    return [ordered]@{ folders = @($folders); paused = $paused }
}

function Save-WatchedFolders {
    param([string[]]$Folders, [bool]$Paused)
    if (-not (Test-Path -LiteralPath $StatePath -PathType Container)) { New-Item -ItemType Directory -Path $StatePath -Force | Out-Null }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('{' + [char]10 + '  "version": 1,' + [char]10 + '  "paused": ' + $(if ($Paused) { 'true' } else { 'false' }) + ',' + [char]10)
    [void]$sb.Append('  "updated_at": ' + (ConvertTo-JsonAsciiString (([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz"))) + ',' + [char]10 + '  "folders": [')
    $arr = @($Folders)
    for ($i = 0; $i -lt $arr.Count; $i++) {
        if ($i -gt 0) { [void]$sb.Append(',') }
        [void]$sb.Append([char]10 + '    ' + (ConvertTo-JsonAsciiString ([string]$arr[$i])))
    }
    if ($arr.Count -gt 0) { [void]$sb.Append([char]10 + '  ') }
    [void]$sb.Append(']' + [char]10 + '}' + [char]10)
    $file = Get-WatchedFoldersFile
    $tmp = $file + '.tmp'
    [System.IO.File]::WriteAllText($tmp, $sb.ToString(), $Utf8)
    for ($attempt = 1; $attempt -le 10; $attempt++) {
        try {
            if ([System.IO.File]::Exists($file)) {
                try { [System.IO.File]::Replace($tmp, $file, [NullString]::Value) }
                catch [System.PlatformNotSupportedException] { [System.IO.File]::Delete($file); [System.IO.File]::Move($tmp, $file) }
            } else {
                [System.IO.File]::Move($tmp, $file)
            }
            return
        } catch {
            if ($attempt -eq 10) { throw }
            Start-Sleep -Milliseconds 30
        }
    }
}

function Get-WatchedFoldersResponse {
    param([string]$Message = '')
    $w = Read-WatchedFolders
    $items = @()
    foreach ($f in @($w.folders)) {
        $items += [ordered]@{ path = [string]$f; exists = [bool](Test-Path -LiteralPath $f -PathType Container) }
    }
    $loggerInfo = $null
    try {
        $st = Read-JsonFile (Join-Path $StatePath 'status.json')
        if ($st -and $st.PSObject.Properties['file_watcher']) { $loggerInfo = $st.file_watcher }
    } catch { }
    $plain = ''
    if ($w.paused) { $plain = 'The file watcher is paused. Folder changes are not being logged right now.' }
    elseif (@($w.folders).Count -eq 0) { $plain = 'No folders are being watched. Add a folder to start logging file changes.' }
    else { $plain = 'Watching ' + @($w.folders).Count + ' folder(s) for new, changed, renamed and deleted files.' }
    return [ordered]@{
        ok = $true; version = $script:Version; file = (Get-WatchedFoldersFile)
        paused = [bool]$w.paused; count = @($w.folders).Count
        folders = @($w.folders); folder_info = @($items)
        defaults = @(Get-DefaultWatchedFolders)
        logger_file_watcher = $loggerInfo
        plain_english = $plain
        message = $Message
    }
}

function Invoke-WatchedFoldersChange {
    param([string]$Body)
    $req = $null
    try { if ($Body -and $Body.Trim()) { $req = $Body | ConvertFrom-Json } } catch { $req = $null }
    if ($null -eq $req) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Send a JSON body, for example {"op":"add","path":"C:\\Users\\donta\\Documents"}.' } } }
    $op = ([string](Get-Prop $req 'op')).Trim().ToLowerInvariant()
    if (-not $op) { $op = ([string](Get-Prop $req 'action')).Trim().ToLowerInvariant() }
    if ($op -eq 'delete') { $op = 'remove' }
    if ($op -eq 'reset_defaults' -or $op -eq 'defaults') { $op = 'reset' }
    if (@('add', 'remove', 'pause', 'resume', 'toggle', 'set_paused', 'reset') -notcontains $op) {
        return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Unknown op. Use add, remove, pause, resume, toggle or reset.' } }
    }
    $w = Read-WatchedFolders
    $folders = @($w.folders)
    $paused = [bool]$w.paused
    $msg = ''
    if ($op -eq 'add' -or $op -eq 'remove') {
        $p = ([string](Get-Prop $req 'path')).Trim()
        if (-not $p) { $p = ([string](Get-Prop $req 'folder')).Trim() }
        $p = $p.Trim('"').Trim()
        if (-not $p) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Please type a folder path.' } } }
        if ($p.Length -gt 300 -or $p -match '[\x00-\x1f<>"|?*]') { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'That folder path contains characters that are not allowed.' } } }
        if (-not [System.IO.Path]::IsPathRooted($p) -or $p -notmatch '^[A-Za-z]:[\\/]') { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Please use a full folder path, for example C:\Users\donta\Documents.' } } }
        try { $full = [System.IO.Path]::GetFullPath($p) } catch { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'That folder path is not valid.' } } }
        if ($full.Length -gt 3) { $full = $full.TrimEnd('\') }
        if (Test-OneDrivePathText $full) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'OneDrive folders cannot be watched by SysWatch.' } } }
        if ($op -eq 'add') {
            if (-not (Test-Path -LiteralPath $full -PathType Container)) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = ('That folder does not exist: ' + $full) } } }
            if ($folders.Count -ge 20) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'You can watch at most 20 folders. Remove one first.' } } }
            $dup = $false
            foreach ($f in $folders) { if (([string]$f).TrimEnd('\') -ieq $full) { $dup = $true } }
            if ($dup) { $msg = 'That folder is already on the watchlist.' }
            else { $folders += $full; $msg = 'Added ' + $full + ' to the watched folders.' }
        } else {
            $kept = @()
            $found = $false
            foreach ($f in $folders) {
                if (([string]$f).TrimEnd('\') -ieq $full) { $found = $true } else { $kept += $f }
            }
            if (-not $found) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = ('That folder is not on the watchlist: ' + $full) } } }
            $folders = @($kept)
            $msg = 'Removed ' + $full + ' from the watched folders.'
        }
    } elseif ($op -eq 'pause') { $paused = $true; $msg = 'File watcher paused.' }
    elseif ($op -eq 'resume') { $paused = $false; $msg = 'File watcher resumed.' }
    elseif ($op -eq 'toggle') { $paused = -not $paused; $msg = $(if ($paused) { 'File watcher paused.' } else { 'File watcher resumed.' }) }
    elseif ($op -eq 'set_paused') {
        $v = Get-Prop $req 'paused'
        if ($null -eq $v) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'set_paused needs "paused": true or false.' } } }
        $paused = [bool]$v
        $msg = $(if ($paused) { 'File watcher paused.' } else { 'File watcher resumed.' })
    } elseif ($op -eq 'reset') {
        $folders = @(Get-DefaultWatchedFolders)
        $paused = $false
        $msg = 'Watched folders reset to the defaults (AI-Apps and Desktop), file watcher running.'
    }
    try { Save-WatchedFolders -Folders ([string[]]@($folders)) -Paused $paused } catch {
        return [ordered]@{ code = 500; body = [ordered]@{ ok = $false; error = ('Could not save the watched folders: ' + $_.Exception.Message) } }
    }
    return [ordered]@{ code = 200; body = (Get-WatchedFoldersResponse $msg) }
}

# =====================================================================
#  v6.8: DAILY LOG DIGEST  (state\daily-digest.json / state\daily-digest.txt)
# =====================================================================
#  GET  /api/daily-digest   returns the saved digest; regenerates it when it
#                           is missing or older than 15 minutes.
#  POST /api/daily-digest   (X-SysWatch-Control: 1) regenerates and saves now.

$script:DigestMaxAgeMin = 15

function Get-DigestJsonFile { return (Join-Path $StatePath 'daily-digest.json') }
function Get-DigestTextFile { return (Join-Path $StatePath 'daily-digest.txt') }

function Write-DigestFile {
    param([string]$Target, [string]$Text)
    $tmp = $Target + '.tmp'
    [System.IO.File]::WriteAllText($tmp, $Text, $Utf8)
    for ($attempt = 1; $attempt -le 10; $attempt++) {
        try {
            if ([System.IO.File]::Exists($Target)) {
                try { [System.IO.File]::Replace($tmp, $Target, [NullString]::Value) }
                catch [System.PlatformNotSupportedException] { [System.IO.File]::Delete($Target); [System.IO.File]::Move($tmp, $Target) }
            } else { [System.IO.File]::Move($tmp, $Target) }
            return
        } catch {
            if ($attempt -eq 10) { throw }
            Start-Sleep -Milliseconds 30
        }
    }
}

function New-DailyDigest {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $now = Get-Date
    $files = @()
    foreach ($d in @($now.AddDays(-1), $now)) {
        $f = Join-Path $LogPath ('syswatch-' + $d.ToString('yyyy-MM-dd') + '.jsonl')
        if (Test-Path -LiteralPath $f -PathType Leaf) { $files += $f }
    }
    $g = Get-DiskGuardInfo
    $healthy = ($g.status -ne 'high')
    $rot = 'healthy'
    if ($g.status -eq 'high') { $rot = 'near the cap' }
    $storageText = ('Logs use ' + $g.used_mb + ' MB of the ' + $g.max_mb + ' MB cap (' + $g.pct_used + '%, ' + $g.file_count + ' files). Automatic safe rotation: ' + $rot + '. Oldest log day: ' + $g.oldest_date + ', newest: ' + $g.newest_date + '.')
    $storageJson = ConvertTo-Json -InputObject ([ordered]@{
        used_mb = $g.used_mb; used_bytes = $g.used_bytes; max_mb = $g.max_mb; pct_used = $g.pct_used
        file_count = $g.file_count; status = $g.status; healthy = $healthy
        rotation_status = $rot; retention_days = $g.retention_days
        oldest_date = $g.oldest_date; newest_date = $g.newest_date
        last_pruned_count = $g.last_pruned_count
    }) -Compress
    if (-not $script:ExportScanReady) { throw 'The compiled C# engine is not available.' }
    $r = [SysWatchEngine66]::DailyDigest([string[]]$files, [datetimeoffset]$now, $script:Version, $storageText, $storageJson)
    $json = [string]$r.DigestJson
    $txt = [string]$r.DigestText
    # v7.4: add an Alert Episodes section (count, longest, top summaries) for the last 24 hours.
    try {
        if ($script:EpisodesReady) {
            $epNow = [datetimeoffset]$now
            $epJson = [SysWatchEpisodes72]::Build([string[]]$files, $epNow.AddHours(-24).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture), '', $epNow.ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture), '24h', $script:Version, 300)
            $ep = $epJson | ConvertFrom-Json
            $top = @($ep.episodes | Select-Object -First 5 | ForEach-Object { [ordered]@{ id = $_.id; kind = $_.kind; metric = $_.metric; start = $_.start; end = $_.end; ongoing = $_.ongoing; duration_text = $_.duration_text; summary = $_.summary } })
            $longest = $null
            if ($ep.longest) { $longest = [ordered]@{ id = $ep.longest.id; kind = $ep.longest.kind; metric = $ep.longest.metric; duration_text = $ep.longest.duration_text; summary = $ep.longest.summary } }
            $sec = [ordered]@{ count = [int]$ep.count; ongoing = [int]$ep.ongoing; threshold_episodes = [int]$ep.threshold_episodes; spike_episodes = [int]$ep.spike_episodes; legacy_episodes = [int]$ep.legacy_episodes; longest = $longest; top = $top }
            $secJson = ConvertTo-Json -InputObject $sec -Depth 6 -Compress
            if ($json.TrimEnd().EndsWith('}')) {
                $jt = $json.TrimEnd()
                $json = $jt.Substring(0, $jt.Length - 1) + ',"episodes":' + $secJson + '}'
            }
            $nl = [char]10
            $add = $nl + 'Alert episodes (last 24 hours)' + $nl
            $add += '  ' + [int]$ep.count + ' episode(s): ' + [int]$ep.threshold_episodes + ' threshold, ' + [int]$ep.spike_episodes + ' spike, ' + [int]$ep.legacy_episodes + ' legacy; ' + [int]$ep.ongoing + ' ongoing.' + $nl
            if ($longest) { $add += '  Longest: ' + $longest.duration_text + ' - ' + $longest.summary + $nl }
            foreach ($t in $top) { $add += '  - ' + $t.summary + $nl }
            $txt = $txt.TrimEnd() + $nl + $add
        }
    } catch { }
    if (-not (Test-Path -LiteralPath $StatePath -PathType Container)) { New-Item -ItemType Directory -Path $StatePath -Force | Out-Null }
    Write-DigestFile (Get-DigestJsonFile) ($json + [char]10)
    Write-DigestFile (Get-DigestTextFile) $txt
    $sw.Stop()
    return [ordered]@{ json = $json; total_ms = [math]::Round($sw.Elapsed.TotalMilliseconds, 1); engine_ms = [long]$r.DigestMs }
}

# v7.4: Alert Episodes Timeline.
function Get-EpisodesJson {
    param($Range)
    $now = [datetimeoffset](Get-Date)
    $sinceIso = ''
    $untilIso = ''
    $label = 'today'
    $files = @()
    if ($null -ne $Range) {
        $label = [string]$Range.range
        if (-not $label) { $label = 'date' }
        if ($null -ne $Range.since) { $sinceIso = ([datetimeoffset]$Range.since).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture) }
        if ($null -ne $Range.until) { $untilIso = ([datetimeoffset]$Range.until).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture) }
        $files = @($Range.files)
        if (-not $Range.range -and $Range.date) {
            # Single day picked without a range: that whole day.
            $dd = [datetime]::ParseExact([string]$Range.date, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
            $off = ([datetimeoffset](Get-Date)).Offset
            $ds = [datetimeoffset]::new($dd.Year, $dd.Month, $dd.Day, 0, 0, 0, $off)
            $sinceIso = $ds.ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
            $untilIso = $ds.AddDays(1).AddSeconds(-1).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
        }
    } else {
        $today = [datetimeoffset]::new($now.Year, $now.Month, $now.Day, 0, 0, 0, $now.Offset)
        $sinceIso = $today.ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
        # Include yesterday's file too, so an episode that began before midnight is still joined correctly.
        foreach ($d in @($now.AddDays(-1), $now)) {
            $f = Join-Path $LogPath ('syswatch-' + $d.ToString('yyyy-MM-dd') + '.jsonl')
            if (Test-Path -LiteralPath $f -PathType Leaf) { $files += $f }
        }
    }
    if (-not $script:EpisodesReady) { throw 'The episodes engine is not available.' }
    return [SysWatchEpisodes72]::Build([string[]]$files, $sinceIso, $untilIso, $now.ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture), $label, $script:Version, 300)
}

function Send-Episodes {
    param($Context, $Query)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $range = $null
        $q = @{}
        foreach ($k in $Query.AllKeys) { if ($k) { $q[$k] = $Query[$k] } }
        if (-not $q['range'] -and -not $q['since'] -and -not $q['until'] -and -not $q['date']) { $q['range'] = 'today' }
        $range = Resolve-EventRange $q
        if ($null -ne $range -and $range.error) {
            Send-Json $Context 400 ([ordered]@{ ok = $false; error = [string]$range.error })
            return
        }
        $json = Get-EpisodesJson $range
        $sw.Stop()
        $json = $json.Substring(0, $json.Length - 1) + ',"query_ms":' + [string][math]::Round($sw.Elapsed.TotalMilliseconds, 1) + '}'
        Send-Response $Context 200 'application/json; charset=utf-8' ($Utf8.GetBytes($json))
    } catch {
        Send-Json $Context 500 ([ordered]@{ ok = $false; error = ('Could not build the episodes: ' + $_.Exception.Message) })
    }
}

function Send-DailyDigest {
    param($Context, [bool]$Force)
    $jf = Get-DigestJsonFile
    $tf = Get-DigestTextFile
    $stale = $true
    $ageSec = $null
    if ((Test-Path -LiteralPath $jf -PathType Leaf) -and (Test-Path -LiteralPath $tf -PathType Leaf)) {
        $age = ((Get-Date) - (Get-Item -LiteralPath $jf).LastWriteTime).TotalSeconds
        $ageSec = [math]::Round($age, 0)
        if ($age -lt ($script:DigestMaxAgeMin * 60) -and $age -ge -60) { $stale = $false }
    }
    $regenerated = $false
    $genMs = $null
    if ($Force -or $stale) {
        try {
            $n = New-DailyDigest
            $regenerated = $true
            $genMs = $n.total_ms
            $ageSec = 0
        } catch {
            if (-not (Test-Path -LiteralPath $jf -PathType Leaf)) {
                Send-Json $Context 500 ([ordered]@{ ok = $false; error = ('Could not build the Daily Log Digest: ' + $_.Exception.Message) })
                return
            }
        }
    }
    try {
        $doc = (Read-SharedText $jf) | ConvertFrom-Json
    } catch {
        Send-Json $Context 500 ([ordered]@{ ok = $false; error = 'The saved Daily Log Digest could not be read.' })
        return
    }
    $txt = ''
    try { $txt = Read-SharedText $tf } catch { }
    $out = [ordered]@{
        ok = $true
        cached = (-not $regenerated)
        regenerated = $regenerated
        age_seconds = $ageSec
        refresh_minutes = $script:DigestMaxAgeMin
        generation_total_ms = $genMs
        json_file = $jf
        text_file = $tf
        digest = $doc
        text = $txt
    }
    Send-Json $Context 200 $out
}

# =====================================================================
#  v7.4: SAVED VIEWS  (state\saved-views.json)
# =====================================================================
#  GET  /api/saved-views   list saved views (seeds 3 starter views if the file is missing)
#  POST /api/saved-views   op = add | rename | delete   (localhost dashboard only,
#                          needs the X-SysWatch-Control: 1 header)
#  A view stores: name, range (live|15m|1h|today|yesterday|custom|date), since, until,
#  date, categories (multi-select list) and q (keyword).

$script:SavedViewsMax = 50

function Get-SavedViewsFile { return (Join-Path $StatePath 'saved-views.json') }

function Get-StarterSavedViews {
    $now = ([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
    return @(
        [ordered]@{ id = 'sv-starter-usb-today'; name = 'USB activity today'; range = 'today'; since = ''; until = ''; date = ''; categories = @('DEV'); q = ''; starter = $true; created_at = $now; updated_at = $now },
        [ordered]@{ id = 'sv-starter-net-chrome'; name = 'Network by chrome'; range = 'today'; since = ''; until = ''; date = ''; categories = @('NET'); q = 'chrome'; starter = $true; created_at = $now; updated_at = $now },
        [ordered]@{ id = 'sv-starter-alerts-hour'; name = 'Alerts in the last hour'; range = '1h'; since = ''; until = ''; date = ''; categories = @('ALERTS'); q = ''; starter = $true; created_at = $now; updated_at = $now }
    )
}

function ConvertTo-SavedView {
    param($V)
    $cats = @()
    foreach ($c in @(Get-Prop $V 'categories')) {
        $cc = ([string]$c).Trim().ToUpperInvariant()
        if ($cc -and $cats -notcontains $cc) { $cats += $cc }
    }
    return [ordered]@{
        id = [string](Get-Prop $V 'id')
        name = [string](Get-Prop $V 'name')
        range = [string](Get-Prop $V 'range')
        since = [string](Get-Prop $V 'since')
        until = [string](Get-Prop $V 'until')
        date = [string](Get-Prop $V 'date')
        categories = @($cats)
        q = [string](Get-Prop $V 'q')
        starter = [bool](Get-Prop $V 'starter')
        created_at = [string](Get-Prop $V 'created_at')
        updated_at = [string](Get-Prop $V 'updated_at')
    }
}

function Read-SavedViews {
    $file = Get-SavedViewsFile
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        $seed = @(Get-StarterSavedViews)
        try { Save-SavedViews $seed } catch { }
        return $seed
    }
    $views = @()
    try {
        $text = Read-SharedText $file
        if ($text -and $text.Trim()) {
            $doc = $text | ConvertFrom-Json
            $src = $doc
            if ($doc -and $doc.PSObject.Properties['views']) { $src = $doc.views }
            foreach ($v in @($src)) {
                if ($null -eq $v) { continue }
                $sv = ConvertTo-SavedView $v
                if (-not $sv.id -or -not $sv.name) { continue }
                $views += $sv
            }
        }
    } catch { $views = @() }
    return @($views)
}

function Save-SavedViews {
    param($Views)
    if (-not (Test-Path -LiteralPath $StatePath -PathType Container)) { New-Item -ItemType Directory -Path $StatePath -Force | Out-Null }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('{' + [char]10 + '  "version": 1,' + [char]10 + '  "updated_at": ' + (ConvertTo-JsonAsciiString (([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz"))) + ',' + [char]10 + '  "views": [')
    $arr = @($Views)
    for ($i = 0; $i -lt $arr.Count; $i++) {
        $v = $arr[$i]
        if ($i -gt 0) { [void]$sb.Append(',') }
        $cats = @($v.categories | ForEach-Object { ConvertTo-JsonAsciiString ([string]$_) })
        [void]$sb.Append([char]10 + '    { "id": ' + (ConvertTo-JsonAsciiString ([string]$v.id)) +
            ', "name": ' + (ConvertTo-JsonAsciiString ([string]$v.name)) +
            ', "range": ' + (ConvertTo-JsonAsciiString ([string]$v.range)) +
            ', "since": ' + (ConvertTo-JsonAsciiString ([string]$v.since)) +
            ', "until": ' + (ConvertTo-JsonAsciiString ([string]$v.until)) +
            ', "date": ' + (ConvertTo-JsonAsciiString ([string]$v.date)) +
            ', "categories": [' + ($cats -join ', ') + ']' +
            ', "q": ' + (ConvertTo-JsonAsciiString ([string]$v.q)) +
            ', "starter": ' + $(if ($v.starter) { 'true' } else { 'false' }) +
            ', "created_at": ' + (ConvertTo-JsonAsciiString ([string]$v.created_at)) +
            ', "updated_at": ' + (ConvertTo-JsonAsciiString ([string]$v.updated_at)) + ' }')
    }
    if ($arr.Count -gt 0) { [void]$sb.Append([char]10 + '  ') }
    [void]$sb.Append(']' + [char]10 + '}' + [char]10)
    $file = Get-SavedViewsFile
    $tmp = $file + '.tmp'
    [System.IO.File]::WriteAllText($tmp, $sb.ToString(), $Utf8)
    for ($attempt = 1; $attempt -le 10; $attempt++) {
        try {
            if ([System.IO.File]::Exists($file)) {
                try { [System.IO.File]::Replace($tmp, $file, [NullString]::Value) }
                catch [System.PlatformNotSupportedException] { [System.IO.File]::Delete($file); [System.IO.File]::Move($tmp, $file) }
            } else {
                [System.IO.File]::Move($tmp, $file)
            }
            return
        } catch {
            if ($attempt -eq 10) { throw }
            Start-Sleep -Milliseconds 30
        }
    }
}

function Get-SavedViewSummary {
    param($V)
    $r = [string]$V.range
    $when = switch ($r) {
        '15m' { 'last 15 minutes' }
        '1h' { 'last hour' }
        'today' { 'today' }
        'yesterday' { 'yesterday' }
        'custom' { 'from ' + $(if ($V.since) { ([string]$V.since) -replace 'T', ' ' } else { 'the start' }) + ' to ' + $(if ($V.until) { ([string]$V.until) -replace 'T', ' ' } else { 'now' }) }
        'date' { 'on ' + [string]$V.date }
        default { 'live (today)' }
    }
    $names = @{ PROC = 'Process'; NET = 'Network'; FILE = 'File'; DEV = 'Devices'; SVC = 'Services'; PWR = 'Power'; ALERTS = 'Alerts'; SYS = 'System'; REG = 'Registry'; EVT = 'Events' }
    $cats = @($V.categories)
    $what = 'all events'
    if ($cats.Count -gt 0 -and $cats -notcontains 'ALL') { $what = (($cats | ForEach-Object { if ($names.ContainsKey($_)) { $names[$_] } else { $_ } }) -join ' + ') + ' events' }
    $txt = $what + ', ' + $when
    if ($V.q) { $txt += ', keyword "' + [string]$V.q + '"' }
    return $txt
}

function Get-SavedViewsResponse {
    param([string]$Message = '')
    $views = @(Read-SavedViews)
    $out = @()
    foreach ($v in $views) {
        $o = [ordered]@{}
        foreach ($k in $v.Keys) { $o[$k] = $v[$k] }
        $o['summary'] = Get-SavedViewSummary $v
        $out += $o
    }
    return [ordered]@{
        ok = $true; version = $script:Version; file = (Get-SavedViewsFile)
        count = $views.Count; max = $script:SavedViewsMax
        views = @($out); message = $Message
    }
}

function Test-SavedViewName {
    param([string]$Name)
    if (-not $Name) { return 'Please type a name for this view, for example "USB activity today".' }
    if ($Name.Length -gt 60) { return 'The view name is too long (60 characters max).' }
    if ($Name -match '[\x00-\x1f\x7f<>]') { return 'The view name contains characters that are not allowed.' }
    return ''
}

function ConvertTo-SavedViewCategories {
    param($Value)
    $list = @()
    $items = @()
    if ($Value -is [string]) { $items = @($Value -split '[,|; ]+') } else { $items = @($Value) }
    foreach ($c in $items) {
        $cc = ([string]$c).Trim().ToUpperInvariant()
        if (-not $cc -or $cc -eq 'ALL') { continue }
        if ($cc -eq 'DEVICE' -or $cc -eq 'DEVICES') { $cc = 'DEV' }
        if ($cc -eq 'SERVICE' -or $cc -eq 'SERVICES') { $cc = 'SVC' }
        if ($cc -eq 'POWER') { $cc = 'PWR' }
        if ($cc -eq 'ERRORS' -or $cc -eq 'ERROR') { $cc = 'ERR' }
        if ($cc -eq 'PROCESS') { $cc = 'PROC' }
        if ($cc -eq 'NETWORK') { $cc = 'NET' }
        if (@('PROC', 'NET', 'FILE', 'DEV', 'SVC', 'PWR', 'ERR', 'ALERTS', 'SYS', 'REG', 'EVT') -notcontains $cc) { continue }
        if ($list -notcontains $cc) { $list += $cc }
    }
    return @($list)
}

function Invoke-SavedViewsChange {
    param([string]$Body)
    $req = $null
    try { if ($Body -and $Body.Trim()) { $req = $Body | ConvertFrom-Json } } catch { $req = $null }
    if ($null -eq $req) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Send a JSON body, for example {"op":"add","name":"USB activity today","range":"today","categories":["DEV"]}.' } } }
    $op = ([string](Get-Prop $req 'op')).Trim().ToLowerInvariant()
    if (-not $op) { $op = ([string](Get-Prop $req 'action')).Trim().ToLowerInvariant() }
    if ($op -eq 'remove') { $op = 'delete' }
    if ($op -eq 'save' -or $op -eq 'create') { $op = 'add' }
    if (@('add', 'rename', 'delete') -notcontains $op) {
        return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Unknown op. Use add, rename or delete.' } }
    }
    $views = @(Read-SavedViews)
    $now = ([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture)
    $msg = ''
    if ($op -eq 'add') {
        $name = ([string](Get-Prop $req 'name')).Trim()
        $bad = Test-SavedViewName $name
        if ($bad) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = $bad } } }
        foreach ($v in $views) { if (([string]$v.name) -ieq $name) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = ('A saved view named "' + $name + '" already exists. Pick another name.') } } } }
        if ($views.Count -ge $script:SavedViewsMax) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = ('You can save at most ' + $script:SavedViewsMax + ' views. Delete one first.') } } }
        $range = ([string](Get-Prop $req 'range')).Trim().ToLowerInvariant()
        if (-not $range) { $range = 'live' }
        if (@('live', '15m', '1h', 'today', 'yesterday', 'custom', 'date') -notcontains $range) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Unknown range. Use live, 15m, 1h, today, yesterday, custom or date.' } } }
        $since = ([string](Get-Prop $req 'since')).Trim()
        $until = ([string](Get-Prop $req 'until')).Trim()
        $date = ([string](Get-Prop $req 'date')).Trim()
        if ($range -eq 'custom') {
            if (-not $since -and -not $until) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'A custom range needs a start or end time.' } } }
            if ($since -and $null -eq (ConvertTo-RangeTime $since)) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Could not read the custom start time.' } } }
            if ($until -and $null -eq (ConvertTo-RangeTime $until)) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Could not read the custom end time.' } } }
        } else { $since = ''; $until = '' }
        if ($range -eq 'date') {
            if ($date -notmatch '^\d{4}-\d{2}-\d{2}$') { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'A date view needs date=YYYY-MM-DD.' } } }
        } else { $date = '' }
        $cats = @(ConvertTo-SavedViewCategories (Get-Prop $req 'categories'))
        if ($cats.Count -eq 0 -and (Get-Prop $req 'category')) { $cats = @(ConvertTo-SavedViewCategories (Get-Prop $req 'category')) }
        $q = ([string](Get-Prop $req 'q')).Trim()
        if ($q.Length -gt 100) { $q = $q.Substring(0, 100) }
        $q = ($q -replace '[\x00-\x1f\x7f]', '')
        $id = 'sv-' + [guid]::NewGuid().ToString('N').Substring(0, 10)
        $views += [ordered]@{ id = $id; name = $name; range = $range; since = $since; until = $until; date = $date; categories = @($cats); q = $q; starter = $false; created_at = $now; updated_at = $now }
        $msg = 'Saved view "' + $name + '".'
    } else {
        $id = ([string](Get-Prop $req 'id')).Trim()
        $byName = ([string](Get-Prop $req 'name')).Trim()
        $idx = -1
        for ($i = 0; $i -lt $views.Count; $i++) {
            if ($id -and ([string]$views[$i].id) -eq $id) { $idx = $i; break }
            if (-not $id -and $byName -and ([string]$views[$i].name) -ieq $byName -and $op -eq 'delete') { $idx = $i; break }
        }
        if ($idx -lt 0) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'That saved view was not found. Refresh the list and try again.' } } }
        if ($op -eq 'rename') {
            $newName = ([string](Get-Prop $req 'new_name')).Trim()
            if (-not $newName -and $id) { $newName = $byName }
            $bad = Test-SavedViewName $newName
            if ($bad) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = $bad } } }
            for ($i = 0; $i -lt $views.Count; $i++) { if ($i -ne $idx -and ([string]$views[$i].name) -ieq $newName) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = ('A saved view named "' + $newName + '" already exists.') } } } }
            $old = [string]$views[$idx].name
            $views[$idx].name = $newName
            $views[$idx].updated_at = $now
            $msg = 'Renamed "' + $old + '" to "' + $newName + '".'
        } else {
            $old = [string]$views[$idx].name
            $kept = @()
            for ($i = 0; $i -lt $views.Count; $i++) { if ($i -ne $idx) { $kept += $views[$i] } }
            $views = @($kept)
            $msg = 'Deleted saved view "' + $old + '".'
        }
    }
    try { Save-SavedViews @($views) } catch {
        return [ordered]@{ code = 500; body = [ordered]@{ ok = $false; error = ('Could not save the saved views: ' + $_.Exception.Message) } }
    }
    return [ordered]@{ code = 200; body = (Get-SavedViewsResponse $msg) }
}

# =====================================================================
#  v7.4: THRESHOLD SETTINGS API  (state\thresholds.json)
# =====================================================================
#  GET  /api/thresholds   current thresholds + defaults + latest readings
#  POST /api/thresholds   op = set | reset   (localhost dashboard only,
#                         needs the X-SysWatch-Control: 1 header)
#  The logger re-reads thresholds.json within about 5-10 seconds.

function Get-ThresholdsFile { return (Join-Path $StatePath 'thresholds.json') }

function Get-ThresholdDefaults {
    return [ordered]@{
        cpu_enabled = $true;  cpu = 90;  cpu_sec = 120
        memory_enabled = $true; memory = 90; memory_sec = 120
        disk_enabled = $true; disk_c_gb = 50; disk_other_gb = 20
        gpu_enabled = $true;  gpu = 95;  gpu_sec = 120
    }
}

function Read-Thresholds {
    $t = Get-ThresholdDefaults
    $file = Get-ThresholdsFile
    if (Test-Path -LiteralPath $file -PathType Leaf) {
        try {
            $doc = (Read-SharedText $file) | ConvertFrom-Json
            foreach ($k in @($t.Keys)) {
                $p = $doc.PSObject.Properties[$k]
                if ($p -and $null -ne $p.Value) {
                    if ($k -like '*_enabled') { $t[$k] = [bool]$p.Value }
                    else {
                        $n = 0.0
                        if ([double]::TryParse([string]$p.Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$n)) { $t[$k] = $n }
                    }
                }
            }
        } catch { }
    }
    return $t
}

function Save-Thresholds {
    param($T)
    if (-not (Test-Path -LiteralPath $StatePath -PathType Container)) { New-Item -ItemType Directory -Path $StatePath -Force | Out-Null }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('{' + [char]10 + '  "version": 1,' + [char]10)
    [void]$sb.Append('  "updated_at": ' + (ConvertTo-JsonAsciiString (([datetimeoffset](Get-Date)).ToString("yyyy-MM-dd'T'HH:mm:sszzz"))) + ',' + [char]10)
    $keys = @($T.Keys)
    for ($i = 0; $i -lt $keys.Count; $i++) {
        $k = $keys[$i]
        if ($k -like '*_enabled') { $v = $(if ($T[$k]) { 'true' } else { 'false' }) }
        else { $v = ([double]$T[$k]).ToString('0.##', $inv) }
        [void]$sb.Append('  "' + $k + '": ' + $v + $(if ($i -lt $keys.Count - 1) { ',' } else { '' }) + [char]10)
    }
    [void]$sb.Append('}' + [char]10)
    $file = Get-ThresholdsFile
    $tmp = $file + '.tmp'
    [System.IO.File]::WriteAllText($tmp, $sb.ToString(), $Utf8)
    for ($attempt = 1; $attempt -le 10; $attempt++) {
        try {
            if ([System.IO.File]::Exists($file)) {
                try { [System.IO.File]::Replace($tmp, $file, [NullString]::Value) }
                catch [System.PlatformNotSupportedException] { [System.IO.File]::Delete($file); [System.IO.File]::Move($tmp, $file) }
            } else {
                [System.IO.File]::Move($tmp, $file)
            }
            return
        } catch {
            if ($attempt -eq 10) { throw }
            Start-Sleep -Milliseconds 30
        }
    }
}

function Get-ThresholdTestOverrideInfo {
    $tf = Join-Path $StatePath 'threshold-test.json'
    if (-not (Test-Path -LiteralPath $tf -PathType Leaf)) { return [ordered]@{ active = $false } }
    try {
        $doc = (Read-SharedText $tf) | ConvertFrom-Json
        $exp = [datetimeoffset]::MinValue
        if (-not [datetimeoffset]::TryParse([string]$doc.expires_at, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$exp)) { return [ordered]@{ active = $false } }
        $left = [math]::Round(($exp - [datetimeoffset](Get-Date)).TotalSeconds, 0)
        if ($left -le 0) { return [ordered]@{ active = $false; expired = $true } }
        $vals = [ordered]@{}
        foreach ($k in @('cpu', 'cpu_sec', 'memory', 'memory_sec', 'gpu', 'gpu_sec', 'disk_c_gb', 'disk_other_gb')) {
            if ($doc.PSObject.Properties[$k]) { $vals[$k] = $doc.$k }
        }
        return [ordered]@{ active = $true; expires_at = [string]$doc.expires_at; seconds_left = $left; values = $vals }
    } catch { return [ordered]@{ active = $false } }
}

function Get-ThresholdsResponse {
    param([string]$Message = '')
    $t = Read-Thresholds
    $logger = $null
    try {
        $st = Read-JsonFile (Join-Path $StatePath 'status.json')
        if ($st -and $st.PSObject.Properties['thresholds']) { $logger = $st.thresholds }
    } catch { }
    $gpuSupported = $true
    if ($logger -and $null -ne $logger.gpu_supported) { $gpuSupported = [bool]$logger.gpu_supported }
    return [ordered]@{
        ok = $true; version = $script:Version; file = (Get-ThresholdsFile)
        thresholds = $t
        defaults = (Get-ThresholdDefaults)
        limits = [ordered]@{
            cpu = @(50, 100); cpu_sec = @(10, 3600)
            memory = @(50, 100); memory_sec = @(10, 3600)
            disk_c_gb = @(1, 2000); disk_other_gb = @(1, 5000)
            gpu = @(50, 100); gpu_sec = @(10, 3600)
        }
        readings = $logger
        gpu_supported = $gpuSupported
        test_override = (Get-ThresholdTestOverrideInfo)
        gpu_note = 'GPU usage is read with nvidia-smi (fast). If no NVIDIA GPU is found, GPU alerts are skipped.'
        message = $Message
    }
}

function Invoke-ThresholdsChange {
    param([string]$Body)
    $req = $null
    try { if ($Body -and $Body.Trim()) { $req = $Body | ConvertFrom-Json } } catch { $req = $null }
    if ($null -eq $req) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Send a JSON body, for example {"op":"set","memory":85} or {"op":"reset"}.' } } }
    $op = ([string](Get-Prop $req 'op')).Trim().ToLowerInvariant()
    if (-not $op) { $op = ([string](Get-Prop $req 'action')).Trim().ToLowerInvariant() }
    if ($op -eq 'reset_defaults' -or $op -eq 'defaults') { $op = 'reset' }
    if ($op -eq 'save' -or $op -eq 'update') { $op = 'set' }
    if ($op -eq 'test_clear' -or $op -eq 'clear_test') { $op = 'test_clear' }
    if (@('set', 'reset', 'test', 'test_clear') -notcontains $op) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Unknown op. Use set, reset, test or test_clear.' } } }
    if ($op -eq 'test' -or $op -eq 'test_clear') {
        $tf = Join-Path $StatePath 'threshold-test.json'
        if ($op -eq 'test_clear') {
            Remove-Item -LiteralPath $tf -Force -ErrorAction SilentlyContinue
            return [ordered]@{ code = 200; body = (Get-ThresholdsResponse 'Test override cleared.') }
        }
        $ttl = 60
        $p = Get-Prop $req 'ttl_sec'
        if ($null -ne $p) {
            $n = 0
            if (-not [int]::TryParse([string]$p, [ref]$n) -or $n -lt 5 -or $n -gt 60) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'ttl_sec must be between 5 and 60 seconds.' } } }
            $ttl = $n
        }
        $testRanges = [ordered]@{ cpu = @(1, 100); cpu_sec = @(5, 3600); memory = @(1, 100); memory_sec = @(5, 3600); gpu = @(1, 100); gpu_sec = @(5, 3600); disk_c_gb = @(1, 5000); disk_other_gb = @(1, 5000) }
        $vals = [ordered]@{}
        foreach ($k in @($testRanges.Keys)) {
            $pv = Get-Prop $req $k
            if ($null -eq $pv) { continue }
            $n = 0.0
            if ($pv -is [bool] -or -not [double]::TryParse([string]$pv, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$n)) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = ($k + ' must be a number.') } } }
            if ($n -lt $testRanges[$k][0] -or $n -gt $testRanges[$k][1]) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = ($k + ' must be between ' + $testRanges[$k][0] + ' and ' + $testRanges[$k][1] + ' for a test override.') } } }
            $vals[$k] = $n
        }
        if ($vals.Count -eq 0) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Send at least one value to override, for example {"op":"test","memory":30,"memory_sec":10,"ttl_sec":60}.' } } }
        $exp = ([datetimeoffset](Get-Date)).AddSeconds($ttl)
        $sb = New-Object System.Text.StringBuilder
        [void]$sb.Append('{ "expires_at": ' + (ConvertTo-JsonAsciiString ($exp.ToString("yyyy-MM-dd'T'HH:mm:sszzz", [System.Globalization.CultureInfo]::InvariantCulture))))
        foreach ($k in @($vals.Keys)) { [void]$sb.Append(', "' + $k + '": ' + ([double]$vals[$k]).ToString('0.##', [System.Globalization.CultureInfo]::InvariantCulture)) }
        [void]$sb.Append(' }' + [char]10)
        [System.IO.File]::WriteAllText($tf, $sb.ToString(), $Utf8)
        return [ordered]@{ code = 200; body = (Get-ThresholdsResponse ('Test override active for ' + $ttl + ' seconds. It expires on its own and is never saved to thresholds.json.')) }
    }
    if ($op -eq 'reset') {
        try { Save-Thresholds (Get-ThresholdDefaults) } catch { return [ordered]@{ code = 500; body = [ordered]@{ ok = $false; error = ('Could not save the thresholds: ' + $_.Exception.Message) } } }
        return [ordered]@{ code = 200; body = (Get-ThresholdsResponse 'Thresholds reset to the defaults.') }
    }
    $t = Read-Thresholds
    $src = $req
    if ($req.PSObject.Properties['thresholds'] -and $req.thresholds) { $src = $req.thresholds }
    $ranges = [ordered]@{
        cpu = @(50, 100); cpu_sec = @(10, 3600)
        memory = @(50, 100); memory_sec = @(10, 3600)
        disk_c_gb = @(1, 2000); disk_other_gb = @(1, 5000)
        gpu = @(50, 100); gpu_sec = @(10, 3600)
    }
    $labels = @{ cpu = 'CPU %'; cpu_sec = 'CPU duration (seconds)'; memory = 'Memory %'; memory_sec = 'Memory duration (seconds)'; disk_c_gb = 'C: free space (GB)'; disk_other_gb = 'Other disks free space (GB)'; gpu = 'GPU %'; gpu_sec = 'GPU duration (seconds)' }
    $changed = 0
    foreach ($k in @($ranges.Keys)) {
        $p = $src.PSObject.Properties[$k]
        if (-not $p -or $null -eq $p.Value -or $p.Value -is [System.Management.Automation.PSCustomObject]) { if ($p) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = ($labels[$k] + ' must be a number.') } } }; continue }
        if ($p.Value -is [bool] -or $p.Value -is [string] -and ([string]$p.Value).Trim() -eq '') { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = ($labels[$k] + ' must be a number.') } } }
        $n = 0.0
        if (-not [double]::TryParse([string]$p.Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$n)) {
            return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = ($labels[$k] + ' must be a number.') } }
        }
        $lo = [double]$ranges[$k][0]; $hi = [double]$ranges[$k][1]
        if ($n -lt $lo -or $n -gt $hi) {
            return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = ($labels[$k] + ' must be between ' + $lo + ' and ' + $hi + '.') } }
        }
        if ($k -like '*_sec' -or $k -in @('cpu', 'memory', 'gpu')) { $n = [math]::Round($n) }
        $t[$k] = $n
        $changed++
    }
    foreach ($k in @('cpu_enabled', 'memory_enabled', 'disk_enabled', 'gpu_enabled')) {
        $p = $src.PSObject.Properties[$k]
        if (-not $p -or $null -eq $p.Value) { continue }
        $v = $p.Value
        if ($v -is [bool]) { $t[$k] = $v }
        else {
            $s = ([string]$v).Trim().ToLowerInvariant()
            if (@('true', '1', 'on', 'yes') -contains $s) { $t[$k] = $true }
            elseif (@('false', '0', 'off', 'no') -contains $s) { $t[$k] = $false }
            else { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = ($k + ' must be true or false.') } } }
        }
        $changed++
    }
    if ($changed -eq 0) { return [ordered]@{ code = 400; body = [ordered]@{ ok = $false; error = 'Nothing to change. Send at least one threshold, for example {"op":"set","cpu":85}.' } } }
    try { Save-Thresholds $t } catch { return [ordered]@{ code = 500; body = [ordered]@{ ok = $false; error = ('Could not save the thresholds: ' + $_.Exception.Message) } } }
    return [ordered]@{ code = 200; body = (Get-ThresholdsResponse 'Thresholds saved. The logger uses the new settings within about 10 seconds.') }
}

function Handle-Request {
    param($Context)
    $req = $Context.Request
    $path = $req.Url.AbsolutePath
    if ($req.HttpMethod -eq 'POST') {
        # v6 control endpoints (localhost dashboard only).
        $control = @('/api/logger/start', '/api/logger/stop', '/api/logs/prune', '/api/watch-rules', '/api/watched-folders', '/api/daily-digest', '/api/saved-views', '/api/thresholds', '/api/retention')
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
        } elseif ($path -eq '/api/watch-rules') {
            # v6.5: add / update / toggle / delete a Live Watch Rule.
            $bodyText = ''
            try { $bodyText = Read-RequestBody $req } catch { $bodyText = '' }
            $wr = Invoke-WatchRulesChange $bodyText
            Send-Json $Context ([int]$wr.code) $wr.body
            return
        } elseif ($path -eq '/api/watched-folders') {
            # v6.8: add / remove / pause / resume / reset the watched folders.
            $bodyText = ''
            try { $bodyText = Read-RequestBody $req } catch { $bodyText = '' }
            $wf = Invoke-WatchedFoldersChange $bodyText
            Send-Json $Context ([int]$wf.code) $wf.body
            return
        } elseif ($path -eq '/api/retention') {
            # v7.4: preview / confirm / reset the log storage settings.
            $bodyText = ''
            try { $bodyText = Read-RequestBody $req } catch { $bodyText = '' }
            $rt = Invoke-RetentionChange $bodyText
            Send-Json $Context ([int]$rt.code) $rt.body
            return
        } elseif ($path -eq '/api/thresholds') {
            # v7.4: set / reset the resource alert thresholds.
            $bodyText = ''
            try { $bodyText = Read-RequestBody $req } catch { $bodyText = '' }
            $th = Invoke-ThresholdsChange $bodyText
            Send-Json $Context ([int]$th.code) $th.body
            return
        } elseif ($path -eq '/api/saved-views') {
            # v7.4: add / rename / delete a saved view.
            $bodyText = ''
            try { $bodyText = Read-RequestBody $req } catch { $bodyText = '' }
            $sv = Invoke-SavedViewsChange $bodyText
            Send-Json $Context ([int]$sv.code) $sv.body
            return
        } elseif ($path -eq '/api/daily-digest') {
            # v6.8: refresh and save the Daily Log Digest now.
            Send-DailyDigest $Context $true
            return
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
    if ($path -eq '/api/episodes') {
        Send-Episodes $Context $req.QueryString
        return
    }
    if ($path -eq '/api/events') {
        # v6.1: ?needs_attention=true (or category=NEEDS) returns only actionable items.
        $naText = ([string]$req.QueryString['needs_attention']).Trim().ToLowerInvariant()
        $catText = ([string]$req.QueryString['category']).Trim().ToUpperInvariant()
        if ($naText -eq 'true' -or $naText -eq '1' -or $naText -eq 'yes' -or $catText -eq 'NEEDS' -or $catText -eq 'NEEDS_ATTENTION') {
            Send-Json $Context 200 (Get-NeedsAttentionResponse $req.QueryString)
        } else {
            Send-EventsFast $Context $req.QueryString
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
    if ($path -eq '/api/session-bundle') {
        Send-SessionBundle $Context $req.QueryString
        return
    }
    if ($path -eq '/api/watch-rules') {
        Send-Json $Context 200 (Get-WatchRulesResponse)
        return
    }
    if ($path -eq '/api/watched-folders') {
        Send-Json $Context 200 (Get-WatchedFoldersResponse)
        return
    }
    if ($path -eq '/api/saved-views') {
        Send-Json $Context 200 (Get-SavedViewsResponse)
        return
    }
    if ($path -eq '/api/thresholds') {
        Send-Json $Context 200 (Get-ThresholdsResponse)
        return
    }
    if ($path -eq '/api/daily-digest') {
        Send-DailyDigest $Context $false
        return
    }
    if ($path -eq '/api/storage') {
        Send-Json $Context 200 (Get-StorageResponse)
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
    if ($path -eq '/api/recent-summary') {
        Send-Json $Context 200 (Get-RecentSummary)
        return
    }
    if ($path -eq '/api/timeline') {
        Send-TimelineResponse $Context
        return
    }
    if ($path -eq '/api/top-processes') {
        Send-Json $Context 200 (Get-TopProcessesResponse)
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
