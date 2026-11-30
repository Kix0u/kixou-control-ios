<#
.SYNOPSIS
    Hand the live machine over to the new always-on service without a reboot.

.DESCRIPTION
    Stops the old manually-launched server, frees ports 8080/8443, starts the
    registered `Kixou_Boot_Orchestrator` task (SYSTEM supervisor) and waits for
    the new service. Writes a report to `logs/activate_now_result.txt`.

    Run elevated (`Start-Process -Verb RunAs`).
#>
$ErrorActionPreference = "SilentlyContinue"

$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$logDir = Join-Path $root "logs"
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$result = Join-Path $logDir "activate_now_result.txt"

$lines = [System.Collections.Generic.List[string]]::new()
$lines.Add("ROOT=$root")

# 1. Stop the old main.py process tree (manual launch, pre-service build).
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

# 2. Wait for the listener to disappear.
$free = $false
for ($i = 0; $i -lt 20; $i++) {
    $listeners = Get-NetTCPConnection -LocalPort 8080, 8443 -State Listen -ErrorAction SilentlyContinue
    if (-not $listeners) { $free = $true; break }
    Start-Sleep -Milliseconds 500
}
$lines.Add("PORTS_FREE=$free")

# 3. Start the registered task (supervisor -> main.py --headless --service --boot-stock).
Start-ScheduledTask -TaskName "Kixou_Boot_Orchestrator" -ErrorAction SilentlyContinue
$lines.Add("TASK_STARTED=1")

# 4. Wait for health (stock restore + web stack can take a while).
$healthy = $false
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
    } catch {
        $lines.Add("ENDPOINTS_ERROR=$($_.Exception.Message)")
    }

    $listener = Get-NetTCPConnection -LocalPort 8080 -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($listener) {
        $owner = Get-CimInstance Win32_Process -Filter "ProcessId=$($listener.OwningProcess)"
        $lines.Add("LISTENER_PID=$($listener.OwningProcess)")
        $lines.Add("LISTENER_CMD=$($owner.CommandLine)")
    }
}

$task = Get-ScheduledTask -TaskName "Kixou_Boot_Orchestrator" -ErrorAction SilentlyContinue
if ($task) {
    $info = Get-ScheduledTaskInfo -TaskName "Kixou_Boot_Orchestrator" -ErrorAction SilentlyContinue
    $lines.Add("TASK_STATE=$($task.State)")
    $lines.Add("TASK_LAST_RUN=$($info.LastRunTime) LAST_RESULT=$($info.LastTaskResult)")
}

$lines.Add("RESULT=$(if ($healthy) { 'OK' } else { 'FAILED' })")
$lines | Set-Content -Path $result -Encoding UTF8
