<#
.SYNOPSIS
    Kixou Control Center - Emergency Hardware Restoration (robust & idempotent).

.DESCRIPTION
    Restores a 100% stock hardware state after an Ultra-Eco / Night mode session:
    PnP devices, Wi-Fi radio + Mobile Hotspot ("partage de connexion"), power scheme,
    CPU core parking, process affinities/priorities, GPU clocks/TDP, inputs and QoS.

    This script is safe to run multiple times and never disables an adapter that
    carries the default route or the hotspot gateway.
#>

[CmdletBinding()]
param([switch]$Auto)

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'

$BaseDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$LogDir = Join-Path $BaseDir 'logs'
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
$LogFile = Join-Path $LogDir 'emergency_restore.log'

function Write-Log {
    param([string]$Message)
    $line = "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Write-Host $line
    Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8
}

function Test-Admin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Admin)) {
    Write-Host "[*] Administrator privileges required: relaunching elevated..."
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath))
    if ($Auto) { $argList += '-Auto' }
    Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs
    exit 0
}

Write-Log "=== KIXOU EMERGENCY RESTORE START (Auto=$Auto) ==="

# ---------------------------------------------------------------------------
# 0. Load the saved backup state
# ---------------------------------------------------------------------------
$StateFile = Join-Path $BaseDir 'state_backup.json'
$State = $null
try {
    if (Test-Path -LiteralPath $StateFile) {
        $State = Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json
        Write-Log "Loaded state_backup.json."
    }
} catch {
    Write-Log "Could not read state_backup.json: $_"
}

# ---------------------------------------------------------------------------
# 1. Re-enable every physical PnP device that Ultra-Eco may have cut
# ---------------------------------------------------------------------------
Write-Log "[1/9] Re-enabling PnP devices (keyboard, mouse, HID, camera, Bluetooth, audio)..."
if ($State -and $State.disabled_pnp_instances) {
    foreach ($inst in @($State.disabled_pnp_instances)) {
        if ($inst) {
            & pnputil.exe /enable-device "$inst" 2>&1 | Out-Null
        }
    }
}
try {
    Get-PnpDevice -Status Error,Disabled -ErrorAction SilentlyContinue |
        Where-Object { $_.Class -in @('Keyboard', 'Mouse', 'HIDClass', 'Camera', 'Image', 'Bluetooth', 'MEDIA', 'AudioEndpoint') } |
        Enable-PnpDevice -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
} catch {
    Write-Log "PnP sweep note: $_"
}

# ---------------------------------------------------------------------------
# 2. Restore network adapters AND keep the connection sharing alive
# ---------------------------------------------------------------------------
Write-Log "[2/9] Restoring network adapters and Mobile Hotspot (connection sharing)..."
try {
    foreach ($svc in @('WlanSvc', 'Dhcp', 'Dnscache', 'icssvc', 'SharedAccess')) {
        $s = Get-Service -Name $svc -ErrorAction SilentlyContinue
        if ($s -and $s.Status -ne 'Running') {
            Start-Service -Name $svc -ErrorAction SilentlyContinue
        }
    }

    # Re-enable the Wi-Fi radio and the secondary adapters Ultra-Eco shedded.
    Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
        $_.Status -eq 'Disabled' -and (
            $_.InterfaceDescription -match 'Wi-Fi|Wireless|802\.11|WLAN|VMware|USB.*Ethernet'
        )
    } | Enable-NetAdapter -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
} catch {
    Write-Log "Network adapter restore note: $_"
}

$NetworkMode = 'LAN_HOTSPOT'
if ($State -and $State.network_mode) { $NetworkMode = [string]$State.network_mode }

if ($NetworkMode -notmatch 'ONLY') {
    Write-Log "Starting Mobile Hotspot / connection sharing..."
    $tetherScript = @'
$ErrorActionPreference = 'SilentlyContinue'
$profile = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]::GetInternetConnectionProfile()
if (-not $profile) { 'NO_PROFILE'; exit }
$manager = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime]::CreateFromConnectionProfile($profile)
if ($manager.TetheringOperationalState -ne 1) {
    $op = $manager.StartTetheringAsync()
    while ($op.Status -eq 0) { Start-Sleep -Milliseconds 200 }
}
'TETHER_OK'
'@
    $tmpScript = Join-Path $env:TEMP ('kixou_tether_' + [guid]::NewGuid().ToString('N') + '.ps1')
    try {
        Set-Content -LiteralPath $tmpScript -Value $tetherScript -Encoding UTF8
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tmpScript 2>&1 | Out-Null
    } finally {
        Remove-Item -LiteralPath $tmpScript -Force -ErrorAction SilentlyContinue
    }

    # Wait up to 20s for the hotspot gateway to come back.
    $deadline = (Get-Date).AddSeconds(20)
    $gateway = $null
    while ((Get-Date) -lt $deadline) {
        $gateway = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -eq '192.168.137.1' } | Select-Object -First 1
        if ($gateway) { break }
        Start-Sleep -Milliseconds 500
    }
    if ($gateway) {
        Write-Log "Connection sharing restored (192.168.137.1 is up)."
    } else {
        Write-Log "WARNING: hotspot gateway 192.168.137.1 not detected yet (Windows may still be starting it)."
    }
} else {
    Write-Log "network_mode=LAN_ONLY: hotspot left off (user choice)."
}

