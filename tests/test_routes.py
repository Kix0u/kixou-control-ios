"""Contract tests for the FastAPI app.

These import the real dashboard, which pulls in Windows-only modules, so the
whole module is skipped on non-Windows CI runners. Locally (or on a Windows
runner) it guards the route <-> client contract that the ``/api/power/profile``
regression broke.
"""

from __future__ import annotations

import asyncio

import pytest

pytest.importorskip("ui.web_dashboard", reason="Windows-only backend dependencies")

from ui.web_dashboard import app  # noqa: E402


def _route(path: str, method: str):
    for route in app.routes:
        if getattr(route, "path", "") == path and method in getattr(route, "methods", set()):
            return route
    return None


def test_power_profile_route_targets_the_real_handler():
    route = _route("/api/power/profile", "POST")
    assert route is not None
    assert route.endpoint.__name__ == "set_power_profile"


def test_profile_alias_still_exists():
    route = _route("/api/profile", "POST")
    assert route is not None
    assert route.endpoint.__name__ == "set_power_profile"


def test_hotspot_events_is_get_only():
    route = _route("/api/network/hotspot/events", "GET")
    assert route is not None
    assert route.endpoint.__name__ == "get_hotspot_events"
    # The POST decorator used to be (wrongly) stacked on this handler.
    assert _route("/api/network/hotspot/events", "POST") is None


def test_scene_routes_target_the_real_handlers():
    assert _route("/api/scenes", "GET").endpoint.__name__ == "get_scenes"
    assert _route("/api/scenes/current", "GET").endpoint.__name__ == "get_current_scene_actions"
    assert _route("/api/scenes", "POST").endpoint.__name__ == "save_scene"
    assert _route("/api/scenes/capture", "POST").endpoint.__name__ == "capture_scene"
    assert _route("/api/scenes/{scene_id}", "DELETE").endpoint.__name__ == "delete_scene"
    assert _route("/api/scenes/{scene_id}/apply", "POST").endpoint.__name__ == "apply_scene"


def test_apns_routes_target_the_real_handlers():
    assert _route("/api/push/apns/status", "GET").endpoint.__name__ == "apns_status"
    assert _route("/api/push/apns/register", "POST").endpoint.__name__ == "apns_register"
    assert _route("/api/push/apns/unregister", "POST").endpoint.__name__ == "apns_unregister"
    assert _route("/api/push/apns/test", "POST").endpoint.__name__ == "apns_test"


def test_screen_stream_websocket_exists():
    paths = {getattr(route, "path", "") for route in app.routes}
    assert "/ws/screen" in paths


def test_wake_on_lan_routes_target_the_real_handlers():
    assert _route("/api/network/wol", "POST").endpoint.__name__ == "enable_wol_endpoint"
    assert _route("/api/network/wol/wake", "POST").endpoint.__name__ == "wake_network_device"


def test_wake_profile_routes_target_the_real_handlers():
    assert _route("/api/system/wake-profile", "GET").endpoint.__name__ == "get_wake_profile_endpoint"
    assert _route("/api/system/wake-profile", "POST").endpoint.__name__ == "set_wake_profile_endpoint"


def test_boot_profile_routes_target_the_real_handlers():
    assert _route("/api/system/boot-profile", "GET").endpoint.__name__ == "get_boot_profile_endpoint"
    assert _route("/api/system/boot-profile", "POST").endpoint.__name__ == "set_boot_profile_endpoint"


def test_config_bundle_routes_target_the_real_handlers():
    assert _route("/api/config/export", "GET").endpoint.__name__ == "export_config"
    assert _route("/api/config/import/preview", "POST").endpoint.__name__ == "preview_config_import"
    assert _route("/api/config/import", "POST").endpoint.__name__ == "import_config"


def test_energy_savings_reads_the_live_snapshot(monkeypatch):
    from ui import web_dashboard

    monkeypatch.setattr(
        web_dashboard.telemetry_engine,
        "get_latest_telemetry",
        lambda: {
            "power": {
                "total_wall_watts": 45.0,
                "cumulative_wh_saved": 1.5,
                "lifetime_wh_saved": 123.4,
            }
        },
    )
    data = asyncio.run(web_dashboard.get_energy_savings(kwh_price=0.25))
    assert data["baseline_w"] == web_dashboard.BASELINE_STOCK_IDLE_WATTS
    assert data["current_w"] == 45.0
    assert data["saved_w"] == 70.0
    assert data["saved_eur_day"] == 0.42
    assert data["lifetime_wh_saved"] == 123.4


