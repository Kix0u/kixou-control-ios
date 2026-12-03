"""Windows Firewall rules through ``INetFwPolicy2`` (no PowerShell/netsh).

The Control Center needs stable inbound access on 8080 (HTTP/WebSocket), 8443
(HTTPS/PWA), 5353 (mDNS) and 5354 (discovery beacon). ``INetFwPolicy2`` is the
same API ``New-NetFirewallRule`` wraps, but it runs in-process.
"""

from __future__ import annotations

import logging
from typing import Dict, List, Optional

from core.win_net import set_all_public_profiles_private
from core.win_services import ensure_running

logger = logging.getLogger("Kixou.WinFirewall")

NET_FW_RULE_DIR_IN = 1
NET_FW_RULE_DIR_OUT = 2
NET_FW_ACTION_ALLOW = 1
NET_FW_ACTION_BLOCK = 0
NET_FW_PROFILE2_ALL = 0x7FFFFFFF
NET_FW_IP_PROTOCOL_TCP = 6
NET_FW_IP_PROTOCOL_UDP = 17
NET_FW_IP_PROTOCOL_ANY = 256


def _specs(python_path: Optional[str]) -> List[Dict[str, object]]:
    specs: List[Dict[str, object]] = [
        {
            "name": "Kixou_Allow_LAN_8080",
            "description": "Allows incoming LAN connections to Kixou Control Center on port 8080",
            "protocol": NET_FW_IP_PROTOCOL_TCP,
            "port": 8080,
        },
        {
            "name": "Kixou_LAN_And_Hotspot_8080",
            "description": "Allows incoming HTTP/WebSocket connections to Kixou Control Center",
            "protocol": NET_FW_IP_PROTOCOL_TCP,
            "port": 8080,
        },
        {
            "name": "Kixou_HTTPS_8443",
            "description": "Allows incoming HTTPS (PWA / Web Push) connections to Kixou Control Center",
            "protocol": NET_FW_IP_PROTOCOL_TCP,
            "port": 8443,
        },
        {
            "name": "Kixou_mDNS_5353",
            "description": "Allows incoming mDNS discovery for kixou.local",
            "protocol": NET_FW_IP_PROTOCOL_UDP,
            "port": 5353,
        },
        {
            "name": "Kixou_Discovery_5354",
            "description": "Allows the iPhone to detect the PC over the Box LAN / hotspot (UDP beacon)",
            "protocol": NET_FW_IP_PROTOCOL_UDP,
            "port": 5354,
        },
    ]
    if python_path:
        specs.extend(
            [
                {
                    "name": "Kixou_Python_Binary",
                    "description": "Allows inbound traffic to the Python interpreter binary",
                    "protocol": NET_FW_IP_PROTOCOL_ANY,
                    "program": python_path,
                },
                {
                    "name": "Kixou_Python_Inbound",
                    "description": "Allows inbound traffic to the Python executable",
                    "protocol": NET_FW_IP_PROTOCOL_ANY,
                    "program": python_path,
                },
            ]
        )
    return specs


def _remove_rule(policy, name: str) -> None:
    try:
        policy.Rules.Remove(name)
    except Exception:
        # Not present (or protected): the add below is the authoritative step.
        pass


def _remove_python_block_rules(policy) -> int:
    """Purges any Block rule that targets python.exe / py.exe."""
    names: List[str] = []
    try:
        rules = policy.Rules
        for rule in rules:
            try:
                name = str(rule.Name or "")
                display = str(rule.DisplayName or "")
                haystack = f"{name} {display}".lower()
                if int(rule.Action) != NET_FW_ACTION_BLOCK:
                    continue
                if "python" in haystack or "py.exe" in haystack:
                    if name:
                        names.append(name)
            except Exception:
                # Some built-in rules cannot be inspected; skip them.
                continue
    except Exception as exc:
        logger.debug("Firewall rule enumeration failed: %s", exc)
        return 0

    removed = 0
    for name in names:
        try:
            policy.Rules.Remove(name)
            removed += 1
        except Exception as exc:
            logger.debug("Could not remove firewall block rule %s: %s", name, exc)
    return removed


def _add_rule(policy, spec: Dict[str, object]) -> bool:
    name = str(spec["name"])
    _remove_rule(policy, name)
    try:
        import win32com.client

        rule = win32com.client.Dispatch("HNetCfg.FwRule")
        rule.Name = name
        rule.Description = str(spec.get("description", ""))
        rule.Direction = int(spec.get("direction", NET_FW_RULE_DIR_IN))
        rule.Action = int(spec.get("action", NET_FW_ACTION_ALLOW))
        rule.Enabled = True
        rule.Profiles = NET_FW_PROFILE2_ALL
        rule.RemoteAddresses = str(spec.get("remote_addresses", "LocalSubnet"))
        rule.Protocol = int(spec.get("protocol", NET_FW_IP_PROTOCOL_ANY))
        if spec.get("port") is not None:
            rule.LocalPorts = str(spec["port"])
        if spec.get("program"):
            rule.ApplicationName = str(spec["program"])
        policy.Rules.Add(rule)
        return True
    except Exception as exc:
        logger.warning("Could not add firewall rule %s: %s", name, exc)
        return False


def _policy():
    """Returns the firewall policy COM object or ``None``."""
    try:
        import win32com.client

        return win32com.client.Dispatch("HNetCfg.FwPolicy2")
    except Exception as exc:
        logger.warning("Windows Firewall COM API unavailable: %s", exc)
        return None


def block_remote_ip(ip: str, tag: str) -> bool:
    """Blocks all traffic to/from one intruder address (in + out)."""
    policy = _policy()
    if policy is None:
        return False
    applied = True
    for direction, suffix in ((NET_FW_RULE_DIR_IN, "In"), (NET_FW_RULE_DIR_OUT, "Out")):
        spec = {
            "name": f"Kixou_Block_{suffix}_{tag}",
            "description": f"Blocks Wi-Fi intruder {ip}",
            "direction": direction,
            "action": NET_FW_ACTION_BLOCK,
            "remote_addresses": ip,
            "protocol": NET_FW_IP_PROTOCOL_ANY,
        }
        if not _add_rule(policy, spec):
            applied = False
    return applied


def remove_rule(name: str) -> bool:
    """Removes one named firewall rule; returns True when it was present."""
    policy = _policy()
    if policy is None:
        return False
    try:
        policy.Rules.Remove(name)
        return True
    except Exception:
        return False


def rule_exists(name: str) -> bool:
    """Checks a rule by name (used by diagnostics)."""
    policy = _policy()
    if policy is None:
        return False
    try:
        for rule in policy.Rules:
            try:
                if str(rule.Name or "") == name:
                    return True
            except Exception:
                continue
    except Exception as exc:
        logger.debug("Firewall rule enumeration failed: %s", exc)
    return False


def ensure_rules(python_path: Optional[str] = None) -> bool:
    """Ensures discovery/server rules exist and Public profiles are Private."""
    set_all_public_profiles_private()
    ensure_running("Dnscache")

    policy = _policy()
    if policy is None:
        return False

    removed = _remove_python_block_rules(policy)
    added = 0
    specs = _specs(python_path)
    for spec in specs:
        if _add_rule(policy, spec):
            added += 1

    if removed:
        logger.info("[+] Removed %s Python firewall Block rule(s).", removed)
    if added == len(specs):
        logger.info("[+] Firewall rules verified in-process (%s allow rules).", added)
        return True
    logger.warning("Firewall rules partially applied: %s/%s.", added, len(specs))
    return added > 0


__all__ = ["block_remote_ip", "ensure_rules", "remove_rule", "rule_exists"]
