@echo off
setlocal
title SysWatch v6.1 - Live Log Dashboard

set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS_EXE%" set "PS_EXE=pwsh.exe"
set "URL=http://127.0.0.1:8750/"

rem Start the dashboard server minimized only if it is not already running.
rem (If it is already running, the new copy sees the port is busy and exits.)
"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -Command "$c = New-Object System.Net.Sockets.TcpClient; try { $c.Connect('127.0.0.1', 8750); exit 0 } catch { exit 1 } finally { $c.Close() }"
if errorlevel 1 (
    start "SysWatch Dashboard Server" /min "%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0viewer.ps1" -Port 8750
    rem Give the server a moment to start.
    "%SystemRoot%\System32\ping.exe" -n 3 127.0.0.1 >nul 2>&1
)

start "" "%URL%"
exit /b 0
