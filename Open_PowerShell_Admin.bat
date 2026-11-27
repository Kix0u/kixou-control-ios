@echo off
:: Auto-elevation to Administrator
net session >nul 2>&1
if %errorLevel% neq 0 (
    powershell -NoProfile -Command "Start-Process cmd -ArgumentList '/c \"\"%~f0\"\"' -Verb RunAs"
    exit /b
)

cd /d "%~dp0"
title PowerShell Administrateur - Kixou Workspace
powershell -NoExit -ExecutionPolicy Bypass -NoLogo -Command "Set-Location '%~dp0'; Write-Host '=== PowerShell Administrateur pret ===' -ForegroundColor Green"
