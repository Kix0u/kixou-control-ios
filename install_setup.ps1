<#
.SYNOPSIS
    Kixou Control Center - Production Automated Installer and Driver Bootstrapper
.DESCRIPTION
    Auto-elevating PowerShell setup script that verifies the MediaTek Wi-Fi 6 hardware,
    configures Python virtual environment, fetches Ring-0 sensors and OpenRGB,
    opens Windows Firewall ports (TCP 8080 and UDP 5353) across Public and Private profiles,
    and registers Start Menu and Desktop Administrator shortcuts.
#>

[CmdletBinding()]
param()

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $ScriptDir

# -----------------------------------------------------------------------------
# 1. Administrator Auto-Elevation Check
# -----------------------------------------------------------------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[*] Requesting Administrator Elevation..." -ForegroundColor Yellow
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit
}

Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host "   KIXOU CONTROL CENTER -- PRODUCTION INSTALLER AND BOOTSTRAPPER   " -ForegroundColor Cyan
Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host ""

# -----------------------------------------------------------------------------
# 2. MediaTek Wi-Fi 6 MT7921 Driver Verification (PCI\VEN_14C3*DEV_7961)
# -----------------------------------------------------------------------------
Write-Host "[*] Step 1/6: Verifying MediaTek Wi-Fi 6 MT7921 Wireless Controller..." -ForegroundColor Yellow
$mtAdapter = Get-PnpDevice | Where-Object { $_.InstanceId -like "*VEN_14C3*DEV_7961*" }

if ($mtAdapter) {
    Write-Host "    [+] Detected MediaTek MT7921: $($mtAdapter.FriendlyName)" -ForegroundColor Green
    if ($mtAdapter.Status -ne "OK") {
        Write-Host "    [!] Warning: MediaTek adapter status is '$($mtAdapter.Status)' (Code $($mtAdapter.ProblemCode)). Triggering device scan..." -ForegroundColor Red
        & pnputil /scan-devices | Out-Null
    }
} else {
    Write-Host "    [!] Notice: MediaTek device ID not found in current PnP table. Scanning hardware buses..." -ForegroundColor Yellow
    & pnputil /scan-devices | Out-Null
}

# -----------------------------------------------------------------------------
# 3. Python 3.11+ Virtual Environment and Pip Dependencies
# -----------------------------------------------------------------------------
Write-Host "[*] Step 2/6: Configuring Python Virtual Environment and Packages..." -ForegroundColor Yellow

$pythonCmd = (Get-Command "python" -ErrorAction SilentlyContinue).Source
if (-not $pythonCmd) {
    Write-Host "[-] Python is not installed or not in PATH! Please install Python 3.11+." -ForegroundColor Red
    exit 1
}

$venvPath = Join-Path $ScriptDir ".venv"
$venvPython = Join-Path $venvPath "Scripts\python.exe"

if (-not (Test-Path $venvPython)) {
    Write-Host "    Creating virtual environment at $venvPath..." -ForegroundColor Cyan
    & $pythonCmd -m venv $venvPath
}

Write-Host "    Upgrading pip and installing required dependencies..." -ForegroundColor Cyan
& $venvPython -m pip install --upgrade pip --quiet
& $venvPython -m pip install -r (Join-Path $ScriptDir "requirements.txt") --quiet
Write-Host "    [+] Python dependencies installed successfully." -ForegroundColor Green

# -----------------------------------------------------------------------------
# 4. Ring-0 LibreHardwareMonitorLib.dll and OpenRGB
# -----------------------------------------------------------------------------
Write-Host "[*] Step 3/6: Checking LibreHardwareMonitorLib (Ring-0) and OpenRGB..." -ForegroundColor Yellow

$libDir = Join-Path $ScriptDir "lib"
if (-not (Test-Path $libDir)) { New-Item -ItemType Directory -Path $libDir -Force | Out-Null }
$lhmDll = Join-Path $libDir "LibreHardwareMonitorLib.dll"

