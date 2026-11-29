"""Contract tests for the FastAPI app.

These import the real dashboard, which pulls in Windows-only modules, so the
whole module is skipped on non-Windows CI runners. Locally (or on a Windows
runner) it guards the route <-> client contract that the ``/api/power/profile``
regression broke.
"""

from __future__ import annotations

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


def test_config_import_rejects_empty_payload():
    from ui.web_dashboard import _sanitize_state_backup

    clean, error = _sanitize_state_backup({})
    assert clean is None
    assert error
