<#
.SYNOPSIS
    Registers the Kixou boot policy task (SYSTEM) and the always-on user service.

.DESCRIPTION
    Two tasks, two jobs:

    * `Kixou_Boot_Orchestrator` — AtStartup, NT AUTHORITY\SYSTEM: runs
      `main.py --boot-policy` (one-shot STOCK restore + Wake-on-LAN) and exits.
    * `Kixou_Control_Center_Service` — AtLogOn, desktop user, Highest: runs the
      supervisor loop so the server lives in the interactive session. A SYSTEM
      server would sit in session 0, where the user's dropzone, clipboard and
      screen capture are invisible.

    Uses the ScheduledTasks cmdlets (instead of schtasks.exe) so tasks have no
    72-hour execution-time limit and restart automatically. Called by
    `python -m core.boot_manager --register`.
#>
[CmdletBinding()]
param(
    [ValidateSet("Both", "System", "User")]
    [string]$Mode = "Both",
    [string]$TaskName = "Kixou_Boot_Orchestrator",
    [string]$ServiceTaskName = "Kixou_Control_Center_Service",
    [string]$ServiceScript = "",
    [string]$MainPy = "",
    [string]$PythonPath = "",
    [string]$UserId = ""
)

$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($MainPy)) {
    $MainPy = Join-Path $root "main.py"
}
if ([string]::IsNullOrWhiteSpace($PythonPath)) {
    $venvPython = Join-Path $root ".venv\Scripts\python.exe"
    $PythonPath = if (Test-Path $venvPython) { $venvPython } else { "python.exe" }
}
if ([string]::IsNullOrWhiteSpace($ServiceScript)) {
    $ServiceScript = Join-Path $PSScriptRoot "kixou_background_service.ps1"
}
if ([string]::IsNullOrWhiteSpace($UserId)) {
    $UserId = "$env:USERDOMAIN\$env:USERNAME"
}
if (-not (Test-Path $MainPy)) {
    throw "main.py not found: $MainPy"
}

$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -MultipleInstances IgnoreNew `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1)

$lines = [System.Collections.Generic.List[string]]::new()
$lines.Add("ROOT=$root")
$lines.Add("MAIN=$MainPy")
$lines.Add("PYTHON=$PythonPath")
$lines.Add("USER=$UserId")

if ($Mode -in @("Both", "System")) {
    $systemArguments = "`"$MainPy`" --boot-policy"
    $systemAction = New-ScheduledTaskAction `
        -Execute $PythonPath `
        -Argument $systemArguments `
        -WorkingDirectory $root
    $systemTrigger = New-ScheduledTaskTrigger -AtStartup
    $systemPrincipal = New-ScheduledTaskPrincipal `
        -UserId "NT AUTHORITY\SYSTEM" `
        -LogonType ServiceAccount `
        -RunLevel Highest

    Register-ScheduledTask `
        -TaskName $TaskName `
        -Action $systemAction `
        -Trigger $systemTrigger `
        -Settings $settings `
        -Principal $systemPrincipal `
        -Force | Out-Null

    $lines.Add("SYSTEM_TASK=$TaskName")
}

if ($Mode -in @("Both", "User")) {
    if (-not (Test-Path $ServiceScript)) {
        throw "Background service script not found: $ServiceScript"
    }
    $userArguments = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ServiceScript`""
    $userAction = New-ScheduledTaskAction `
        -Execute "powershell.exe" `
        -Argument $userArguments `
        -WorkingDirectory $root
    $userTrigger = New-ScheduledTaskTrigger -AtLogOn -User $UserId
    $userPrincipal = New-ScheduledTaskPrincipal `
        -UserId $UserId `
        -LogonType Interactive `
        -RunLevel Highest

    Register-ScheduledTask `
        -TaskName $ServiceTaskName `
        -Action $userAction `
        -Trigger $userTrigger `
        -Settings $settings `
        -Principal $userPrincipal `
        -Force | Out-Null

    $lines.Add("USER_TASK=$ServiceTaskName")
}

$lines | ForEach-Object { Write-Output $_ }
Write-Output "OK"
