<#
.SYNOPSIS
    Hand the live machine over to the user-session service without a reboot.

.DESCRIPTION
    Stops the previous SYSTEM supervisor/server, frees ports 8080/8443,
    re-registers both tasks (SYSTEM boot policy + user-session service), then
    starts the user service and verifies that the new listener really runs in
    the interactive session (dropzone, clipboard and screen capture need it).

    Writes a report to `logs/activate_now_result.txt`.
    Run elevated (`Start-Process -Verb RunAs`).
#>
$ErrorActionPreference = "SilentlyContinue"

$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$logDir = Join-Path $root "logs"
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$result = Join-Path $logDir "activate_now_result.txt"

$systemTask = "Kixou_Boot_Orchestrator"
$userTask = "Kixou_Control_Center_Service"

$lines = [System.Collections.Generic.List[string]]::new()
$lines.Add("ROOT=$root")

# 1. Stop the existing supervisor first, otherwise it respawns the server
#    between our kill and the new task start.
foreach ($name in @($systemTask, $userTask)) {
    $lines.Add("STOP_TASK=$name")
    Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
}

# 2. Stop the old server process tree (manual launch or SYSTEM supervisor).
#    Start from the listeners, then walk up to the python/powershell wrapper so
#    the venv launcher and its shell parent cannot keep the port alive.
$toStop = [System.Collections.Generic.HashSet[int]]::new()
$listeners = Get-NetTCPConnection -LocalPort 8080, 8443 -State Listen -ErrorAction SilentlyContinue
foreach ($listener in $listeners) {
    $listenerPid = [int]$listener.OwningProcess
    [void]$toStop.Add($listenerPid)
    $current = Get-CimInstance Win32_Process -Filter "ProcessId=$listenerPid"
    $guard = 0
    while ($current -and $guard -lt 6) {
        $parent = Get-CimInstance Win32_Process -Filter "ProcessId=$($current.ParentProcessId)" -ErrorAction SilentlyContinue
        if (-not $parent) { break }
        if ($parent.Name -match "python|powershell" -and $parent.CommandLine -like "*main.py*") {
            [void]$toStop.Add([int]$parent.ProcessId)
            $current = $parent
            $guard++
        } else {
            break
        }
    }
}
# Fallback: any python/powershell of this project that still references main.py.
Get-CimInstance Win32_Process |
    Where-Object {
        $_.CommandLine -and $_.CommandLine -like "*main.py*" -and
        ($_.CommandLine -like "*Ultra low conso*" -or $_.CommandLine -like "*.venv*main.py*") -and
        $_.ProcessId -ne $PID
    } | ForEach-Object { [void]$toStop.Add([int]$_.ProcessId) }

foreach ($pidToStop in $toStop) {
    $proc = Get-CimInstance Win32_Process -Filter "ProcessId=$pidToStop" -ErrorAction SilentlyContinue
    if ($proc) {
        $lines.Add("STOPPING PID=$pidToStop NAME=$($proc.Name) CMD=$($proc.CommandLine)")
    } else {
        $lines.Add("STOPPING PID=$pidToStop (gone)")
    }
    Stop-Process -Id $pidToStop -Force -ErrorAction SilentlyContinue
}

# 3. Wait for the listener to disappear.
$free = $false
for ($i = 0; $i -lt 30; $i++) {
    $listeners = Get-NetTCPConnection -LocalPort 8080, 8443 -State Listen -ErrorAction SilentlyContinue
    if (-not $listeners) { $free = $true; break }
    Start-Sleep -Milliseconds 500
}
$lines.Add("PORTS_FREE=$free")

# 4. Re-register both tasks (boot policy + interactive service) and start the
#    user-session service right away.
$python = Join-Path $root ".venv\Scripts\python.exe"
if (-not (Test-Path $python)) { $python = "python.exe" }
$registerOutput = & $python -m core.boot_manager --register 2>&1 | Out-String
$lines.Add("REGISTER_EXIT=$LASTEXITCODE")
$lines.Add("REGISTER=$($registerOutput.Trim())")

Start-ScheduledTask -TaskName $userTask -ErrorAction SilentlyContinue
$lines.Add("TASK_STARTED=$userTask")

# 5. Wait for health (web stack + stock marker check can take a while).
$healthy = $false
$probe = $null
for ($i = 0; $i -lt 80; $i++) {
    try {
        $probe = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:8080/api/health" -TimeoutSec 3
        if ($probe.StatusCode -eq 200) { $healthy = $true; break }
    } catch {}
    Start-Sleep -Milliseconds 750
}
$lines.Add("HEALTHY=$healthy")

if ($healthy) {
    $lines.Add("HEALTH=$($probe.Content)")

    $token = (Get-Content (Join-Path $root "auth_token.txt") -Raw).Trim()
    try {
        $headers = @{ "X-Kixou-Token" = $token }
        $endpoints = Invoke-RestMethod -Uri "http://127.0.0.1:8080/api/network/endpoints" -Headers $headers -TimeoutSec 5
        $lines.Add("WOL_MAC=$($endpoints.mac)")
        $lines.Add("WOL_BROADCAST=$($endpoints.wol_broadcast)")
        $lines.Add("WOL_READY=$($endpoints.wol_ready)")
        $dropzone = Invoke-RestMethod -Uri "http://127.0.0.1:8080/api/dropzone/list" -Headers $headers -TimeoutSec 5
        $lines.Add("DROPZONE_FILES=$(@($dropzone.files).Count)")
    } catch {
        $lines.Add("ENDPOINTS_ERROR=$($_.Exception.Message)")
    }

    $listener = Get-NetTCPConnection -LocalPort 8080 -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($listener) {
        $owner = Get-CimInstance Win32_Process -Filter "ProcessId=$($listener.OwningProcess)"
        $ownerSession = (Get-Process -Id $listener.OwningProcess -ErrorAction SilentlyContinue).SessionId
        $lines.Add("LISTENER_PID=$($listener.OwningProcess)")
        $lines.Add("LISTENER_SESSION=$ownerSession")
        $lines.Add("CONSOLE_SESSION=$((Get-Process -Id $PID).SessionId)")
        $lines.Add("LISTENER_CMD=$($owner.CommandLine)")
    }
}

foreach ($name in @($systemTask, $userTask)) {
    $task = Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
    if ($task) {
        $info = Get-ScheduledTaskInfo -TaskName $name -ErrorAction SilentlyContinue
        $lines.Add("TASK_$($name)_STATE=$($task.State)")
        $lines.Add("TASK_$($name)_LAST_RUN=$($info.LastRunTime) LAST_RESULT=$($info.LastTaskResult)")
    }
}

$lines.Add("RESULT=$(if ($healthy) { 'OK' } else { 'FAILED' })")
$lines | Set-Content -Path $result -Encoding UTF8
