<#
.SYNOPSIS
    One-shot elevated helper: register (or refresh) the Kixou startup tasks.

.DESCRIPTION
    Intended to be launched with `Start-Process -Verb RunAs`. It registers the
    SYSTEM boot policy task and the user-session service task, then writes a
    machine-readable report to `logs/apply_task_result.txt` because the
    non-elevated shell cannot query those tasks directly.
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

    $tasks = @(
        @{ Name = "Kixou_Boot_Orchestrator"; Prefix = "SYSTEM" },
        @{ Name = "Kixou_Control_Center_Service"; Prefix = "USER" }
    )
    foreach ($entry in $tasks) {
        $task = Get-ScheduledTask -TaskName $entry.Name -ErrorAction Stop
        $info = Get-ScheduledTaskInfo -TaskName $entry.Name -ErrorAction SilentlyContinue
        $prefix = $entry.Prefix

        $lines.Add("${prefix}_TASK_NAME=$($entry.Name)")
        $lines.Add("${prefix}_TASK_STATE=$($task.State)")
        $lines.Add("${prefix}_TASK_TRIGGER_COUNT=$($task.Triggers.Count)")
        $lines.Add("${prefix}_TASK_ACTION=$($task.Actions[0].Execute) $($task.Actions[0].Arguments)")
        $lines.Add("${prefix}_TASK_USER=$($task.Principal.UserId)")
        $lines.Add("${prefix}_TASK_RUNLEVEL=$($task.Principal.RunLevel)")
        $lines.Add("${prefix}_TASK_LOGONTYPE=$($task.Principal.LogonType)")
        $lines.Add("${prefix}_TASK_EXECUTION_LIMIT=$($task.Settings.ExecutionTimeLimit)")
        $lines.Add("${prefix}_TASK_RESTART_COUNT=$($task.Settings.RestartCount)")
        if ($info) { $lines.Add("${prefix}_TASK_NEXT_RUN=$($info.NextRunTime)") }
    }
    $lines.Add("RESULT=OK")
}
catch {
    $lines.Add("RESULT=ERROR")
    $lines.Add("ERROR=$($_.Exception.Message)")
}
finally {
    $lines | Set-Content -Path $result -Encoding UTF8
}
