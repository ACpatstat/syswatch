# SysWatch v4 - Live Windows System Logger & Dashboard

SysWatch is a terminal-style program that shows, in real time, what is
changing on your Windows computer. It is a single PowerShell script: no
installs, no Administrator rights needed for the core features, and it runs
on **Windows PowerShell 5.1** (built into Windows 10/11) and **PowerShell 7+**.

**New in v4**

- **Automatic daily logs**: every event from all 6 streams is saved automatically,
  as it happens, to `logs\syswatch-YYYY-MM-DD.jsonl` **and**
  `logs\syswatch-YYYY-MM-DD.csv`, each with a plain-English explanation.
  A new pair of files starts every day at midnight, and logs older than 14 days
  are deleted automatically.
- **Live web dashboard**: press `W` in SysWatch, or double-click
  `Start-Dashboard.bat`, to open <http://127.0.0.1:8750/> - a searchable,
  beginner-friendly view of the logs with plain-English explanations.
- **Webhook to Lighter (OpenRGB)**: every critical `[REG]`/`[EVT]` alert (and
  test alert) is also POSTed to `http://127.0.0.1:8742/api/alert`, in addition to
  writing `state\latest-alert.json`. If Lighter is not running, this is skipped
  silently.

**New in v3**

- **Critical alerts**: every startup/persistence change (`[REG]`) and every
  important event log entry (`[EVT]`) is saved as a structured alert.
- **JSON & CSV export** of all critical alerts from the session (press `E`).
- **Local alert hook files** (`state\latest-alert.json`, `state\alerts.jsonl`,
  `state\status.json`) so another local app, such as an OpenRGB lighting app,
  can react to critical system events in real time.

## The 6 live streams

| Key | Stream | What it shows |
| --- | --- | --- |
| `1` | `[FILE]` | Files and folders created, modified, deleted or renamed under the watched folder (`CREATED`, `MODIFIED`, `DELETED`, `RENAMED`). |
| `2` | `[PROC]` | Programs starting and stopping (`STARTED`, `STOPPED`) with name, PID and window title or path when readable. |
| `3` | `[NET ]` | TCP connections opening and closing (`CONNECT`, `LISTEN`, `CLOSED`) with the owning program and addresses. |
| `4` | `[SVC ]` | Windows services changing status, installed or removed (`SVC-CHG`). |
| `5` | `[REG ]` | Startup / auto-run entries added, changed or removed (`REG-ADD`, `REG-CHG`, `REG-DEL`) in `HKCU`/`HKLM` `...\CurrentVersion\Run` and `RunOnce`, and in your Startup folder `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup`. |
| `6` | `[EVT ]` | New records in the Application and System event logs: `CRIT`, `ERROR`, `WARN`, and `INFO` for important install/service events (e.g. 7045 new service installed, 7034 service crashed, software install/uninstall, Windows Update). Only events after SysWatch starts are shown. |

Example feed line:

```text
[09:31:05] [FILE] MODIFIED  C:\Users\donta\Documents\notes.txt
 ^ time     ^ type  ^ what     ^ details
```

## Quick start on Windows

1. Put this folder somewhere permanent, e.g. `C:\Users\donta\AI-Apps\syswatch`.
2. Double-click **`Start-SysWatch.bat`**. (It keeps the window open if
   something goes wrong so you can read the error.)