# ---------------------------------------------------------------------------
# 3. Restore the original power scheme and unpark every CPU core
# ---------------------------------------------------------------------------
Write-Log "[3/9] Restoring stock power scheme and unparking all CPU cores..."
$OriginalGuid = $null
if ($State -and $State.original_power_scheme_guid) { $OriginalGuid = [string]$State.original_power_scheme_guid }

$schemeList = ''
try { $schemeList = (& powercfg.exe /list) -join "`n" } catch {}

if (-not $OriginalGuid -or $schemeList -notmatch [regex]::Escape($OriginalGuid)) {
    foreach ($fallback in @('381b4222-f694-41f0-9685-ff5bb260df2e', '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c')) {
        if ($schemeList -match [regex]::Escape($fallback)) {
            $OriginalGuid = $fallback
            break
        }
    }
}

if ($OriginalGuid) {
    & powercfg.exe /setactive $OriginalGuid 2>&1 | Out-Null
    Write-Log "Active power scheme restored: $OriginalGuid"

    $ProcessorSubgroup = '54533251-82be-4824-96c1-47b60b740d00'
    $processorSettings = [ordered]@{
        '0cc5b647-c1df-4637-891a-dec35c318583' = '100'  # CPMINCORES
        'ea062031-0e34-4ff1-9b6d-eb1059334028' = '100'  # CPMAXCORES
        'bc5038f7-23e0-4960-96da-33abaf5935ec' = '100'  # PROCTHROTTLEMAX
        '893dee8e-2bef-41e0-89c6-b55d0929964c' = '5'    # PROCTHROTTLEMIN
        '75b0ae3f-bce0-45a7-8c89-c9611c25e100' = '0'    # PROCFREQMAX (unlimited)
        'be337238-0d82-4146-a960-4f3749d470c7' = '2'    # PERFBOOSTMODE
    }
    foreach ($guid in $processorSettings.Keys) {
        & powercfg.exe /setacvalueindex $OriginalGuid $ProcessorSubgroup $guid $processorSettings[$guid] 2>&1 | Out-Null
        & powercfg.exe /setdcvalueindex $OriginalGuid $ProcessorSubgroup $guid $processorSettings[$guid] 2>&1 | Out-Null
    }
    & powercfg.exe /setactive $OriginalGuid 2>&1 | Out-Null
}

# Purge the temporary eco schemes after switching away from them.
try {
    $ecoGuid = $null
    if ($State -and $State.eco_power_scheme_guid) { $ecoGuid = [string]$State.eco_power_scheme_guid }
    $list = & powercfg.exe /list
    foreach ($line in ($list -split "`r?`n")) {
        if ($line -match 'Kixou-UltraEco|Kixou-LightEco') {
            if ($line -match '([a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12})') {
                $found = $matches[1]
                if ($found -ne $OriginalGuid) { & powercfg.exe /delete $found 2>&1 | Out-Null }
            }
        }
    }
    if ($ecoGuid -and $ecoGuid -ne $OriginalGuid) {
        & powercfg.exe /delete $ecoGuid 2>&1 | Out-Null
    }
} catch {
    Write-Log "Eco scheme purge note: $_"
}

# ---------------------------------------------------------------------------
# 4. Release every process from Core 0 / IDLE priority
# ---------------------------------------------------------------------------
Write-Log "[4/9] Restoring process priorities and CPU affinity..."
try {
    $logical = [Environment]::ProcessorCount
    $mask = [int64]0
    for ($i = 0; $i -lt $logical; $i++) { $mask = $mask -bor ([int64]1 -shl $i) }
    $skip = @('System', 'Idle', 'Registry', 'csrss', 'wininit', 'services', 'lsass', 'smss')
    Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
        if ($skip -notcontains $_.ProcessName) {
            try { $_.PriorityClass = 'Normal' } catch {}
            try { $_.ProcessorAffinity = [IntPtr]$mask } catch {}
        }
    }
    Write-Log "Processes released back to all $logical logical threads."
} catch {
    Write-Log "Process restore note: $_"
}

