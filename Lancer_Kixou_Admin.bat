@echo off
setlocal EnableExtensions
:: Auto-elevation to Administrator.
:: fltmc is used instead of "net session": it does not depend on the
:: LanmanServer service, so it still works when that service is stopped.
fltmc >nul 2>&1
if not errorlevel 1 goto :elevated

echo [*] Administrator privileges required - requesting elevation...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
exit /b 0

:elevated
cd /d "%~dp0"
title Kixou Control Center (Admin)

if exist ".venv\Scripts\python.exe" (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "& '.\.venv\Scripts\python.exe' main.py"
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "& python main.py"
)
pause
endlocal