3. Optional: create a Desktop shortcut so SysWatch is one double-click away:

   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Create-DesktopShortcut.ps1
   ```

   This creates `SysWatch.lnk` on your Desktop pointing to
   `Start-SysWatch.bat` in this folder.

From PowerShell you can also run `.\syswatch.ps1` directly. If Windows says
scripts are disabled, use the `.bat` file: it runs PowerShell with
`-ExecutionPolicy Bypass` for that one run only.

Press `H` for the hotkey card and `Q` to quit cleanly.

## Hotkeys (press the key, no Enter needed)

| Key | Action |
| --- | --- |
| `1` - `6` | Show/hide a stream (1 FILE, 2 PROC, 3 NET, 4 SVC, 5 REG, 6 EVT) |
| `I` | Toggle the noise filter (hide AppData/Temp/browser caches/.git/node_modules/*.tmp/*.log) |
| `/` | Type a keyword filter and press Enter. Enter on an empty line clears it, Esc cancels. |
| `S` | Session summary: uptime, counts per stream, critical alert count, top folders, top processes by memory |
| `H` | Show the hotkey help card |
| `P` | Pause/resume the feed (events are kept while paused, up to 2,000) |
| `L` | Start/stop logging every event to `syswatch-YYYYMMDD-HHMMSS.log` in this folder |
| `C` | Clear the screen and redraw the header |
| `E` | **Export** all critical `[REG]`/`[EVT]` alerts of this session to JSON + CSV in the exports folder |
| `T` | **Test alert**: write a labeled `TEST-ALERT` to the alert hook files and POST it to Lighter |
| `W` | **Open the live web dashboard** (<http://127.0.0.1:8750/>) in your browser |
| `Q` / `Ctrl+C` | Quit cleanly |

Hidden or paused events are still counted, still logged, and critical ones
are still recorded as alerts.

## Command-line parameters

| Parameter | Default | Meaning |
| --- | --- | --- |
| `-Path <folder>` | your user folder, e.g. `C:\Users\donta` | Folder to watch for file changes (including subfolders). |
| `-IncludeAll` | off | Start with the noise filter OFF (toggle later with `I`). |
| `-PollMs <ms>` | `1000` | How often to check processes, network, services, startup entries and event logs (100-60000). |
| `-Filter <keyword>` | none | Start with a keyword filter (change later with `/`). |
| `-LogFile <file>` | none | Also save every event to this file from the start. |
| `-StateDir <folder>` | `<script folder>\state` | Folder for the alert hook files. Relative paths are relative to the script folder. |
| `-ExportDir <folder>` | `<script folder>\exports` | Folder for the JSON/CSV exports. Relative paths are relative to the script folder. |
| `-ExportOnExit` | off | On quit, export critical alerts automatically (only if there is at least one). |
| `-EmitTestAlert` | off | Right after startup, write one `TEST-ALERT` to the hook files. |
| `-LogDir <folder>` | `<script folder>\logs` | **v4**: folder for the automatic daily logs. Relative paths are relative to the script folder. |
| `-RetentionDays <n>` | `14` | **v4**: daily log files older than this many days are deleted at startup. |
| `-WebhookUrl <url>` | `http://127.0.0.1:8742/api/alert` | **v4**: where critical alerts are POSTed. |
| `-DisableWebhook` | off | **v4**: do not POST alerts to the webhook. |
| `-DashboardPort <port>` | `8750` | **v4**: port of the live web dashboard opened with `W`. |

Examples:

```powershell
.\syswatch.ps1 -Path C:\Users\donta\Documents
.\syswatch.ps1 -IncludeAll -PollMs 2000
.\syswatch.ps1 -Filter chrome -LogFile C:\Users\donta\syswatch.log
.\syswatch.ps1 -ExportOnExit
.\syswatch.ps1 -EmitTestAlert
```

The `.bat` launcher passes options through, e.g. `Start-SysWatch.bat -ExportOnExit`.

## Automatic daily logs (v4)

You no longer need to press `L` to keep a record. While SysWatch runs, **every**
event from all 6 streams is written to the `logs` folder, even if that stream is
hidden (keys `1`-`6`), hidden by the keyword filter, or the feed is paused:

```text
logs\syswatch-2026-12-24.jsonl    one compact JSON object per line
logs\syswatch-2026-12-24.csv      same data, opens in Excel
```

Each record has these fields:

| Field | Meaning |
| --- | --- |
| `timestamp` | When it happened, e.g. `2026-12-24T11:20:05-06:00`. |
| `category` | `FILE`, `PROC`, `NET`, `SVC`, `REG` or `EVT`. |
| `action` | What happened, e.g. `CREATED`, `STARTED`, `CONNECT`, `REG-ADD`, `ERROR`. |
| `severity` | `info`, `notice`, `warning`, `error` or `critical`. |
| `detail` | The same description shown in the terminal. |
| `plain_english` | A one-sentence beginner-friendly explanation of the event. |

