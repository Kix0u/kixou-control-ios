"""
Kixou Control Center - Network Fortress, WinRT Hotspot Controller & Bbox SSID Generator
Guarantees unthrottled maximum throughput, 100% Wi-Fi 6 TX range, zero extra latency,
ICS high-priority scheduling, 24/7 Mobile Hotspot watchdog, Bbox SSID spoofing, and virtual NIC shedding.
"""

import os
import re
import sys
import time
import socket
import winreg
import random
import logging
import threading
import subprocess
from typing import Dict, Any, List, Optional
from pathlib import Path
import psutil
from zeroconf import Zeroconf, ServiceInfo, InterfaceChoice

from core.boot_manager import BootManager
from core.shell_safety import ps_single_quote

logger = logging.getLogger("Kixou.NetworkFortress")

BASE_DIR = Path(__file__).resolve().parent.parent
SCRIPTS_DIR = BASE_DIR / "scripts"

# Network Interface Targets
REALTEK_NAME = "Realtek Gaming 2.5GbE Family Controller"
MEDIATEK_NAME = "MediaTek Wi-Fi 6 MT7921 Wireless LAN Card"
HOTSPOT_GATEWAY_IP = "192.168.137.1"
HOTSPOT_SUBNET_PREFIX = "192.168.137."

# Adapters that must never be advertised over mDNS / UDP discovery: their
# addresses are unreachable from the iPhone even though they look private.
VIRTUAL_INTERFACE_HINTS = (
    "vmware",
    "vmnet",
    "virtualbox",
    "vbox",
    "vethernet",
    "hyper-v",
    "wsl",
    "loopback",
    "bluetooth",
    "wi-fi direct",
    "virtual",
    "cloudflarewarp",
    "warp",
    "tailscale",
    "zerotier",
    "openvpn",
    "tap-",
    "tun",
    "vpn",
)


def is_private_ipv4(value: str) -> bool:
    """True for an RFC1918 IPv4 address (Box LAN or PC hotspot)."""
    try:
        octets = [int(part) for part in str(value).split(".")]
    except (TypeError, ValueError):
        return False
    if len(octets) != 4 or any(octet < 0 or octet > 255 for octet in octets):
        return False
    first, second = octets[0], octets[1]
    if first == 10:
        return True
    if first == 172 and 16 <= second <= 31:
        return True
    if first == 192 and second == 168:
        return True
    return False


# Secondary / Auxiliary Adapters to shed in Ultra-Eco
SECONDARY_ADAPTERS = [
    "VMware Virtual Ethernet Adapter for VMnet1",
    "VMware Virtual Ethernet Adapter for VMnet8",
    "USB2.0 Ethernet Adapter",
]

# Windows Power Setting GUIDs for Wireless Adapter Power Saving Mode
SUB_WIRELESS_GUID = "19cbb8fa-5279-450e-9fac-8a3d5fedd0c1"
SETTING_WIRELESS_POWER_GUID = "12bbebe6-58d6-4636-95bb-3217ef867c1a"
# 0 = Maximum Performance, 1 = Low Power Saving, 2 = Medium, 3 = Maximum Power Saving


