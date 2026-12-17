"""
Kixou Control Center - Shared FastAPI app, middleware, caches and helpers.

Every route module under ``ui/routers`` imports from here. ``ui/web_dashboard``
re-exports the public names so existing imports (``main.py``, scripts, tests)
keep working unchanged.
"""

from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import threading
import time
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any, Dict, Optional, Tuple

from fastapi import FastAPI, Request, WebSocket
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from fastapi.templating import Jinja2Templates

from core import auth as kixou_auth
from core.alert_hub import alert_hub
from core.automation_engine import automation_engine
from core.boot_manager import BootManager
from core.cpu_optimizer import cpu_optimizer
from core.energy_history import energy_history
from core.gpu_optimizer import gpu_optimizer
from core.https_manager import HTTPS_PORT
from core.lean_runner import lean_runner
from core.network_fortress import network_fortress
from core.night_scheduler import night_scheduler
from core.peripheral_manager import peripheral_manager
from core.power_meter import power_meter
from core.power_target import power_target
from core.qos_limiter import qos_limiter
from core.telemetry_engine import telemetry_engine
from core.thermal_watchdog import thermal_watchdog
from core.wake_on_lan import subnet_broadcast

logger = logging.getLogger("Kixou.WebDashboard")

BASE_DIR = Path(__file__).resolve().parent.parent.parent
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

    # Wall power source: a local plug measurement when one is configured and
    # fresh, the CPU + GPU estimate otherwise.
    meter = power_meter.status()
    snapshot["power_meter"] = {
        "enabled": meter["enabled"],
        "state": meter["state"],
        "watts": meter["watts"],
        "age_seconds": meter["age_seconds"],
    }
    regulator = power_target.status()
    snapshot["power_target"] = {
        "enabled": regulator["enabled"],
        "target_watts": regulator["target_watts"],
        "hysteresis_watts": regulator["hysteresis_watts"],
        "rung": regulator["rung"],
        "reason": regulator["reason"],
        "last_step": regulator["last_step"],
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
            lean_runner.stop()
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
    # A query token is only honoured on the pairing page, handled above. REST
    # clients send X-Kixou-Token; the dashboard sends its cookie. WebSockets
    # have their own handshake check, so ?token= is not needed here either.
    candidate = header_token or request.cookies.get(kixou_auth.COOKIE_NAME)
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
# Shared helpers used by several routers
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
