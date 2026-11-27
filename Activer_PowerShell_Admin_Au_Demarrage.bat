@echo off
:: Auto-elevation to Administrator
net session >nul 2>&1
if %errorLevel% neq 0 (
    powershell -NoProfile -Command "Start-Process cmd -ArgumentList '/c \"\"%~f0\"\"' -Verb RunAs"
    exit /b
)

cd /d "%~dp0"
powershell -ExecutionPolicy Bypass -File "scripts\Optimiser_Demarrage_Windows.ps1" -EnableAutoPowerShellAdmin
pause