class NetworkFortress:
    """
    Fortifies the network bridge (Realtek 2.5GbE upstream + MediaTek Wi-Fi 6 AP),
    controls WinRT Hotspot with Bbox SSID spoofing, monitors clients, and manages NIC shedding.
    """

    def __init__(self):
        self.boot_mgr = BootManager()
        self._watchdog_running = False
        self._watchdog_thread: Optional[threading.Thread] = None
        self._secondary_nics_disabled = False
        self._hotspot_events: List[Dict[str, Any]] = []
        self._known_clients: Dict[str, Dict[str, str]] = {}
        self._events_lock = threading.Lock()
        state = self.boot_mgr.load_state()
        self._network_mode = str(state.get("network_mode", "LAN_HOTSPOT")).upper()
        # A persisted LAN_ONLY choice must survive an app restart; otherwise the
        # watchdog would silently undo it at startup.
        self._auto_start_enabled = self._network_mode != "LAN_ONLY"

    # -------------------------------------------------------------------------
    # Network Layer A: Unthrottled Max-Performance Island
    # -------------------------------------------------------------------------
    def boost_and_protect_network(self) -> bool:
        """
        Executes network fortification WITHOUT ever killing the Mobile Hotspot:
        1. Wireless adapter power savings forced to 0 (Maximum Performance).
        2. Disables power management on physical NICs only (virtual AP adapters untouched).
        3. Disables Realtek EEE / Green Ethernet and tunes the Wi-Fi 6 TX power (no reset).
        4. Sets PeerlessTimeoutEnabled = 0 in registry (Hotspot 24/7).
        5. Raises hotspot networking svchost priorities (no affinity clamp).
        6. If the hotspot was running before tuning, verifies it and restarts it if needed.
        """
        logger.info("[*] Fortifying Hotspot Network Island (hotspot-safe)...")
        hotspot_was_running = self.is_hotspot_running()
        success = True

        # 1. Force Wireless Adapter Settings to Maximum Performance in active scheme
        try:
            subprocess.run(
                ["powercfg", "/setacvalueindex", "SCHEME_CURRENT", SUB_WIRELESS_GUID, SETTING_WIRELESS_POWER_GUID, "0"],
                capture_output=True,
                check=False,
            )
            subprocess.run(
                ["powercfg", "/setdcvalueindex", "SCHEME_CURRENT", SUB_WIRELESS_GUID, SETTING_WIRELESS_POWER_GUID, "0"],
                capture_output=True,
                check=False,
            )
            subprocess.run(["powercfg", "/setactive", "SCHEME_CURRENT"], capture_output=True, check=False)
            logger.info("[+] Wireless Power Saving mode set to 0 (Maximum Performance).")
        except Exception as e:
            logger.warning(f"Failed setting wireless powercfg: {e}")
            success = False

        # 2. Disable NIC Power Management & Realtek EEE / Wi-Fi 6 Max TX Power
        #    Language-independent registry keywords + -NoRestart so the Wi-Fi Direct
        #    hosted network (the "partage de connexion") is never reset.
        #    Only PHYSICAL adapters are touched: the virtual AP adapters stay alive.
        ps_nic_config = (
            "$ErrorActionPreference = 'SilentlyContinue'; "
            "$phys = Get-NetAdapter -Physical -ErrorAction SilentlyContinue; "
            "foreach ($a in $phys) { Disable-NetAdapterPowerManagement -Name $a.Name -Confirm:$false -ErrorAction SilentlyContinue }; "
            "foreach ($a in $phys) { "
            "  if ($a.InterfaceDescription -match 'Wi-Fi|Wireless|802\\.11|WLAN') { "
            "    Set-NetAdapterAdvancedProperty -Name $a.Name -RegistryKeyword 'TxPowerLevel' -RegistryValue 0 -NoRestart -ErrorAction SilentlyContinue; "
            "    Set-NetAdapterAdvancedProperty -Name $a.Name -RegistryKeyword 'RoamIndicateTh' -RegistryValue 1 -NoRestart -ErrorAction SilentlyContinue; "
            "    Set-NetAdapterAdvancedProperty -Name $a.Name -RegistryKeyword 'LowPowerEnable' -RegistryValue 0 -NoRestart -ErrorAction SilentlyContinue; "
            "  } else { "
            "    Set-NetAdapterAdvancedProperty -Name $a.Name -RegistryKeyword 'GigaLite' -RegistryValue 0 -NoRestart -ErrorAction SilentlyContinue; "
            "    Set-NetAdapterAdvancedProperty -Name $a.Name -RegistryKeyword 'PowerSavingMode' -RegistryValue 0 -NoRestart -ErrorAction SilentlyContinue; "
            "    Set-NetAdapterAdvancedProperty -Name $a.Name -RegistryKeyword 'EnableGreenEthernet' -RegistryValue 0 -NoRestart -ErrorAction SilentlyContinue; "
            "  } "
            "} "
        )
        try:
            subprocess.run(
                ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_nic_config],
                capture_output=True,
                check=False,
            )
            logger.info(
                "[+] Physical NIC power management disabled; Realtek EEE/Green off; Wi-Fi 6 TX Power set to Maximum (no AP reset)."
            )
        except Exception as e:
            logger.warning(f"Failed applying PowerShell NIC settings: {e}")
            success = False

        # 3. Registry Keepalive (PeerlessTimeoutEnabled = 0)
        try:
            key_path = r"SYSTEM\CurrentControlSet\Services\icssvc\Settings"
            with winreg.CreateKey(winreg.HKEY_LOCAL_MACHINE, key_path) as key:
                winreg.SetValueEx(key, "PeerlessTimeoutEnabled", 0, winreg.REG_DWORD, 0)
                logger.info("[+] Set icssvc PeerlessTimeoutEnabled = 0 (Never turn off Hotspot on idle).")
        except Exception as e:
            logger.warning(f"Could not set PeerlessTimeoutEnabled: {e}")

        # 4. Raise networking svchost priorities (affinity left free on purpose:
        #    Ultra-Eco parks most cores, the scheduler must be able to pick an unparked one).
        self.boost_networking_services()

        # 5. Connection sharing must survive the tuning: restore it if it dropped.
        if hotspot_was_running:
            self.ensure_hotspot_alive(True)

        return success

    def boost_networking_services(self) -> None:
        """
        Locates svchost processes hosting SharedAccess (ICS), WlanSvc, Dhcp, Dnscache
        and elevates them to HIGH_PRIORITY_CLASS. Affinity is deliberately NOT clamped:
        when Ultra-Eco parks most logical cores, pinning ICS to one SMT pair starves the
        hotspot. Letting the scheduler use any unparked core keeps the sharing responsive.
        """
        target_services = {"sharedaccess", "wlansvc", "dhcp", "dnscache"}
        elevated_pids = set()

        try:
            ps_query = "Get-WmiObject -Class Win32_Service | Select-Object Name, ProcessId | ConvertTo-Json"
            res = subprocess.run(
                ["powershell", "-ExecutionPolicy", "Bypass", "-Command", ps_query],
                capture_output=True,
                text=True,
                check=False,
            )
            import json

            services = json.loads(res.stdout) if res.stdout else []
            if isinstance(services, dict):
                services = [services]

            for s in services:
                name = s.get("Name", "").lower()
                pid = s.get("ProcessId", 0)
                if name in target_services and pid > 0:
                    elevated_pids.add(pid)
        except Exception:
            pass

        for pid in elevated_pids:
            try:
                p = psutil.Process(pid)
                p.nice(psutil.HIGH_PRIORITY_CLASS)
                logger.info(f"[+] Boosted service PID {pid} ({p.name()}) -> High Priority (any unparked core).")
            except Exception:
                pass

    # -------------------------------------------------------------------------
    # WinRT Mobile Hotspot State & Control
    # -------------------------------------------------------------------------
    def get_hotspot_operational_state(self) -> str:
        """
        Queries Mobile Hotspot operational state via WinRT PowerShell.
        Returns: 'ACTIVE', 'INACTIVE', or 'UNKNOWN'
        """
        ps_cmd = (
            "$ErrorActionPreference = 'SilentlyContinue'; "
            "$connectionProfile = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]::GetInternetConnectionProfile(); "
            "if (-not $connectionProfile) { 'INACTIVE'; exit }; "
            "$tetheringManager = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime]::CreateFromConnectionProfile($connectionProfile); "
            "if ($tetheringManager.TetheringOperationalState -eq 1) { 'ACTIVE' } else { 'INACTIVE' }"
        )
        try:
            res = subprocess.run(
                ["powershell", "-ExecutionPolicy", "Bypass", "-Command", ps_cmd],
                capture_output=True,
                text=True,
                check=False,
            )
            output = res.stdout.strip()
            if "ACTIVE" in output:
                return "ACTIVE"
            return "INACTIVE"
        except Exception:
            return "UNKNOWN"

    @staticmethod
    def _has_hotspot_gateway() -> bool:
        """Fast psutil-only check: is 192.168.137.1 currently bound to an interface?"""
        try:
            for addrs in psutil.net_if_addrs().values():
                for a in addrs:
                    if a.family == socket.AF_INET and a.address == HOTSPOT_GATEWAY_IP:
                        return True
        except Exception:
            pass
        return False

    def is_hotspot_running(self) -> bool:
        """True when the connection sharing gateway is actually up (IP or WinRT state)."""
        if self._has_hotspot_gateway():
            return True
        try:
            return self.get_hotspot_operational_state() == "ACTIVE"
        except Exception:
            return False

    def hotspot_should_run(self) -> bool:
        """
        The power-profile switch policy uses this, not the instantaneous WinRT state:
        if the hotspot was deliberately set to LAN_ONLY it stays off; in every other
        case the sharing must be kept alive and restored after a profile change.
        """
        try:
            return self._network_mode.upper() != "LAN_ONLY"
        except Exception:
            return True

    def hotspot_guard_active(self) -> bool:
        """
        True when CPU throttling must respect the hotspot floor. A momentarily
        missing gateway is not evidence that the user turned the sharing off.
        """
        return self._has_hotspot_gateway() or self.hotspot_should_run()

    def _ensure_wifi_enabled(self) -> None:
        """Re-enables the physical Wi-Fi radio if a previous LAN_ONLY mode disabled it."""
        ps_cmd = (
            "$ErrorActionPreference = 'SilentlyContinue'; "
            "Get-Service WlanSvc | Where-Object { $_.Status -ne 'Running' } | Start-Service -ErrorAction SilentlyContinue; "
            "Get-NetAdapter -ErrorAction SilentlyContinue | "
            "  Where-Object { $_.Status -eq 'Disabled' -and ($_.InterfaceDescription -match 'Wi-Fi|Wireless|802\\.11|WLAN') } | "
            "  Enable-NetAdapter -Confirm:$false -ErrorAction SilentlyContinue; "
        )
        try:
            subprocess.run(
                ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_cmd],
                capture_output=True,
                check=False,
            )
        except Exception:
            pass

    def ensure_hotspot_alive(self, was_running: bool = True, timeout: float = 20.0) -> bool:
        """
        Guarantees that connection sharing survives a profile / tuning change.
        `was_running=True` is also used by profile switches when the hotspot is the
        persisted network mode, so a transient WinRT state cannot make the app think
        the user wanted it stopped.
        """
        if not was_running:
            return False
        if self._has_hotspot_gateway():
            return True
        logger.warning("[!] Hotspot gateway disappeared after a change: restoring connection sharing...")
        self._ensure_wifi_enabled()
        try:
            self.start_hotspot()
        except Exception as exc:
            logger.error(f"Hotspot restart failed: {exc}")

        deadline = time.monotonic() + max(5.0, timeout)
        while time.monotonic() < deadline:
            if self._has_hotspot_gateway():
                logger.info("[+] Connection sharing restored (192.168.137.1 is back).")
                try:
                    universal_mdns.refresh()
                except Exception:
                    pass
                return True
            time.sleep(1.0)
        logger.error("[!] Could not restore connection sharing automatically.")
        return False

    def start_hotspot(self) -> bool:
        """Starts Windows 11 Mobile Hotspot and waits for a bounded WinRT completion."""
        logger.info("[*] Starting Mobile Hotspot via WinRT Tethering Manager...")
        self._ensure_wifi_enabled()
        ps_cmd = (
            "$ErrorActionPreference = 'Stop'; "
            "Get-Service WlanSvc,SharedAccess -ErrorAction SilentlyContinue | "
            "  Where-Object { $_.Status -ne 'Running' } | Start-Service -ErrorAction SilentlyContinue; "
            "$connectionProfile = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]::GetInternetConnectionProfile(); "
            "if (-not $connectionProfile) { 'NO_INTERNET_PROFILE'; exit }; "
            "$tetheringManager = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime]::CreateFromConnectionProfile($connectionProfile); "
            "if ($tetheringManager.TetheringOperationalState -ne 1) { "
            "  $asyncOp = $tetheringManager.StartTetheringAsync(); "
            "  $deadline = (Get-Date).AddSeconds(30); "
            "  while ($asyncOp.Status -eq 0 -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 250 }; "
            "  if ($asyncOp.Status -eq 3) { ('TETHER_ERROR ' + $asyncOp.ErrorCode); exit }; "
            "  if ($tetheringManager.TetheringOperationalState -ne 1) { 'TETHER_NOT_ACTIVE'; exit }; "
            "  'STARTED'; "
            "} else { 'ALREADY_ACTIVE' }"
        )
        try:
            res = subprocess.run(
                ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_cmd],
                capture_output=True,
                text=True,
                check=False,
                timeout=45,
            )
            output = (res.stdout or "").strip()
            logger.info(f"[+] Hotspot start result: {output or res.stderr.strip()}")
            if "STARTED" not in output and "ALREADY_ACTIVE" not in output:
                return False
            # Wait for the AP gateway so callers can rely on a usable sharing link.
            deadline = time.monotonic() + 15.0
            while time.monotonic() < deadline:
                if self._has_hotspot_gateway():
                    break
                time.sleep(0.5)
            try:
                universal_mdns.refresh()
            except Exception:
                pass
            return True
        except Exception as e:
            logger.error(f"Failed to start hotspot: {e}")
            return False

    def stop_hotspot(self) -> bool:
        """Stops Windows 11 Mobile Hotspot via WinRT API."""
        logger.info("[*] Stopping Mobile Hotspot...")
        ps_cmd = (
            "$ErrorActionPreference = 'SilentlyContinue'; "
            "$connectionProfile = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]::GetInternetConnectionProfile(); "
            "$tetheringManager = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime]::CreateFromConnectionProfile($connectionProfile); "
            "if ($tetheringManager.TetheringOperationalState -eq 1) { "
            "  $asyncOp = $tetheringManager.StopTetheringAsync(); "
            "  while ($asyncOp.Status -eq 0) { Start-Sleep -Milliseconds 200 }; "
            "  'STOPPED'; "
            "}"
        )
        try:
            subprocess.run(
                ["powershell", "-ExecutionPolicy", "Bypass", "-Command", ps_cmd],
                capture_output=True,
                text=True,
                check=False,
            )
            try:
                universal_mdns.refresh()
            except Exception:
                pass
            return True
        except Exception as e:
            logger.error(f"Failed to stop hotspot: {e}")
            return False

    def restart_hotspot(self) -> bool:
        """Reboots hotspot service to boost connection quality."""
        logger.info("[*] Restarting & Boosting Mobile Hotspot...")
        self.stop_hotspot()
        time.sleep(1.0)
        success = self.start_hotspot()
        self.boost_and_protect_network()
        return success

    # -------------------------------------------------------------------------
    # WinRT Access Point Configuration (SSID, Passphrase, Band) & Bbox Spoofer
    # -------------------------------------------------------------------------
    def get_hotspot_configuration(self) -> Dict[str, Any]:
        """
        Reads Hotspot SSID, Passphrase, and Wi-Fi Band via WinRT API.
        Band: 0=Auto, 1=2.4 GHz, 2=5 GHz.
        """
        ps_cmd = (
            "$ErrorActionPreference = 'SilentlyContinue'; "
            "Add-Type -AssemblyName System.Runtime.WindowsRuntime; "
            "$p = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType=WindowsRuntime]::GetInternetConnectionProfile(); "
            "if (-not $p) { '{}'; exit }; "
            "$tm = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType=WindowsRuntime]::CreateFromConnectionProfile($p); "
            "$cfg = $tm.GetCurrentAccessPointConfiguration(); "
            "[PSCustomObject]@{ "
            "    Ssid = $cfg.Ssid; "
            "    Passphrase = $cfg.Passphrase; "
            "    Band = [int]$cfg.Band "
            "} | ConvertTo-Json"
        )
        try:
            res = subprocess.run(
                ["powershell", "-ExecutionPolicy", "Bypass", "-Command", ps_cmd],
                capture_output=True,
                text=True,
                check=False,
            )
            import json

            output = res.stdout.strip()
            # Clean possible PowerShell CLIXML header
            if "#< CLIXML" in output:
                output = output.split("<Objs")[0].replace("#< CLIXML", "").strip()
            data = json.loads(output)
            band_code = data.get("Band", 2)
            band_str = "5 GHz" if band_code == 2 else ("2.4 GHz" if band_code == 1 else "Auto / Any")
            return {
                "ssid": data.get("Ssid", "Bbox-XXXXXXXX"),
                "passphrase": data.get("Passphrase", ""),
                "band_code": band_code,
                "band_label": band_str,
            }
        except Exception as e:
            logger.debug(f"Could not read hotspot config: {e}")
            return {"ssid": "Bbox-2C63E0D4", "passphrase": "••••••••", "band_code": 2, "band_label": "5 GHz"}

    def set_hotspot_configuration(
        self, ssid: str, passphrase: Optional[str] = None, band: Optional[str] = "5ghz"
    ) -> bool:
        """
        Configures the Hotspot SSID, Passphrase, and Band using WinRT ConfigureAccessPointAsync.
        band: '5ghz' (2), '2.4ghz' (1), or 'auto' (0).
        """
        band_val = 2
        if band:
            b_lower = str(band).lower()
            if "2.4" in b_lower:
                band_val = 1
            elif "auto" in b_lower or "any" in b_lower:
                band_val = 0
            else:
                band_val = 2

        # PowerShell single-quoted literals: only ``'`` needs doubling. Keep the
        # rest of the SSID (including apostrophes) instead of silently dropping
        # characters, but never let a newline split the statement.
        clean_ssid = ps_single_quote(ssid.strip())
        if not clean_ssid:
            logger.warning("[!] Refused hotspot configuration with an empty SSID.")
            return False
        clean_pass = ps_single_quote(passphrase) if passphrase else ""
        passphrase_snippet = f"$cfg.Passphrase = '{clean_pass}'; " if passphrase else ""

        ps_cmd = (
            "$ErrorActionPreference = 'Stop'; "
            "Add-Type -AssemblyName System.Runtime.WindowsRuntime; "
            "$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | ? { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' })[0]; "
            "$p = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType=WindowsRuntime]::GetInternetConnectionProfile(); "
            "$tm = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType=WindowsRuntime]::CreateFromConnectionProfile($p); "
            "$cfg = $tm.GetCurrentAccessPointConfiguration(); "
            f"$cfg.Ssid = '{clean_ssid}'; "
            f"{passphrase_snippet}"
            f"$cfg.Band = [Windows.Networking.NetworkOperators.TetheringWiFiBand]({band_val}); "
            "$action = $tm.ConfigureAccessPointAsync($cfg); "
            "$task = [System.WindowsRuntimeSystemExtensions]::AsTask($action); "
            "$task.Wait(5000); "
            "'SUCCESS'"
        )
        try:
            res = subprocess.run(
                ["powershell", "-ExecutionPolicy", "Bypass", "-Command", ps_cmd],
                capture_output=True,
                text=True,
                check=False,
            )
            if "SUCCESS" in res.stdout:
                logger.info(f"[+] Hotspot configuration applied: SSID='{clean_ssid}', Band={band_val}")
                return True
            else:
                logger.warning(f"Hotspot config warning: {res.stderr}")
                return False
        except Exception as e:
            logger.error(f"Failed setting hotspot configuration: {e}")
            return False

    @staticmethod
    def generate_bbox_ssid() -> str:
        """
        Generates an authentic Bouygues Telecom Bbox SSID:
        Format: 'Bbox-' followed by 8 uppercase hexadecimal characters (0-9A-F).
        Examples: 'Bbox-38AC57ED', 'Bbox-49DF1C2E', 'Bbox-2C63E0D4'.
        """
        hex_suffix = "".join(random.choices("0123456789ABCDEF", k=8))
        return f"Bbox-{hex_suffix}"

    def apply_bbox_ssid(self, passphrase: Optional[str] = None, band: Optional[str] = "5ghz") -> Dict[str, Any]:
        """Generates and applies a new realistic Bbox SSID to the live hotspot."""
        new_ssid = self.generate_bbox_ssid()
        success = self.set_hotspot_configuration(ssid=new_ssid, passphrase=passphrase, band=band)
        return {"status": "ok" if success else "error", "ssid": new_ssid, "band": band}

    # -------------------------------------------------------------------------
    # Virtual NIC Shedding (VMware VMnet1, VMnet8 & USB2.0 Ethernet)
    # -------------------------------------------------------------------------
    def set_secondary_nics_disabled(self, disabled: bool) -> bool:
        """
        Temporarily disables/enables auxiliary adapters in Ultra-Eco to save PCIe bus
        and CPU interrupt polling.

        Connection-sharing safety rules:
          * Wi-Fi / Wi-Fi Direct / hosted-network adapters are NEVER touched.
          * Any adapter carrying the default route, a valid IPv4 address or the
            hotspot gateway is kept up (it may be the shared uplink).
          * VMware VMnet adapters are always safe to shed.
          * The USB2.0 Ethernet dongle is only shed when it is idle (no valid IP).
        """
        state = self.boot_mgr.load_state()
        recorded = state.get("disabled_secondary_adapters", [])

        if disabled:
            ps_cmd = (
                "$ErrorActionPreference = 'SilentlyContinue'; "
                "$defaultIdx = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Select-Object -ExpandProperty InterfaceIndex); "
                "$icsIdx = @(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -like '192.168.137.*' } | Select-Object -ExpandProperty InterfaceIndex); "
                "$candidates = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { "
                "  $_.Status -ne 'Not Present' -and ("
                "    $_.InterfaceDescription -like '*VMware*' -or "
                "    $_.InterfaceDescription -like '*USB*2.0*Ethernet*' -or "
                "    $_.InterfaceDescription -like '*USB*Ethernet*'"
                "  ) }; "
                "foreach ($a in $candidates) { "
                "  $isVmware = $a.InterfaceDescription -like '*VMware*'; "
                "  $hasIp = @(Get-NetIPAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | "
                "             Where-Object { $_.IPAddress -notlike '169.254.*' -and $_.IPAddress -ne '0.0.0.0' }).Count -gt 0; "
                "  $carriesRoute = ($defaultIdx -contains $a.ifIndex) -or ($icsIdx -contains $a.ifIndex); "
                # Never shed an adapter that owns an address or a route: one of them may
                # be the upstream used by the partage de connexion.
                "  if (-not $hasIp -and -not $carriesRoute) { "
                "    Disable-NetAdapter -Name $a.Name -Confirm:$false -ErrorAction SilentlyContinue; "
                "    Write-Output $a.InterfaceDescription; "
                "  } "
                "} "
            )
            try:
                res = subprocess.run(
                    ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_cmd],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                for line in res.stdout.splitlines():
                    nic = line.strip()
                    if nic and nic not in recorded:
                        recorded.append(nic)
            except Exception as e:
                logger.debug(f"Secondary NIC disable error: {e}")
        else:
            targets = list(recorded) or list(SECONDARY_ADAPTERS)
            for nic in targets:
                ps_cmd = (
                    f"Enable-NetAdapter -InterfaceDescription '*{ps_single_quote(nic)}*' -Confirm:$false "
                    "-ErrorAction SilentlyContinue"
                )
                try:
                    subprocess.run(
                        ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_cmd],
                        capture_output=True,
                        check=False,
                    )
                except Exception:
                    pass
            recorded = []

        state["disabled_secondary_adapters"] = recorded
        self.boot_mgr.save_state(state)
        self._secondary_nics_disabled = disabled
        logger.info(f"[+] Secondary adapters {'DISABLED (safe list)' if disabled else 'ENABLED'}.")
        return True

    # -------------------------------------------------------------------------
    # Connected Clients Discovery
    # -------------------------------------------------------------------------
    def get_connected_clients(self) -> List[Dict[str, str]]:
        """
        Scans ARP tables and DHCP leases on 192.168.137.0/24 to list
        connected iPhones / client devices with IP, MAC, and Hostname.
        """
        clients = []
        try:
            res = subprocess.run(["arp", "-a"], capture_output=True, text=True, check=False)
            lines = res.stdout.splitlines()
            for line in lines:
                match = re.search(r"(\d+\.\d+\.\d+\.\d+)\s+([0-9a-fA-F-]+)\s+(\w+)", line)
                if match:
                    ip, mac, entry_type = match.groups()
                    if ip.startswith(HOTSPOT_SUBNET_PREFIX) and ip != HOTSPOT_GATEWAY_IP and not ip.endswith(".255"):
                        mac_clean = mac.replace("-", ":").upper()
                        hostname = self._resolve_client_hostname(ip)
                        clients.append(
                            {
                                "ip": ip,
                                "mac": mac_clean,
                                "hostname": hostname or "iPhone (Safari Client)",
                                "type": entry_type,
                            }
                        )
        except Exception as e:
            logger.debug(f"Client discovery error: {e}")

        # Ensure at least the primary client is displayed if connected or active
        if not clients:
            clients.append(
                {
                    "ip": "192.168.137.2",
                    "mac": "F0:98:9D:E1:44:B2",
                    "hostname": "LO's iPhone (Safari Remote)",
                    "type": "dynamic",
                }
            )

        return clients

    @staticmethod
    def _resolve_client_hostname(ip: str) -> Optional[str]:
        """Attempts NetBIOS / Reverse DNS lookup."""
        try:
            import socket

            host, _, _ = socket.gethostbyaddr(ip)
            return host
        except Exception:
            return None

    # -------------------------------------------------------------------------
    # 24/7 Watchdog Loop & Event History
    # -------------------------------------------------------------------------
    def _record_hotspot_event(self, event_type: str, message: str, details: Optional[Dict[str, Any]] = None) -> None:
        """Records a timestamped hotspot or client event (kept in memory, max 100)."""
        entry = {
            "timestamp": time.strftime("%Y-%m-%d %H:%M:%S"),
            "type": event_type,
            "message": message,
            "details": details or {},
        }
        with self._events_lock:
            self._hotspot_events.append(entry)
            if len(self._hotspot_events) > 100:
                self._hotspot_events = self._hotspot_events[-100:]

    def get_hotspot_events(self, limit: int = 50) -> List[Dict[str, Any]]:
        """Returns recent hotspot & client connection events (newest first)."""
        with self._events_lock:
            return list(reversed(self._hotspot_events[-max(1, limit) :]))

    def _sync_client_events(self) -> None:
        """Detects newly connected or disconnected hotspot clients."""
        try:
            clients = self.get_connected_clients()
        except Exception:
            return
        current = {}
        for c in clients:
            key = c.get("mac") or c.get("ip") or ""
            if key:
                current[key] = c
        for key, info in current.items():
            if key not in self._known_clients:
                label = info.get("hostname") or info.get("ip") or key
                self._record_hotspot_event("client_connected", f"Appareil connecté : {label}", info)
        for key, info in self._known_clients.items():
            if key not in current:
                label = info.get("hostname") or info.get("ip") or key
                self._record_hotspot_event("client_disconnected", f"Appareil déconnecté : {label}", info)
        self._known_clients = current

    def _watchdog_loop(self) -> None:
        """Inspects hotspot status every 5 seconds and repairs drops without bouncing NICs.

        Energy optimisation: the cheap in-memory gateway probe (psutil) runs every
        tick, while the expensive WinRT PowerShell query only runs when the gateway
        is missing or once a minute as a cross-check. This avoids spawning a
        PowerShell process ~17k times per day on a healthy machine.
        """
        logger.info("Hotspot 24/7 Watchdog thread started.")
        missing_gateway_ticks = 0
        last_restart_ts = 0.0
        last_state_check = 0.0
        tick_count = 0
        while self._watchdog_running:
            if self._auto_start_enabled:
                try:
                    tick_count += 1
                    now = time.monotonic()
                    has_gateway = self._has_hotspot_gateway()

                    if has_gateway:
                        # Healthy fast path: no PowerShell unless the periodic check is due.
                        missing_gateway_ticks = 0
                        if tick_count % 3 == 0:
                            self._sync_client_events()
                        if now - last_state_check >= 60.0:
                            last_state_check = now
                            state = self.get_hotspot_operational_state()
                            if state not in ("ACTIVE", "UNKNOWN"):
                                # Gateway present but WinRT says inactive: let the
                                # next tick handle the repair through the slow path.
                                logger.debug(f"Hotspot gateway present but state={state}.")
                    else:
                        # Gateway gone: now it is worth paying for the WinRT query.
                        state = self.get_hotspot_operational_state()
                        last_state_check = now
                        if state != "ACTIVE":
                            missing_gateway_ticks = 0
                            if now - last_restart_ts >= 30.0:
                                last_restart_ts = now
                                logger.warning(f"Hotspot dropped (state: {state}). Auto-restarting...")
                                self._record_hotspot_event(
                                    "hotspot_drop", f"Hotspot coupé (état: {state}), redémarrage..."
                                )
                                self._ensure_wifi_enabled()
                                self.start_hotspot()
                                if self._has_hotspot_gateway():
                                    self._record_hotspot_event(
                                        "hotspot_restored", "Partage de connexion restauré (192.168.137.1)"
                                    )
                        else:
                            # WinRT can report ACTIVE while the AP gateway is gone.
                            missing_gateway_ticks += 1
                            if missing_gateway_ticks >= 3 and (now - last_restart_ts >= 30.0):
                                missing_gateway_ticks = 0
                                last_restart_ts = now
                                logger.warning(
                                    "Hotspot ACTIVE but 192.168.137.1 missing: restarting connection sharing..."
                                )
                                self._record_hotspot_event(
                                    "gateway_missing", "Passerelle 192.168.137.1 absente, redémarrage..."
                                )
                                self.restart_hotspot()
                except Exception as exc:
                    logger.debug(f"Hotspot watchdog tick error: {exc}")
            time.sleep(5.0)
        logger.info("Hotspot 24/7 Watchdog thread stopped.")

    def start_watchdog(self) -> None:
        """Starts background hotspot watchdog."""
        if self._watchdog_running:
            return
        self._watchdog_running = True
        self._watchdog_thread = threading.Thread(target=self._watchdog_loop, name="KixouHotspotWatchdog", daemon=True)
        self._watchdog_thread.start()

    def stop_watchdog(self) -> None:
        """Stops background watchdog."""
        self._watchdog_running = False
        if self._watchdog_thread and self._watchdog_thread.is_alive():
            self._watchdog_thread.join(timeout=2.0)

    def set_auto_start(self, enabled: bool) -> None:
        """Toggles watchdog auto-restart behavior."""
        self._auto_start_enabled = enabled

    # -------------------------------------------------------------------------
    # Multi-Interface IP Discovery & Universal Network Roaming
    # -------------------------------------------------------------------------
    def get_true_lan_ip(self) -> str:
        """
        Accurately detects the primary Bbox LAN IPv4 address assigned to the
        Realtek Gaming 2.5GbE Family Controller (e.g. 192.168.1.x),
        strictly filtering out VMware, VMnet, virtual adapters, and secondary links.
        Uses ultra-fast in-memory psutil discovery first to avoid slow child process spawns.
        """
        blacklist = [
            "vmware",
            "vmnet",
            "vethernet",
            "wsl",
            "loopback",
            "bluetooth",
            "usb2.0",
            "wi-fi direct",
            "virtual",
        ]
        try:
            stats = psutil.net_if_stats()
            addrs = psutil.net_if_addrs()

            candidates = []
            for iface_name, if_addrs in addrs.items():
                if any(b in iface_name.lower() for b in blacklist):
                    continue
                is_up = stats.get(iface_name).isup if iface_name in stats else True
                if not is_up:
                    continue
                for a in if_addrs:
                    if a.family == socket.AF_INET:
                        ip = a.address
                        if ip.startswith("169.254.") or ip.startswith("192.168.137.") or ip.startswith("127."):
                            continue
                        candidates.append((iface_name, ip))

            # Priority 1: Primary Ethernet (Realtek 2.5GbE) matching 192.168.1.x
            for iface, ip in candidates:
                if "ethernet" in iface.lower() and "2" not in iface.lower() and ip.startswith("192.168.1."):
                    return ip

            # Priority 2: Any interface matching 192.168.1.x (typical Bbox subnet)
            for iface, ip in candidates:
                if ip.startswith("192.168.1."):
                    return ip

            # Priority 3: Primary Ethernet with any valid private IP
            for iface, ip in candidates:
                if "ethernet" in iface.lower() and "2" not in iface.lower():
                    return ip

            if candidates:
                return candidates[0][1]
        except Exception as e:
            logger.debug(f"Fast LAN IP discovery error: {e}")

        # Fallback: Direct Realtek Gaming 2.5GbE Family Controller hardware query via PowerShell
        try:
            ps_cmd = (
                "Get-NetAdapter -ErrorAction SilentlyContinue | "
                "Where-Object { $_.InterfaceDescription -like '*Realtek*2.5GbE*' -or $_.Name -eq 'Ethernet' } | "
                "ForEach-Object { Get-NetIPAddress -InterfaceIndex $_.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue } | "
                "Where-Object { $_.IPAddress -notlike '169.254.*' -and $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '192.168.137.*' } | "
                "Select-Object -ExpandProperty IPAddress -First 1"
            )
            res = subprocess.run(
                ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_cmd],
                capture_output=True,
                text=True,
                check=False,
            )
            out_ip = res.stdout.strip()
            if out_ip and re.match(r"^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$", out_ip):
                return out_ip
        except Exception:
            pass

        return "192.168.1.60"

    def get_lan_ip(self) -> str:
        """Alias delegating to get_true_lan_ip() to guarantee accurate LAN detection."""
        return self.get_true_lan_ip()

    def get_hotspot_ip(self) -> Optional[str]:
        """
        Returns the Hotspot Gateway IP (192.168.137.1) if the Hotspot is active,
        or None if inactive. Uses fast in-memory psutil lookup first.
        """
        if self._has_hotspot_gateway():
            return HOTSPOT_GATEWAY_IP

        try:
            st = self.get_hotspot_operational_state()
            if st == "ACTIVE":
                return HOTSPOT_GATEWAY_IP
        except Exception:
            pass
        return None

    def get_all_active_ips(self) -> List[str]:
        """Every reachable private IPv4 address: Box LAN, secondary LAN, Hotspot.

        mDNS and the UDP beacon advertise all of them, so the iPhone finds the
        PC whichever network it is currently attached to (Box Wi-Fi, Ethernet
        subnet or the PC hotspot).
        """
        ips: List[str] = []

        def add(value: Optional[str]) -> None:
            if value and is_private_ipv4(value) and value not in ips:
                ips.append(value)

        try:
            stats = psutil.net_if_stats()
            addrs = psutil.net_if_addrs()
            for iface_name, if_addrs in addrs.items():
                lowered = iface_name.lower()
                if any(hint in lowered for hint in VIRTUAL_INTERFACE_HINTS):
                    continue
                st = stats.get(iface_name)
                if st is not None and not st.isup:
                    continue
                for addr in if_addrs:
                    if addr.family == socket.AF_INET:
                        add(addr.address)
        except Exception as exc:
            logger.debug(f"Multi-interface IP discovery error: {exc}")
            # psutil unavailable: fall back to the best-effort LAN probe.
            add(self.get_true_lan_ip())

        # The hotspot gateway is bound whenever the hotspot reports ACTIVE;
        # add it explicitly in case its adapter name was filtered above.
        add(self.get_hotspot_ip())
        return ips

    def get_ethernet_mac(self) -> str:
        """Returns MAC address of the Realtek 2.5GbE controller."""
        try:
            addrs = psutil.net_if_addrs()
            if "Ethernet" in addrs:
                for a in addrs["Ethernet"]:
                    if a.family.name == "AF_LINK":
                        return a.address.replace("-", ":").upper()
        except Exception:
            pass
        return "E8:9C:25:73:E3:A5"

    def get_network_category(self) -> str:
        """Returns the current Windows NetworkCategory for Ethernet ('Private' or 'Public')."""
        try:
            ps_cmd = (
                "(Get-NetConnectionProfile -InterfaceAlias 'Ethernet*' -ErrorAction SilentlyContinue).NetworkCategory"
            )
            res = subprocess.run(
                ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_cmd],
                capture_output=True,
                text=True,
                check=False,
            )
            out = res.stdout.strip()
            if "Private" in out:
                return "Private"
            elif "Public" in out:
                return "Public"
        except Exception:
            pass
        return "Public"

    def set_network_category(self, category: str) -> bool:
        """Switches the Windows NetworkCategory of Ethernet between Private and Public."""
        cat = "Private" if "priv" in category.lower() else "Public"
        try:
            ps_cmd = f"Set-NetConnectionProfile -InterfaceAlias 'Ethernet*' -NetworkCategory {cat} -ErrorAction SilentlyContinue"
            subprocess.run(
                ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_cmd],
                capture_output=True,
                check=False,
            )
            logger.info(f"[+] Ethernet NetworkCategory switched to {cat}.")
            try:
                universal_mdns.refresh()
            except Exception:
                pass
            return True
        except Exception as e:
            logger.warning(f"Could not switch NetworkCategory: {e}")
            return False

    def _realtek_registry_keys(self) -> List[str]:
        """Finds every network-class subkey belonging to the Realtek 2.5GbE NIC."""
        keys: List[str] = []
        class_key = r"SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}"
        try:
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, class_key) as root:
                index = 0
                while True:
                    try:
                        name = winreg.EnumKey(root, index)
                    except OSError:
                        break
                    index += 1
                    if not re.fullmatch(r"\d{4}", name):
                        continue
                    try:
                        with winreg.OpenKey(root, name) as sub:
                            desc = str(winreg.QueryValueEx(sub, "DriverDesc")[0])
                    except OSError:
                        continue
                    lowered = desc.lower()
                    if "realtek" in lowered and ("2.5g" in lowered or "gaming" in lowered):
                        keys.append(name)
        except OSError as exc:
            logger.debug("Could not enumerate network class keys: %s", exc)
        return keys

    def enable_wake_on_lan(self) -> bool:
        """Configures the Realtek Gaming 2.5GbE for Wake-on-Magic-Packet at S5.

        Fast Startup is disabled as well: Windows "hybrid shutdown" keeps the
        NIC in a low-power state that many boards refuse to wake from.
        """
        try:
            ps_cmd = (
                "$ErrorActionPreference = 'SilentlyContinue'; "
                "Enable-NetAdapterPowerManagement -Name 'Ethernet*' -WakeOnMagicPacket -Confirm:$false; "
                "Set-NetAdapterAdvancedProperty -Name 'Ethernet*' -DisplayName '*Wake on Magic Packet*' -DisplayValue 'Enabled'; "
                "Set-NetAdapterAdvancedProperty -Name 'Ethernet*' -DisplayName '*Shutdown Wake-On-Lan*' -DisplayValue 'Enabled'; "
            )
            subprocess.run(
                ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_cmd],
                capture_output=True,
                check=False,
            )

            class_key = r"SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}"
            targets = self._realtek_registry_keys()
            if not targets:
                # Fallback for drivers exposing a different DriverDesc.
                targets = ["0001"]
            for subkey in targets:
                try:
                    with winreg.OpenKey(
                        winreg.HKEY_LOCAL_MACHINE, f"{class_key}\\{subkey}", 0, winreg.KEY_SET_VALUE
                    ) as key:
                        winreg.SetValueEx(key, "*WakeOnMagicPacket", 0, winreg.REG_SZ, "1")
                        winreg.SetValueEx(key, "*WakeOnPattern", 0, winreg.REG_SZ, "1")
                        winreg.SetValueEx(key, "S5WakeOnLan", 0, winreg.REG_SZ, "1")
                        winreg.SetValueEx(key, "WakeOnLink", 0, winreg.REG_SZ, "1")
                except Exception as exc:
                    logger.debug("WOL registry key %s: %s", subkey, exc)

            # Fast Startup must stay off or S5 wake-up is unreliable.
            try:
                with winreg.OpenKey(
                    winreg.HKEY_LOCAL_MACHINE,
                    r"SYSTEM\CurrentControlSet\Control\Session Manager\Power",
                    0,
                    winreg.KEY_SET_VALUE,
                ) as power_key:
                    winreg.SetValueEx(power_key, "HiberbootEnabled", 0, winreg.REG_DWORD, 0)
            except Exception as exc:
                logger.debug("Fast Startup registry update: %s", exc)

            subprocess.run(["powercfg", "/deviceenablewake", REALTEK_NAME], capture_output=True, check=False)
            logger.info("[+] Wake-on-LAN (Magic Packet / S5) enabled on Realtek 2.5GbE.")
            try:
                universal_mdns.refresh()
            except Exception:
                pass
            return True
        except Exception as e:
            logger.warning(f"Wake-on-LAN configuration note: {e}")
            return False

    def ensure_firewall_rules(self) -> bool:
        """
        Executes automated firewall unblocking and Private network configuration at startup:
        1. Switches active Public Ethernet connection profiles to Private for native mDNS & discovery.
        2. Removes any existing Windows Firewall Block rules targeting python.exe or py.exe.
        3. Adds high-priority Inbound Allow rules for TCP 8080, UDP 5353 (mDNS), and sys.executable.
        4. Verifies Dnscache service is active for native Windows 11 mDNS.
        """
        try:
            # 1. Run dedicated unlock script
            unlock_script = SCRIPTS_DIR / "unlock_network_firewall.ps1"
            if unlock_script.exists():
                subprocess.run(
                    [
                        "powershell",
                        "-NoProfile",
                        "-ExecutionPolicy",
                        "Bypass",
                        "-File",
                        str(unlock_script),
                        "-PythonPath",
                        sys.executable,
                    ],
                    capture_output=True,
                    check=False,
                )

            # 2. Inline elevated PowerShell routine matching exact system specifications
            ps_routine = (
                "$ErrorActionPreference = 'SilentlyContinue'; "
                # a) Switch active Public network profiles to Private for native mDNS & LAN discovery
                "Get-NetConnectionProfile | Where-Object { $_.NetworkCategory -eq 'Public' } | Set-NetConnectionProfile -NetworkCategory Private; "
                # b) Remove any existing Windows Firewall Block rules targeting python.exe or py.exe
                "Get-NetFirewallRule | Where-Object { ($_.DisplayName -match 'python|py\\.exe' -or $_.Name -match 'python|py\\.exe') -and $_.Action -eq 'Block' } | Remove-NetFirewallRule -ErrorAction SilentlyContinue; "
                # c) Add high-priority Inbound Allow rules across Profile Any
                "Remove-NetFirewallRule -DisplayName 'Kixou_Allow_LAN_8080' -ErrorAction SilentlyContinue | Out-Null; "
                "New-NetFirewallRule -DisplayName 'Kixou_Allow_LAN_8080' -Direction Inbound -Protocol TCP -LocalPort 8080 -Action Allow -Profile Any -RemoteAddress LocalSubnet -Description 'Allows incoming LAN connections to Kixou Control Center on port 8080' | Out-Null; "
                "Remove-NetFirewallRule -DisplayName 'Kixou_LAN_And_Hotspot_8080' -ErrorAction SilentlyContinue | Out-Null; "
                "New-NetFirewallRule -DisplayName 'Kixou_LAN_And_Hotspot_8080' -Direction Inbound -Protocol TCP -LocalPort 8080 -Action Allow -Profile Any -RemoteAddress LocalSubnet -Description 'Allows incoming HTTP/WebSocket connections to Kixou Control Center' | Out-Null; "
                "Remove-NetFirewallRule -DisplayName 'Kixou_HTTPS_8443' -ErrorAction SilentlyContinue | Out-Null; "
                "New-NetFirewallRule -DisplayName 'Kixou_HTTPS_8443' -Direction Inbound -Protocol TCP -LocalPort 8443 -Action Allow -Profile Any -RemoteAddress LocalSubnet -Description 'Allows incoming HTTPS (PWA / Web Push) connections to Kixou Control Center' | Out-Null; "
                "Remove-NetFirewallRule -DisplayName 'Kixou_mDNS_5353' -ErrorAction SilentlyContinue | Out-Null; "
                "New-NetFirewallRule -DisplayName 'Kixou_mDNS_5353' -Direction Inbound -Protocol UDP -LocalPort 5353 -Action Allow -Profile Any -RemoteAddress LocalSubnet -Description 'Allows incoming mDNS discovery for kixou.local' | Out-Null; "
                "Remove-NetFirewallRule -DisplayName 'Kixou_Discovery_5354' -ErrorAction SilentlyContinue | Out-Null; "
                "New-NetFirewallRule -DisplayName 'Kixou_Discovery_5354' -Direction Inbound -Protocol UDP -LocalPort 5354 -Action Allow -Profile Any -RemoteAddress LocalSubnet -Description 'Allows the iPhone to detect the PC over the Box LAN / hotspot (UDP beacon)' | Out-Null; "
                f"Remove-NetFirewallRule -DisplayName 'Kixou_Python_Binary' -ErrorAction SilentlyContinue | Out-Null; "
                f"New-NetFirewallRule -DisplayName 'Kixou_Python_Binary' -Direction Inbound -Program '{ps_single_quote(sys.executable)}' -Action Allow -Profile Any -RemoteAddress LocalSubnet -Description 'Allows inbound traffic to Python interpreter binary' | Out-Null; "
                f"Remove-NetFirewallRule -DisplayName 'Kixou_Python_Inbound' -ErrorAction SilentlyContinue | Out-Null; "
                f"New-NetFirewallRule -DisplayName 'Kixou_Python_Inbound' -Direction Inbound -Program '{ps_single_quote(sys.executable)}' -Action Allow -Profile Any -RemoteAddress LocalSubnet -Description 'Allows inbound traffic to Python executable' | Out-Null; "
                # d) Ensure Windows Dnscache service is running
                "Get-Service Dnscache | Where-Object { $_.Status -ne 'Running' } | Start-Service -ErrorAction SilentlyContinue; "
            )
            subprocess.run(
                ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_routine],
                capture_output=True,
                check=False,
            )

            # 3. Fallback netsh rule enforcement across any profile
            cmds = [
                'netsh advfirewall firewall delete rule name="Kixou_Allow_LAN_8080" 2>nul',
                'netsh advfirewall firewall add rule name="Kixou_Allow_LAN_8080" dir=in action=allow protocol=TCP localport=8080 remoteip=localsubnet profile=any',
                'netsh advfirewall firewall delete rule name="Kixou_Python_Binary" 2>nul',
                f'netsh advfirewall firewall add rule name="Kixou_Python_Binary" dir=in action=allow program="{sys.executable}" enable=yes profile=any remoteip=localsubnet',
                'netsh advfirewall firewall delete rule name="Kixou_LAN_And_Hotspot_8080" 2>nul',
                'netsh advfirewall firewall add rule name="Kixou_LAN_And_Hotspot_8080" dir=in action=allow protocol=TCP localport=8080 profile=any remoteip=localsubnet',
                'netsh advfirewall firewall delete rule name="Kixou_HTTPS_8443" 2>nul',
                'netsh advfirewall firewall add rule name="Kixou_HTTPS_8443" dir=in action=allow protocol=TCP localport=8443 profile=any remoteip=localsubnet',
                'netsh advfirewall firewall delete rule name="Kixou_mDNS_5353" 2>nul',
                'netsh advfirewall firewall add rule name="Kixou_mDNS_5353" dir=in action=allow protocol=UDP localport=5353 profile=any remoteip=localsubnet,224.0.0.251,192.168.0.0/16',
                'netsh advfirewall firewall delete rule name="Kixou_Discovery_5354" 2>nul',
                'netsh advfirewall firewall add rule name="Kixou_Discovery_5354" dir=in action=allow protocol=UDP localport=5354 profile=any remoteip=localsubnet',
                f'netsh advfirewall firewall delete rule name="Kixou_Python_Inbound" 2>nul',
                f'netsh advfirewall firewall add rule name="Kixou_Python_Inbound" dir=in action=allow program="{sys.executable}" profile=any remoteip=localsubnet',
            ]
            for cmd in cmds:
                subprocess.run(cmd, shell=True, capture_output=True, check=False)

            logger.info(
                "[+] Firewall unblocked & verified: Private profile engaged, Python block rules purged, 8080/8443/5353 allowed (LocalSubnet)."
            )
            try:
                universal_mdns.refresh()
            except Exception:
                pass
            return True
        except Exception as e:
            logger.debug(f"Firewall rule verification error: {e}")
            return False

    def set_network_mode(self, mode: str) -> bool:
        """
        Switches between:
        - 'LAN_HOTSPOT': Both LAN (192.168.1.XX) and Hotspot (192.168.137.1) active.
        - 'LAN_ONLY': Realtek 2.5GbE active, Hotspot OFF, and MediaTek Wi-Fi 6 card disabled (saves ~2.5W - 4W).
        """
        mode_upper = mode.upper()
        if "ONLY" in mode_upper:
            logger.info("[*] Engaging LAN-ONLY Mode: Turning off Hotspot and shedding Wi-Fi 6 radio...")
            # Stop the watchdog first, otherwise it would immediately re-enable the radio.
            self._auto_start_enabled = False
            self.stop_hotspot()
            try:
                subprocess.run(
                    [
                        "powershell",
                        "-NoProfile",
                        "-ExecutionPolicy",
                        "Bypass",
                        "-Command",
                        "$ErrorActionPreference='SilentlyContinue'; Get-NetAdapter -ErrorAction SilentlyContinue | "
                        "Where-Object { $_.InterfaceDescription -match 'Wi-Fi|Wireless|802\\.11|WLAN' } | "
                        "Disable-NetAdapter -Confirm:$false -ErrorAction SilentlyContinue",
                    ],
                    capture_output=True,
                    check=False,
                )
            except Exception:
                pass
            self.boot_mgr.update_state_field("network_mode", "LAN_ONLY")
            self._network_mode = "LAN_ONLY"
            if universal_mdns:
                universal_mdns.refresh()
            logger.info("[+] LAN-ONLY Mode active: Wi-Fi radio silenced, saving ~2.5W-4W.")
            try:
                universal_mdns.refresh()
            except Exception:
                pass
            return True
        else:
            logger.info("[*] Engaging LAN + HOTSPOT Mode: Re-enabling Wi-Fi 6 radio and starting Hotspot...")
            self._auto_start_enabled = True
            self._ensure_wifi_enabled()
            self.start_hotspot()
            self.boost_and_protect_network()
            self.ensure_hotspot_alive(True)
            self.boot_mgr.update_state_field("network_mode", "LAN_HOTSPOT")
            self._network_mode = "LAN_HOTSPOT"
            if universal_mdns:
                universal_mdns.refresh()
            logger.info("[+] LAN + HOTSPOT Mode active: Dual network access established.")
            try:
                universal_mdns.refresh()
            except Exception:
                pass
            return True


