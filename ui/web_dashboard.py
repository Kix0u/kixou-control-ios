"""
Kixou Control Center - FastAPI & WebSocket Server for iOS Safari Remote Control
Hosts REST endpoints, WebSocket streaming telemetry, Bbox configurator,
peripheral cutoffs, media remote, Dropzone file bridge, Thermal Watchdog,
Silent Night Mode scheduler, Screen Streamer, App Launcher, Web Terminal,
Wi-Fi Intruder Security, and Kernel QoS Bandwidth Limiter on port 8080.

Performance architecture (v3):
  * One shared WebSocket broadcaster for every connected client (1 snapshot/s).
  * TTL cache around every slow WinRT / PowerShell / ARP / psutil sweep.
  * GZip on text payloads, immutable caching for versioned static assets.
  * Pre-rendered HTML shell with strong ETag -> reloads answer 304 with no body.
  * Every blocking hardware call is pushed to a worker thread.
"""

from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import os
import re
import subprocess
import threading
import time
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import aiofiles
import psutil
from fastapi import FastAPI, File, Request, Response, UploadFile, WebSocket, WebSocketDisconnect
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import FileResponse, HTMLResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from fastapi.templating import Jinja2Templates
from pydantic import BaseModel

from core import auth as kixou_auth
from core.telemetry_engine import telemetry_engine, BASELINE_STOCK_IDLE_WATTS
from core.network_fortress import network_fortress
from core.cpu_optimizer import (
    cpu_optimizer,
    PROFILE_LIGHT_ECO,
    PROFILE_STOCK,
    PROFILE_SUPREME_ECO,
    PROFILE_ULTRA_ECO,
)
from core.gpu_optimizer import gpu_optimizer
from core.peripheral_manager import peripheral_manager
from core.system_shedder import system_shedder
from core.boot_manager import BootManager, MODE_STOCK_RESTORE, MODE_HEADLESS_ECO, MODE_STOCK_HOTSPOT
from core.self_diagnostics import self_diagnostics
from core.file_dropzone import file_dropzone, sanitize_filename
from core.thermal_watchdog import thermal_watchdog
from core.night_scheduler import night_scheduler
from core.screen_streamer import screen_streamer
from core.app_terminal import app_terminal_manager
from core.wifi_security import wifi_security
from core.qos_limiter import qos_limiter
from core.hardware_limits import hardware_limits
from core import config_bundle
from core.automation_engine import automation_engine
from core.energy_history import energy_history
from core.alert_hub import alert_hub
from core.push_apns import apns
from core.scenes import scene_store
from core.wake_on_lan import send_magic_packet, subnet_broadcast, normalize_mac
from core.power_profiles import apply_profile_now
from core.wake_profile import (
    VALID_PROFILES as WAKE_PROFILES,
    load as load_wake_profile,
    save as save_wake_profile,
    clear as clear_wake_profile,
)
from core.boot_profile import (
    VALID_PROFILES as BOOT_PROFILES,
    load as load_boot_profile,
    save as save_boot_profile,
)
from core.https_manager import https_manager, CA_CERT_FILE as HTTPS_CA_FILE, HTTPS_PORT
from core.share_links import (
    build_share_link,
    verify_share_token,
)

logger = logging.getLogger("Kixou.WebDashboard")

BASE_DIR = Path(__file__).resolve().parent.parent
STATIC_DIR = BASE_DIR / "ui" / "static"
TEMPLATES_DIR = BASE_DIR / "ui" / "templates"

STATIC_DIR.mkdir(parents=True, exist_ok=True)
TEMPLATES_DIR.mkdir(parents=True, exist_ok=True)


# -----------------------------------------------------------------------------
# Static asset fingerprint (cache busting for ?v=... URLs)
# -----------------------------------------------------------------------------
def _compute_asset_version() -> str:
    digest = hashlib.md5()
    try:
        for entry in sorted(STATIC_DIR.rglob("*")):
            if entry.is_file():
                stat = entry.stat()
                digest.update(entry.name.encode("utf-8", "ignore"))
                digest.update(str(stat.st_mtime_ns).encode())
                digest.update(str(stat.st_size).encode())
    except Exception:
        pass
    return digest.hexdigest()[:10]


ASSET_VERSION = _compute_asset_version()


# -----------------------------------------------------------------------------
# Server binding config. main.py injects the real --port here so every generated
# link (dashboard, QR codes, roaming probes) honours it instead of hardcoding 8080.
# -----------------------------------------------------------------------------
_server_config: Dict[str, int] = {"port": 8080, "https_port": HTTPS_PORT}


def configure_server(port: int, https_port: Optional[int] = None) -> None:
    """Called by main.py once the CLI port is known."""
    try:
        _server_config["port"] = int(port)
    except (TypeError, ValueError):
        pass
    if https_port:
        try:
            _server_config["https_port"] = int(https_port)
        except (TypeError, ValueError):
            pass


def _server_port() -> int:
    return _server_config["port"]


def _https_port() -> int:
    return _server_config["https_port"]


def _http_url(ip: str) -> str:
    return f"http://{ip}:{_server_port()}"


def _https_url(ip: str) -> str:
    return f"https://{ip}:{_https_port()}"


# -----------------------------------------------------------------------------
# Tiny TTL cache for slow Windows calls
# -----------------------------------------------------------------------------
class TTLCache:
    """Small TTL cache that can also memoize falsy values (None, {}, [])."""

    def __init__(self) -> None:
        self._store: Dict[str, Tuple[float, Any]] = {}
        self._locks: Dict[str, asyncio.Lock] = {}

    def get(self, key: str) -> Any:
        return self.get_or(key, None)

    def get_or(self, key: str, default: Any) -> Any:
        """Like :meth:`get` but lets the caller pick a sentinel for a miss."""
        item = self._store.get(key)
        if item is None:
            return default
        expires_at, value = item
        if expires_at < time.monotonic():
            self._store.pop(key, None)
            return default
        return value

    def set(self, key: str, value: Any, ttl: float) -> Any:
        self._store[key] = (time.monotonic() + max(0.0, ttl), value)
        return value

    def drop(self, *keys: str) -> None:
        if not keys:
            self._store.clear()
            return
        for key in keys:
            self._store.pop(key, None)

    def drop_prefix(self, prefix: str) -> None:
        for key in [k for k in self._store if k.startswith(prefix)]:
            self._store.pop(key, None)

    def lock_for(self, key: str) -> asyncio.Lock:
        """One lock per key so concurrent misses collapse into a single upstream call."""
        lock = self._locks.get(key)
        if lock is None:
            lock = asyncio.Lock()
            self._locks[key] = lock
        return lock


cache = TTLCache()

# Sentinel so cached_call can memoize falsy results such as None or {}.
_MISS = object()


async def cached_call(key: str, ttl: float, fn, *args, **kwargs) -> Any:
    """Runs a blocking collector in a thread, memoized for `ttl` seconds.

    A per-key lock makes this single-flight: when two requests miss together only
    one hits PowerShell / psutil, the other reuses the fresh result. Falsy
    results (None, {}, []) are cached too, unlike the old `is not None` check.
    """
    hit = cache.get_or(key, _MISS)
    if hit is not _MISS:
        return hit
    async with cache.lock_for(key):
        # Re-check: another coroutine may have filled the cache while we waited.
        hit = cache.get_or(key, _MISS)
        if hit is not _MISS:
            return hit
        value = await asyncio.to_thread(fn, *args, **kwargs)
        return cache.set(key, value, ttl)


# -----------------------------------------------------------------------------
# Network context (IP / MAC / category) refreshed in the background
# -----------------------------------------------------------------------------
DEFAULT_HOTSPOT_IP = "192.168.137.1"
_net_ctx: Dict[str, Any] = {
    "lan_ip": "",
    "hotspot_ip": DEFAULT_HOTSPOT_IP,
    "ethernet_mac": "",
    "wol_broadcast": "255.255.255.255",
    "network_category": "Private",
    "network_mode": "LAN_HOTSPOT",
}


_last_category_check = 0.0


def _refresh_net_ctx() -> None:
    global _last_category_check
    try:
        lan_ip = network_fortress.get_true_lan_ip()
    except Exception:
        lan_ip = ""
    try:
        hotspot_ip = network_fortress.get_hotspot_ip() or DEFAULT_HOTSPOT_IP
    except Exception:
        hotspot_ip = DEFAULT_HOTSPOT_IP
    try:
        mac = network_fortress.get_ethernet_mac()
    except Exception:
        mac = ""
    # get_network_category() spawns PowerShell; only refresh it every 5 minutes
    # instead of on every 30 s tick.
    now = time.monotonic()
    if now - _last_category_check >= 300.0:
        _last_category_check = now
        try:
            category = network_fortress.get_network_category()
        except Exception:
            category = _net_ctx.get("network_category", "Private")
    else:
        category = _net_ctx.get("network_category", "Private")
    _net_ctx.update(
        {
            "lan_ip": lan_ip or _net_ctx.get("lan_ip", ""),
            "hotspot_ip": hotspot_ip,
            "ethernet_mac": mac or _net_ctx.get("ethernet_mac", ""),
            "wol_broadcast": subnet_broadcast(lan_ip) if lan_ip else _net_ctx.get("wol_broadcast", "255.255.255.255"),
            "network_category": category or "Private",
            "network_mode": getattr(network_fortress, "_network_mode", "LAN_HOTSPOT"),
        }
    )


async def _net_ctx_loop() -> None:
    while True:
        try:
            await asyncio.to_thread(_refresh_net_ctx)
        except Exception as exc:  # pragma: no cover - defensive
            logger.debug(f"Network context refresh failed: {exc}")
        await asyncio.sleep(30.0)


# -----------------------------------------------------------------------------
# Live snapshot (telemetry + every switch state) shared by WS and /api/telemetry
# -----------------------------------------------------------------------------
def _qos_split() -> Dict[str, Any]:
    """One shared throughput sample per tick (WS + REST must not fight over deltas)."""
    hit = cache.get("qos.split")
    if hit is not None:
        return hit
    try:
        value = qos_limiter.get_bandwidth_split()
    except Exception:
        value = {}
    return cache.set("qos.split", value, 0.9)


def build_snapshot() -> Dict[str, Any]:
    snapshot = telemetry_engine.get_latest_telemetry()

    snapshot["type"] = "telemetry"
    snapshot["profile"] = cpu_optimizer.current_profile
    snapshot["peripherals"] = peripheral_manager.get_status_dict()
    snapshot["gpu_locked"] = bool(gpu_optimizer.is_locked)
    snapshot["secondary_nics_disabled"] = bool(getattr(network_fortress, "_secondary_nics_disabled", False))
    snapshot["night_mode"] = bool(night_scheduler.is_night_mode_active)
    snapshot["watchdog_alert"] = thermal_watchdog._active_alert
    snapshot["watchdog_event_count"] = len(thermal_watchdog.events)
    snapshot["qos_enabled"] = bool(qos_limiter.qos_enabled)

    qos = _qos_split()
    snapshot["qos"] = {
        "enabled": bool(qos.get("qos_enabled", qos_limiter.qos_enabled)),
        "cap": qos.get("cap_preset", "uncapped"),
        "wu_paused": bool(qos.get("wu_paused", False)),
        "hotspot_mbps": qos.get("hotspot_mbps", 0.0),
        "pc_mbps": qos.get("local_pc_mbps", 0.0),
        "total_mbps": qos.get("total_wan_mbps", 0.0),
    }

    snapshot["endpoints"] = dict(_net_ctx)
    snapshot["server"] = {"version": ASSET_VERSION}
    snapshot["automation_enabled"] = bool(automation_engine.config.get("enabled"))
    snapshot["alerts_enabled"] = bool(alert_hub.config.get("enabled"))
    return snapshot


