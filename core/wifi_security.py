"""
Kixou Control Center - Wi-Fi Intruder Scanner & MAC Access Control Engine
Monitors Hotspot clients on 192.168.137.0/24, parses ARP & WinRT leases,
identifies vendors (Apple vs Unknown), triggers alerts, and executes 1-tap firewall block/kick.
"""

import os
import re
import sys
import time
import ipaddress
import logging
import subprocess
from pathlib import Path
from typing import Dict, Any, List, Optional

from core.state_store import atomic_read_json, atomic_write_json, get_state_store

logger = logging.getLogger("Kixou.WifiSecurity")

BASE_DIR = Path(__file__).resolve().parent.parent
KNOWN_DEVICES_FILE = BASE_DIR / "known_devices.json"
CONFIG_FILE = BASE_DIR / "wifi_security_config.json"

# Common OUI Prefixes
OUI_DATABASE = {
    "1a:cb:3a": "Apple, Inc.",
    "28:cf:e9": "Apple, Inc.",
    "3c:22:fb": "Apple, Inc.",
    "40:4d:7f": "Apple, Inc.",
    "70:ec:e4": "Apple, Inc.",
    "a4:83:e7": "Apple, Inc.",
    "bc:d0:74": "Apple, Inc.",
    "dc:a9:04": "Apple, Inc.",
    "f0:18:98": "Apple, Inc.",
    "f4:5c:89": "Apple, Inc.",
    "00:50:56": "VMware, Inc.",
    "b8:27:eb": "Raspberry Pi",
    "dc:a6:32": "Raspberry Pi",
    "e4:5d:51": "Bouygues Telecom / Arcadyan",
}

_MAC_PATTERN = re.compile(r"^[0-9a-f]{2}([:-][0-9a-f]{2}){5}$")


def normalize_mac(mac: Optional[str]) -> Optional[str]:
    """Return ``aa:bb:cc:dd:ee:ff`` or ``None`` for anything else."""
    value = str(mac or "").strip().lower()
    if not _MAC_PATTERN.fullmatch(value):
        return None
    return value.replace("-", ":")


def is_valid_remote_ip(ip: Optional[str]) -> bool:
    """Accept a concrete unicast address, never ``any``/``localsubnet``.

    ``block_device`` feeds this value into ``netsh ... remoteip=``; an empty or
    wildcard value would install a rule blocking far more than one intruder.
    """
    value = str(ip or "").strip()
    if not value:
        return False
    try:
        address = ipaddress.ip_address(value)
    except ValueError:
        return False
    return not (address.is_unspecified or address.is_multicast)