Example JSONL line:

```json
{"timestamp":"2026-12-24T11:20:05-06:00","category":"PROC","action":"STARTED","severity":"info","detail":"notepad (PID 1234)","plain_english":"A program started running on your computer: notepad (PID 1234)"}
```

- **Midnight rotation**: after midnight, new events go into the next day's files.
- **Retention**: at startup, daily log files older than `-RetentionDays` (14) are deleted.
- SysWatch never logs changes inside its own `logs`, `state` or `exports` folders.
- The `L` key still works as before for an extra plain-text log if you want one.
- Test alerts (`T`) are logged too, as `EVT` / `TEST-ALERT`.

## Live web dashboard (v4)

Three ways to open it:

1. Press **`W`** while SysWatch is running.
2. Double-click **`Start-Dashboard.bat`** (or the **SysWatch Dashboard** Desktop shortcut).
3. Run it yourself: `powershell -NoProfile -ExecutionPolicy Bypass -File .\viewer.ps1`, then open <http://127.0.0.1:8750/>.

The dashboard shows:

- A summary strip: SysWatch **Running/Stopped**, total events, critical alerts (`REG` + `EVT`), and today's log size.
- Category buttons (`ALL`, `FILE`, `PROC`, `NET`, `SVC`, `REG`, `EVT`, `ALERTS ONLY`) and an instant search box.
- A live table (refreshes every 1.5 seconds) with time, category, action, detail and a **Plain English** column. **Pause/Resume** stops the refresh while you read.
- A **Day** picker to browse earlier daily logs.
- A collapsible **"What do these alerts mean?"** guide for beginners.

Safety: `viewer.ps1` only listens on `127.0.0.1` (this computer), is read-only
(it never writes or deletes files), and uses no internet or CDN resources, so it
works offline. Stop it with `Ctrl+C` in its minimized window.

`viewer.ps1` options: `-Port 8750`, `-LogDir <folder>`, `-StateDir <folder>`, `-OpenBrowser`.

| Address | Returns |
| --- | --- |
| `GET /` | The dashboard page (`ui/index.html`). |
| `GET /api/events?limit=250&category=ALL&q=...&date=YYYY-MM-DD` | Newest matching events of that day (newest first), available log dates, and counts per category. |
| `GET /api/status` | `state\status.json`, `state\latest-alert.json`, and today's log file sizes. |

## Beginner guide: what each event means

| Event | Plain-English meaning | What to watch out for |
| --- | --- | --- |
| `[FILE] CREATED` | A new file or folder appeared. | Files appearing in odd places. |
| `[FILE] MODIFIED` | A file was changed or saved. | Usually normal. |
| `[FILE] DELETED` | A file or folder was deleted. | Many deletions at once. |
| `[FILE] RENAMED` | A file or folder was renamed or moved. | Many renames at once (can be ransomware). |
| `[PROC] STARTED` | A program started running. | Unknown programs starting by themselves. |
| `[PROC] STOPPED` | A program closed or ended. | Important programs closing unexpectedly. |
| `[NET] CONNECT` | A program connected to another computer or website. | Unknown programs talking to strange addresses. |
| `[NET] LISTEN` | A program started waiting for incoming connections. | Unexpected programs opening ports. |
| `[NET] CLOSED` | A network connection ended. | Usually normal. |
| `[SVC] SVC-CHG` | A Windows background service started, stopped, was installed or removed. | New services you did not install. |
| `[REG] REG-ADD` | Something will now start automatically with Windows. | **Check it** if you did not install anything. |
| `[REG] REG-CHG` | An automatic startup entry changed. | Changes you did not expect. |
| `[REG] REG-DEL` | An automatic startup entry was removed. | Security software being removed. |
| `[EVT] CRIT` / `ERROR` | Windows recorded a serious problem or an error. | The same error repeating. |
| `[EVT] WARN` | Windows recorded a warning. | Usually not urgent. |
| `[EVT] INFO` | Important install/service event (e.g. new service installed). | Software you did not install. |
| `[EVT] TEST-ALERT` | Only a test from the `T` key. | Nothing - it is not real. |