# -----------------------------------------------------------------------------
# Single WebSocket broadcaster for all clients
# -----------------------------------------------------------------------------
class TelemetryHub:
    def __init__(self) -> None:
        self._clients: set[WebSocket] = set()
        self._task: Optional[asyncio.Task] = None
        self._wake = asyncio.Event()
        self._send_lock: Optional[asyncio.Lock] = None
        self._last_payload = ""
        self._last_send_at = 0.0
        # Per-client streaming pause (sent by the page when it goes background).
        self._paused: set[WebSocket] = set()
        self._send_timeout = 4.0
        # Set by _HubRegistry so polling cadence reflects every loop, not just
        # the loop this hub lives on.
        self._registry: Optional["_HubRegistry"] = None

    # -- helpers -------------------------------------------------------------
    @property
    def client_count(self) -> int:
        return len(self._clients)

    def _lock(self) -> asyncio.Lock:
        if self._send_lock is None:
            self._send_lock = asyncio.Lock()
        return self._send_lock

    def _sync_engine(self) -> None:
        try:
            screen_off = bool(getattr(peripheral_manager, "_screen_off", False))
            hard_lock = bool(getattr(peripheral_manager, "_hard_lock_screen_active", False))
            screen_on = not (screen_off or hard_lock)
            total = self._registry.total_clients() if self._registry else self.client_count
            telemetry_engine.set_active_listeners(total, screen_on)
        except Exception:
            pass

    def _ensure_task(self) -> None:
        if self._task is None or self._task.done():
            self._task = asyncio.create_task(self._run(), name="KixouTelemetryBroadcast")

    def set_paused(self, ws: WebSocket, paused: bool) -> None:
        if paused:
            self._paused.add(ws)
        else:
            self._paused.discard(ws)

    @staticmethod
    def _stable_payload(snapshot: Dict[str, Any]) -> Tuple[str, str]:
        """Return (full_payload, dedupe_key).

        The dedupe key drops the constantly-changing timestamp so an idle machine
        stops re-sending an identical frame every second.
        """
        payload = json.dumps(snapshot, separators=(",", ":"), default=str)
        comparable = {k: v for k, v in snapshot.items() if k != "timestamp"}
        dedupe = hashlib.md5(
            json.dumps(comparable, separators=(",", ":"), sort_keys=True, default=str).encode("utf-8")
        ).hexdigest()
        return payload, dedupe

    async def _send_one(self, ws: WebSocket, payload: str) -> bool:
        try:
            await asyncio.wait_for(ws.send_text(payload), timeout=self._send_timeout)
            return True
        except Exception:
            return False

    async def _broadcast_once(self, force: bool = False) -> None:
        if not self._clients:
            return
        async with self._lock():
            targets = [ws for ws in list(self._clients) if ws not in self._paused]
            if not targets:
                return
            try:
                snapshot = await asyncio.to_thread(build_snapshot)
                payload, dedupe = self._stable_payload(snapshot)
            except Exception as exc:
                logger.debug(f"Snapshot build failed: {exc}")
                return
            if not force and dedupe == self._last_payload and (time.monotonic() - self._last_send_at) < 5.0:
                return
            self._last_payload = dedupe
            self._last_send_at = time.monotonic()
            # Concurrent sends: a single slow phone can no longer stall the rest.
            results = await asyncio.gather(
                *(self._send_one(ws, payload) for ws in targets),
                return_exceptions=True,
            )
            dead = [ws for ws, ok in zip(targets, results) if ok is not True]
            for ws in dead:
                self._clients.discard(ws)
                self._paused.discard(ws)
            if dead:
                self._sync_engine()

    async def _run(self) -> None:
        while self._clients:
            try:
                await self._broadcast_once()
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                # A bad tick must never kill the broadcaster for every client.
                logger.debug(f"Telemetry broadcast tick failed: {exc}")
            try:
                await asyncio.wait_for(self._wake.wait(), timeout=1.0)
            except asyncio.TimeoutError:
                pass
            self._wake.clear()

    # -- public API ----------------------------------------------------------
    async def connect(self, ws: WebSocket) -> None:
        await ws.accept()
        self._clients.add(ws)
        self._sync_engine()
        self._ensure_task()
        self._wake.set()

    def disconnect(self, ws: WebSocket) -> None:
        self._clients.discard(ws)
        self._sync_engine()
        self._wake.set()

    async def push_now(self) -> None:
        """Used right after a hardware action to refresh every dashboard."""
        if not self._clients:
            return
        self._ensure_task()
        await self._broadcast_once(force=True)

    async def stop(self) -> None:
        self._clients.clear()
        if self._task and not self._task.done():
            self._task.cancel()
        self._task = None


class _HubRegistry:
    """One :class:`TelemetryHub` per event loop.

    ``main.py`` runs the HTTP and HTTPS servers in two threads, so two event
    loops share this module.  WebSockets, ``asyncio.Lock`` and tasks are
    loop-bound; a single shared hub would raise "attached to a different loop"
    as soon as the HTTPS server pushed an update.  Routing to a per-loop hub
    keeps every broadcaster, lock and task on its own loop.
    """

    def __init__(self) -> None:
        self._hubs: Dict[Any, TelemetryHub] = {}
        self._lock = threading.Lock()

    def _for_loop(self) -> TelemetryHub:
        loop = asyncio.get_running_loop()
        with self._lock:
            hub = self._hubs.get(loop)
            if hub is None:
                hub = TelemetryHub()
                hub._registry = self
                self._hubs[loop] = hub
            return hub

    def total_clients(self) -> int:
        """Connected dashboards across every event loop (HTTP + HTTPS)."""
        with self._lock:
            hubs = list(self._hubs.values())
        return sum(hub.client_count for hub in hubs)

    async def connect(self, ws: WebSocket) -> None:
        await self._for_loop().connect(ws)

    def disconnect(self, ws: WebSocket) -> None:
        self._for_loop().disconnect(ws)

    def set_paused(self, ws: WebSocket, paused: bool) -> None:
        self._for_loop().set_paused(ws, paused)

    async def push_now(self) -> None:
        await self._for_loop().push_now()

    def _sync_engine(self) -> None:
        self._for_loop()._sync_engine()

    async def stop(self) -> None:
        loop = asyncio.get_running_loop()
        with self._lock:
            hub = self._hubs.pop(loop, None)
        if hub is not None:
            await hub.stop()


hub = _HubRegistry()


# -----------------------------------------------------------------------------
# App + middleware
# -----------------------------------------------------------------------------
# main.py starts HTTP and HTTPS uvicorn servers that share this app object, so
# the lifespan runs twice. Start the shared background engines once and stop
# them only when the last server goes away.
_lifespan_refs = 0
_lifespan_lock = threading.Lock()


@asynccontextmanager
async def lifespan(_: FastAPI):
    global _lifespan_refs
    with _lifespan_lock:
        _lifespan_refs += 1
        primary = _lifespan_refs == 1

    net_task: Optional[asyncio.Task] = None
    if primary:
        # First network probe (cheap psutil + one PowerShell call) before accepting load.
        try:
            await asyncio.to_thread(_refresh_net_ctx)
        except Exception:
            pass
        net_task = asyncio.create_task(_net_ctx_loop(), name="KixouNetContext")
        # Optional background engines: safe no-ops until explicitly configured.
        try:
            energy_history.start()
            automation_engine.start()
            alert_hub.start()
        except Exception as exc:
            logger.debug(f"Background engine start: {exc}")
    logger.info(f"[+] Dashboard ready (assets v{ASSET_VERSION}).")
    try:
        yield
    finally:
        if net_task is not None:
            net_task.cancel()
        with _lifespan_lock:
            _lifespan_refs -= 1
            last = _lifespan_refs == 0
        if last:
            energy_history.stop()
            automation_engine.stop()
            alert_hub.stop()
        await hub.stop()


app = FastAPI(
    title="Kixou Control Center",
    description="Ultra-Low-Power Hotspot & Safari Remote Control",
    lifespan=lifespan,
)

# GZip first (outermost) so HTML/CSS/JS/JSON shrink on slow Wi-Fi links.
app.add_middleware(GZipMiddleware, minimum_size=600, compresslevel=6)


# The control API is same-origin only. The single exception is the public
# health probe, which the dashboard uses to detect a roaming PC on another
# LAN/hotspot address; it exposes no state and needs no credentials.
@app.middleware("http")
async def health_cors_middleware(request: Request, call_next):
    response = await call_next(request)
    if request.url.path == "/api/health" and request.method in ("GET", "HEAD"):
        response.headers["Access-Control-Allow-Origin"] = "*"
    return response


app.mount("/static", StaticFiles(directory=str(STATIC_DIR)), name="static")
templates = Jinja2Templates(directory=str(TEMPLATES_DIR))

# The pairing secret lives in auth_token.txt (gitignored); core.auth owns it.
boot_manager = BootManager()


@app.middleware("http")
async def cache_policy_middleware(request: Request, call_next):
    response = await call_next(request)
    path = request.url.path
    if path.startswith("/static/"):
        response.headers["Cache-Control"] = "public, max-age=31536000, immutable"
    elif path.startswith("/api/") or path.startswith("/ws"):
        response.headers["Cache-Control"] = "no-store"
    elif path == "/" or path.endswith(".html"):
        response.headers.setdefault("Cache-Control", "no-cache")
    return response


