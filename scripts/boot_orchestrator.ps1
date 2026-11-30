# Compatibility wrapper: older Kixou_Boot_Orchestrator registrations point here.
# Delegate to the always-on supervisor (stock restore + headless server loop).
$ErrorActionPreference = "SilentlyContinue"
$root = Split-Path -Parent $PSScriptRoot
$service = Join-Path $PSScriptRoot "kixou_background_service.ps1"
Set-Location $root
if (Test-Path $service) {
    & powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File $service
} else {
    $python = Join-Path $root ".venv\Scripts\python.exe"
    & $python (Join-Path $root "main.py") --headless --service --boot-stock
}
