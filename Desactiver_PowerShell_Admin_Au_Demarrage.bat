@echo off
net session >nul 2>&1
if %errorLevel% neq 0 (
    powershell -NoProfile -Command "Start-Process cmd -ArgumentList '/c \"\"%~f0\"\"' -Verb RunAs"
    exit /b
)

schtasks /delete /tn "Kixou_AutoPowerShellAdmin" /f >nul 2>&1
echo [+] Lancement automatique de PowerShell Admin au demarrage desactive.
pause
