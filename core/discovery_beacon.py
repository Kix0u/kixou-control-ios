"""
Kixou Control Center - LAN discovery beacon.

Bonjour/mDNS is filtered by many home routers (multicast snooping, AP
isolation, VPN adapters) which is why the iPhone sometimes only found the PC
on its own hotspot. This module adds a dead-simple UDP beacon on port 5354:

* every few seconds the PC broadcasts ``KIXOU1 {"service":"kixou",...}`` to
  the directed broadcast address of each active interface ;
* the iPhone can also send ``KIXOU?`` and gets an immediate unicast answer.

The payload is plain JSON after a fixed prefix so both ends stay trivial and
testable. Broadcasting is best effort: any socket error is ignored.
"""

from __future__ import annotations

import json
import logging
import socket
import threading
import time
from typing import Dict, List, Optional

logger = logging.getLogger("Kixou.DiscoveryBeacon")

BEACON_PORT = 5354
BEACON_PREFIX = "KIXOU1 "
PROBE_MESSAGE = b"KIXOU?"
BEACON_INTERVAL = 3.0
SERVICE_NAME = "kixou"

# Adapters whose broadcast domain is useless (VPN tunnels, virtual switches):
# sending there either fails or leaks the beacon outside the home LAN.
_VIRTUAL_HINTS = (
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


def beacon_payload(port: int, name: str = "Kixou Control Center", version: str = "") -> bytes:
    """Builds the datagram the PC broadcasts (and answers probes with)."""
    body: Dict[str, object] = {"service": SERVICE_NAME, "name": name, "port": int(port)}
    if version:
        body["version"] = version
    return (BEACON_PREFIX + json.dumps(body, separators=(",", ":"))).encode("utf-8")


def parse_beacon(data: bytes) -> Optional[Dict[str, object]]:
    """Parses a beacon datagram, returning ``None`` for anything else.

    Used by the iOS client too (same contract) and by the unit tests.
    """
    if not data:
        return None
    try:
        text = data.decode("utf-8", "ignore").strip()
    except Exception:
        return None
    if not text.startswith(BEACON_PREFIX):
        return None
    try:
        body = json.loads(text[len(BEACON_PREFIX) :])
    except (ValueError, TypeError):
        return None
    if not isinstance(body, dict):
        return None
    if str(body.get("service", "")).lower() != SERVICE_NAME:
        return None
    try:
        port = int(body.get("port", 0))
    except (TypeError, ValueError):
        return None
    if not 1 <= port <= 65535:
        return None
    name = body.get("name")
    return {
        "service": SERVICE_NAME,
        "port": port,
        "name": str(name) if name else "Kixou Control Center",
    }


def broadcast_targets() -> List[str]:
    """Global broadcast plus the directed broadcast of every active IPv4 NIC."""
    targets = {"255.255.255.255"}
    try:
        import psutil

        stats = psutil.net_if_stats()
        for iface_name, if_addrs in psutil.net_if_addrs().items():
            lowered = iface_name.lower()
            if any(hint in lowered for hint in _VIRTUAL_HINTS):
                continue
            st = stats.get(iface_name)
            if st is not None and not st.isup:
                continue
            for addr in if_addrs:
                if addr.family != socket.AF_INET or not addr.netmask:
                    continue
                if addr.address.startswith("127.") or addr.address.startswith("169.254."):
                    continue
                try:
                    ip = int.from_bytes(socket.inet_aton(addr.address), "big")
                    mask = int.from_bytes(socket.inet_aton(addr.netmask), "big")
                    broadcast = ip | (~mask & 0xFFFFFFFF)
                    targets.add(socket.inet_ntoa(broadcast.to_bytes(4, "big")))
                except OSError:
                    continue
    except Exception as exc:  # psutil missing or interface vanished
        logger.debug(f"Broadcast target discovery error: {exc}")
    return sorted(targets)


class DiscoveryBeacon:
    """Background UDP beacon: broadcast our presence and answer probes."""

    def __init__(self, port: int = 8080, beacon_port: int = BEACON_PORT):
        self.port = int(port)
        self.beacon_port = int(beacon_port)
        self._thread: Optional[threading.Thread] = None
        self._stop = threading.Event()
        self._sock: Optional[socket.socket] = None

    # -- lifecycle ---------------------------------------------------------

    def start(self) -> None:
        if self._thread is not None and self._thread.is_alive():
            return
        self._stop.clear()
        self._thread = threading.Thread(target=self._run, name="KixouDiscoveryBeacon", daemon=True)
        self._thread.start()
        logger.info(f"[+] UDP discovery beacon on port {self.beacon_port} (server {self.port})")

    def stop(self) -> None:
        self._stop.set()
        sock = self._sock
        if sock is not None:
            try:
                sock.close()
            except OSError:
                pass
        thread = self._thread
        if thread is not None:
            thread.join(timeout=2.0)
        self._thread = None
        self._sock = None

    def refresh(self) -> None:
        """No-op: targets are recomputed on every broadcast tick."""

    # -- internals ---------------------------------------------------------

    def _payload(self) -> bytes:
        return beacon_payload(self.port)

    def _run(self) -> None:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self._sock = sock
        listening = False
        try:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
            try:
                sock.bind(("", self.beacon_port))
                listening = True
            except OSError as exc:
                logger.debug(f"Beacon bind failed on {self.beacon_port}: {exc}")
            sock.settimeout(1.0)

            last_broadcast = 0.0
            while not self._stop.is_set():
                now = time.monotonic()
                if now - last_broadcast >= BEACON_INTERVAL:
                    last_broadcast = now
                    payload = self._payload()
                    for target in broadcast_targets():
                        try:
                            sock.sendto(payload, (target, self.beacon_port))
                        except OSError:
                            continue
                if not listening:
                    time.sleep(0.5)
                    continue
                try:
                    data, address = sock.recvfrom(2048)
                except socket.timeout:
                    continue
                except OSError:
                    if self._stop.is_set():
                        break
                    time.sleep(0.2)
                    continue
                if PROBE_MESSAGE in data:
                    try:
                        sock.sendto(self._payload(), address)
                    except OSError:
                        continue
        except Exception as exc:
            logger.debug(f"Discovery beacon stopped: {exc}")
        finally:
            try:
                sock.close()
            except OSError:
                pass
            self._sock = None


discovery_beacon = DiscoveryBeacon()
