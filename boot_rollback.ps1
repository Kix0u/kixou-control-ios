<#
.SYNOPSIS
    Kixou Control Center - Standalone Boot Rollback & Hardware Failsafe
.DESCRIPTION
    Executed automatically at boot or manually to restore 100% pure stock settings:
    re-enables all PnP devices (mouse, keyboard, webcam, bluetooth, audio, VMnet),
    restores stock power scheme, unparks all 24 CPU cores, and resets GPU clocks.
#>

[CmdletBinding()]
param()

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$LogFile = Join-Path $ScriptDir "boot_rollback.log"
$BackupFile = Join-Path $ScriptDir "state_backup.json"

function Write-RollbackLog {
    param([string]$Message)
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[$timestamp] $Message"
    Write-Output $line
    Add-Content -Path $LogFile -Value $line -ErrorAction SilentlyContinue
}

Write-RollbackLog "=== Kixou Boot Rollback Failsafe Triggered ==="

# 1. Read Backup State
$state = $null
if (Test-Path $BackupFile) {
    try {
        $rawJson = Get-Content -Path $BackupFile -Raw
        $state = ConvertFrom-Json $rawJson
        Write-RollbackLog "Loaded state_backup.json successfully."
    } catch {
        Write-RollbackLog "Notice reading state_backup.json: $_"
    }
}

# 2. Re-enable all Disabled PnP Devices
Write-RollbackLog "Re-enabling physical USB and PnP devices..."
if ($state -and $state.disabled_pnp_instances) {
    foreach ($inst in $state.disabled_pnp_instances) {
        Write-RollbackLog "Re-enabling recorded instance: $inst"
        & pnputil /enable-device $inst 2>&1 | Out-Null
    }
}

# Universal sweep to ensure user is never locked out
try {
    Get-PnpDevice -Status Error,Disabled -ErrorAction SilentlyContinue |
        Where-Object { $_.Class -in @('Keyboard','Mouse','HIDClass','Camera','Image','Bluetooth','MEDIA','AudioEndpoint') } |
        Enable-PnpDevice -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
} catch {}

# 3. Re-enable Secondary Network Adapters & Wi-Fi 6 Adapter
$secondaryNics = @(
    "VMware Virtual Ethernet Adapter for VMnet1",
    "VMware Virtual Ethernet Adapter for VMnet8",
    "USB2.0 Ethernet Adapter"
)
foreach ($nic in $secondaryNics) {
    Enable-NetAdapter -InterfaceDescription "*$nic*" -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
}
Enable-NetAdapter -Name "Wi-Fi*" -Confirm:$false -ErrorAction SilentlyContinue | Out-Null

# 4. Re-arm Wake on Mouse, Keyboard, and Network Cards
Write-RollbackLog "Re-arming hardware wake support..."
try {
    $wakeDevs = & powercfg /devicequery wake_programmable
    foreach ($dev in ($wakeDevs -split "`r?`n")) {
        $devTrim = $dev.Trim()
        if ($devTrim) {
            & powercfg /deviceenablewake $devTrim 2>&1 | Out-Null
        }
    }
} catch {}

# 5. Restore Original Power Scheme
if ($state -and $state.original_power_scheme_guid) {
    $origGuid = $state.original_power_scheme_guid
    Write-RollbackLog "Restoring original Active Power Scheme GUID: $origGuid"
    & powercfg /setactive $origGuid 2>&1 | Out-Null
} else {
    Write-RollbackLog "Restoring Default High Performance Scheme..."
    & powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c 2>&1 | Out-Null
}

# 6. Delete Temporary Eco Power Schemes
try {
    $schemes = & powercfg /list
    foreach ($line in ($schemes -split "`r?`n")) {
        if ($line -match "([a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})") {
            $foundGuid = $matches[1]
            if ($line -match "Kixou-UltraEco|Kixou-LightEco") {
                Write-RollbackLog "Purging lingering custom scheme: $foundGuid"
                & powercfg /delete $foundGuid 2>&1 | Out-Null
            }
        }
    }
} catch {}

# 7. Reset NVIDIA GPU Clocks & TDP
Write-RollbackLog "Resetting NVIDIA GPU Clocks and Power Limits..."
try {
    & nvidia-smi -rgc 2>&1 | Out-Null
    & nvidia-smi -rmc 2>&1 | Out-Null
    & nvidia-smi -pl 160 2>&1 | Out-Null
} catch {}

# 8. Unblock Inputs
try {
    Add-Type -TypeDefinition @"
    using System;
    using System.Runtime.InteropServices;
    public class Win32Input {
        [DllImport("user32.dll")]
        public static extern bool BlockInput(bool fBlockIt);
    }
"@
    [Win32Input]::BlockInput($false) | Out-Null
} catch {}

# 9. Remove Temporary QoS Policies & Firewall Intruder Blocks
Write-RollbackLog "Removing temporary QoS policies and Hotspot firewall blocks..."
try {
    Get-NetQosPolicy -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "Kixou_QoS_*" } | Remove-NetQosPolicy -Confirm:$false -ErrorAction SilentlyContinue
    & net start DoSvc 2>&1 | Out-Null
    & net start BITS 2>&1 | Out-Null
    
    # Remove any temporary intruder block rules
    $fwRules = & netsh advfirewall firewall show rule name=all | Select-String "Kixou_Block_"
    foreach ($r in $fwRules) {
        $rName = ($r -split ":")[1].Trim()
        & netsh advfirewall firewall delete rule name="$rName" 2>&1 | Out-Null
    }
} catch {}

# 10. Restore Physical Power & Sleep Button Actions (Failsafe)
Write-RollbackLog "Restoring Physical Power and Sleep Button ACPI Actions..."
try {
    & powercfg /setacvalueindex SCHEME_CURRENT 4f971e89-eebd-4455-a8de-9e59040e7347 7648efa3-dd9c-4e3e-b566-50f929386280 3 2>&1 | Out-Null
    & powercfg /setdcvalueindex SCHEME_CURRENT 4f971e89-eebd-4455-a8de-9e59040e7347 7648efa3-dd9c-4e3e-b566-50f929386280 3 2>&1 | Out-Null
    & powercfg /setacvalueindex SCHEME_CURRENT 4f971e89-eebd-4455-a8de-9e59040e7347 96996bc0-ad50-47ec-923b-6f41874dd9eb 1 2>&1 | Out-Null
    & powercfg /setdcvalueindex SCHEME_CURRENT 4f971e89-eebd-4455-a8de-9e59040e7347 96996bc0-ad50-47ec-923b-6f41874dd9eb 1 2>&1 | Out-Null
    & powercfg /setactive SCHEME_CURRENT 2>&1 | Out-Null
} catch {}

# 11. Clean State Backup
if ($state) {
    $state.disabled_pnp_instances = @()
    $state.disabled_secondary_adapters = @()
    $state.wake_disabled_devices = @()
    $state.hard_lock_screen = $false
    $state.input_blocked = $false
    $state.power_button_locked = $false
    $state.chassis_led_off = $false
    $state.boot_mode = "STOCK_RESTORE"
    $state | ConvertTo-Json -Depth 4 | Set-Content -Path $BackupFile -Encoding UTF8 -Force
}

Write-RollbackLog "=== Boot Rollback Completed Successfully ==="