if (-not (Test-Path $lhmDll)) {
    $binDll = Join-Path $ScriptDir "bin\LibreHardwareMonitorLib.dll"
    if (Test-Path $binDll) {
        Copy-Item -Path (Join-Path $ScriptDir "bin\*.dll") -Destination $libDir -Force
        Write-Host "    [+] Copied LibreHardwareMonitorLib.dll and dependencies from bin/ to lib/." -ForegroundColor Green
    } else {
        Write-Host "    Downloading LibreHardwareMonitor release..." -ForegroundColor Cyan
        try {
            $zipPath = Join-Path $env:TEMP "lhm.zip"
            Invoke-WebRequest -Uri "https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/latest/download/LibreHardwareMonitor.zip" -OutFile $zipPath -UseBasicParsing
            Expand-Archive -Path $zipPath -DestinationPath (Join-Path $ScriptDir "bin") -Force
            Copy-Item -Path (Join-Path $ScriptDir "bin\*.dll") -Destination $libDir -Force
            Remove-Item $zipPath -Force -ErrorAction SilentlyContinue
            Write-Host "    [+] LibreHardwareMonitorLib.dll extracted successfully." -ForegroundColor Green
        } catch {
            Write-Host "    [!] Note: LibreHardwareMonitor automated download skipped ($($_)). NVML and psutil fallback active." -ForegroundColor Yellow
        }
    }
} else {
    Write-Host "    [+] LibreHardwareMonitorLib.dll verified in lib/." -ForegroundColor Green
}

# -----------------------------------------------------------------------------
# 5. Windows Firewall Port Configuration (LocalSubnet only)
# -----------------------------------------------------------------------------
Write-Host "[*] Step 4/6: Configuring Windows Firewall rules for iPhone Safari (LocalSubnet only)..." -ForegroundColor Yellow

# TCP Port 8080 (FastAPI Web Server and WebSockets - Local Subnet & Any Profile)
Remove-NetFirewallRule -DisplayName "Kixou_Allow_LAN_8080" -ErrorAction SilentlyContinue | Out-Null
New-NetFirewallRule -DisplayName "Kixou_Allow_LAN_8080" `
    -Direction Inbound `
    -Protocol TCP `
    -LocalPort 8080 `
    -Action Allow `
    -Profile Any `
    -RemoteAddress LocalSubnet `
    -Description "Allows incoming LAN connections to Kixou Control Center on port 8080" | Out-Null

& netsh advfirewall firewall delete rule name="Kixou_Allow_LAN_8080" 2>$null
& netsh advfirewall firewall add rule name="Kixou_Allow_LAN_8080" dir=in action=allow protocol=TCP localport=8080 remoteip=localsubnet profile=any

Remove-NetFirewallRule -DisplayName "Kixou_Safari_8080" -ErrorAction SilentlyContinue | Out-Null
New-NetFirewallRule -DisplayName "Kixou_Safari_8080" `
    -Direction Inbound `
    -Protocol TCP `
    -LocalPort 8080 `
    -Action Allow `
    -Profile Any `
    -RemoteAddress LocalSubnet `
    -Description "Allows incoming iPhone Safari connections to Kixou Control Center" | Out-Null
Write-Host "    [+] Firewall rules 'Kixou_Safari_8080' and 'Kixou_Allow_LAN_8080' active for TCP port 8080 (LocalSubnet only)." -ForegroundColor Green

# TCP Port 8443 (HTTPS / PWA / Web Push). iOS needs TLS for the Service Worker.
Remove-NetFirewallRule -DisplayName "Kixou_HTTPS_8443" -ErrorAction SilentlyContinue | Out-Null
New-NetFirewallRule -DisplayName "Kixou_HTTPS_8443" `
    -Direction Inbound `
    -Protocol TCP `
    -LocalPort 8443 `
    -Action Allow `
    -Profile Any `
    -RemoteAddress LocalSubnet `
    -Description "Allows incoming HTTPS (PWA / Web Push) connections to Kixou Control Center on port 8443" | Out-Null
Write-Host "    [+] Firewall rule 'Kixou_HTTPS_8443' active for TCP port 8443 (LocalSubnet only)." -ForegroundColor Green

# Exact Python Binary Application Rule (LocalSubnet only)
Remove-NetFirewallRule -DisplayName "Kixou_Python_Binary" -ErrorAction SilentlyContinue | Out-Null
New-NetFirewallRule -DisplayName "Kixou_Python_Binary" `
    -Direction Inbound `
    -Program $venvPython `
    -Action Allow `
    -Profile Any `
    -RemoteAddress LocalSubnet `
    -Description "Allows inbound traffic to Python interpreter binary for Kixou Control Center" | Out-Null

& netsh advfirewall firewall delete rule name="Kixou_Python_Binary" 2>$null
& netsh advfirewall firewall add rule name="Kixou_Python_Binary" dir=in action=allow program="$venvPython" enable=yes profile=any remoteip=localsubnet
Write-Host "    [+] Firewall rule 'Kixou_Python_Binary' active for $venvPython (LocalSubnet)." -ForegroundColor Green

# UDP Port 5353 (mDNS / kixou.local discovery)
Remove-NetFirewallRule -DisplayName "Kixou_mDNS_5353" -ErrorAction SilentlyContinue | Out-Null
New-NetFirewallRule -DisplayName "Kixou_mDNS_5353" `
    -Direction Inbound `
    -Protocol UDP `
    -LocalPort 5353 `
    -Action Allow `
    -Profile Any `
    -RemoteAddress LocalSubnet `
    -Description "Allows incoming mDNS zeroconf discovery for kixou.local" | Out-Null