def test_screen_stream_supports_the_combined_desktop():
    """monitor=0 is the "Tous" view offered by the iOS picker."""
    from fastapi.testclient import TestClient

    from core.auth import current_token

    with TestClient(app) as client:
        url = f"/ws/screen?token={current_token()}&monitor=0&quality=low&fps=2"
        with client.websocket_connect(url) as socket:
            ready = socket.receive_json()
            assert ready["type"] == "ready"
            message = socket.receive()
            data = message.get("bytes") or b""
            assert data[:2] == b"\xff\xd8", "the stream must send a JPEG frame"


def test_security_headers_present():
    from fastapi.testclient import TestClient

    with TestClient(app) as client:
        response = client.get("/api/health")
    assert response.headers.get("X-Content-Type-Options") == "nosniff"
    assert response.headers.get("X-Frame-Options") == "DENY"
    assert "Content-Security-Policy" in response.headers


def test_config_import_drops_unknown_keys():
    from ui.web_dashboard import _sanitize_state_backup

    clean, error = _sanitize_state_backup({"boot_mode": "STOCK_RESTORE", "evil": "x"})
    assert error is None
    assert clean == {"boot_mode": "STOCK_RESTORE"}


def test_config_import_rejects_wrong_types():
    from ui.web_dashboard import _sanitize_state_backup

    clean, error = _sanitize_state_backup({"hard_lock_screen": "yes"})
    assert clean is None
    assert error
    # bool must not pass for an int field.
    clean, error = _sanitize_state_backup({"original_pbutton_action": True})
    assert clean is None
    assert error


def test_config_import_keeps_force_stock_markers():
    from ui.web_dashboard import _sanitize_state_backup

    clean, error = _sanitize_state_backup({"force_stock_on_boot": True, "last_stock_boot": 1766000000.0})
    assert error is None
    assert clean == {"force_stock_on_boot": True, "last_stock_boot": 1766000000.0}

    # A never-restored-yet marker is null on disk and must survive an import.
    clean, error = _sanitize_state_backup({"force_stock_on_boot": None, "last_stock_boot": None})
    assert error is None
    assert clean == {"force_stock_on_boot": None, "last_stock_boot": None}


def test_config_import_rejects_empty_payload():
    from ui.web_dashboard import _sanitize_state_backup

    clean, error = _sanitize_state_backup({})
    assert clean is None
    assert error


def test_config_import_rejects_junk_in_hardware_lists():
    from ui.web_dashboard import _sanitize_state_backup

    clean, error = _sanitize_state_backup(
        {"disabled_secondary_adapters": ["Ethernet 2", "x'*; Remove-Item C:\\ -Recurse\ny"]}
    )
    assert clean is None
    assert error

    clean, error = _sanitize_state_backup({"disabled_secondary_adapters": [42]})
    assert clean is None
    assert error


def test_config_import_keeps_valid_hardware_lists():
    from ui.web_dashboard import _sanitize_state_backup

    clean, error = _sanitize_state_backup(
        {"disabled_secondary_adapters": ["VMware Virtual Ethernet Adapter for VMnet1"]}
    )
    assert error is None
    assert clean == {"disabled_secondary_adapters": ["VMware Virtual Ethernet Adapter for VMnet1"]}


def test_cookie_mutations_require_a_same_origin(monkeypatch):
    from fastapi.testclient import TestClient

    import ui.web_dashboard as dashboard

    monkeypatch.setattr(dashboard.kixou_auth, "matches", lambda candidate: True)
    monkeypatch.setattr(dashboard.kixou_auth, "is_rate_limited", lambda client: False)
    client = TestClient(app)

    client.cookies.set(dashboard.kixou_auth.COOKIE_NAME, "test-token")
    same = client.post(
        "/api/auth/logout",
        headers={"Origin": "http://testserver", "Sec-Fetch-Site": "same-origin"},
    )
    assert same.status_code == 200

    client.cookies.set(dashboard.kixou_auth.COOKIE_NAME, "test-token")
    cross = client.post(
        "/api/auth/logout",
        headers={"Origin": "http://evil.example", "Sec-Fetch-Site": "cross-site"},
    )
    assert cross.status_code == 403
    assert cross.json()["code"] == "bad_origin"

    # The native app authenticates with a header, so it stays exempt.
    header = client.post(
        "/api/auth/logout",
        headers={dashboard.kixou_auth.HEADER_NAME: "test-token", "Origin": "http://evil.example"},
    )
    assert header.status_code == 200