## Critical alerts

An event is a **critical alert** when it is:

- any `[REG]` event: `REG-ADD`, `REG-CHG`, `REG-DEL` (startup/persistence changes), or
- any `[EVT]` event SysWatch reports: `CRIT`, `ERROR`, `WARN`, and the important
  `INFO` install/service events (such as 7045 or 7034).

| Event | `severity` | `suggested_color` |
| --- | --- | --- |
| `REG-ADD`, `REG-CHG` | `critical` | `red` |
| `REG-DEL` | `warning` | `amber` |
| EVT `CRIT` | `critical` | `red` |
| EVT `ERROR` | `error` | `red` |
| EVT `WARN`, EVT `INFO` (7045, 7034, ...) | `warning` | `amber` |
| `TEST-ALERT` (T key / `-EmitTestAlert`) | `warning` | `amber` |

Every alert is kept in memory for the session, and written to the hook files.

## JSON & CSV export

Press **`E`** (or start with `-ExportOnExit`) to save all critical alerts of
the current session to two files in the exports folder:

```text
exports\syswatch-alerts-YYYYMMDD-HHMMSS.json
exports\syswatch-alerts-YYYYMMDD-HHMMSS.csv
```

The saved paths are printed in the terminal. If no critical alerts have
happened yet, SysWatch prints a friendly note and writes no empty files.

**JSON** - one object describing the export, with an `alerts` list:

```json
{
  "schema_version": 1,
  "source": "SysWatch",
  "version": "v3",
  "exported_at": "2026-12-24T10:09:59-06:00",
  "session_start": "2026-12-24T10:09:30-06:00",
  "alert_count": 2,
  "alerts": [
    {
      "schema_version": 1,
      "alert_id": "20261224-100939-0001",
      "timestamp": "2026-12-24T10:09:39-06:00",
      "category": "REG",
      "severity": "critical",
      "action": "REG-ADD",
      "detail": "Startup folder  evil.lnk = 2 bytes",
      "suggested_color": "red",
      "source": "SysWatch"
    }
  ]
}
```

**CSV** - a header row plus one row per alert, same fields, UTF-8:

```csv
"schema_version","alert_id","timestamp","category","severity","action","detail","suggested_color","source"
"1","20261224-100939-0001","2026-12-24T10:09:39-06:00","REG","critical","REG-ADD","Startup folder  evil.lnk = 2 bytes","red","SysWatch"
```

## OpenRGB / Local Alert Hook Integration

SysWatch writes three small files that any local program can read. They are
plain UTF-8 JSON, so Python, Node.js, C#, PowerShell, etc. can all use them.

Default location when SysWatch lives in `C:\Users\donta\AI-Apps\syswatch`
(change it with `-StateDir`):

| File | Purpose |
| --- | --- |
| `C:\Users\donta\AI-Apps\syswatch\state\status.json` | Is SysWatch running? Written at startup (`running: true`) and on clean exit (`running: false`). |
| `C:\Users\donta\AI-Apps\syswatch\state\latest-alert.json` | The newest critical alert. Replaced on every new alert. |
| `C:\Users\donta\AI-Apps\syswatch\state\alerts.jsonl` | Every critical alert, oldest first, **one compact JSON object per line** (JSON Lines). |

`latest-alert.json` is written **atomically**: SysWatch first writes
`latest-alert.json.tmp` and then swaps it into place, so a reader never sees
a half-written file. The simplest integration is to watch
`latest-alert.json` for changes (file modified time, or a file watcher) and
read it; `alert_id` tells you whether it is a new alert.

### Alert schema (schema_version 1)

`latest-alert.json` and each line of `alerts.jsonl`:

```json
{
  "schema_version": 1,
  "alert_id": "20261224-100501-0001",
  "timestamp": "2026-12-24T10:05:01-06:00",
  "category": "REG",
  "severity": "critical",
  "action": "REG-ADD",
  "detail": "HKCU Run  MyApp = C:\Tools\myapp.exe",
  "suggested_color": "red",
  "source": "SysWatch"
}
```

