"""Hotspot, Bbox configurator, LAN, Wi-Fi security and QoS endpoints."""

from __future__ import annotations

import asyncio
import os
import re
import subprocess
from typing import Any, Dict, Optional

from fastapi import Request, Response
from fastapi.responses import JSONResponse

from core.network_fortress import network_fortress
from core.qos_limiter import qos_limiter
from core.wake_on_lan import normalize_mac, send_magic_packet
from core.wifi_security import wifi_security
from ui.routers.deps import (
    DEFAULT_HOTSPOT_IP,
    _net_ctx,
    _qos_status,
    _server_config,
    app,
    boot_manager,
    cache,
    cached_call,
    queue_hardware_action,
)
from ui.routers.models import (
    HotspotConfigRequest,
    NetworkCategoryRequest,
    NetworkModeRequest,
    QosThrottleRequest,
    ToggleRequest,
    WifiBlockRequest,
    WifiTrustRequest,
)


@app.get("/api/network/hotspot/events")
async def get_hotspot_events(limit: int = 50):
    return {"events": network_fortress.get_hotspot_events(limit=limit)}


@app.get("/api/network/ping")
async def network_ping(target: str = "1.1.1.1"):
    """Measures round-trip latency in ms to a target IP/hostname."""
    if not re.match(r"^[a-zA-Z0-9.\-]{1,64}$", target):
        return JSONResponse(status_code=400, content={"error": "Cible invalide"})
    try:
        res = await asyncio.to_thread(
            subprocess.run, ["ping", "-n", "1", "-w", "1000", target], capture_output=True, text=True, timeout=3
        )
        m = re.search(r"[=<]\s*(\d+)\s*ms", res.stdout or "", re.IGNORECASE)
        if res.returncode == 0 and m:
            return {"target": target, "ok": True, "latency_ms": int(m.group(1))}
        return {"target": target, "ok": False, "latency_ms": None}
    except Exception as exc:
        return {"target": target, "ok": False, "latency_ms": None, "error": str(exc)}


@app.get("/api/network/speedtest")
async def network_speedtest_download(bytes: int = 4_000_000):
    """Returns an incompressible payload so the iOS app can measure the LAN link."""
    size = max(64_000, min(int(bytes), 32_000_000))
    payload = await asyncio.to_thread(os.urandom, size)
    return Response(
        content=payload,
        media_type="application/octet-stream",
        headers={"Cache-Control": "no-store"},
    )


@app.post("/api/network/speedtest")
async def network_speedtest_upload(request: Request):
    """Consumes a client upload so the app can measure the uplink throughput."""
    declared = int(request.headers.get("content-length") or 0)
    if declared > 32_000_000:
        return JSONResponse(status_code=413, content={"error": "Payload trop volumineux"})
    data = await request.body()
    return {"status": "ok", "bytes": len(data)}


@app.get("/api/network/hotspot/whitelist")
async def get_hotspot_whitelist():
    state = boot_manager.load_state()
    wl = [m.lower() for m in state.get("hotspot_mac_whitelist", []) if isinstance(m, str)]
    clients = await asyncio.to_thread(network_fortress.get_connected_clients)
    unknown = [c for c in clients if wl and (c.get("mac", "").lower() not in wl)]
    return {"whitelist": wl, "clients": clients, "unknown_clients": unknown}


@app.post("/api/network/hotspot/whitelist")
async def set_hotspot_whitelist(req: Request):
    body = await req.json()
    macs = [str(m).strip().lower() for m in body.get("whitelist", []) if str(m).strip()]
    state = boot_manager.load_state()
    state["hotspot_mac_whitelist"] = macs
    boot_manager.save_state(state)
    return {"status": "ok", "whitelist": macs}


# -----------------------------------------------------------------------------
# Hotspot, Bbox configurator & network
# -----------------------------------------------------------------------------
@app.get("/api/hotspot/info")
async def get_hotspot_info():
    cfg = await cached_call("hotspot.config", 20.0, network_fortress.get_hotspot_configuration)
    state = await cached_call("hotspot.state", 10.0, network_fortress.get_hotspot_operational_state)
    clients = await cached_call("hotspot.clients", 10.0, network_fortress.get_connected_clients)
    return {
        "status": state,
        "ssid": cfg.get("ssid"),
        "band": cfg.get("band_label"),
        "band_code": cfg.get("band_code"),
        "clients": clients,
        "client_count": len(clients),
    }


def _wifi_qr_payload(ssid: str, passphrase: str) -> str:
    """Builds the standard ``WIFI:`` QR payload, escaping reserved characters."""

    def esc(value: str) -> str:
        return "".join("\\" + ch if ch in '\\;,:"' else ch for ch in value)

    if passphrase:
        return f"WIFI:T:WPA;S:{esc(ssid)};P:{esc(passphrase)};;"
    return f"WIFI:T:nopass;S:{esc(ssid)};;"


def _usable_hotspot_passphrase(value: str) -> str:
    """WinRT returns a masked placeholder (``••••••••``) when it cannot read the key."""
    cleaned = value.replace("\x00", "").strip()
    if len(cleaned) < 8 or set(cleaned) <= {"•", "*", " "}:
        return ""
    return cleaned


