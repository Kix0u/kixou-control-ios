<#
.SYNOPSIS
    Registers the Kixou always-on background service as a SYSTEM startup task.
.DESCRIPTION
    Uses the ScheduledTasks cmdlets (instead of schtasks.exe) so the task has
    no 72-hour execution-time limit and restarts automatically if PowerShell
    ever exits. Called by `python -m core.boot_manager --register`.
#>
[CmdletBinding()]
param(
    [string]$TaskName = "Kixou_Boot_Orchestrator",
    [string]$ServiceScript = ""
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($ServiceScript)) {
    $ServiceScript = Join-Path $PSScriptRoot "kixou_background_service.ps1"
}
if (-not (Test-Path $ServiceScript)) {
    throw "Background service script not found: $ServiceScript"
}

$arguments = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ServiceScript`""
$action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument $arguments
$trigger = New-ScheduledTaskTrigger -AtStartup
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -MultipleInstances IgnoreNew `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1)
$principal = New-ScheduledTaskPrincipal `
    -UserId "NT AUTHORITY\SYSTEM" `
    -LogonType ServiceAccount `
    -RunLevel Highest

Register-ScheduledTask `
    -TaskName $TaskName `
    -Action $action `
    -Trigger $trigger `
    -Settings $settings `
    -Principal $principal `
    -Force | Out-Null

Write-Output "OK"
