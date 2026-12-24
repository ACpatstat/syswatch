@echo off
rem ============================================================
rem  Start-SysWatch.bat - double-click to run SysWatch v3.
rem  Any extra options are passed through, e.g.:
rem     Start-SysWatch.bat -Path C:\Users\donta\Documents -IncludeAll
rem     Start-SysWatch.bat -Filter chrome
rem     Start-SysWatch.bat -ExportOnExit
rem ============================================================
title SysWatch v3 - Live Windows Monitor
rem Make the window a bit wider and taller so the banner fits nicely.
mode con: cols=120 lines=45 >nul 2>&1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0syswatch.ps1" %*
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
    echo.
    echo SysWatch exited with error code %RC%. See the message above.
    pause
)
exit /b %RC%