# ---------------------------------------------------------------------------
# 5. Reset NVIDIA GPU clocks and power limit
# ---------------------------------------------------------------------------
Write-Log "[5/9] Resetting NVIDIA GPU clocks and power limit..."
$PowerLimit = 160
if ($State -and $State.original_gpu_clocks -and $State.original_gpu_clocks.power_limit) {
    $PowerLimit = [int]$State.original_gpu_clocks.power_limit
}
try {
    $defaultLimit = & nvidia-smi.exe --query-gpu=power.default_limit --format=csv,noheader,nounits 2>$null
    if ($LASTEXITCODE -eq 0 -and $defaultLimit) {
        $PowerLimit = [int][double]($defaultLimit | Select-Object -First 1)
    }
} catch {}
& nvidia-smi.exe -rgc 2>&1 | Out-Null
& nvidia-smi.exe -rmc 2>&1 | Out-Null
& nvidia-smi.exe -pl $PowerLimit 2>&1 | Out-Null
Write-Log "GPU clocks reset, power limit restored to ${PowerLimit}W."

# ---------------------------------------------------------------------------
# 6. Unblock inputs and re-arm wake devices
# ---------------------------------------------------------------------------
Write-Log "[6/9] Unblocking inputs and re-arming wake devices..."
try {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class KixouEmergencyInput {
    [DllImport("user32.dll")] public static extern bool BlockInput(bool fBlockIt);
    [DllImport("user32.dll")] public static extern void mouse_event(uint f, int x, int y, uint d, uint e);
}
"@
    [KixouEmergencyInput]::BlockInput($false) | Out-Null
    [KixouEmergencyInput]::mouse_event(1, 1, 0, 0, 0)
    [KixouEmergencyInput]::mouse_event(1, -1, 0, 0, 0)
} catch {
    Write-Log "Input unblock note: $_"
}

try {
    $wakeDevices = & powercfg.exe /devicequery wake_programmable
    foreach ($device in ($wakeDevices -split "`r?`n")) {
        $name = $device.Trim()
        if ($name) { & powercfg.exe /deviceenablewake $name 2>&1 | Out-Null }
    }
} catch {}

# ---------------------------------------------------------------------------
# 7. Restore physical power / sleep button actions
# ---------------------------------------------------------------------------
Write-Log "[7/9] Restoring power and sleep button actions..."
$PowerButton = 3
$SleepButton = 1
if ($State -and $null -ne $State.original_pbutton_action) { $PowerButton = [int]$State.original_pbutton_action }
if ($State -and $null -ne $State.original_sbutton_action) { $SleepButton = [int]$State.original_sbutton_action }

$ButtonsSubgroup = '4f971e89-eebd-4455-a8de-9e59040e7347'
$PowerButtonGuid = '7648efa3-dd9c-4e3e-b566-50f929386280'
$SleepButtonGuid = '96996bc0-ad50-47ec-923b-6f41874dd9eb'
if ($OriginalGuid) {
    & powercfg.exe /setacvalueindex $OriginalGuid $ButtonsSubgroup $PowerButtonGuid $PowerButton 2>&1 | Out-Null
    & powercfg.exe /setdcvalueindex $OriginalGuid $ButtonsSubgroup $PowerButtonGuid $PowerButton 2>&1 | Out-Null
    & powercfg.exe /setacvalueindex $OriginalGuid $ButtonsSubgroup $SleepButtonGuid $SleepButton 2>&1 | Out-Null
    & powercfg.exe /setdcvalueindex $OriginalGuid $ButtonsSubgroup $SleepButtonGuid $SleepButton 2>&1 | Out-Null
    & powercfg.exe /setactive $OriginalGuid 2>&1 | Out-Null
}

# ---------------------------------------------------------------------------
# 8. Remove temporary QoS policies and resume updates
# ---------------------------------------------------------------------------
Write-Log "[8/9] Removing temporary QoS policies and resuming Windows Update..."
try {
    Get-NetQosPolicy -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like 'Kixou_QoS_*' } |
        Remove-NetQosPolicy -Confirm:$false -ErrorAction SilentlyContinue
} catch {}
try {
    & net.exe start DoSvc 2>&1 | Out-Null
    & net.exe start BITS 2>&1 | Out-Null
} catch {}

# ---------------------------------------------------------------------------
# 9. Hotspot keep-alive registry + clean the failsafe state
# ---------------------------------------------------------------------------
Write-Log "[9/9] Cleaning failsafe state..."
try {
    $icsKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\icssvc\Settings'
    if (Test-Path -LiteralPath $icsKey) {
        New-ItemProperty -Path $icsKey -Name 'PeerlessTimeoutEnabled' -Value 0 -PropertyType DWord -Force | Out-Null
    }
} catch {}

if ($State) {
    $State.disabled_pnp_instances = @()
    $State.disabled_secondary_adapters = @()
    $State.wake_disabled_devices = @()
    $State.hard_lock_screen = $false
    $State.input_blocked = $false
    $State.power_button_locked = $false
    $State.chassis_led_off = $false
    $State.boot_mode = 'STOCK_RESTORE'
    $State.eco_power_scheme_guid = $null
    try {
        $State | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $StateFile -Encoding UTF8 -Force
        Write-Log "state_backup.json reset to safe stock values."
    } catch {
        Write-Log "Could not rewrite state_backup.json: $_"
    }
}

Write-Log "=== KIXOU EMERGENCY RESTORE COMPLETE ==="
exit 0
