"""
Kixou Control Center - Wake-on-LAN helpers.

The PC cannot wake itself: when it is fully off (S5), no Kixou process is
running. The magic packet must therefore be sent by an always-on device on the
same LAN (the iPhone, a NAS, a router). This module provides the packet builder
and a sender so the backend can verify/trigger WOL for another machine, while
the iOS app embeds the same logic natively for the "PC éteint" case.
"""

from __future__ import annotations

import logging
import re
import socket
from typing import Optional

logger = logging.getLogger("Kixou.WakeOnLAN")

DEFAULT_WOL_PORT = 9
BROADCAST_ADDRESS = "255.255.255.255"

_MAC_RE = re.compile(r"^[0-9A-Fa-f]{2}([:-]?[0-9A-Fa-f]{2}){5}$")


def normalize_mac(mac: str) -> Optional[str]:
    """Returns ``AA:BB:CC:DD:EE:FF`` or None when the input is not a MAC."""
    value = (mac or "").strip()
    if not _MAC_RE.match(value):
        return None
    digits = re.sub(r"[^0-9A-Fa-f]", "", value).upper()
    return ":".join(digits[i : i + 2] for i in range(0, 12, 2))


def magic_packet(mac: str) -> bytes:
    """Builds the 102-byte Wake-on-LAN magic packet (6xFF + 16x MAC)."""
    normalized = normalize_mac(mac)
    if not normalized:
        raise ValueError(f"Invalid MAC address: {mac!r}")
    mac_bytes = bytes.fromhex(normalized.replace(":", ""))
    return b"\xff" * 6 + mac_bytes * 16


def subnet_broadcast(ip: str, prefix: int = 24) -> str:
    """Returns the directed broadcast of an IPv4 address (default /24)."""
    try:
        parts = [int(part) for part in ip.split(".")]
        if len(parts) != 4 or any(part < 0 or part > 255 for part in parts):
            return BROADCAST_ADDRESS
        prefix = max(1, min(32, int(prefix)))
        mask = (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF
        value = (parts[0] << 24) | (parts[1] << 16) | (parts[2] << 8) | parts[3]
        broadcast = (value & mask) | (~mask & 0xFFFFFFFF)
        return ".".join(str((broadcast >> shift) & 0xFF) for shift in (24, 16, 8, 0))
    except Exception:
        return BROADCAST_ADDRESS


def send_magic_packet(
    mac: str,
    broadcast: str = BROADCAST_ADDRESS,
    port: int = DEFAULT_WOL_PORT,
    repeats: int = 3,
) -> bool:
    """Sends the magic packet on the LAN broadcast address."""
    try:
        payload = magic_packet(mac)
    except ValueError as exc:
        logger.warning("%s", exc)
        return False

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        sock.settimeout(1.5)
        for _ in range(max(1, int(repeats))):
            sock.sendto(payload, (broadcast, int(port)))
            sock.sendto(payload, (BROADCAST_ADDRESS, int(port)))
        logger.info("Wake-on-LAN magic packet sent to %s via %s:%s", mac, broadcast, port)
        return True
    except Exception as exc:
        logger.warning("Wake-on-LAN send failed: %s", exc)
        return False
    finally:
        try:
            sock.close()
        except Exception:
            pass


__all__ = [
    "DEFAULT_WOL_PORT",
    "BROADCAST_ADDRESS",
    "normalize_mac",
    "magic_packet",
    "subnet_broadcast",
    "send_magic_packet",
]
