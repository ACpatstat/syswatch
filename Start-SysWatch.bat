@echo off
setlocal
title SysWatch v6.1 - Live Windows Logger
mode con: cols=120 lines=45 >nul 2>&1

set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS_EXE%" set "PS_EXE=pwsh.exe"

"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0syswatch.ps1" %*
set "EXITCODE=%ERRORLEVEL%"

if not "%EXITCODE%"=="0" (
    echo.
    echo SysWatch exited with error code %EXITCODE%. See the message above.
    pause
)

exit /b %EXITCODE%
