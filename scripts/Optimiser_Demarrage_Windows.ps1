# Optimisation du Démarrage Windows et Gestion des Applications au Boot
# Kixou Control Center Utility

[CmdletBinding()]
param(
    [switch]$DisableHeavyStartupApps,
    [switch]$EnableAutoPowerShellAdmin
)

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[!] Droits Administrateur requis. Relance avec elevation UAC..." -ForegroundColor Yellow
    # Forward the switches, otherwise the elevated run silently ignores them.
    $forward = @()
    if ($DisableHeavyStartupApps) { $forward += "-DisableHeavyStartupApps" }
    if ($EnableAutoPowerShellAdmin) { $forward += "-EnableAutoPowerShellAdmin" }
    $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"") + $forward
    Start-Process powershell.exe -ArgumentList $argList -Verb RunAs
    exit
}

Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host "   OPTIMISATION DU DEMARRAGE WINDOWS & GESTION POWERSHELL ADMIN   " -ForegroundColor Cyan
Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host ""

# 1. Programmes au demarrage detectes
Write-Host "[*] Analyse des applications au demarrage de session..." -ForegroundColor Yellow
$startup = Get-CimInstance Win32_StartupCommand
foreach ($item in $startup) {
    Write-Host "  - $($item.Name) : $($item.Command)" -ForegroundColor Gray
}

# 2. Desactivation des lanceurs lourds si demande
if ($DisableHeavyStartupApps) {
    Write-Host "`n[*] Desactivation des lanceurs en arriere-plan (Steam, Discord, Battle.net, Riot, Roblox, Edge)..." -ForegroundColor Yellow
    $heavyNames = @("Steam", "Discord", "Battle.net", "RiotClient", "RobloxPlayerBeta", "MicrosoftEdgeAutoLaunch_*")
    foreach ($pattern in $heavyNames) {
        $regPaths = @(
            "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run",
            "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run"
        )
        foreach ($rp in $regPaths) {
            Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue | ForEach-Object {
                $props = $_.PSObject.Properties | Where-Object { $_.Name -like $pattern }
                foreach ($p in $props) {
                    Remove-ItemProperty -Path $rp -Name $p.Name -ErrorAction SilentlyContinue
                    Write-Host "    [x] Supprime de l'autostart : $($p.Name)" -ForegroundColor Green
                }
            }
        }
    }
}

# 3. Configuration du lancement automatique de PowerShell en Admin au demarrage
if ($EnableAutoPowerShellAdmin) {
    Write-Host "`n[*] Configuration du lancement automatique de PowerShell Admin au demarrage de session..." -ForegroundColor Yellow
    $taskName = "Kixou_AutoPowerShellAdmin"
    $projectDir = Split-Path -Parent $PSScriptRoot
    $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoExit -ExecutionPolicy Bypass -Command `"Set-Location '$projectDir'; Write-Host '=== PowerShell Administrateur Pret ===' -ForegroundColor Green`""
    $trigger = New-ScheduledTaskTrigger -AtLogOn
    $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -RunLevel Highest
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Description "Lance PowerShell en mode Administrateur au demarrage de Windows" -Force | Out-Null
    Write-Host "    [+] Tache planifiee '$taskName' creee avec succes (Lancement en Admin au login) !" -ForegroundColor Green
}

Write-Host "`n[+] Termine !" -ForegroundColor Green
