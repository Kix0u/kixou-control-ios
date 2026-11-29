# Kixou Control Center - Automatic Network Fortress & Firewall Unblocker
param([string]$PythonPath = "")

$ErrorActionPreference = "SilentlyContinue"

# Check Administrator Elevation
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    try {
        $argList = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
        if ($PythonPath) {
            $argList += " -PythonPath `"$PythonPath`""
        }
        $proc = Start-Process powershell.exe -ArgumentList $argList -Verb RunAs -PassThru -Wait
        exit $proc.ExitCode
    } catch {}
}

# 1. Switch all active Public connection profiles to Private
try {
    Get-NetConnectionProfile | Where-Object { $_.NetworkCategory -eq 'Public' } | Set-NetConnectionProfile -NetworkCategory Private -ErrorAction SilentlyContinue
} catch {}

# 2. Remove any existing Windows Firewall Block rules targeting python.exe or py.exe
try {
    $blockRules = Get-NetFirewallRule | Where-Object { ($_.DisplayName -match 'python|py\.exe' -or $_.Name -match 'python|py\.exe') -and $_.Action -eq 'Block' }
    foreach ($rule in $blockRules) {
        Remove-NetFirewallRule -Name $rule.Name -ErrorAction SilentlyContinue
    }
} catch {}

try {
    Get-NetFirewallApplicationFilter | Where-Object { $_.Program -match 'python\.exe|py\.exe' } | Get-NetFirewallRule | Where-Object { $_.Action -eq 'Block' } | Remove-NetFirewallRule -ErrorAction SilentlyContinue
} catch {}

# 3. Add high-priority Inbound Allow rules across Profile Any
if (-not $PythonPath) {
    $PythonPath = (Get-Command "python" -ErrorAction SilentlyContinue).Source
}

# TCP Port 8080 (FastAPI Web Server & WebSockets - Local Subnet & Any Profile)
Remove-NetFirewallRule -DisplayName "Kixou_Allow_LAN_8080" -ErrorAction SilentlyContinue | Out-Null
New-NetFirewallRule -DisplayName "Kixou_Allow_LAN_8080" `
    -Direction Inbound `
    -Protocol TCP `
    -LocalPort 8080 `
    -Action Allow `
    -Profile Any `
    -RemoteAddress LocalSubnet `
    -Description "Allows incoming LAN connections to Kixou Control Center on port 8080" -ErrorAction SilentlyContinue | Out-Null

Remove-NetFirewallRule -DisplayName "Kixou_LAN_And_Hotspot_8080" -ErrorAction SilentlyContinue | Out-Null
New-NetFirewallRule -DisplayName "Kixou_LAN_And_Hotspot_8080" `
    -Direction Inbound `
    -Protocol TCP `
    -LocalPort 8080 `
    -Action Allow `
    -Profile Any `
    -RemoteAddress LocalSubnet `
    -Description "Allows incoming HTTP/WebSocket connections to Kixou Control Center" -ErrorAction SilentlyContinue | Out-Null

# TCP Port 8443 (HTTPS: iOS Service Worker, PWA install and Web Push need TLS)
Remove-NetFirewallRule -DisplayName "Kixou_HTTPS_8443" -ErrorAction SilentlyContinue | Out-Null
New-NetFirewallRule -DisplayName "Kixou_HTTPS_8443" `
    -Direction Inbound `
    -Protocol TCP `
    -LocalPort 8443 `
    -Action Allow `
    -Profile Any `
    -RemoteAddress LocalSubnet `
    -Description "Allows incoming HTTPS (PWA / Web Push) connections to Kixou Control Center" -ErrorAction SilentlyContinue | Out-Null

# UDP Port 5353 (mDNS kixou.local discovery)
Remove-NetFirewallRule -DisplayName "Kixou_mDNS_5353" -ErrorAction SilentlyContinue | Out-Null
New-NetFirewallRule -DisplayName "Kixou_mDNS_5353" `
    -Direction Inbound `
    -Protocol UDP `
    -LocalPort 5353 `
    -Action Allow `
    -Profile Any `
    -RemoteAddress LocalSubnet `
    -Description "Allows incoming mDNS discovery for kixou.local" -ErrorAction SilentlyContinue | Out-Null

# UDP Port 5354 (Kixou discovery beacon, fallback when multicast is filtered)
Remove-NetFirewallRule -DisplayName "Kixou_Discovery_5354" -ErrorAction SilentlyContinue | Out-Null
New-NetFirewallRule -DisplayName "Kixou_Discovery_5354" `
    -Direction Inbound `
    -Protocol UDP `
    -LocalPort 5354 `
    -Action Allow `
    -Profile Any `
    -RemoteAddress LocalSubnet `
    -Description "Allows the iPhone to detect the PC on the Box LAN / hotspot (UDP beacon)" -ErrorAction SilentlyContinue | Out-Null

# Python Executable Inbound Allow (Binary Rule)
if ($PythonPath) {
    Remove-NetFirewallRule -DisplayName "Kixou_Python_Binary" -ErrorAction SilentlyContinue | Out-Null
    New-NetFirewallRule -DisplayName "Kixou_Python_Binary" `
        -Direction Inbound `
        -Program $PythonPath `
        -Action Allow `
        -Profile Any `
        -RemoteAddress LocalSubnet `
        -Description "Allows inbound traffic to Python interpreter binary for Kixou Control Center" -ErrorAction SilentlyContinue | Out-Null

    Remove-NetFirewallRule -DisplayName "Kixou_Python_Inbound" -ErrorAction SilentlyContinue | Out-Null
    New-NetFirewallRule -DisplayName "Kixou_Python_Inbound" `
        -Direction Inbound `
        -Program $PythonPath `
        -Action Allow `
        -Profile Any `
        -RemoteAddress LocalSubnet `
        -Description "Allows inbound traffic to Python executable for Kixou Control Center" -ErrorAction SilentlyContinue | Out-Null
}

# Netsh direct commands for local subnet LAN and Python binary
& netsh advfirewall firewall delete rule name="Kixou_Allow_LAN_8080" 2>$null
& netsh advfirewall firewall add rule name="Kixou_Allow_LAN_8080" dir=in action=allow protocol=TCP localport=8080 remoteip=localsubnet profile=any
& netsh advfirewall firewall delete rule name="Kixou_HTTPS_8443" 2>$null
& netsh advfirewall firewall add rule name="Kixou_HTTPS_8443" dir=in action=allow protocol=TCP localport=8443 remoteip=localsubnet profile=any

if ($PythonPath) {
    & netsh advfirewall firewall delete rule name="Kixou_Python_Binary" 2>$null
    & netsh advfirewall firewall add rule name="Kixou_Python_Binary" dir=in action=allow program="$PythonPath" enable=yes profile=any remoteip=localsubnet
}

# Ensure Dnscache service is Running for native Windows 11 mDNS
try {
    $dnsSvc = Get-Service Dnscache -ErrorAction SilentlyContinue
    if ($dnsSvc -and $dnsSvc.Status -ne 'Running') {
        Start-Service Dnscache -ErrorAction SilentlyContinue
    }
} catch {}

Write-Host "KIXOU_FIREWALL_UNBLOCKED_SUCCESS"