@app.get("/api/hotspot/share")
async def get_hotspot_share():
    """SSID + passphrase + Wi-Fi QR payload, generated on demand (never polled)."""
    cfg = await cached_call("hotspot.config", 20.0, network_fortress.get_hotspot_configuration)
    ssid = str(cfg.get("ssid") or "").replace("\x00", "").strip() or "Bbox-XXXXXXXX"
    passphrase = _usable_hotspot_passphrase(str(cfg.get("passphrase") or ""))
    return {
        "available": bool(passphrase),
        "reason": "" if passphrase else "Mot de passe indisponible : configure le hotspot dans l'app.",
        "ssid": ssid,
        "passphrase": passphrase,
        "security": "WPA" if passphrase else "nopass",
        "band": cfg.get("band_label"),
        "payload": _wifi_qr_payload(ssid, passphrase) if passphrase else None,
    }


@app.post("/api/hotspot/start")
async def start_hotspot():
    success = await asyncio.to_thread(network_fortress.start_hotspot)
    cache.drop_prefix("hotspot")
    return {"status": "ok" if success else "error"}


@app.post("/api/hotspot/stop")
async def stop_hotspot():
    success = await asyncio.to_thread(network_fortress.stop_hotspot)
    cache.drop_prefix("hotspot")
    return {"status": "ok" if success else "error"}


@app.post("/api/hotspot/restart")
async def restart_hotspot():
    success = await asyncio.to_thread(network_fortress.restart_hotspot)
    cache.drop_prefix("hotspot")
    return {"status": "ok" if success else "error"}


@app.post("/api/hotspot/config")
async def configure_hotspot(req: HotspotConfigRequest):
    success = await asyncio.to_thread(
        network_fortress.set_hotspot_configuration,
        ssid=req.ssid,
        passphrase=req.passphrase,
        band=req.band,
    )
    cache.drop_prefix("hotspot")
    return {"status": "ok" if success else "error", "ssid": req.ssid, "band": req.band}


@app.post("/api/hotspot/generate-bbox")
async def generate_bbox_hotspot(req: Optional[HotspotConfigRequest] = None):
    passphrase = req.passphrase if req else None
    band = req.band if req and req.band else "5ghz"
    result = await asyncio.to_thread(network_fortress.apply_bbox_ssid, passphrase=passphrase, band=band)
    cache.drop_prefix("hotspot")
    return result


@app.post("/api/hotspot/auto-start")
async def toggle_hotspot_autostart(req: ToggleRequest):
    enabled = req.is_enabled
    await asyncio.to_thread(network_fortress.set_auto_start, enabled)
    return {"status": "ok", "auto_start": enabled}


@app.get("/api/network/endpoints")
async def get_network_endpoints(request: Request):
    ctx = dict(_net_ctx)
    lan_ip = ctx.get("lan_ip") or "192.168.1.60"
    hotspot_ip = ctx.get("hotspot_ip") or DEFAULT_HOTSPOT_IP
    scheme = request.url.scheme or "http"
    port = request.url.port or _server_config["port"]
    return {
        "status": "ok",
        "lan_ip": lan_ip,
        "hotspot_ip": hotspot_ip,
        "lan_url": f"{scheme}://{lan_ip}:{port}",
        "hotspot_url": f"{scheme}://{hotspot_ip}:{port}",
        "mdns_url": f"{scheme}://kixou.local:{port}",
        "port": port,
        "scheme": scheme,
        "mac": ctx.get("ethernet_mac", ""),
        "wol_broadcast": ctx.get("wol_broadcast") or "255.255.255.255",
        "wol_ready": bool(normalize_mac(ctx.get("ethernet_mac", ""))),
        "category": ctx.get("network_category", "Private"),
        "mode": ctx.get("network_mode", "LAN_HOTSPOT"),
    }


@app.post("/api/network/mode")
async def set_network_mode_endpoint(req: NetworkModeRequest, request: Request):
    lan_ip = _net_ctx.get("lan_ip") or "192.168.1.60"
    client_ip = request.client.host if request.client else ""
    scheme = request.url.scheme or "http"
    port = request.url.port or _server_config["port"]
    lan_url = f"{scheme}://{lan_ip}:{port}"

    # Safety guard: never silently cut the link the phone is currently using.
    if "ONLY" in req.mode.upper() and not req.force and client_ip.startswith("192.168.137."):
        return JSONResponse(
            status_code=400,
            content={
                "status": "warning",
                "code": "CONNECTED_VIA_HOTSPOT",
                "client_ip": client_ip,
                "lan_ip": lan_ip,
                "lan_url": lan_url,
                "message": (
                    f"Vous êtes connecté via le Hotspot Wi-Fi ({client_ip}). "
                    f"Basculez d'abord votre iPhone sur le Wi-Fi Bbox et ouvrez "
                    f"{lan_url} avant de couper le Wi-Fi du PC."
                ),
            },
        )

    success = await asyncio.to_thread(network_fortress.set_network_mode, req.mode)
    _net_ctx["network_mode"] = getattr(network_fortress, "_network_mode", req.mode)
    cache.drop_prefix("hotspot")
    return {
        "status": "ok" if success else "error",
        "mode": _net_ctx["network_mode"],
        "lan_url": lan_url,
    }