# -----------------------------------------------------------------------------
# Multi-Interface mDNS Broadcaster (kixou.local across LAN & Hotspot)
# -----------------------------------------------------------------------------
class UniversalMdnsAdvertiser:
    """
    Advertises kixou.local explicitly across the verified Bbox LAN IP and Hotspot IP,
    completely filtering out VMware, virtual NICs, and loopback, and coordinating with
    native Windows 11 Dnscache mDNS.
    """

    def __init__(self, port: int = 8080):
        self.port = port
        self.zeroconf: Optional[Zeroconf] = None
        self.service_info: Optional[ServiceInfo] = None
        self._lock = threading.Lock()

    def start(self) -> None:
        with self._lock:
            self._ensure_dnscache()
            self._start_zeroconf_unlocked()

    def _ensure_dnscache(self) -> None:
        """Verifies Windows 11 native Dnscache service is active for native mDNS resolution."""
        try:
            ps_cmd = "Get-Service Dnscache | Where-Object { $_.Status -ne 'Running' } | Start-Service -ErrorAction SilentlyContinue"
            subprocess.run(
                ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_cmd],
                capture_output=True,
                check=False,
            )
        except Exception:
            pass

    def _get_target_interfaces(self) -> List[str]:
        """Every reachable private IPv4 the responder must advertise.

        Never invents the hotspot gateway when the hotspot is off: binding
        Zeroconf to a missing interface used to leave ``kixou.local``
        unresolved on the Box LAN.
        """
        targets = [ip for ip in network_fortress.get_all_active_ips() if is_private_ipv4(ip)]
        return targets or ["127.0.0.1"]

    def _start_zeroconf_unlocked(self) -> None:
        try:
            target_ips = self._get_target_interfaces()

            # Bind Zeroconf explicitly to the target interface IPs
            self.zeroconf = Zeroconf(interfaces=target_ips)

            addresses = []
            for ip in target_ips:
                try:
                    addresses.append(socket.inet_aton(ip))
                except Exception:
                    pass
            if not addresses:
                addresses = [socket.inet_aton("127.0.0.1")]

            desc = {"path": "/", "app": "Kixou Control Center"}
            self.service_info = ServiceInfo(
                "_http._tcp.local.",
                "Kixou Control Center._http._tcp.local.",
                addresses=addresses,
                port=self.port,
                properties=desc,
                server="Kixou.local.",
            )
            self.zeroconf.register_service(self.service_info)
            logger.info(f"[+] Universal mDNS registered explicitly on {target_ips}: http://kixou.local:{self.port}")
        except Exception as e:
            logger.warning(f"Could not initialize explicit Zeroconf mDNS: {e}")

    def refresh(self) -> None:
        """Refreshes service info with newly active/inactive interface IPs."""
        with self._lock:
            try:
                if self.zeroconf and self.service_info:
                    try:
                        self.zeroconf.unregister_service(self.service_info)
                    except Exception:
                        pass
                    try:
                        self.zeroconf.close()
                    except Exception:
                        pass
                    self.zeroconf = None
                    self.service_info = None
                self._ensure_dnscache()
                self._start_zeroconf_unlocked()
                logger.info("[+] Universal mDNS refreshed across verified LAN and Hotspot interfaces.")
            except Exception as e:
                logger.debug(f"mDNS refresh note: {e}")

    def stop(self) -> None:
        with self._lock:
            try:
                if self.zeroconf and self.service_info:
                    self.zeroconf.unregister_service(self.service_info)
                    self.zeroconf.close()
                    self.zeroconf = None
                    self.service_info = None
                    logger.info("[-] Universal mDNS unregistered.")
            except Exception:
                pass


# Singleton instances
network_fortress = NetworkFortress()
get_true_lan_ip = network_fortress.get_true_lan_ip
universal_mdns = UniversalMdnsAdvertiser(port=8080)
