@echo off
setlocal
title SysWatch v6.1 - Auto-Start Background Logger

set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS_EXE%" set "PS_EXE=pwsh.exe"

"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Toggle-AutoStart.ps1" %*
set "EXITCODE=%ERRORLEVEL%"

if "%~1"=="" (
    echo.
    pause
)

exit /b %EXITCODE%