@app.post("/api/network/category")
async def set_network_category_endpoint(req: NetworkCategoryRequest):
    success = await asyncio.to_thread(network_fortress.set_network_category, req.category)
    if success:
        _net_ctx["network_category"] = req.category
    return {"status": "ok" if success else "error", "category": _net_ctx.get("network_category")}


@app.post("/api/network/wol")
async def enable_wol_endpoint():
    success = await asyncio.to_thread(network_fortress.enable_wake_on_lan)
    return {"status": "ok" if success else "error", "mac": _net_ctx.get("ethernet_mac", "")}


@app.post("/api/network/wol/wake")
async def wake_network_device(request: Request):
    """Sends a real magic packet (the sender must be another powered-on device).

    Kept for scripts/diagnostics: the PC itself cannot answer while it is off,
    so the iOS app sends its own packet directly on the LAN.
    """
    body: Dict[str, Any] = {}
    try:
        payload = await request.json()
        if isinstance(payload, dict):
            body = payload
    except Exception:
        body = {}
    mac = str(body.get("mac") or _net_ctx.get("ethernet_mac") or "")
    broadcast = str(body.get("broadcast") or _net_ctx.get("wol_broadcast") or "255.255.255.255")
    if not normalize_mac(mac):
        return JSONResponse(status_code=400, content={"error": "Adresse MAC invalide", "mac": mac})
    sent = await asyncio.to_thread(send_magic_packet, mac, broadcast)
    return {
        "status": "ok" if sent else "error",
        "mac": normalize_mac(mac),
        "broadcast": broadcast,
        "message": "Paquet magique envoyé sur le réseau local." if sent else "Envoi impossible.",
    }


# -----------------------------------------------------------------------------
# Wi-Fi intruder security
# -----------------------------------------------------------------------------
@app.get("/api/wifi/security")
async def get_wifi_security_overview():
    overview = await cached_call("wifi.overview", 3.0, wifi_security.get_security_overview)
    return overview


@app.post("/api/wifi/scan")
async def scan_wifi_security():
    clients = await asyncio.to_thread(wifi_security.scan_hotspot_clients)
    cache.drop("wifi.overview", "hotspot.clients")
    return {"status": "ok", "clients": clients, "client_count": len(clients)}


@app.post("/api/wifi/trust")
async def trust_wifi_device(req: WifiTrustRequest):
    success = await asyncio.to_thread(wifi_security.trust_device, req.mac, req.name)
    cache.drop("wifi.overview")
    return {"status": "ok" if success else "error"}


@app.post("/api/wifi/block")
async def block_wifi_device(req: WifiBlockRequest, request: Request):
    client_ip = request.client.host if request.client else None
    success = await asyncio.to_thread(wifi_security.block_device, req.mac, req.ip or "", client_ip)
    cache.drop("wifi.overview")
    return {"status": "ok" if success else "error"}


@app.post("/api/wifi/unblock")
async def unblock_wifi_device(req: WifiTrustRequest):
    success = await asyncio.to_thread(wifi_security.unblock_device, req.mac)
    cache.drop("wifi.overview")
    return {"status": "ok" if success else "error"}


@app.post("/api/wifi/strict-mode")
@app.post("/api/wifi/whitelist")
async def toggle_wifi_strict_mode(req: ToggleRequest):
    enabled = req.is_enabled
    wifi_security.strict_whitelist_mode = enabled
    queue_hardware_action(wifi_security.set_strict_whitelist_mode, enabled)
    cache.drop("wifi.overview")
    return {"status": "ok", "strict_mode": enabled, "queued": True}


# -----------------------------------------------------------------------------
# Kernel QoS limiter
# -----------------------------------------------------------------------------
@app.get("/api/qos/status")
async def get_qos_status():
    return await asyncio.to_thread(_qos_status)


@app.post("/api/qos/vip")
async def toggle_qos_vip(req: ToggleRequest):
    enabled = req.is_enabled
    qos_limiter.qos_enabled = enabled
    queue_hardware_action(qos_limiter.set_qos_hotspot_priority, enabled)
    return {"status": "ok", "qos_vip": enabled, "queued": True}


@app.post("/api/qos/throttle")
@app.post("/api/qos/game_throttling")
async def set_qos_throttle(req: QosThrottleRequest):
    cap = (req.preset or req.profile or "uncapped").lower()
    qos_limiter.current_cap_preset = cap
    queue_hardware_action(qos_limiter.set_background_throttle_cap, cap)
    return {"status": "ok", "preset": cap, "queued": True}


@app.post("/api/qos/pause-updates")
async def toggle_pause_updates(req: ToggleRequest):
    enabled = req.is_enabled
    qos_limiter.windows_update_paused = enabled
    queue_hardware_action(qos_limiter.set_pause_windows_updates, enabled)
    return {"status": "ok", "paused": enabled, "queued": True}