@app.middleware("http")
async def security_headers_middleware(request: Request, call_next):
    """Defence-in-depth headers for a dashboard that renders device names and logs."""
    response = await call_next(request)
    headers = response.headers
    headers.setdefault("X-Content-Type-Options", "nosniff")
    headers.setdefault("X-Frame-Options", "DENY")
    headers.setdefault("Referrer-Policy", "no-referrer")
    headers.setdefault("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
    headers.setdefault("Cross-Origin-Opener-Policy", "same-origin")
    headers.setdefault(
        "Content-Security-Policy",
        "default-src 'self'; "
        "script-src 'self' 'unsafe-inline'; "
        "style-src 'self' 'unsafe-inline'; "
        "img-src 'self' data: blob:; "
        "connect-src 'self' ws: wss:; "
        "font-src 'self' data:; "
        "object-src 'none'; "
        "base-uri 'self'; "
        "form-action 'self'; "
        "frame-ancestors 'none'",
    )
    if request.url.scheme == "https":
        headers.setdefault("Strict-Transport-Security", "max-age=15552000")
    return response


@app.middleware("http")
async def auth_middleware(request: Request, call_next):
    """Require the shared token on every non-public route."""
    path = request.url.path
    if request.method == "OPTIONS" or kixou_auth.is_public_path(path):
        response = await call_next(request)
        # A ?token=... link pairs the browser once and stores a long-lived cookie.
        query_token = request.query_params.get(kixou_auth.QUERY_NAME)
        if query_token and kixou_auth.matches(query_token) and path in ("/", "/index.html"):
            response.set_cookie(
                kixou_auth.COOKIE_NAME,
                query_token,
                max_age=365 * 24 * 3600,
                httponly=True,
                samesite="lax",
                secure=(request.url.scheme == "https"),
                path="/",
            )
        return response

    client = request.client.host if request.client else "unknown"
    if kixou_auth.is_rate_limited(client):
        return JSONResponse(
            {"error": "Trop de tentatives. Réessaie dans une minute.", "code": "rate_limited"},
            status_code=429,
        )

    header_token = request.headers.get(kixou_auth.HEADER_NAME)
    candidate = (
        header_token or request.cookies.get(kixou_auth.COOKIE_NAME) or request.query_params.get(kixou_auth.QUERY_NAME)
    )
    if not kixou_auth.matches(candidate):
        kixou_auth.register_failure(client)
        return JSONResponse(
            {"error": "Jeton d'accès requis.", "code": "auth_required"},
            status_code=401,
        )

    # The native app and CLI authenticate with a header and are not subject to
    # CSRF. A browser using the cookie must prove the mutation is same-origin.
    if header_token is None and request.method.upper() not in kixou_auth.SAFE_METHODS:
        if not kixou_auth.is_same_origin(
            request.headers.get("origin"),
            request.headers.get("sec-fetch-site"),
            request.url.scheme,
            request.url.netloc,
        ):
            return JSONResponse(
                {"error": "Origine non autorisée.", "code": "bad_origin"},
                status_code=403,
            )

    kixou_auth.clear_failures(client)
    return await call_next(request)


# -----------------------------------------------------------------------------
# Authentication endpoints
# -----------------------------------------------------------------------------
class AuthLoginRequest(BaseModel):
    token: str


@app.get("/api/auth/status")
async def auth_status(request: Request):
    candidate = (
        request.headers.get(kixou_auth.HEADER_NAME)
        or request.cookies.get(kixou_auth.COOKIE_NAME)
        or request.query_params.get(kixou_auth.QUERY_NAME)
    )
    return JSONResponse(
        content={"auth_required": True, "paired": kixou_auth.matches(candidate)},
        headers={"Cache-Control": "no-store"},
    )


@app.post("/api/auth/login")
async def auth_login(payload: AuthLoginRequest, request: Request):
    client = request.client.host if request.client else "unknown"
    if kixou_auth.is_rate_limited(client):
        return JSONResponse(
            {"error": "Trop de tentatives. Réessaie dans une minute.", "code": "rate_limited"},
            status_code=429,
        )
    token = (payload.token or "").strip()
    if not kixou_auth.matches(token):
        kixou_auth.register_failure(client)
        return JSONResponse(
            {"error": "Jeton invalide.", "code": "invalid_token"},
            status_code=401,
        )
    kixou_auth.clear_failures(client)
    response = JSONResponse({"ok": True})
    response.set_cookie(
        kixou_auth.COOKIE_NAME,
        token,
        max_age=365 * 24 * 3600,
        httponly=True,
        samesite="lax",
        secure=(request.url.scheme == "https"),
        path="/",
    )
    return response


@app.post("/api/auth/logout")
async def auth_logout():
    response = JSONResponse({"ok": True})
    response.delete_cookie(kixou_auth.COOKIE_NAME, path="/")
    return response


@app.post("/api/auth/rotate")
async def auth_rotate(request: Request):
    """Issues a fresh shared secret and revokes the previous one.

    The caller is already authenticated (the middleware checked the old token).
    The new token is returned once and never logged, so the client must store
    it immediately; the cookie is refreshed for the web dashboard.
    """
    token = await asyncio.to_thread(kixou_auth.rotate_token)
    response = JSONResponse({"status": "ok", "token": token})
    response.set_cookie(
        kixou_auth.COOKIE_NAME,
        token,
        max_age=365 * 24 * 3600,
        httponly=True,
        samesite="lax",
        secure=(request.url.scheme == "https"),
        path="/",
    )
    return response


# -----------------------------------------------------------------------------
# Request models
# -----------------------------------------------------------------------------
class ProfileRequest(BaseModel):
    profile: str  # SUPREME_ECO, ULTRA_ECO, LIGHT_ECO, STOCK_GAMING


class BrightnessRequest(BaseModel):
    level: int  # 0 to 100


class VolumeRequest(BaseModel):
    level: int  # 0 to 100


class MediaKeyRequest(BaseModel):
    action: str  # playpause, next, prev, volup, voldown, mute


class ToggleRequest(BaseModel):
    enabled: Optional[bool] = None
    enable: Optional[bool] = None

    @property
    def is_enabled(self) -> bool:
        if self.enabled is not None:
            return self.enabled
        if self.enable is not None:
            return self.enable
        return True


class RgbColorRequest(BaseModel):
    color: str  # #RRGGBB


class PowerButtonActionRequest(BaseModel):
    action: str  # nothing, sleep, hibernate, shutdown


class HotspotConfigRequest(BaseModel):
    ssid: str
    passphrase: Optional[str] = None
    band: Optional[str] = "5ghz"  # 5ghz, 2.4ghz, auto


class RebootRequest(BaseModel):
    mode: str  # STOCK_RESTORE, HEADLESS_ECO_HOTSPOT, STOCK_HOTSPOT


class ShutdownRequest(BaseModel):
    timer_seconds: int = 0


class KillProcessRequest(BaseModel):
    pid: int


class ClipboardRequest(BaseModel):
    text: str


class WatchdogConfigRequest(BaseModel):
    enabled: Optional[bool] = None
    warn_cpu_c: Optional[float] = None
    warn_gpu_c: Optional[float] = None
    crit_cpu_c: Optional[float] = None
    crit_gpu_c: Optional[float] = None
    shutdown_cpu_c: Optional[float] = None
    shutdown_gpu_c: Optional[float] = None
    auto_kill_runaway: Optional[bool] = None


class NetworkModeRequest(BaseModel):
    mode: str = "LAN_HOTSPOT"
    force: bool = False


class NetworkCategoryRequest(BaseModel):
    category: str = "Private"


class NightConfigRequest(BaseModel):
    schedule_enabled: Optional[bool] = None
    enabled: Optional[bool] = None
    start_time: Optional[str] = None
    end_time: Optional[str] = None
    restore_mode: Optional[str] = None


class ScreenClickRequest(BaseModel):
    x_pct: float
    y_pct: float
    button: str = "left"
    double: bool = False
    monitor_idx: int = 1


class ScreenKeyRequest(BaseModel):
    action: Optional[str] = None
    key: Optional[str] = None


class ScreenTextRequest(BaseModel):
    text: str


class CustomAppRequest(BaseModel):
    name: str
    launch_path: str
    icon: Optional[str] = "terminal"


class TerminalExecRequest(BaseModel):
    command: str
    shell_type: Optional[str] = "powershell"


class WifiTrustRequest(BaseModel):
    mac: str
    name: Optional[str] = None


class WifiBlockRequest(BaseModel):
    mac: str
    ip: Optional[str] = ""


class QosThrottleRequest(BaseModel):
    preset: Optional[str] = None
    profile: Optional[str] = None


class OpenFileRequest(BaseModel):
    filename: str


class ShareFileRequest(BaseModel):
    filename: str
    ttl_seconds: int = 600


class RenameFileRequest(BaseModel):
    filename: str
    new_name: str


class GpuLimitRequest(BaseModel):
    watts: float


class CpuLimitRequest(BaseModel):
    max_percent: Optional[float] = None
    boost: Optional[bool] = None


class EnergyConfigRequest(BaseModel):
    tariff_eur_kwh: float


class ScreenMoveRequest(BaseModel):
    dx: float
    dy: float


class ScreenScrollRequest(BaseModel):
    amount: float


class ScreenButtonRequest(BaseModel):
    button: str = "left"
    action: str = "click"  # click, down, up


class DisplayModeRequest(BaseModel):
    mode: str  # extend, clone, internal, external


# -----------------------------------------------------------------------------
# WebSocket telemetry endpoints
# -----------------------------------------------------------------------------
def _websocket_origin_ok(websocket: WebSocket) -> bool:
    """Reject a cross-site WebSocket that reuses the dashboard cookie.

    Browsers attach cookies to the WS handshake and SameSite is the only
    protection there; checking ``Origin`` also covers a page served from a
    sibling host. Native clients send no ``Origin`` and stay unaffected.
    """
    origin = websocket.headers.get("origin")
    if not origin:
        return True
    scheme = "https" if websocket.url.scheme in ("wss", "https") else "http"
    return kixou_auth.is_same_origin(origin, None, scheme, websocket.url.netloc)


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


# -----------------------------------------------------------------------------
# Health, bootstrap & telemetry
# -----------------------------------------------------------------------------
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


def _night_status() -> Dict[str, Any]:
    status = night_scheduler.get_status()
    cfg = dict(status.get("config", {}))
    cfg.update(
        {
            "is_night_mode": bool(status.get("is_night_mode_active")),
            "is_night_mode_active": bool(status.get("is_night_mode_active")),
            "manual_override": bool(status.get("manual_override")),
            "schedule_enabled": bool(cfg.get("schedule_enabled", False)),
        }
    )
    return cfg


def _qos_status() -> Dict[str, Any]:
    qos = _qos_split()
    return {
        "qos_enabled": qos.get("qos_enabled", qos_limiter.qos_enabled),
        "active_profile": qos.get("cap_preset", "uncapped"),
        "cap_preset": qos.get("cap_preset", "uncapped"),
        "updates_paused": qos.get("wu_paused", False),
        "wu_paused": qos.get("wu_paused", False),
        "hotspot_mbps": qos.get("hotspot_mbps", 0.0),
        "pc_total_mbps": qos.get("local_pc_mbps", 0.0),
        "total_wan_mbps": qos.get("total_wan_mbps", 0.0),
    }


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


# -----------------------------------------------------------------------------
# Web view (pre-rendered, ETag'd, 304 on reload)
# -----------------------------------------------------------------------------
def _template_context(scheme: str = "http", server_port: Optional[int] = None) -> Dict[str, Any]:
    from core.system_profile import get_system_profile

    profile = get_system_profile()
    return {
        "hostname": "Kixou",
        "cpu_name": profile.get("cpu_name", "CPU"),
        "cpu_cores": profile.get("cpu_cores", 0),
        "cpu_threads": profile.get("cpu_threads", 0),
        "gpu_name": profile.get("gpu_name", "GPU"),
        "wifi_name": profile.get("wifi_name", "Wi-Fi"),
        "wan_name": profile.get("wan_name", "Ethernet"),
        "lan_ip": _net_ctx.get("lan_ip") or "192.168.1.60",
        "hotspot_ip": _net_ctx.get("hotspot_ip") or DEFAULT_HOTSPOT_IP,
        "ethernet_mac": _net_ctx.get("ethernet_mac") or "00:00:00:00:00:00",
        "network_category": _net_ctx.get("network_category") or "Private",
        "network_mode": _net_ctx.get("network_mode") or "LAN_HOTSPOT",
        "asset_version": ASSET_VERSION,
        "scheme": scheme,
        "server_port": int(server_port or _server_config["port"]),
    }


_html_cache: Dict[Tuple[Tuple[str, str], ...], Tuple[str, str]] = {}
_html_template = templates.env.get_template("index.html")


@app.get("/", response_class=HTMLResponse)
@app.get("/index.html", response_class=HTMLResponse)
async def serve_index(request: Request):
    scheme = request.url.scheme or "http"
    port = request.url.port or _server_config["port"]
    context = _template_context(scheme=scheme, server_port=port)
    key = tuple(sorted((k, str(v)) for k, v in context.items()))
    cached = _html_cache.get(key)
    if cached is None:
        html = _html_template.render(**context)
        etag = '"' + hashlib.md5(html.encode("utf-8")).hexdigest()[:20] + '"'
        cached = (html, etag)
        _html_cache.clear()
        _html_cache[key] = cached

    html, etag = cached
    headers = {
        "ETag": etag,
        "Cache-Control": "no-cache, must-revalidate",
        "X-Kixou-Version": ASSET_VERSION,
    }
    client_etag = (request.headers.get("if-none-match") or "").strip()
    if client_etag.startswith("W/"):
        client_etag = client_etag[2:]
    if client_etag and client_etag.strip('"') == etag.strip('"'):
        return Response(status_code=304, headers=headers)
    return HTMLResponse(content=html, headers=headers)


@app.get("/favicon.ico", include_in_schema=False)
async def favicon():
    icon = STATIC_DIR / "icon.png"
    if icon.exists():
        return FileResponse(str(icon), media_type="image/png", headers={"Cache-Control": "public, max-age=86400"})
    return Response(status_code=204)


# -----------------------------------------------------------------------------
# Diagnostics
# -----------------------------------------------------------------------------
@app.post("/api/diagnostics/run")
@app.get("/api/diagnostics/run")
async def run_diagnostics_endpoint():
    report = await cached_call("diagnostics", 5.0, self_diagnostics.run_all)
    return JSONResponse(content=report, headers={"Cache-Control": "no-store"})


# -----------------------------------------------------------------------------
# Master power profiles
# -----------------------------------------------------------------------------
@app.get("/api/network/hotspot/events")
async def get_hotspot_events(limit: int = 50):
    return {"events": network_fortress.get_hotspot_events(limit=limit)}


@app.post("/api/system/emergency-shutdown")
async def emergency_shutdown():
    """Instant forced PC shutdown (0s delay)."""
    subprocess.Popen(["shutdown", "/s", "/f", "/t", "0"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return {"status": "shutting_down"}


@app.get("/api/system/restore-dryrun")
async def restore_dryrun():
    """Checks that emergency_restore scripts, state_backup.json and hotspot services are ready."""
    checks = []
    for fname in ("emergency_restore.bat", "emergency_restore.ps1", "state_backup.json"):
        p = BASE_DIR / fname
        checks.append({"name": fname, "ok": p.exists(), "detail": "Présent" if p.exists() else "Manquant"})

    ps_svc = (
        "Get-Service WlanSvc,icssvc,SharedAccess -ErrorAction SilentlyContinue | "
        'ForEach-Object { "$($_.Name)=$($_.Status)" }'
    )
    try:
        res = await asyncio.to_thread(
            subprocess.run,
            ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_svc],
            capture_output=True,
            text=True,
            timeout=5,
        )
        for line in (res.stdout or "").splitlines():
            if "=" in line:
                svc, st = line.strip().split("=", 1)
                checks.append({"name": f"Service {svc}", "ok": st.lower() == "running", "detail": st})
    except Exception as exc:
        checks.append({"name": "Services Windows", "ok": False, "detail": str(exc)})

    return {"ok": all(c["ok"] for c in checks), "checks": checks}


@app.get("/api/config/export")
async def export_config(include_secrets: bool = True):
    """Downloads the full configuration bundle (v2).

    Unlike the historical v1 export this includes every persistent JSON store:
    scenes, boot/wake profiles, hardware limits, automation rules, alert
    channels, energy tariff, watchdog thresholds, Wi-Fi mode and known devices.
    """
    payload = await asyncio.to_thread(config_bundle.export_bundle, include_secrets)
    return JSONResponse(
        content=payload,
        headers={
            "Content-Disposition": f'attachment; filename="{config_bundle.bundle_filename()}"',
            "Cache-Control": "no-store",
        },
    )


# Expected shape of state_backup.json. Unknown keys are dropped and known keys
# are type-checked so an imported config cannot smuggle junk into the state.
_STATE_SCHEMA: Dict[str, Any] = {
    "boot_mode": str,
    "original_power_scheme_guid": str,
    "eco_power_scheme_guid": (str, type(None)),
    "disabled_pnp_instances": list,
    "disabled_secondary_adapters": list,
    "wake_disabled_devices": list,
    "hard_lock_screen": bool,
    "input_blocked": bool,
    "power_button_locked": bool,
    "chassis_led_off": bool,
    "original_pbutton_action": int,
    "original_sbutton_action": int,
    "original_gpu_clocks": dict,
    "network_mode": str,
    "hotspot_mac_whitelist": list,
    "force_stock_on_boot": (bool, type(None)),
    "last_stock_boot": (int, float, type(None)),
    "last_saved_timestamp": (int, float),
}


# Lists of hardware identifiers that end up inside PowerShell one-liners.
_STRING_LIST_FIELDS = {
    "disabled_pnp_instances",
    "disabled_secondary_adapters",
    "wake_disabled_devices",
    "hotspot_mac_whitelist",
}


def _sanitize_state_backup(state_data: Dict[str, Any]) -> Tuple[Optional[Dict[str, Any]], Optional[str]]:
    """Returns ``(clean_state, error)``.

    Unknown keys are discarded (forward/backward compatibility) while the type of
    every known key is enforced. ``bool`` is rejected where an ``int`` is
    expected because ``isinstance(True, int)`` is true in Python.
    """
    clean: Dict[str, Any] = {}
    for key, value in state_data.items():
        expected = _STATE_SCHEMA.get(key)
        if expected is None:
            continue
        if key in _STRING_LIST_FIELDS:
            strings = config_bundle.clean_string_list(value)
            if strings is None:
                return None, f"Type invalide pour '{key}'"
            clean[key] = strings
            continue
        if isinstance(value, bool) and expected is int:
            return None, f"Type invalide pour '{key}'"
        if not isinstance(value, expected):
            return None, f"Type invalide pour '{key}'"
        clean[key] = value
    if not clean:
        return None, "Aucun champ de configuration reconnu"
    return clean, None


@app.post("/api/config/import/preview")
async def preview_config_import(req: Request):
    """Validates a bundle and lists the files it would change (no write)."""
    if int(req.headers.get("content-length") or 0) > config_bundle.MAX_TOTAL_BYTES * 2:
        return JSONResponse(status_code=413, content={"error": "Sauvegarde trop volumineuse"})
    try:
        payload = await req.json()
    except Exception:
        return JSONResponse(status_code=400, content={"error": "JSON invalide"})
    result = await asyncio.to_thread(config_bundle.preview_bundle, payload, _sanitize_state_backup)
    if not result.get("ok"):
        return JSONResponse(status_code=400, content=result)
    return result


@app.post("/api/config/import")
async def import_config(req: Request):
    """Restores a v1 or v2 configuration bundle after full validation."""
    if int(req.headers.get("content-length") or 0) > config_bundle.MAX_TOTAL_BYTES * 2:
        return JSONResponse(status_code=413, content={"error": "Sauvegarde trop volumineuse"})
    try:
        payload = await req.json()
    except Exception:
        return JSONResponse(status_code=400, content={"error": "JSON invalide"})
    try:
        result = await asyncio.to_thread(config_bundle.apply_bundle, payload, _sanitize_state_backup)
    except config_bundle.BundleError as exc:
        return JSONResponse(status_code=400, content={"error": str(exc)})
    except Exception as exc:
        return JSONResponse(status_code=400, content={"error": str(exc)})
    return result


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


@app.get("/api/energy/savings")
async def get_energy_savings(kwh_price: float = 0.25):
    """Estimates kWh and EUR saved compared to the stock idle baseline."""
    snapshot = telemetry_engine.get_latest_telemetry() or {}
    power = snapshot.get("power", {}) or {}
    try:
        current_w = float(power.get("total_wall_watts", 0.0) or 0.0)
    except (TypeError, ValueError):
        current_w = 0.0
    baseline_w = BASELINE_STOCK_IDLE_WATTS
    saved_w = max(0.0, baseline_w - current_w) if current_w > 0 else 0.0
    saved_kwh_per_day = (saved_w * 24.0) / 1000.0
    saved_eur_per_day = saved_kwh_per_day * max(0.0, kwh_price)
    return {
        "current_w": round(current_w, 1),
        "baseline_w": baseline_w,
        "saved_w": round(saved_w, 1),
        "saved_kwh_day": round(saved_kwh_per_day, 2),
        "saved_eur_day": round(saved_eur_per_day, 2),
        "saved_eur_month": round(saved_eur_per_day * 30.0, 2),
        "cumulative_wh_saved": round(float(power.get("cumulative_wh_saved", 0.0) or 0.0), 2),
        "lifetime_wh_saved": round(float(power.get("lifetime_wh_saved", 0.0) or 0.0), 2),
        "kwh_price": kwh_price,
    }


@app.post("/api/profile")
@app.post("/api/power/profile")
async def set_power_profile(req: ProfileRequest):
    profile = req.profile.upper()
    if profile not in (PROFILE_SUPREME_ECO, PROFILE_ULTRA_ECO, PROFILE_LIGHT_ECO, PROFILE_STOCK):
        return JSONResponse(status_code=400, content={"error": f"Invalid profile: {req.profile}"})

    cpu_optimizer.current_profile = profile
    queue_hardware_action(apply_profile_now, profile)
    # An explicit profile switch supersedes a pending remote-wake request.
    await asyncio.to_thread(clear_wake_profile)
    return {"status": "ok", "profile": profile, "queued": True}


class WakeProfileRequest(BaseModel):
    profile: str


class BootProfileRequest(BaseModel):
    profile: str


@app.get("/api/system/boot-profile")
async def get_boot_profile_endpoint():
    """Profile applied at every Windows boot (persisted on disk)."""
    data = await asyncio.to_thread(load_boot_profile)
    return {"status": "ok", "profile": data["profile"], "options": list(BOOT_PROFILES)}


@app.post("/api/system/boot-profile")
async def set_boot_profile_endpoint(req: BootProfileRequest):
    data = await asyncio.to_thread(save_boot_profile, req.profile)
    if data is None:
        return JSONResponse(status_code=400, content={"error": f"Invalid profile: {req.profile}"})
    return {"status": "ok", "profile": data["profile"], "options": list(BOOT_PROFILES)}


@app.get("/api/system/wake-profile")
async def get_wake_profile_endpoint():
    """Profile applied after the next remote wake-up (persisted on disk)."""
    data = await asyncio.to_thread(load_wake_profile)
    return {"status": "ok", "profile": data["profile"], "options": list(WAKE_PROFILES)}


@app.post("/api/system/wake-profile")
async def set_wake_profile_endpoint(req: WakeProfileRequest):
    data = await asyncio.to_thread(save_wake_profile, req.profile)
    if data is None:
        return JSONResponse(status_code=400, content={"error": f"Invalid profile: {req.profile}"})
    return {"status": "ok", "profile": data["profile"], "options": list(WAKE_PROFILES)}


# -----------------------------------------------------------------------------
# One-tap scenes
# -----------------------------------------------------------------------------
class SceneRequest(BaseModel):
    id: Optional[str] = None
    name: str
    icon: Optional[str] = None
    color: Optional[str] = None
    actions: Optional[Dict[str, Any]] = None


class SceneReorderRequest(BaseModel):
    ids: List[str] = []


class SceneCaptureRequest(BaseModel):
    name: str
    icon: Optional[str] = None
    color: Optional[str] = None


def _capture_scene_actions() -> Dict[str, Any]:
    """Snapshot the current hardware state into scene actions."""
    status = peripheral_manager.get_status_dict()
    return {
        "profile": cpu_optimizer.current_profile,
        "night_mode": bool(night_scheduler.is_night_mode_active),
        "screen_on": not bool(getattr(peripheral_manager, "_screen_off", False)),
        "rgb_blackout": bool(status.get("rgb_blackout")),
        "chassis_led_off": bool(status.get("chassis_led_off")),
        "power_button_lock": bool(status.get("power_button_locked")),
        "audio_mute": bool(status.get("audio_muted")),
        "bluetooth_off": bool(status.get("bluetooth_disabled")),
        "webcam_off": bool(status.get("webcam_disabled")),
        "qos_cap": qos_limiter.current_cap_preset,
        "qos_vip": bool(qos_limiter.qos_enabled),
        "pause_updates": bool(qos_limiter.windows_update_paused),
    }


def _apply_scene_now(scene: Dict[str, Any]) -> None:
    """Runs a scene on the hardware worker thread.

    Order matters: night mode is applied first (it rewrites many peripherals),
    then the explicit profile, then every field the scene actually overrides.
    """
    actions = scene.get("actions") or {}

    night = actions.get("night_mode")
    if night is True and not night_scheduler.is_night_mode_active:
        night_scheduler.activate_night_mode(manual=True)
    elif night is False and night_scheduler.is_night_mode_active:
        night_scheduler.exit_night_mode(manual=True)

    profile = actions.get("profile")
    if profile:
        cpu_optimizer.current_profile = profile
        apply_profile_now(profile)

    if "screen_on" in actions:
        screen_on = bool(actions["screen_on"])
        peripheral_manager._screen_off = not screen_on
        if screen_on:
            peripheral_manager.turn_on_monitors()
        else:
            peripheral_manager.turn_off_monitors()

    if "brightness" in actions:
        peripheral_manager.set_monitor_brightness(int(actions["brightness"]))
    if "volume" in actions:
        peripheral_manager.set_master_volume(int(actions["volume"]))

    peripheral_setters = (
        ("rgb_blackout", peripheral_manager.set_rgb_blackout),
        ("chassis_led_off", peripheral_manager.set_chassis_power_led),
        ("power_button_lock", peripheral_manager.set_power_button_lock),
        ("audio_mute", peripheral_manager.set_audio_muted),
        ("bluetooth_off", peripheral_manager.set_bluetooth_disabled),
        ("webcam_off", peripheral_manager.set_webcam_disabled),
    )
    for key, setter in peripheral_setters:
        if key in actions:
            setter(bool(actions[key]))

    cap = actions.get("qos_cap")
    if cap:
        qos_limiter.current_cap_preset = cap
        qos_limiter.set_background_throttle_cap(cap)
    if "qos_vip" in actions:
        qos_limiter.qos_enabled = bool(actions["qos_vip"])
        qos_limiter.set_qos_hotspot_priority(qos_limiter.qos_enabled)
    if "pause_updates" in actions:
        qos_limiter.windows_update_paused = bool(actions["pause_updates"])
        qos_limiter.set_pause_windows_updates(qos_limiter.windows_update_paused)


@app.get("/api/scenes")
async def get_scenes():
    return {"scenes": await asyncio.to_thread(scene_store.list)}


@app.get("/api/scenes/current")
async def get_current_scene_actions():
    """Snapshot of the live hardware state, shaped like scene actions."""
    return {"actions": await asyncio.to_thread(_capture_scene_actions)}


@app.post("/api/scenes")
async def save_scene(req: SceneRequest):
    payload = req.model_dump(exclude_none=True)
    try:
        scene = await asyncio.to_thread(scene_store.upsert, payload, req.id)
    except ValueError as exc:
        return JSONResponse(status_code=400, content={"error": str(exc)})
    return {
        "status": "ok",
        "scene": scene,
        "scenes": await asyncio.to_thread(scene_store.list),
    }


@app.post("/api/scenes/capture")
async def capture_scene(req: SceneCaptureRequest):
    payload = {
        "name": req.name,
        "icon": req.icon,
        "color": req.color,
        "actions": _capture_scene_actions(),
    }
    try:
        scene = await asyncio.to_thread(scene_store.upsert, payload, None)
    except ValueError as exc:
        return JSONResponse(status_code=400, content={"error": str(exc)})
    return {
        "status": "ok",
        "scene": scene,
        "scenes": await asyncio.to_thread(scene_store.list),
    }


@app.delete("/api/scenes/{scene_id}")
async def delete_scene(scene_id: str):
    removed = await asyncio.to_thread(scene_store.delete, scene_id)
    if not removed:
        return JSONResponse(status_code=404, content={"error": "Scène inconnue."})
    return {"status": "ok", "scenes": await asyncio.to_thread(scene_store.list)}


@app.post("/api/scenes/reorder")
async def reorder_scenes(req: SceneReorderRequest):
    scenes = await asyncio.to_thread(scene_store.reorder, req.ids)
    return {"status": "ok", "scenes": scenes}


@app.post("/api/scenes/{scene_id}/apply")
async def apply_scene(scene_id: str):
    scene = await asyncio.to_thread(scene_store.get, scene_id)
    if scene is None:
        return JSONResponse(status_code=404, content={"error": "Scène inconnue."})
    queue_hardware_action(_apply_scene_now, scene)
    return {"status": "ok", "queued": True, "scene": scene}


# -----------------------------------------------------------------------------
# Display controls
# -----------------------------------------------------------------------------
@app.post("/api/display/power")
async def toggle_display_power(data: dict):
    state = str(data.get("state", "on")).lower()
    if state == "off":
        peripheral_manager._screen_off = True
        queue_hardware_action(peripheral_manager.turn_off_monitors)
    else:
        peripheral_manager._screen_off = False
        queue_hardware_action(peripheral_manager.turn_on_monitors)
    return {"status": "ok", "state": state, "queued": True}


@app.post("/api/display/screen-off")
async def turn_off_screen():
    peripheral_manager._screen_off = True
    queue_hardware_action(peripheral_manager.turn_off_monitors)
    return {"status": "ok", "queued": True}


@app.post("/api/display/screen-on")
async def turn_on_screen():
    peripheral_manager._screen_off = False
    queue_hardware_action(peripheral_manager.turn_on_monitors)
    return {"status": "ok", "queued": True}


@app.post("/api/display/hard-lock")
@app.post("/api/display/hardlock")
async def set_hard_lock_screen(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._hard_lock_screen_active = enabled
    hub._sync_engine()
    queue_hardware_action(peripheral_manager.set_hard_lock_screen, enabled)
    return {"status": "ok", "hard_lock": enabled, "queued": True}


@app.post("/api/display/brightness")
async def set_brightness(req: BrightnessRequest):
    level = max(0, min(100, req.level))
    queue_hardware_action(peripheral_manager.set_monitor_brightness, level)
    return {"status": "ok", "brightness": level, "queued": True}


@app.post("/api/display/refresh-rate")
async def toggle_refresh_rate(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._refresh_rate_60hz = enabled
    queue_hardware_action(peripheral_manager.set_refresh_rate_60hz, enabled)
    return {"status": "ok", "60hz": enabled, "queued": True}


# -----------------------------------------------------------------------------
# Peripheral cutoffs
# -----------------------------------------------------------------------------
@app.post("/api/peripherals/mouse-block")
@app.post("/api/peripherals/mouse_m1")
async def toggle_mouse_block(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._mouse_blocked_mode1 = enabled
    queue_hardware_action(peripheral_manager.set_input_block_mode1, enabled)
    return {"status": "ok", "blocked": enabled, "queued": True}


@app.post("/api/peripherals/keyboard-block")
@app.post("/api/peripherals/keyboard_m1")
async def toggle_keyboard_block(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._keyboard_blocked_mode1 = enabled
    queue_hardware_action(peripheral_manager.set_input_block_mode1, enabled)
    return {"status": "ok", "blocked": enabled, "queued": True}


@app.post("/api/peripherals/mouse-cutoff")
@app.post("/api/peripherals/mouse_m2")
async def toggle_mouse_usb_cutoff(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._mouse_mode2_cut = enabled
    queue_hardware_action(peripheral_manager.set_mouse_usb_cutoff_mode2, enabled)
    return {"status": "ok", "cut": enabled, "queued": True}


@app.post("/api/peripherals/keyboard-cutoff")
@app.post("/api/peripherals/keyboard_m2")
async def toggle_keyboard_usb_cutoff(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._keyboard_mode2_cut = enabled
    queue_hardware_action(peripheral_manager.set_keyboard_usb_cutoff_mode2, enabled)
    return {"status": "ok", "cut": enabled, "queued": True}


@app.post("/api/peripherals/bluetooth")
async def toggle_bluetooth(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._bluetooth_disabled = enabled
    queue_hardware_action(peripheral_manager.set_bluetooth_disabled, enabled)
    return {"status": "ok", "disabled": enabled, "queued": True}


@app.post("/api/peripherals/webcam")
async def toggle_webcam(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._webcam_disabled = enabled
    queue_hardware_action(peripheral_manager.set_webcam_disabled, enabled)
    return {"status": "ok", "disabled": enabled, "queued": True}


@app.post("/api/peripherals/audio-mute")
@app.post("/api/peripherals/audio")
async def toggle_audio(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._audio_muted = enabled
    queue_hardware_action(peripheral_manager.set_audio_muted, enabled)
    return {"status": "ok", "muted": enabled, "queued": True}


@app.post("/api/peripherals/secondary-nics")
async def toggle_secondary_nics(req: ToggleRequest):
    enabled = req.is_enabled
    network_fortress._secondary_nics_disabled = enabled
    queue_hardware_action(network_fortress.set_secondary_nics_disabled, enabled)
    return {"status": "ok", "disabled": enabled, "queued": True}


@app.post("/api/peripherals/rgb-blackout")
@app.post("/api/peripherals/rgb")
async def toggle_rgb_blackout(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._rgb_blackout_active = enabled
    queue_hardware_action(peripheral_manager.set_rgb_blackout, enabled)
    return {"status": "ok", "blackout": enabled, "queued": True}


@app.post("/api/peripherals/rgb-color")
async def set_rgb_color(req: RgbColorRequest):
    applied = await asyncio.to_thread(peripheral_manager.set_rgb_color, req.color)
    if not applied:
        return JSONResponse(status_code=400, content={"error": "Couleur RGB invalide (#RRGGBB)"})
    return {"status": "ok", "color": req.color.lstrip("#").upper(), "queued": True}


@app.post("/api/peripherals/power-button-lock")
@app.post("/api/peripherals/power-button")
async def toggle_power_button_lock(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._power_button_locked = enabled
    queue_hardware_action(peripheral_manager.set_power_button_lock, enabled)
    return {"status": "ok", "power_button_locked": enabled, "queued": True}


@app.post("/api/peripherals/power-button-action")
async def set_power_button_action(req: PowerButtonActionRequest):
    applied = await asyncio.to_thread(peripheral_manager.set_power_button_action, req.action)
    if not applied:
        return JSONResponse(status_code=400, content={"error": "Action de bouton invalide"})
    return {"status": "ok", "power_button_action": req.action.lower()}


@app.post("/api/peripherals/chassis-led")
@app.post("/api/peripherals/power-led")
async def toggle_chassis_led(req: ToggleRequest):
    enabled = req.is_enabled
    peripheral_manager._chassis_led_off = enabled
    queue_hardware_action(peripheral_manager.set_chassis_power_led, enabled)
    return {"status": "ok", "chassis_led_off": enabled, "queued": True}


# -----------------------------------------------------------------------------
# Media & volume
# -----------------------------------------------------------------------------
@app.post("/api/media/volume")
async def set_volume(req: VolumeRequest):
    level = max(0, min(100, req.level))
    queue_hardware_action(peripheral_manager.set_master_volume, level)
    return {"status": "ok", "level": level, "queued": True}


@app.post("/api/media/key")
async def send_media_command(req: MediaKeyRequest):
    action = req.action.strip().lower()
    queue_hardware_action(peripheral_manager.send_media_key, action)
    return {"status": "ok", "action": action, "queued": True}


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
# File Dropzone & Clipboard bridge
# -----------------------------------------------------------------------------
def _dropzone_files() -> List[Dict[str, Any]]:
    files = file_dropzone.list_files()
    for entry in files:
        entry.setdefault("filename", entry.get("name", ""))
        entry.setdefault("name", entry.get("filename", ""))
        entry.setdefault("modified", entry.get("formatted_time", ""))
    return files


@app.get("/api/dropzone/guard")
async def get_dropzone_guard():
    return await asyncio.to_thread(file_dropzone.get_disk_guard_status)


@app.get("/api/dropzone/list")
@app.get("/api/dropzone/files")
async def list_dropzone_files():
    files, guard = await asyncio.gather(
        asyncio.to_thread(_dropzone_files),
        asyncio.to_thread(file_dropzone.get_disk_guard_status),
    )
    return {"files": files, "guard": guard}


@app.post("/api/dropzone/upload")
async def upload_dropzone_file(file: UploadFile = File(...)):
    """Streaming chunked upload (1 MiB buffers) with size and free-space guards."""
    guard = await asyncio.to_thread(file_dropzone.get_disk_guard_status)
    if not guard.get("can_upload", True):
        return JSONResponse(
            status_code=507,
            content={"error": "Espace disque insuffisant sur Kixou (seuil de sécurité < 5 Go)."},
        )

    safe_name = sanitize_filename(file.filename or "upload.bin")
    if not safe_name:
        return JSONResponse(status_code=400, content={"error": "Nom de fichier invalide."})
    target_path = file_dropzone.target_dir / safe_name
    max_bytes = getattr(file_dropzone, "MAX_UPLOAD_BYTES", 8 * 1024**3)
    written = 0
    try:
        async with aiofiles.open(target_path, "wb") as out_file:
            while chunk := await file.read(1024 * 1024):
                written += len(chunk)
                if written > max_bytes:
                    await out_file.close()
                    target_path.unlink(missing_ok=True)
                    return JSONResponse(
                        status_code=413,
                        content={"error": f"Fichier trop volumineux (max {max_bytes // (1024**3)} Go)."},
                    )
                await out_file.write(chunk)
        logger.info(f"[+] Dropzone uploaded file: {safe_name}")
        return {"status": "ok", "filename": safe_name, "size": target_path.stat().st_size}
    except Exception as exc:
        logger.error(f"Upload error: {exc}")
        try:
            target_path.unlink(missing_ok=True)
        except OSError:
            pass
        return JSONResponse(status_code=500, content={"error": str(exc)})


@app.get("/api/dropzone/download/{filename}")
async def download_dropzone_file(filename: str):
    file_path = await asyncio.to_thread(file_dropzone.get_file_path, filename)
    if not file_path:
        return JSONResponse(status_code=404, content={"error": "Fichier introuvable"})
    return FileResponse(
        path=str(file_path),
        filename=file_path.name,
        media_type="application/octet-stream",
        headers={"Content-Disposition": f'attachment; filename="{file_path.name}"'},
    )


@app.post("/api/dropzone/share")
async def share_dropzone_file(req: ShareFileRequest):
    """Creates a short-lived signed link that works without the access token."""
    file_path = await asyncio.to_thread(file_dropzone.get_file_path, req.filename)
    if not file_path:
        return JSONResponse(status_code=404, content={"error": "Fichier introuvable"})
    link = build_share_link(file_path.name, req.ttl_seconds)
    return {
        "status": "ok",
        "filename": file_path.name,
        "path": f"/d/{link['token']}",
        "expires_at": link["expires_at"],
        "expires_in": link["expires_in"],
        "size": file_path.stat().st_size,
    }


@app.get("/d/{token}")
async def download_shared_file(token: str):
    """Public download of a file shared through a signed link."""
    verified = verify_share_token(token)
    if not verified:
        return JSONResponse(status_code=404, content={"error": "Lien invalide"})
    filename, expires_at = verified
    if expires_at < time.time():
        return JSONResponse(status_code=410, content={"error": "Lien expiré"})
    file_path = await asyncio.to_thread(file_dropzone.get_file_path, filename)
    if not file_path:
        return JSONResponse(status_code=404, content={"error": "Fichier introuvable"})
    return FileResponse(
        path=str(file_path),
        filename=file_path.name,
        media_type="application/octet-stream",
        headers={"Cache-Control": "no-store"},
    )


@app.post("/api/dropzone/delete/{filename}")
@app.delete("/api/dropzone/file/{filename}")
async def delete_dropzone_file(filename: str):
    success = await asyncio.to_thread(file_dropzone.delete_file, filename)
    return {"status": "ok" if success else "error"}


@app.post("/api/dropzone/rename")
async def rename_dropzone_file(req: RenameFileRequest):
    new_name = await asyncio.to_thread(file_dropzone.rename_file, req.filename, req.new_name)
    if not new_name:
        return JSONResponse(status_code=400, content={"error": "Renommage impossible"})
    return {"status": "ok", "filename": new_name}


@app.post("/api/dropzone/open-folder")
@app.post("/api/dropzone/open_folder")
async def open_dropzone_folder():
    success = await asyncio.to_thread(file_dropzone.open_folder_on_pc)
    return {"status": "ok" if success else "error"}


@app.post("/api/dropzone/execute/{filename}")
@app.post("/api/dropzone/open-file/{filename}")
async def execute_dropzone_file(filename: str):
    success = await asyncio.to_thread(file_dropzone.execute_file_on_pc, filename)
    return {"status": "ok" if success else "error"}


@app.post("/api/dropzone/open_file")
@app.post("/api/dropzone/open-file")
async def execute_dropzone_file_body(req: OpenFileRequest):
    success = await asyncio.to_thread(file_dropzone.execute_file_on_pc, req.filename)
    return {"status": "ok" if success else "error"}


@app.get("/api/clipboard")
async def get_clipboard():
    text = await asyncio.to_thread(file_dropzone.get_clipboard_text)
    return {"text": text}


@app.post("/api/clipboard")
async def set_clipboard(req: ClipboardRequest):
    success = await asyncio.to_thread(file_dropzone.set_clipboard_text, req.text)
    return {"status": "ok" if success else "error"}


# -----------------------------------------------------------------------------
# Thermal Watchdog
# -----------------------------------------------------------------------------
@app.get("/api/watchdog/status")
async def get_watchdog_status():
    return await asyncio.to_thread(thermal_watchdog.get_status)


@app.post("/api/watchdog/config")
@app.post("/api/watchdog/thresholds")
async def update_watchdog_config(req: WatchdogConfigRequest):
    updates = {k: v for k, v in req.model_dump().items() if v is not None}
    if updates:
        await asyncio.to_thread(thermal_watchdog.save_config, updates)
    return {"status": "ok", "config": thermal_watchdog.config}


@app.post("/api/watchdog/clear-log")
@app.post("/api/watchdog/clear_events")
async def clear_watchdog_log():
    await asyncio.to_thread(thermal_watchdog.clear_events)
    return {"status": "ok"}


# -----------------------------------------------------------------------------
# Silent Night Mode
# -----------------------------------------------------------------------------
@app.get("/api/night/status")
async def get_night_status():
    return await asyncio.to_thread(_night_status)


@app.post("/api/night/toggle")
async def toggle_night_mode(req: ToggleRequest):
    enabled = req.is_enabled
    night_scheduler.is_night_mode_active = enabled
    if enabled:
        queue_hardware_action(night_scheduler.activate_night_mode, manual=True)
    else:
        queue_hardware_action(night_scheduler.exit_night_mode, manual=True)
    return {"status": "ok", "night_mode": enabled, "queued": True}


@app.post("/api/night/config")
@app.post("/api/night/schedule")
async def update_night_config(req: NightConfigRequest):
    data = req.model_dump(exclude_none=True)
    if "enabled" in data:
        data["schedule_enabled"] = data.pop("enabled")
    await asyncio.to_thread(night_scheduler.update_config, data)
    return {"status": "ok", "config": night_scheduler.config}


# -----------------------------------------------------------------------------
# Screen streamer & remote input
# -----------------------------------------------------------------------------
def _quality_preset(value: str) -> str:
    value = (value or "medium").strip().lower()
    if value in ("low", "medium", "high"):
        return value
    try:
        number = int(value)
    except ValueError:
        return "medium"
    if number <= 45:
        return "low"
    if number <= 72:
        return "medium"
    return "high"


@app.get("/api/screen/monitors")
async def get_screen_monitors():
    monitors = await cached_call("screen.monitors", 30.0, screen_streamer.get_monitors_info)
    return {"monitors": monitors}


@app.get("/api/screen/frame")
async def get_screen_frame(monitor: int = 1, quality: str = "medium", peek: bool = False):
    """Captures on demand: zero idle overhead when the tab is closed."""
    frame_bytes, mime = await asyncio.to_thread(
        screen_streamer.capture_frame,
        monitor_idx=monitor,
        quality_preset=_quality_preset(quality),
        wake_and_peek=peek,
    )
    return Response(
        content=frame_bytes,
        media_type=mime,
        headers={"Cache-Control": "no-store, no-cache, must-revalidate"},
    )


@app.post("/api/screen/peek")
async def peek_screen():
    await asyncio.to_thread(
        screen_streamer.capture_frame,
        monitor_idx=1,
        quality_preset="low",
        wake_and_peek=True,
    )
    return {"status": "ok"}


@app.websocket("/ws/screen")
async def screen_stream_endpoint(websocket: WebSocket):
    """Pushes JPEG frames over one socket so the iPhone gets a live view.

    The client sends JSON hints (``fps``, ``quality``, ``monitor``, ``paused``)
    and receives raw JPEG bytes.  Frames are captured in a worker thread and
    paced to the requested FPS so a slow capture never floods the hotspot.
    """
    candidate = (
        websocket.headers.get(kixou_auth.HEADER_NAME)
        or websocket.cookies.get(kixou_auth.COOKIE_NAME)
        or websocket.query_params.get(kixou_auth.QUERY_NAME)
    )
    if not kixou_auth.matches(candidate):
        client = websocket.client.host if websocket.client else "unknown"
        kixou_auth.register_failure(client)
        await websocket.accept()
        await websocket.close(code=4401, reason="auth required")
        return
    client = websocket.client.host if websocket.client else "unknown"
    kixou_auth.clear_failures(client)
    if not _websocket_origin_ok(websocket):
        await websocket.accept()
        await websocket.close(code=4403, reason="origin refused")
        return

    try:
        fps = max(1, min(15, int(websocket.query_params.get("fps", "8"))))
    except (TypeError, ValueError):
        fps = 8
    state: Dict[str, Any] = {
        "fps": fps,
        "quality": _quality_preset(websocket.query_params.get("quality", "medium")),
        "monitor": 1,
        "paused": False,
        "closed": False,
    }
    try:
        state["monitor"] = max(0, int(websocket.query_params.get("monitor", "1")))
    except (TypeError, ValueError):
        pass

    await websocket.accept()

    async def _reader() -> None:
        try:
            while True:
                raw = await websocket.receive_text()
                try:
                    hint = json.loads(raw)
                except (ValueError, TypeError):
                    hint = None
                if not isinstance(hint, dict):
                    continue
                if hint.get("type") == "ping":
                    await websocket.send_text('{"type":"pong"}')
                    continue
                if "fps" in hint:
                    try:
                        state["fps"] = max(1, min(15, int(hint["fps"])))
                    except (TypeError, ValueError):
                        pass
                if "quality" in hint:
                    state["quality"] = _quality_preset(str(hint["quality"]))
                if "monitor" in hint:
                    try:
                        state["monitor"] = max(0, int(hint["monitor"]))
                    except (TypeError, ValueError):
                        pass
                if "paused" in hint:
                    state["paused"] = bool(hint["paused"])
        except Exception:
            pass
        finally:
            state["closed"] = True

    reader = asyncio.create_task(_reader())
    try:
        await websocket.send_json(
            {
                "type": "ready",
                "fps": state["fps"],
                "quality": state["quality"],
                "monitor": state["monitor"],
            }
        )
        while not state["closed"]:
            if state["paused"]:
                await asyncio.sleep(0.15)
                continue
            started = time.perf_counter()
            try:
                frame_bytes, _mime = await asyncio.to_thread(
                    screen_streamer.capture_frame,
                    monitor_idx=int(state["monitor"]),
                    quality_preset=str(state["quality"]),
                    wake_and_peek=False,
                )
            except Exception as exc:
                # A transient capture error (locked session, monitor hot-plug,
                # mss hiccup) must not tear down the whole socket: keep it open
                # and retry on the next tick so the client recovers on its own.
                logger.debug(f"Screen frame capture failed: {exc}")
                await asyncio.sleep(0.5)
                continue
            if not frame_bytes:
                await asyncio.sleep(0.2)
                continue
            await websocket.send_bytes(frame_bytes)
            budget = 1.0 / max(1, int(state["fps"]))
            elapsed = time.perf_counter() - started
            if elapsed < budget:
                await asyncio.sleep(budget - elapsed)
    except (WebSocketDisconnect, RuntimeError):
        pass
    except Exception as exc:
        logger.debug(f"Screen stream ended: {exc}")
    finally:
        reader.cancel()
        try:
            await reader
        except (asyncio.CancelledError, Exception):
            pass
        try:
            await websocket.close()
        except Exception:
            pass


@app.post("/api/screen/click")
async def remote_screen_click(req: ScreenClickRequest):
    success = await asyncio.to_thread(
        screen_streamer.click_at,
        x_pct=req.x_pct,
        y_pct=req.y_pct,
        button=req.button,
        double=req.double,
        monitor_idx=req.monitor_idx,
    )
    return {"status": "ok" if success else "error"}


@app.post("/api/screen/key")
async def remote_screen_key(req: ScreenKeyRequest):
    action = req.action or req.key or ""
    success = await asyncio.to_thread(screen_streamer.send_key_shortcut, action)
    return {"status": "ok" if success else "error", "action": action}


@app.post("/api/screen/text")
@app.post("/api/screen/type")
async def remote_screen_text(req: ScreenTextRequest):
    success = await asyncio.to_thread(screen_streamer.send_text_string, req.text)
    return {"status": "ok" if success else "error"}


# -----------------------------------------------------------------------------
# Application launcher & terminal
# -----------------------------------------------------------------------------
@app.get("/api/apps/list")
async def get_apps_list():
    apps = await cached_call("apps.list", 1.5, app_terminal_manager.get_all_apps_status)
    return {"apps": apps}


@app.post("/api/apps/launch/{app_id}")
async def launch_application(app_id: str):
    success = await asyncio.to_thread(app_terminal_manager.launch_app, app_id)
    cache.drop("apps.list")
    return {"status": "ok" if success else "error"}


@app.post("/api/apps/close/{app_id}")
@app.post("/api/apps/kill/{app_id}")
async def close_application(app_id: str):
    success = await asyncio.to_thread(app_terminal_manager.close_app, app_id)
    cache.drop("apps.list")
    return {"status": "ok" if success else "error"}


@app.post("/api/apps/custom/add")
@app.post("/api/apps/custom")
async def add_custom_app(req: CustomAppRequest):
    entry = await asyncio.to_thread(
        app_terminal_manager.add_custom_app, req.name, req.launch_path, req.icon or "terminal"
    )
    cache.drop("apps.list")
    return {"status": "ok", "app": entry}


@app.post("/api/apps/custom/delete/{app_id}")
@app.delete("/api/apps/custom/{app_id}")
async def delete_custom_app(app_id: str):
    success = await asyncio.to_thread(app_terminal_manager.delete_custom_app, app_id)
    cache.drop("apps.list")
    return {"status": "ok" if success else "error"}


@app.post("/api/terminal/exec")
async def execute_terminal_command(req: TerminalExecRequest):
    return await asyncio.to_thread(app_terminal_manager.execute_terminal_command, req.command, req.shell_type)


@app.post("/api/terminal/kill")
async def kill_terminal_command():
    success = await asyncio.to_thread(app_terminal_manager.kill_running_command)
    return {"status": "ok" if success else "error"}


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


# -----------------------------------------------------------------------------
# Power, boot & session
# -----------------------------------------------------------------------------
@app.post("/api/system/reboot")
async def trigger_reboot(req: RebootRequest):
    if req.mode not in (MODE_STOCK_RESTORE, MODE_HEADLESS_ECO, MODE_STOCK_HOTSPOT):
        return JSONResponse(status_code=400, content={"error": f"Invalid reboot mode: {req.mode}"})
    asyncio.create_task(_async_reboot(req.mode))
    return {"status": "ok", "message": f"Reboot initiated in mode: {req.mode}"}


async def _async_reboot(mode: str):
    await asyncio.sleep(1.0)
    await asyncio.to_thread(boot_manager.reboot_pc, mode)


@app.post("/api/system/shutdown")
async def trigger_shutdown(req: ShutdownRequest):
    await asyncio.to_thread(boot_manager.shutdown_pc, req.timer_seconds)
    return {"status": "ok", "timer_seconds": req.timer_seconds}


@app.post("/api/system/shutdown-cancel")
@app.post("/api/system/shutdown/cancel")
async def cancel_shutdown():
    await asyncio.to_thread(boot_manager.cancel_shutdown)
    return {"status": "ok"}


@app.post("/api/system/sleep")
async def trigger_sleep():
    asyncio.create_task(_async_sleep())
    return {"status": "ok"}


async def _async_sleep():
    await asyncio.sleep(1.0)
    await asyncio.to_thread(boot_manager.sleep_pc)


@app.post("/api/system/hibernate")
async def trigger_hibernate():
    asyncio.create_task(_async_hibernate())
    return {"status": "ok"}


async def _async_hibernate():
    await asyncio.sleep(1.0)
    await asyncio.to_thread(boot_manager.hibernate_pc)


@app.post("/api/system/lock")
async def trigger_lock():
    await asyncio.to_thread(boot_manager.lock_session)
    return {"status": "ok"}


# -----------------------------------------------------------------------------
# Process manager
# -----------------------------------------------------------------------------
def _get_top_processes(limit: int = 25) -> List[Dict[str, Any]]:
    procs: List[Dict[str, Any]] = []
    for proc in psutil.process_iter(["pid", "name", "status"]):
        try:
            info = proc.info
            with proc.oneshot():
                cpu_percent = proc.cpu_percent(interval=None)
                memory_mb = round(proc.memory_info().rss / (1024 * 1024), 1)
            procs.append(
                {
                    "pid": info.get("pid"),
                    "name": info.get("name") or "unknown",
                    "cpu_percent": round(cpu_percent, 1),
                    "memory_mb": memory_mb,
                    "status": info.get("status", "running"),
                }
            )
        except (psutil.NoSuchProcess, psutil.AccessDenied, psutil.ZombieProcess):
            continue
    procs.sort(key=lambda item: (item["cpu_percent"], item["memory_mb"]), reverse=True)
    return procs[:limit]


@app.get("/api/processes")
@app.get("/api/processes/top")
async def get_processes():
    procs = await cached_call("processes.top", 2.0, _get_top_processes)
    return {"processes": procs}


@app.post("/api/processes/kill")
async def kill_process(req: KillProcessRequest):
    try:
        proc = psutil.Process(req.pid)
        await asyncio.to_thread(proc.terminate)
        cache.drop("processes.top", "apps.list")
        return {"status": "ok", "pid": req.pid}
    except Exception as exc:
        return JSONResponse(status_code=500, content={"error": str(exc)})


@app.post("/api/processes/shed-bloat")
@app.post("/api/processes/shed")
async def shed_bloat():
    result = await asyncio.to_thread(system_shedder.shed_services_and_bloat)
    cache.drop("processes.top")
    return result


@app.post("/api/processes/restore-bloat")
@app.post("/api/processes/restore")
async def restore_bloat():
    result = await asyncio.to_thread(system_shedder.restore_services_and_bloat)
    cache.drop("processes.top")
    return result


# -----------------------------------------------------------------------------
# Hardware action queue: run slow work off-loop, then refresh every dashboard
# -----------------------------------------------------------------------------
def queue_hardware_action(action_fn, *args, **kwargs) -> None:
    """Runs a slow hardware task in a worker thread, then pushes a state sync."""
    automation_engine.note_manual_action()

    async def _worker():
        try:
            await asyncio.to_thread(action_fn, *args, **kwargs)
        except Exception as exc:
            logger.error(f"Hardware background worker error: {exc}")
        try:
            await hub.push_now()
        except Exception:
            pass

    try:
        asyncio.get_running_loop().create_task(_worker())
    except RuntimeError:
        # No loop (unit tests / CLI import): run synchronously.
        try:
            action_fn(*args, **kwargs)
        except Exception as exc:
            logger.error(f"Hardware action error: {exc}")


# -----------------------------------------------------------------------------
# Automation rules
# -----------------------------------------------------------------------------
class AutomationRulesRequest(BaseModel):
    enabled: Optional[bool] = None
    return_wake: Optional[bool] = None
    idle: Optional[Dict[str, Any]] = None
    empty_hotspot: Optional[Dict[str, Any]] = None


@app.get("/api/automation/rules")
async def get_automation_rules():
    return JSONResponse(content=automation_engine.get_rules(), headers={"Cache-Control": "no-store"})


@app.post("/api/automation/rules")
async def update_automation_rules(req: AutomationRulesRequest):
    updates = {key: value for key, value in req.model_dump(exclude_none=True).items()}
    rules = automation_engine.update_rules(updates)
    await hub.push_now()
    return rules


# -----------------------------------------------------------------------------
# Fine-grained hardware limits
# -----------------------------------------------------------------------------
@app.get("/api/limits")
async def get_hardware_limits():
    status = await cached_call("limits.status", 3.0, hardware_limits.get_status)
    return JSONResponse(content=status, headers={"Cache-Control": "no-store"})


@app.post("/api/limits/gpu")
async def set_gpu_limit(req: GpuLimitRequest):
    result = await asyncio.to_thread(hardware_limits.set_gpu_power_limit, req.watts)
    cache.drop("limits.status")
    await hub.push_now()
    return result


@app.post("/api/limits/cpu")
async def set_cpu_limit(req: CpuLimitRequest):
    result: Dict[str, Any] = {}
    if req.max_percent is not None:
        result["cpu"] = await asyncio.to_thread(hardware_limits.set_cpu_max_percent, req.max_percent)
    if req.boost is not None:
        result["boost"] = await asyncio.to_thread(hardware_limits.set_cpu_boost, req.boost)
    cache.drop("limits.status")
    await hub.push_now()
    return result or {"status": "noop"}


@app.post("/api/limits/reset")
async def reset_hardware_limits():
    result = await asyncio.to_thread(hardware_limits.reset_limits)
    cache.drop("limits.status")
    await hub.push_now()
    return result


# -----------------------------------------------------------------------------
# Energy history & cost
# -----------------------------------------------------------------------------
@app.get("/api/energy/summary")
async def get_energy_summary(days: int = 1):
    summary = await cached_call(f"energy.{days}", 20.0, energy_history.summary, days)
    return JSONResponse(
        content={**summary, "config": energy_history.get_config()}, headers={"Cache-Control": "no-store"}
    )


@app.get("/api/energy/config")
async def get_energy_config():
    return energy_history.get_config()


@app.post("/api/energy/config")
async def set_energy_config(req: EnergyConfigRequest):
    config = energy_history.set_config({"tariff_eur_kwh": req.tariff_eur_kwh})
    cache.drop("energy.1")
    cache.drop("energy.7")
    return config


@app.get("/api/energy/export.csv")
async def export_energy_csv(days: int = 7):
    csv_text = await asyncio.to_thread(energy_history.export_csv, days)
    filename = f"kixou-energy-{time.strftime('%Y%m%d-%H%M')}.csv"
    return Response(
        content=csv_text.encode("utf-8"),
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )


# -----------------------------------------------------------------------------
# Alerts (Telegram / Discord / ntfy / Web Push)
# -----------------------------------------------------------------------------
class AlertsConfigRequest(BaseModel):
    enabled: Optional[bool] = None
    telegram_token: Optional[str] = None
    telegram_chat: Optional[str] = None
    discord_webhook: Optional[str] = None
    ntfy_topic: Optional[str] = None
    ntfy_server: Optional[str] = None
    events: Optional[Dict[str, bool]] = None


class PushSubscribeRequest(BaseModel):
    subscription: Dict[str, Any]


class PushUnsubscribeRequest(BaseModel):
    endpoint: str


@app.get("/api/alerts/config")
async def get_alerts_config():
    config = alert_hub.get_config()
    # Never echo full secrets back to the UI.
    for key in ("telegram_token", "discord_webhook"):
        if config.get(key):
            config[key] = "••••" + str(config[key])[-6:]
    config["push"] = alert_hub.push_status()
    return JSONResponse(content=config, headers={"Cache-Control": "no-store"})


@app.post("/api/alerts/config")
async def set_alerts_config(req: AlertsConfigRequest):
    updates = {key: value for key, value in req.model_dump(exclude_none=True).items()}
    # Ignore masked secrets coming back from the UI.
    for key in ("telegram_token", "discord_webhook"):
        if isinstance(updates.get(key), str) and updates[key].startswith("••••"):
            updates.pop(key, None)
    config = alert_hub.update_config(updates)
    for key in ("telegram_token", "discord_webhook"):
        if config.get(key):
            config[key] = "••••" + str(config[key])[-6:]
    return config


@app.post("/api/alerts/test")
async def test_alerts():
    return await asyncio.to_thread(alert_hub.test)


@app.get("/api/alerts/push/status")
async def push_status():
    return alert_hub.push_status()


@app.post("/api/alerts/push/subscribe")
async def push_subscribe(req: PushSubscribeRequest):
    return alert_hub.subscribe(req.subscription)


@app.post("/api/alerts/push/unsubscribe")
async def push_unsubscribe(req: PushUnsubscribeRequest):
    return alert_hub.unsubscribe(req.endpoint)


# -----------------------------------------------------------------------------
# Native iOS push (APNs)
# -----------------------------------------------------------------------------
class ApnsRegisterRequest(BaseModel):
    token: str
    environment: Optional[str] = None
    platform: Optional[str] = "ios"


class ApnsUnregisterRequest(BaseModel):
    token: str


@app.get("/api/push/apns/status")
async def apns_status():
    return apns.status()


@app.post("/api/push/apns/register")
async def apns_register(req: ApnsRegisterRequest):
    try:
        result = await asyncio.to_thread(apns.register, req.token, req.environment, req.platform or "ios")
    except ValueError as exc:
        return JSONResponse(status_code=400, content={"error": str(exc)})
    return result


@app.post("/api/push/apns/unregister")
async def apns_unregister(req: ApnsUnregisterRequest):
    return await asyncio.to_thread(apns.unregister, req.token)


@app.post("/api/push/apns/test")
async def apns_test():
    result = await asyncio.to_thread(
        apns.send_alert,
        "Kixou · Test iOS",
        "Les notifications natives sont opérationnelles.",
        "/",
        "test",
    )
    return result


# -----------------------------------------------------------------------------
# Local HTTPS (service worker, PWA install, Web Push on iOS)
# -----------------------------------------------------------------------------
@app.get("/api/https/status")
async def https_status():
    lan_ip = _net_ctx.get("lan_ip") or ""
    hotspot_ip = _net_ctx.get("hotspot_ip") or ""
    return await asyncio.to_thread(https_manager.status, lan_ip, hotspot_ip)


@app.post("/api/https/generate")
async def https_generate():
    lan_ip = _net_ctx.get("lan_ip") or ""
    hotspot_ip = _net_ctx.get("hotspot_ip") or ""
    return await asyncio.to_thread(https_manager.generate, lan_ip, hotspot_ip)


@app.get("/api/https/ca")
async def https_download_ca():
    if not HTTPS_CA_FILE.exists():
        return JSONResponse(status_code=404, content={"error": "Certificat absent"})
    return FileResponse(
        str(HTTPS_CA_FILE),
        media_type="application/x-x509-ca-cert",
        filename="kixou-ca.crt",
        headers={"Cache-Control": "no-store"},
    )


@app.get("/sw.js", include_in_schema=False)
async def service_worker():
    sw = STATIC_DIR / "sw.js"
    if not sw.exists():
        return Response(status_code=204)
    source = await asyncio.to_thread(sw.read_text, encoding="utf-8")
    # Tie the SW cache name to the asset fingerprint so a deploy invalidates it.
    version = f"kixou-{ASSET_VERSION}"
    source = re.sub(r'const VERSION = "[^"]*";', f'const VERSION = "{version}";', source, count=1)
    return Response(
        content=source,
        media_type="application/javascript",
        headers={
            "Cache-Control": "no-cache",
            "Service-Worker-Allowed": "/",
        },
    )


@app.get("/manifest.json", include_in_schema=False)
async def manifest_json():
    manifest = STATIC_DIR / "manifest.json"
    if not manifest.exists():
        return Response(status_code=204)
    return FileResponse(
        str(manifest), media_type="application/manifest+json", headers={"Cache-Control": "public, max-age=3600"}
    )


# -----------------------------------------------------------------------------
# Trackpad & multi-monitor
# -----------------------------------------------------------------------------
@app.post("/api/screen/move")
async def screen_move(req: ScreenMoveRequest):
    ok = await asyncio.to_thread(screen_streamer.move_relative, req.dx, req.dy)
    return {"status": "ok" if ok else "error"}


@app.post("/api/screen/scroll")
async def screen_scroll(req: ScreenScrollRequest):
    ok = await asyncio.to_thread(screen_streamer.scroll, req.amount)
    return {"status": "ok" if ok else "error"}


@app.post("/api/screen/button")
async def screen_button(req: ScreenButtonRequest):
    action = (req.action or "click").lower()
    if action == "click":
        ok = await asyncio.to_thread(screen_streamer.click_current, req.button)
    else:
        ok = await asyncio.to_thread(screen_streamer.mouse_button, req.button, action == "down")
    return {"status": "ok" if ok else "error"}


@app.post("/api/screen/display")
async def screen_display_mode(req: DisplayModeRequest):
    ok = await asyncio.to_thread(screen_streamer.set_display_mode, req.mode)
    return {"status": "ok" if ok else "error", "mode": req.mode}