| Field | Type | Meaning |
| --- | --- | --- |
| `schema_version` | number | Always `1` for this format. |
| `alert_id` | string | Unique per alert: `YYYYMMDD-HHMMSS-NNNN` (date, time, running number). |
| `timestamp` | string | ISO-8601 local time with UTC offset, e.g. `2026-12-24T10:05:01-06:00`. |
| `category` | string | `REG` or `EVT`. |
| `severity` | string | `critical`, `error` or `warning`. |
| `action` | string | `REG-ADD`, `REG-CHG`, `REG-DEL`, `CRIT`, `ERROR`, `WARN`, `INFO`, or `TEST-ALERT`. |
| `detail` | string | The same description shown in the SysWatch feed. |
| `suggested_color` | string | Hint for RGB apps: `red` for critical/error, `amber` for warning. |
| `source` | string | Always `SysWatch`. |

### status.json

```json
{
  "schema_version": 1,
  "source": "SysWatch",
  "version": "v3",
  "running": true,
  "started_at": "2026-12-24T10:07:57-06:00",
  "updated_at": "2026-12-24T10:07:57-06:00",
  "watched_path": "C:\Users\donta",
  "latest_alert_file": "C:\Users\donta\AI-Apps\syswatch\state\latest-alert.json",
  "alerts_log_file": "C:\Users\donta\AI-Apps\syswatch\state\alerts.jsonl",
  "alert_count": 0
}
```

On clean exit `running` becomes `false` and a `stopped_at` time is added.
(If the window is killed from Task Manager, `running` may stay `true`.)

### Webhook push to Lighter (v4)

In addition to the files above, every critical `[REG]`/`[EVT]` alert and every
`T` test alert is sent as an HTTP `POST` (JSON body = the same alert object as
`latest-alert.json`) to `-WebhookUrl`, by default
`http://127.0.0.1:8742/api/alert`. The request times out after 400 ms and any
failure (Lighter not running, port closed) is ignored silently, so SysWatch
never slows down or crashes because of it. Turn it off with `-DisableWebhook`.

### Testing the hook

- Press **`T`** in SysWatch, or start it with **`-EmitTestAlert`**.
- A clearly labeled test alert is written to `latest-alert.json` and appended
  to `alerts.jsonl`:

```json
{
  "schema_version": 1,
  "alert_id": "20261224-101105-0001",
  "timestamp": "2026-12-24T10:11:05-06:00",
  "category": "EVT",
  "severity": "warning",
  "action": "TEST-ALERT",
  "detail": "TEST ALERT from SysWatch - synthetic alert for testing the alert hook (not a real event)",
  "suggested_color": "amber",
  "source": "SysWatch"
}
```

Test alerts are also included in `E` exports (recognizable by
`action: "TEST-ALERT"`).

### Example reader (Python, standard library only)

```python
import json, time

LATEST = r"C:\Users\donta\AI-Apps\syswatch\state\latest-alert.json"
last_id = None

while True:
    try:
        with open(LATEST, encoding="utf-8") as f:
            alert = json.load(f)
        if alert["alert_id"] != last_id:
            last_id = alert["alert_id"]
            print(alert["severity"], alert["suggested_color"], alert["detail"])
            # e.g. set keyboard color to alert["suggested_color"] here
    except (FileNotFoundError, json.JSONDecodeError, PermissionError):
        pass  # no alert yet, or a brief retry moment
    time.sleep(0.5)
```

Note: `alerts.jsonl` keeps growing across sessions (it is never cleared by
SysWatch). Delete it whenever you like while SysWatch is not running.

## Files in this repository

