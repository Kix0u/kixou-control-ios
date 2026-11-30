# Compatibility wrapper: older Kixou_Boot_Orchestrator registrations pointed here.
# Run the one-shot boot policy (STOCK + Wake-on-LAN) and exit: the server now
# belongs to the user's interactive session (Kixou_Control_Center_Service).
$ErrorActionPreference = "SilentlyContinue"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$python = Join-Path $root ".venv\Scripts\python.exe"
if (-not (Test-Path $python)) { $python = "python.exe" }
& $python (Join-Path $root "main.py") --boot-policy
