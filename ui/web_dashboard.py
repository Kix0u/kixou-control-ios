"""
Kixou Control Center - FastAPI & WebSocket server entry point.

The routes live in ``ui/routers`` (auth, telemetry, web, power, network, files,
screen, system, config). This module keeps the historical import surface:
``app``, ``configure_server`` and the helpers used by ``main.py``, the scripts
and the tests.
"""

from __future__ import annotations

from core import auth as kixou_auth  # noqa: F401
from core.file_dropzone import file_dropzone  # noqa: F401
from core.telemetry_engine import BASELINE_STOCK_IDLE_WATTS, telemetry_engine  # noqa: F401
from ui.routers import (  # noqa: F401
    auth,
    config,
    files,
    insights,
    lean,
    network,
    power,
    screen,
    system,
    telemetry,
    tweaks,
    web,
)
from ui.routers.config import _sanitize_state_backup, get_energy_savings  # noqa: F401
from ui.routers.deps import (  # noqa: F401
    ASSET_VERSION,
    BASE_DIR,
    DEFAULT_HOTSPOT_IP,
    STATIC_DIR,
    TEMPLATES_DIR,
    _http_url,
    _https_port,
    _https_url,
    _net_ctx,
    _night_status,
    _qos_status,
    _server_config,
    _server_port,
    _websocket_origin_ok,
    app,
    boot_manager,
    build_snapshot,
    cache,
    cached_call,
    configure_server,
    hub,
    queue_hardware_action,
    templates,
)
from ui.routers.files import _dropzone_files  # noqa: F401
from ui.routers.network import _usable_hotspot_passphrase, _wifi_qr_payload  # noqa: F401
from ui.routers.power import _apply_scene_now, _capture_scene_actions  # noqa: F401
from ui.routers.screen import _quality_preset  # noqa: F401
from ui.routers.system import _async_hibernate, _async_reboot, _async_sleep, _get_top_processes  # noqa: F401
from ui.routers.web import _template_context  # noqa: F401
