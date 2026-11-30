<#
.SYNOPSIS
    One-shot elevated helper: register (or refresh) the Kixou startup task.

.DESCRIPTION
    Intended to be launched with `Start-Process -Verb RunAs`. It registers the
    always-on background service task, then writes a machine-readable report to
    `logs/apply_task_result.txt` because the non-elevated shell cannot query a
    SYSTEM task directly.
#>
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$logDir = Join-Path $root "logs"
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$result = Join-Path $logDir "apply_task_result.txt"

$lines = [System.Collections.Generic.List[string]]::new()
try {
    $python = Join-Path $root ".venv\Scripts\python.exe"
    if (-not (Test-Path $python)) { $python = "python.exe" }

    $lines.Add("ROOT=$root")
    $lines.Add("PYTHON=$python")

    $output = & $python -m core.boot_manager --register 2>&1 | Out-String
    $lines.Add("REGISTER_EXIT=$LASTEXITCODE")
    $lines.Add("REGISTER_OUTPUT:")
    $lines.Add($output.Trim())

    $task = Get-ScheduledTask -TaskName "Kixou_Boot_Orchestrator" -ErrorAction Stop
    $info = Get-ScheduledTaskInfo -TaskName "Kixou_Boot_Orchestrator" -ErrorAction SilentlyContinue

    $lines.Add("TASK_STATE=$($task.State)")
    $lines.Add("TASK_TRIGGER_COUNT=$($task.Triggers.Count)")
    $lines.Add("TASK_ACTION=$($task.Actions[0].Execute) $($task.Actions[0].Arguments)")
    $lines.Add("TASK_USER=$($task.Principal.UserId)")
    $lines.Add("TASK_RUNLEVEL=$($task.Principal.RunLevel)")
    $lines.Add("TASK_LOGONTYPE=$($task.Principal.LogonType)")
    $lines.Add("TASK_EXECUTION_LIMIT=$($task.Settings.ExecutionTimeLimit)")
    $lines.Add("TASK_RESTART_COUNT=$($task.Settings.RestartCount)")
    if ($info) { $lines.Add("TASK_NEXT_RUN=$($info.NextRunTime)") }
    $lines.Add("RESULT=OK")
}
catch {
    $lines.Add("RESULT=ERROR")
    $lines.Add("ERROR=$($_.Exception.Message)")
}
finally {
    $lines | Set-Content -Path $result -Encoding UTF8
}