Write-Host "    [+] Firewall rule 'Kixou_mDNS_5353' active for UDP port 5353 (LocalSubnet)." -ForegroundColor Green

# UDP Port 5354 (Kixou discovery beacon, used when the Box filters multicast)
Remove-NetFirewallRule -DisplayName "Kixou_Discovery_5354" -ErrorAction SilentlyContinue | Out-Null
New-NetFirewallRule -DisplayName "Kixou_Discovery_5354" `
    -Direction Inbound `
    -Protocol UDP `
    -LocalPort 5354 `
    -Action Allow `
    -Profile Any `
    -RemoteAddress LocalSubnet `
    -Description "Allows the iPhone to detect the PC on the Box LAN / hotspot (UDP beacon)" | Out-Null
Write-Host "    [+] Firewall rule 'Kixou_Discovery_5354' active for UDP port 5354 (LocalSubnet)." -ForegroundColor Green

# -----------------------------------------------------------------------------
# 6. Windows Scheduled Task (Boot Orchestrator)
# -----------------------------------------------------------------------------
Write-Host "[*] Step 5/6: Registering Kixou Boot Orchestrator Task..." -ForegroundColor Yellow
Write-Host "    [*] Preparing the pairing token for the SYSTEM service..." -ForegroundColor DarkGray
& $venvPython -c "from core.auth import ensure_token; ensure_token()"
& $venvPython -m core.boot_manager --register
Write-Host "    [+] Boot Orchestrator registered (AtStartup under NT AUTHORITY\SYSTEM)." -ForegroundColor Green

# -----------------------------------------------------------------------------
# 7. Desktop and Start Menu Administrator Shortcuts
# -----------------------------------------------------------------------------
Write-Host "[*] Step 6/6: Creating Administrator Shortcuts..." -ForegroundColor Yellow

$wshShell = New-Object -ComObject WScript.Shell
$desktopPath = [Environment]::GetFolderPath("Desktop")
$startMenuPath = [Environment]::GetFolderPath("CommonStartMenu")

$shortcutDesktop = $wshShell.CreateShortcut((Join-Path $desktopPath "Kixou Control Center.lnk"))
$shortcutDesktop.TargetPath = $venvPython
$shortcutDesktop.Arguments = "`"$ScriptDir\main.py`""
$shortcutDesktop.WorkingDirectory = $ScriptDir
$shortcutDesktop.Description = "Kixou Control Center -- Extreme Windows 11 Power-Throttling and Hotspot Manager"
$shortcutDesktop.Save()

if (Test-Path $startMenuPath) {
    $shortcutStart = $wshShell.CreateShortcut((Join-Path $startMenuPath "Programs\Kixou Control Center.lnk"))
    $shortcutStart.TargetPath = $venvPython
    $shortcutStart.Arguments = "`"$ScriptDir\main.py`""
    $shortcutStart.WorkingDirectory = $ScriptDir
    $shortcutStart.Description = "Kixou Control Center"
    $shortcutStart.Save()
}

Write-Host "    [+] Shortcuts created on Desktop and Start Menu." -ForegroundColor Green
Write-Host ""
Write-Host "==================================================================" -ForegroundColor Green
Write-Host "   INSTALLATION COMPLETE! YOU CAN NOW LAUNCH KIXOU CONTROL CENTER " -ForegroundColor Green
Write-Host "==================================================================" -ForegroundColor Green
Write-Host ""
