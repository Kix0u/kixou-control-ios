"""Telemetry WebSocket, health probe, bootstrap and status endpoints."""

from __future__ import annotations

import asyncio
import json
import time

from fastapi import WebSocket, WebSocketDisconnect
from fastapi.responses import JSONResponse

from core import auth as kixou_auth
from core.boot_profile import load as load_boot_profile
from core.cpu_optimizer import cpu_optimizer
from core.gpu_optimizer import gpu_optimizer
from core.network_fortress import network_fortress
from core.night_scheduler import night_scheduler
from core.peripheral_manager import peripheral_manager
from core.push_apns import apns
from core.scenes import scene_store
from core.telemetry_engine import telemetry_engine
from core.thermal_watchdog import thermal_watchdog
from ui.routers.deps import (
    ASSET_VERSION,
    DEFAULT_HOTSPOT_IP,
    _net_ctx,
    _night_status,
    _qos_status,
    _websocket_origin_ok,
    app,
    boot_manager,
    build_snapshot,
    cached_call,
    hub,
)


@app.websocket("/ws")
@app.websocket("/ws/telemetry")
async def websocket_endpoint(websocket: WebSocket):
    candidate = (
        websocket.headers.get(kixou_auth.HEADER_NAME)
        or websocket.cookies.get(kixou_auth.COOKIE_NAME)
        or websocket.query_params.get(kixou_auth.QUERY_NAME)
    )
    if not kixou_auth.matches(candidate):
        client = websocket.client.host if websocket.client else "unknown"
        kixou_auth.register_failure(client)
        # Accept first so the client receives the 4401 close code instead of a
        # generic HTTP 403 handshake failure.
        await websocket.accept()
        await websocket.close(code=4401, reason="auth required")
        return
    client = websocket.client.host if websocket.client else "unknown"
    kixou_auth.clear_failures(client)
    if not _websocket_origin_ok(websocket):
        await websocket.accept()
        await websocket.close(code=4403, reason="origin refused")
        return
    await hub.connect(websocket)
    try:
        while True:
            # Keep the socket open; the client sends "ping" heartbeats and
            # visibility hints so we can stop streaming while it is backgrounded.
            message = await websocket.receive_text()
            if message in ("ping", '{"type":"ping"}'):
                await websocket.send_text('{"type":"pong"}')
                continue
            if message in ("visible", '{"type":"visible"}'):
                hub.set_paused(websocket, False)
                continue
            if message in ("hidden", '{"type":"hidden"}'):
                hub.set_paused(websocket, True)
                continue
            try:
                hint = json.loads(message)
            except (ValueError, TypeError):
                continue
            if isinstance(hint, dict) and hint.get("type") == "visibility":
                hub.set_paused(websocket, not bool(hint.get("visible", True)))
    except WebSocketDisconnect:
        pass
    except Exception:
        pass
    finally:
        hub.disconnect(websocket)


@app.get("/ping")
@app.get("/api/health")
async def health_check():
    """Ultra-light ping used by the dashboard wake-up probe."""
    return JSONResponse(
        content={
            "status": "ok",
            "service": "Kixou Control Center",
            "timestamp": time.time(),
            "profile": cpu_optimizer.current_profile,
            "night_mode": night_scheduler.is_night_mode_active,
            "version": ASSET_VERSION,
        },
        headers={"Cache-Control": "no-store, no-cache, must-revalidate", "Pragma": "no-cache"},
    )


@app.get("/api/telemetry")
async def get_telemetry():
    """HTTP fallback for browsers where the WebSocket cannot connect."""
    return JSONResponse(content=build_snapshot(), headers={"Cache-Control": "no-store"})


@app.get("/api/bootstrap")
async def get_bootstrap():
    """Single compact payload for tab activation (replaces the heavy /api/status)."""
    hs_cfg = await cached_call("hotspot.config", 20.0, network_fortress.get_hotspot_configuration)
    hs_state = await cached_call("hotspot.state", 10.0, network_fortress.get_hotspot_operational_state)
    hus = await cached_call("hotspot.clients", 10.0, network_fortress.get_connected_clients)
    boot_state = await cached_call("boot.state", 10.0, boot_manager.load_state)
    boot_profile = await asyncio.to_thread(load_boot_profile)
    return {
        "profile": cpu_optimizer.current_profile,
        "boot_profile": boot_profile["profile"],
        "peripherals": peripheral_manager.get_status_dict(),
        "gpu_locked": bool(gpu_optimizer.is_locked),
        "secondary_nics_disabled": bool(getattr(network_fortress, "_secondary_nics_disabled", False)),
        "night": _night_status(),
        "watchdog": thermal_watchdog.get_status(),
        "qos": _qos_status(),
        "hotspot": {
            "state": hs_state,
            "ssid": hs_cfg.get("ssid"),
            "band": hs_cfg.get("band_label"),
            "band_code": hs_cfg.get("band_code"),
            "clients": hus,
            "client_count": len(hus),
        },
        "network": dict(_net_ctx),
        "boot": boot_state,
        "scenes": await asyncio.to_thread(scene_store.list),
        "push": apns.status(),
        "version": ASSET_VERSION,
    }


@app.get("/api/status")
async def get_full_status():
    """Kept for compatibility; every slow probe is TTL-cached."""
    hs_cfg = await cached_call("hotspot.config", 20.0, network_fortress.get_hotspot_configuration)
    hus = await cached_call("hotspot.clients", 10.0, network_fortress.get_connected_clients)
    boot_state = await cached_call("boot.state", 10.0, boot_manager.load_state)
    return {
        "telemetry": telemetry_engine.get_latest_telemetry(),
        "profile": cpu_optimizer.current_profile,
        "peripherals": peripheral_manager.get_status_dict(),
        "gpu_locked": bool(gpu_optimizer.is_locked),
        "secondary_nics_disabled": bool(getattr(network_fortress, "_secondary_nics_disabled", False)),
        "night_mode": _night_status(),
        "watchdog": thermal_watchdog.get_status(),
        "qos": _qos_status(),
        "hotspot": {
            "state": await cached_call("hotspot.state", 10.0, network_fortress.get_hotspot_operational_state),
            "ssid": hs_cfg.get("ssid"),
            "band": hs_cfg.get("band_label"),
            "clients": hus,
            "gateway": DEFAULT_HOTSPOT_IP,
        },
        "network": dict(_net_ctx),
        "boot": boot_state,
    }
