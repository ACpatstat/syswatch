# SysWatch v6.1 - Live Windows System Logger & Dashboard

SysWatch is a terminal-style program that shows, in real time, what is
changing on your Windows computer. It is a single PowerShell script: no
installs, no Administrator rights needed for the core features, and it runs
on **Windows PowerShell 5.1** (built into Windows 10/11) and **PowerShell 7+**.

**Debug Mode**

- Press **`D`** in SysWatch (or start it with **`-DebugMode`**) to show internal
  **`[DBG ]`** lines in the terminal: how long each check takes, file events hidden by
  the noise filter or debounce, events hidden by the keyword filter, the result of each
  webhook POST to Lighter, and internal errors. Debug information is always saved to
  `logs\syswatch-debug-YYYY-MM-DD.log`, and the dashboard has its own **Debug: OFF/ON** button.
  See [Debug Mode](#debug-mode).

**New in v6.1**
- **Saved Disk-Space Guard cap is kept**: if state\disk-guard.json already has a max_mb (for example 125 MB) or retention_days, restarting the logger without -MaxLogSizeMB / -RetentionDays keeps those saved values instead of resetting to 250 MB / 14 days. Passing the parameter explicitly still sets and saves the new value.
- **Live resource readings**: about every 15 seconds the logger records CPU %, RAM %, drive C: used % and free GB, and GPU % / temperature (NVIDIA nvidia-smi, if available) under metrics in state\status.json. The dashboard shows them as mini-badges in the Today's Activity Summary strip.
- **Threshold alerts**: [SYS] warning/critical events with a 1-sentence plain-English explanation when CPU >= 90% (critical >= 97%), RAM >= 90% (critical >= 96%), GPU >= 95% or GPU temperature >= 88 C, or drive C: >= 90% used / <= 15 GB free (critical <= 5 GB free). Each rule waits 5 minutes before alerting again. If the same Windows error (same source and event ID) appears 3 or more times within 10 minutes, an [EVT] REPEAT warning is written.
- **Needs Attention**: a filter pill with a live badge count that shows only actionable items (critical alerts, warnings, resource spikes, Windows errors, repeated errors and Watchlist matches), with each item's plain-English explanation highlighted. API: GET /api/events?needs_attention=true.
- **Export Diagnostic Bundle**: one click downloads syswatch-diagnostic-YYYY-MM-DD-HHmmss.zip (GET /api/diagnostic-bundle) containing README-bundle.txt, status.json, summary.json, needs-attention.json (latest 500), recent-events.jsonl (last 1,000 events) and debug-tail.log (last 300 lines).

**New in v6**

- **Start / Stop Live Logger from the dashboard**: the header shows
  **Logger: RUNNING (Background)**, **Logger: RUNNING (Terminal)** or
  **Logger: STOPPED**, checked against the real SysWatch process (a dead
  process is never shown as running). The button next to it starts the
  hidden background logger or asks the running logger to stop cleanly
  (`POST /api/logger/start`, `POST /api/logger/stop`, localhost dashboard only).
- **Disk-Space Guard**: besides the 14-day retention (`-RetentionDays`),
  all daily logs together are kept under `-MaxLogSizeMB` (default 250 MB).
  If they grow past that, the oldest dated log files are deleted first.
  Today's active logs are never deleted. The dashboard shows a
  green/amber/red meter (for example `62.0 MB / 250 MB (25%) | 14-day retention`)
  and a safe **Clean Old Logs** button (`POST /api/logs/prune`).
- **Today's Activity Summary**: a plain-English strip at the top of the
  dashboard with a GREEN / AMBER / RED health badge and explanation, the
  critical and warning counts, the top 5 active apps and the 5 busiest
  folders (click a chip to filter the list) (`GET /api/summary`).
- Desktop shortcuts are created only on the local Desktop
  (`C:\Users\donta\Desktop`), never in OneDrive.

**New in v5**

- **Auto-Start Background Logger (optional)**: double-click **`Toggle-AutoStart.bat`**
  to turn on a hidden background logger that starts every time you sign in to
  Windows. It only adds one shortcut (`SysWatch-Background.lnk`) to *your own*
  Startup folder, needs no Administrator rights, and is removed just as easily.
  See [Auto-Start Background Logger](#auto-start-background-logger-v5).
- **Background mode**: `syswatch.ps1 -Headless` logs quietly without a terminal
  window. `-WithDashboard` also starts the live dashboard (hidden) if it is not
  already running.
- **Export Filtered Report**: **Export CSV** and **Export JSON** buttons in the
  dashboard download exactly the events matching the current day, category,
  search and alerts-only filters (`GET /api/export`).
- **Watchlist & Alert Rules**: a beginner-friendly panel in the dashboard that
  highlights new startup entries, repeated Windows errors, and any process or
  keyword you choose to watch.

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

   To refresh only the descriptions of the three existing Desktop shortcuts
   after an update, run:

   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\Refresh-Shortcuts.ps1
   ```

   It reads the version from `syswatch.ps1` and changes only the descriptions.
   It keeps each shortcut's target, arguments, working folder and icon, skips
   shortcuts that do not exist, and never uses OneDrive.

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
| `D` | **Debug Mode** on/off: show internal `[DBG ]` lines (poll timing, hidden events, webhook results, errors) |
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
| `-MaxLogSizeMB <n>` | `250` | **v6**: Disk-Space Guard size cap for all daily logs together; oldest dated files are deleted first, never today's. |
| `-WebhookUrl <url>` | `http://127.0.0.1:8742/api/alert` | **v4**: where critical alerts are POSTed. |
| `-DisableWebhook` | off | **v4**: do not POST alerts to the webhook. |
| `-DashboardPort <port>` | `8750` | **v4**: port of the live web dashboard opened with `W`. |
| `-DebugMode` | off | Start with **Debug Mode** ON (toggle later with `D`). |
| `-Headless` | off | **v5**: run quietly in the background (no hotkeys or banner); everything is still logged. |
| `-WithDashboard` | off | **v5**: also start the live dashboard hidden if it is not already running. |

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
except for the three v6 buttons (Start/Stop Live Logger and Clean Old Logs),
which only act on SysWatch's own logger and old log files, and uses no internet or CDN resources, so it
works offline. Stop it with `Ctrl+C` in its minimized window.

`viewer.ps1` options: `-Port 8750`, `-LogDir <folder>`, `-StateDir <folder>`, `-OpenBrowser`.

| Address | Returns |
| --- | --- |
| `GET /` | The dashboard page (`ui/index.html`). |
| `GET /api/events?limit=250&category=ALL&q=...&date=YYYY-MM-DD` | Newest matching events of that day (newest first), available log dates, and counts per category. |
| `GET /api/status` | `state\status.json`, `state\latest-alert.json`, and today's log file sizes. |
| `GET /api/debug?limit=100` | Debug Mode info: the `debug` section of `state\status.json` and the last lines of today's debug log (see [Debug Mode](#debug-mode)). |
| `GET /api/summary?date=YYYY-MM-DD` | **v6**: Today's Activity Summary: totals, critical/warning counts, counts by category, `top_apps`, `busiest_folders`, `health` (`green`/`amber`/`red`) and a `headline`. Cached per file size/time. |
| `GET /api/events?needs_attention=true` | **v6.1**: only items that may need attention (severity critical/warning, category SYS, Windows Event Log errors, repeated-error summaries). Adds needs_attention_count. |
| `GET /api/diagnostic-bundle` | **v6.1**: downloads a zip diagnostic bundle (application/zip). |
| `POST /api/logger/start` | **v6**: starts `syswatch.ps1 -Headless` hidden if no logger is running; otherwise returns `already_running`. Localhost dashboard only. |
| `POST /api/logger/stop` | **v6**: creates `state\stop-background.flag` so the logger stops cleanly (background or terminal). Localhost dashboard only. |
| `POST /api/logs/prune` | **v6**: runs the safe cleanup now (never deletes today's logs) and reports what was removed. Localhost dashboard only. |
| `GET /api/export?format=csv\|json&date=YYYY-MM-DD&category=ALL&q=...&alerts_only=0\|1` | **v5**: downloads the matching events of one day (up to 50,000) as `syswatch-report-<date>.csv` or `.json` (`Content-Disposition: attachment`). Uses the same filters as `/api/events`. Read-only. |

`GET /api/status` also returns **v5** fields: `auto_start_enabled` (`true` if
`SysWatch-Background.lnk` is in your Startup folder) and `run_mode`
(`background` or `terminal`, from `status.json`).

**v6** adds `logger_running` (true only if the SysWatch process is really
alive), `logger_pid`, `logger_stale_status`, `run_mode` (`background`, `terminal` or `stopped`) and `disk_guard`
(`retention_days`, `max_mb`, `used_bytes`, `used_mb`, `pct_used`,
`file_count`, `oldest_date`, `newest_date`, `status` = `ok`/`warn`/`high`,
`last_pruned_count`, `last_pruned_bytes`). The three v6 POST actions only
work when called from the dashboard on this computer (Host/Origin must be
`127.0.0.1` or `localhost`, plus the `X-SysWatch-Control: 1` header).

### Export Filtered Report (v5)

In the filter bar, click **Export CSV** (opens in Excel) or **Export JSON**.
The download contains the events that match the selected **Day**, category
button, search text and **ALERTS ONLY** state, newest first. When the
**WATCHLIST** filter is active, the dashboard saves exactly the watchlist rows
shown (with a `watch_reason` column/field), because watch rules are stored in
your browser.

### Watchlist & Alert Rules (v5)

Open the **Watchlist & Alert Rules** panel in the dashboard:

- **New Startup Entries** (on by default): flags every `[REG]` `REG-ADD` /
  `REG-CHG` event - "A program registered itself to run when Windows starts -
  review if you didn't just install it."
- **Repeated System Errors** (on by default): when 3 or more `[EVT]` error /
  critical events appear in the selected day's log, an amber banner says
  "Repeated Windows errors detected ... click to filter errors." Clicking it
  shows the `[EVT]` events.
- **Custom keyword / process watches**: type a word such as `chrome`,
  `powershell` or `.exe`, click **Add**, and remove it later with the **x** on
  its chip. Matching is not case-sensitive.

Matching events get an amber **WATCH** tag, a light highlight and a plain-English
reason ("Matched watch rule: ..."). The **WATCHLIST** button next to the category
buttons shows only matching events, with a live match count. Rules and panel
state are saved in your browser (`localStorage`); the dashboard server stays
read-only.


## Debug Mode

Debug Mode lets you see what SysWatch is doing *inside*, which helps when something
looks wrong or you want to learn how it works.

**Turn it on**

- Start SysWatch with `-DebugMode`, for example `.\syswatch.ps1 -DebugMode` or `Start-SysWatch.bat -DebugMode`.
- Or press **`D`** while SysWatch is running to switch Debug Mode ON or OFF.
- The banner status line shows `DBG:ON` or `DBG:OFF`.

**What you see when Debug Mode is ON** (gray `[DBG ]` lines; errors in dark red):

```text
[11:45:02] [DBG ] [POLL] Poll #10: 84.3 ms total (PROC 40.1, NET 25.0, SVC 9.2, REG 3.1, EVT 6.9 ms)  RAM 95.4 MB  hidden: noise 12, debounce 3, keyword 0
[11:45:03] [DBG ] [FILE] Skipped by noise filter: C:\Users\donta\AppData\Local\Temp\abc.tmp
[11:45:03] [DBG ] [FILTER] Hidden by keyword "chrome": [PROC] STARTED notepad (PID 1234)
[11:45:04] [DBG ] [WEBHOOK] POST http://127.0.0.1:8742/api/alert -> Refused/Offline: Unable to connect to the remote server  (alert 20261224-114504-0002)
```

| Debug line | Meaning |
| --- | --- |
| `[POLL]` | One check cycle. Shows total time and time spent on PROC, NET, SVC, REG and EVT, plus SysWatch RAM usage. Printed every 5 polls, or right away if a poll takes more than 250 ms (marked `[SLOW poll > 250 ms]`). |
| `[FILE]` | A file event was hidden by the noise filter, or a repeated `MODIFIED` within 500 ms was skipped (debounce). |
| `[FILTER]` | An event was hidden on screen by the `/` keyword filter (it is still logged). |
| `[WEBHOOK]` | Result of POSTing a critical alert to Lighter, e.g. `HTTP 200`, `Refused/Offline: ...`, `Timeout: ...` or `Disabled`. |
| `[ALERT]` | A critical or test alert was recorded. |
| `ERROR:` | An internal error SysWatch caught and continued after. The same error is recorded at most once per minute. |
| `[START]` / `[STOP]` / `[DEBUG]` | SysWatch started, stopped, or Debug Mode was switched. |

**The debug log file**

Debug information is **always** written (even when Debug Mode is OFF) to a daily file:

```text
logs\syswatch-debug-YYYY-MM-DD.log
```

Each line looks like `[2026-12-24 11:45:02.123] [DBG] [POLL] Poll #10: ...`.
When Debug Mode is OFF, only poll summaries (every 5 polls), webhook results, alerts,
start/stop and errors are written, so the file stays small. Notes about hidden events
(noise filter, debounce, keyword filter) are only recorded while Debug Mode is ON.
Debug logs older than `-RetentionDays` (14) are deleted at startup, and changes to them
never appear in the `[FILE]` feed.

The **`S`** summary also shows the Debug Mode state, poll count, last poll time, RAM,
hidden event counts and the last webhook result.

**`state\status.json`** now has a `debug` section, updated every 5 polls, when Debug Mode
is switched, after critical alerts, and on exit:

| Field | Meaning |
| --- | --- |
| `debug_mode` | `true` if Debug Mode is ON in the terminal. |
| `poll_count` | Number of poll cycles since start. |
| `last_poll_ms` | How long the last poll cycle took (milliseconds). |
| `poll_breakdown_ms` | Time per part: `proc`, `net`, `svc`, `reg`, `evt`. |
| `memory_mb` | RAM used by SysWatch (MB). |
| `suppressed_noise_count`, `suppressed_debounce_count`, `keyword_hidden_count` | File events hidden by the noise filter / debounce, and events hidden by the keyword filter. |
| `webhook_url`, `webhook_sent`, `webhook_failed`, `last_webhook_status` | Lighter webhook address, counts, and the last result. |
| `recent_errors` | Last 10 internal errors. |
| `recent_debug` | Last 50 debug lines kept in memory. |
| `debug_log_file` | Path of today's debug log. |

**Dashboard Debug Mode**

Click **Debug: OFF** in the top bar of the dashboard to switch it to **Debug: ON**
(your choice is remembered in the browser). When it is ON:

- A **Diagnostics** panel shows the terminal Debug Mode state, poll count and last poll
  time with a bar for each part (PROC / NET / SVC / REG / EVT), SysWatch RAM usage,
  hidden file event counts, the Lighter webhook status (sent, failed, last result),
  recent internal errors, and a live tail of today's `syswatch-debug-YYYY-MM-DD.log`.
- **Raw JSON Inspector**: click any event row to expand the exact JSON of that event
  underneath it. Click again to collapse it.

| Address | Returns |
| --- | --- |
| `GET /api/debug?limit=100` | `status_debug` (the `debug` section of `state\status.json`, or `null`), `debug_lines` (last `limit` lines of today's debug log, 1-2000), and the debug log file path and size. |

## Auto-Start Background Logger (v5)

Auto-Start makes SysWatch log continuously in the background from the moment
you sign in to Windows, with no terminal window open.

**Turn it on or off**

- Double-click **`Toggle-AutoStart.bat`**. A simple menu shows whether Auto-Start
  is **ON** or **OFF** and whether SysWatch is running right now:

```
  [1] Turn Auto-Start ON    (SysWatch logs quietly from every sign-in)
  [2] Turn Auto-Start OFF   (removes the Startup shortcut)
  [3] Start Background Logger Now
  [4] Stop Background Logger
  [Q] Quit
```

- Or from a terminal:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\Toggle-AutoStart.ps1 -Action Status
powershell -NoProfile -ExecutionPolicy Bypass -File .\Toggle-AutoStart.ps1 -Action Enable
powershell -NoProfile -ExecutionPolicy Bypass -File .\Toggle-AutoStart.ps1 -Action Disable
```

`Status` prints `AUTOSTART=ON` or `AUTOSTART=OFF` and the shortcut path.

**Why it is safe**

- It only creates (or deletes) one shortcut, `SysWatch-Background.lnk`, in your
  own Startup folder (`%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup`).
- No Administrator rights, no registry changes, no scheduled tasks, no services.
- Turning it OFF deletes that shortcut. You can also delete it yourself:
  press `Win+R`, type `shell:startup`, press Enter.
- SysWatch still only watches and records; it never changes your system.

The shortcut starts:

```
powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "<syswatch folder>\syswatch.ps1" -Headless -WithDashboard
```

**Background mode (`-Headless`)**

- No hotkeys and no banner; SysWatch runs quietly.
- Everything is still written to the daily logs
  (`logs\syswatch-YYYY-MM-DD.jsonl` / `.csv`), the debug log
  (`logs\syswatch-debug-YYYY-MM-DD.log`), `state\status.json`,
  `state\latest-alert.json` and `state\alerts.jsonl`, and critical alerts are
  still POSTed to Lighter.
- `state\status.json` gets `"mode": "background"` (or `"terminal"` for the
  normal window) and the process `"pid"`.
- `-WithDashboard`: if `http://127.0.0.1:8750/api/status` does not answer,
  `viewer.ps1` is started hidden on this computer.
- To stop it, use **[4] Stop Background Logger**. This creates
  `state\stop-background.flag`; the background logger sees it, stops cleanly
  (status becomes `running: false`) and removes the file. Signing out or
  restarting also stops it.

The dashboard header shows an **Auto-Start: ON / OFF** pill, and the SysWatch
card shows whether it runs in background or terminal mode.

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
| `Create-DesktopShortcut.ps1` | Creates `SysWatch.lnk`, `SysWatch Dashboard.lnk` and `SysWatch Auto-Start.lnk` on the local Desktop only (never OneDrive). |
| `tools\Refresh-Shortcuts.ps1` | Updates only the descriptions of the three existing local Desktop shortcuts to the current SysWatch version. |
| `Toggle-AutoStart.ps1` | **v5**: turns the Auto-Start Background Logger ON/OFF, shows its status, or opens the simple menu. |
| `Toggle-AutoStart.bat` | **v5**: double-click to open the Auto-Start menu. |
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