class WifiSecurityManager:
    """Manages connected devices, ARP scanning, MAC whitelist/blacklist, and firewall drop rules."""

    def __init__(self):
        self.known_devices: Dict[str, Dict[str, Any]] = self._load_known_devices()
        self.strict_whitelist_mode = False
        self._load_config()

    def _load_known_devices(self) -> Dict[str, Dict[str, Any]]:
        data = atomic_read_json(KNOWN_DEVICES_FILE, default={})
        return data if isinstance(data, dict) else {}

    def save_known_devices(self) -> None:
        try:
            atomic_write_json(KNOWN_DEVICES_FILE, self.known_devices)
        except Exception as e:
            logger.error(f"Error saving known devices: {e}")

    def _load_config(self) -> None:
        cfg = get_state_store(CONFIG_FILE).load()
        self.strict_whitelist_mode = bool(cfg.get("strict_whitelist_mode", False))

    def save_config(self) -> None:
        try:
            get_state_store(CONFIG_FILE).save({"strict_whitelist_mode": self.strict_whitelist_mode})
        except Exception:
            pass

    def set_strict_whitelist_mode(self, enabled: bool) -> bool:
        self.strict_whitelist_mode = enabled
        self.save_config()
        logger.info(f"[+] Strict MAC Whitelist Mode: {'ENABLED' if enabled else 'DISABLED'}")
        if enabled:
            # Enforce on any currently connected non-trusted clients
            self.enforce_strict_whitelist()
        return True

    # -------------------------------------------------------------------------
    # Hotspot Client & ARP Scanning
    # -------------------------------------------------------------------------
    def scan_hotspot_clients(self) -> List[Dict[str, Any]]:
        """Parses active ARP entries on the 192.168.137.1 interface."""
        clients = []
        try:
            res = subprocess.run(["arp", "-a"], capture_output=True, text=True, errors="replace", check=False)
            lines = res.stdout.splitlines()

            in_hotspot_section = False
            for line in lines:
                line_str = line.strip()
                if "192.168.137.1" in line_str:
                    in_hotspot_section = True
                    continue
                elif "Interface:" in line_str or "Interface :" in line_str:
                    in_hotspot_section = False
                    continue

                if in_hotspot_section and line_str:
                    parts = re.split(r"\s+", line_str)
                    if len(parts) >= 3:
                        ip = parts[0]
                        mac = parts[1].replace("-", ":").lower()
                        entry_type = parts[2].lower()

                        if (
                            ip.startswith("192.168.137.")
                            and ip not in ("192.168.137.1", "192.168.137.255")
                            and mac != "ff:ff:ff:ff:ff:ff"
                        ):
                            oui_key = ":".join(mac.split(":")[:3])
                            vendor = OUI_DATABASE.get(
                                oui_key,
                                "Apple, Inc."
                                if oui_key.startswith("1a:") or oui_key.startswith("28:")
                                else "Unknown Vendor",
                            )

                            # Lookup in database
                            db_entry = self.known_devices.get(mac, {})
                            status = db_entry.get("status", "UNKNOWN")
                            friendly_name = db_entry.get("name", f"Appareil {ip.split('.')[-1]}")

                            clients.append(
                                {
                                    "ip": ip,
                                    "mac": mac,
                                    "vendor": vendor,
                                    "name": friendly_name,
                                    "status": status,
                                    "first_seen": db_entry.get("first_seen", time.strftime("%Y-%m-%d %H:%M")),
                                    "is_active": True,
                                }
                            )
        except Exception as e:
            logger.error(f"Error scanning hotspot ARP table: {e}")

        # Auto-block unknown devices if strict whitelist is enabled
        if self.strict_whitelist_mode:
            for c in clients:
                if c["status"] == "UNKNOWN":
                    self.block_device(c["mac"], c["ip"])
                    c["status"] = "BLOCKED"

        return clients

    def get_security_overview(self) -> Dict[str, Any]:
        """Returns comprehensive security metrics and active alerts."""
        active_clients = self.scan_hotspot_clients()
        unknown_count = sum(1 for c in active_clients if c["status"] == "UNKNOWN")
        blocked_count = sum(1 for c in active_clients if c["status"] == "BLOCKED")

        has_intruder = unknown_count > 0
        alert_msg = f"{unknown_count} appareil(s) inconnu(s) connecté(s) au Hotspot !" if has_intruder else None

        return {
            "strict_whitelist_mode": self.strict_whitelist_mode,
            "active_clients": active_clients,
            "client_count": len(active_clients),
            "unknown_count": unknown_count,
            "blocked_count": blocked_count,
            "has_intruder_alert": has_intruder,
            "alert_message": alert_msg,
            "all_known_devices": list(self.known_devices.values()),
        }

    # -------------------------------------------------------------------------
    # Trust / Block / Kick Actions
    # -------------------------------------------------------------------------
    def trust_device(self, mac: str, name: Optional[str] = None) -> bool:
        """Whitelists a device MAC address."""
        normalized = normalize_mac(mac)
        if not normalized:
            logger.warning("[!] Refused to trust an invalid MAC address: %r", mac)
            return False
        mac = normalized
        entry = self.known_devices.get(mac, {})
        entry["mac"] = mac
        entry["status"] = "TRUSTED"
        if name:
            entry["name"] = name
        elif "name" not in entry:
            entry["name"] = "iPhone de Valentin (Approuvé)"
        entry["last_updated"] = time.time()
        self.known_devices[mac] = entry
        self.save_known_devices()

        # Unblock in firewall if was previously blocked
        self._remove_firewall_block_rule(mac)
        logger.info(f"[+] Device {mac} marked as TRUSTED ({entry.get('name')}).")
        return True

    def block_device(self, mac: str, ip: str, current_admin_ip: Optional[str] = None) -> bool:
        """Kicks and blocks a client via high-priority Windows Firewall rules."""
        normalized = normalize_mac(mac)
        if not normalized or not is_valid_remote_ip(ip):
            logger.warning("[!] Refused firewall block with invalid MAC/IP: %r / %r", mac, ip)
            return False
        mac = normalized
        ip = ip.strip()
        if current_admin_ip and ip == current_admin_ip:
            logger.warning(f"[!] Safety protection: Cannot block current admin IP {ip}!")
            return False

        entry = self.known_devices.get(mac, {})
        entry["mac"] = mac
        entry["status"] = "BLOCKED"
        entry["last_updated"] = time.time()
        self.known_devices[mac] = entry
        self.save_known_devices()

        # Create Windows Firewall Block Rule
        clean_mac_tag = mac.replace(":", "")
        rule_in = f"Kixou_Block_In_{clean_mac_tag}"
        rule_out = f"Kixou_Block_Out_{clean_mac_tag}"

        try:
            subprocess.run(
                [
                    "netsh",
                    "advfirewall",
                    "firewall",
                    "add",
                    "rule",
                    f"name={rule_in}",
                    "dir=in",
                    "action=block",
                    f"remoteip={ip}",
                    "profile=any",
                ],
                capture_output=True,
                check=False,
            )
            subprocess.run(
                [
                    "netsh",
                    "advfirewall",
                    "firewall",
                    "add",
                    "rule",
                    f"name={rule_out}",
                    "dir=out",
                    "action=block",
                    f"remoteip={ip}",
                    "profile=any",
                ],
                capture_output=True,
                check=False,
            )
            logger.info(f"[BLOCK] Blocked intruder {mac} ({ip}) in Windows Firewall.")
            return True
        except Exception as e:
            logger.error(f"Failed to add firewall block rule: {e}")
            return False

    def unblock_device(self, mac: str) -> bool:
        """Unblocks a previously blacklisted device."""
        normalized = normalize_mac(mac)
        if not normalized:
            logger.warning("[!] Refused to unblock an invalid MAC address: %r", mac)
            return False
        mac = normalized
        if mac in self.known_devices:
            self.known_devices[mac]["status"] = "TRUSTED"
            self.save_known_devices()
        self._remove_firewall_block_rule(mac)
        return True

    def _remove_firewall_block_rule(self, mac: str) -> None:
        clean_mac_tag = mac.replace(":", "")
        rule_in = f"Kixou_Block_In_{clean_mac_tag}"
        rule_out = f"Kixou_Block_Out_{clean_mac_tag}"
        subprocess.run(
            ["netsh", "advfirewall", "firewall", "delete", "rule", f"name={rule_in}"], capture_output=True, check=False
        )
        subprocess.run(
            ["netsh", "advfirewall", "firewall", "delete", "rule", f"name={rule_out}"], capture_output=True, check=False
        )

    def enforce_strict_whitelist(self) -> None:
        clients = self.scan_hotspot_clients()
        for c in clients:
            if c["status"] != "TRUSTED":
                self.block_device(c["mac"], c["ip"])


# Singleton instance
wifi_security = WifiSecurityManager()