| File | Purpose |
| --- | --- |
| `syswatch.ps1` | The monitor itself. |
| `Start-SysWatch.bat` | Double-click launcher. |
| `Create-DesktopShortcut.ps1` | Creates `SysWatch.lnk` and `SysWatch Dashboard.lnk` on the Desktop. |
| `README.md` | This file. |
| `viewer.ps1` | **v4**: local read-only web server for the live dashboard. |
| `ui\index.html` | **v4**: the dashboard page (works offline). |
| `Start-Dashboard.bat` | **v4**: starts the dashboard if needed and opens <http://127.0.0.1:8750/>. |
| `.gitignore` | Keeps `*.log`, `logs/`, `state/`, `exports/` and `*.tmp` out of Git. |

## Beginner-friendly code tour of `syswatch.ps1`

The script is split into sections, each starting with a `=====` banner:

| Section | What it does |
| --- | --- |
| Header comment | Help text shown by `Get-Help .\syswatch.ps1 -Full`. |
| `param(...)` | The command-line options. |
| `GLOBAL STATE` | Settings and counters shared by the whole script (`$script:` variables). |
| `SMALL HELPERS`, `COLORS` | Text shortening and the colors of each category/action. |
| `OUTPUT HELPERS` | `Write-Event` (count, log, show), banner, help card, summary box. |
| `1. FILE SYSTEM WATCHER` | Watches files with .NET `FileSystemWatcher`. |
| `2. PROCESSES` | Compares process lists. |
| `3. NETWORK` | Compares TCP connection lists (`Get-NetTCPConnection`, or `netstat` fallback). |
| `4. SERVICES` | Compares Windows service statuses. |
| `5. STARTUP & PERSISTENCE` | Compares registry Run/RunOnce values and the Startup folder. |
| `6. WINDOWS EVENT LOGS` | Reads new Application/System log records with `Get-WinEvent`. |
| `7. CRITICAL ALERTS ...` (v3) | Builds alert objects, writes the hook files, exports JSON/CSV. |
| `8. PLAIN-ENGLISH EXPLANATIONS` (v4) | `Get-PlainEnglishExplanation` and log severity. |
| `9. AUTOMATIC DAILY LOGS` (v4) | Writes every event to the daily JSONL + CSV files. |
| `10. OPTIONAL WEBHOOK` (v4) | POSTs critical alerts to Lighter. |
| `11. LIVE WEB DASHBOARD` (v4) | `W` key: starts `viewer.ps1` and opens the browser. |
| `LOGGING`, `KEYBOARD` | Log file handling and hotkeys. |
| `MAIN PROGRAM` | Setup, the main loop, and cleanup. |

How each watcher works:

1. **FILE** - Windows has a built-in `FileSystemWatcher` object that raises an
   event whenever a file changes. The script subscribes with
   `Register-ObjectEvent`. Events wait in a queue and the main loop takes them
   out with `Get-Event`, so lines never get jumbled. Repeated "changed" notices
   for the same file within half a second are shown only once.
2. **PROC, NET, SVC, REG** use *snapshots*: take a list now, compare it with
   the list from last time, and report what was added, removed or changed.
   Then the new list becomes the old list.
3. **EVT** - at startup the script remembers the newest record number in each
   log. Each poll it reads recent records and reports only newer ones.
4. **Critical alerts (v3)** - `Write-Event` is the one place every event goes
   through. When the event is `[REG]` or `[EVT]`, it calls
   `Register-CriticalAlert`, which builds an alert object (`New-Alert`), adds it
   to `$script:Alerts`, and writes the hook files (`Write-AlertHook`).
   `latest-alert.json` and `status.json` are written with `Write-FileAtomic`
   (write `.tmp`, then replace).

The main loop repeats: read keys -> print file events -> (once per poll)
compare processes, network, services, startup entries and read new event log
records -> sleep 0.1 s. A `try { } finally { }` block makes sure the watcher
is always stopped, subscriptions are removed, the optional exit export runs,
and `status.json` is set to `running: false` when the program ends.

## Notes

- Some system processes do not let normal users read their path; the script
  just leaves that detail blank instead of showing an error.
- Checks happen once per poll, so something that starts and stops between two
  checks may not be noticed.
- HKLM startup entries are read, never changed.
- Changes inside the `state`, `exports` and `logs` folders, and the log file, are never
  shown in the file feed.
- The script only observes your system. The only files it writes are its own
  log, daily log, state and export files.
