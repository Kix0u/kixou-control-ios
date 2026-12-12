"""Tests for the power meter, target regulator, per-app energy and audit log.

Everything here is hermetic: no network call, no hardware, no background
thread and no write outside ``tmp_path``. The modules under test import
``requests`` and ``psutil``, which the Linux CI job does not install, so the
whole module skips cleanly there (the Windows job runs it).
"""

from __future__ import annotations

import asyncio
import json
import threading
import time
from datetime import date

import pytest

pytest.importorskip("requests", reason="runtime dependency, not installed in the Linux lint job")
pytest.importorskip("psutil", reason="runtime dependency, not installed in the Linux lint job")

import core.audit_log as audit_log  # noqa: E402
import core.energy_history as energy_module  # noqa: E402
import core.power_meter as meter_module  # noqa: E402
import core.power_target as target_module  # noqa: E402
from core.app_energy import AppEnergyTracker  # noqa: E402
from core.power_meter import PowerMeter, clean_host, parse_shelly, parse_tasmota  # noqa: E402
from core.power_target import LADDER, PowerTargetRegulator  # noqa: E402


# -----------------------------------------------------------------------------
# Power meter: payload parsing
# -----------------------------------------------------------------------------
def test_tasmota_parser_reads_power_voltage_and_total():
    reading = parse_tasmota({"StatusSNS": {"ENERGY": {"Power": 42.5, "Voltage": 231.0, "Total": 12.345}}})
    assert reading == {"watts": 42.5, "voltage": 231.0, "total_kwh": 12.35}


def test_tasmota_parser_rejects_missing_negative_and_absurd_watts():
    assert parse_tasmota({}) == {}
    assert parse_tasmota({"StatusSNS": {}}) == {}
    assert parse_tasmota({"StatusSNS": {"ENERGY": {"Power": -3}}}) == {}
    assert parse_tasmota({"StatusSNS": {"ENERGY": {"Power": "n/a"}}}) == {}
    # A stuck sensor or a wrong unit must not be taken as a real 99 kW reading.
    assert parse_tasmota({"StatusSNS": {"ENERGY": {"Power": 99999}}}) == {}
    assert parse_tasmota("not a dict") == {}
    # Tasmota firmware has shipped the value as a numeric string before.
    assert parse_tasmota({"StatusSNS": {"ENERGY": {"Power": "42"}}})["watts"] == 42.0


def test_shelly_parser_reads_gen2_rpc_payload():
    reading = parse_shelly(
        {"switch:0": {"apower": 12.3, "voltage": 230.4, "aenergy": {"total": 3.5}}, "temperature:0": {"tC": 31}}
    )
    assert reading == {"watts": 12.3, "voltage": 230.4, "total_kwh": 3.5}


def test_shelly_parser_reads_gen1_status_payload():
    assert parse_shelly({"emeters": [{"power": 9.9, "voltage": 229.0, "total": 7.25}]}) == {
        "watts": 9.9,
        "voltage": 229.0,
        "total_kwh": 7.25,
    }
    assert parse_shelly({"meters": [{"power": 4.2}]})["watts"] == 4.2
    assert parse_shelly({"meters": []}) == {}
    assert parse_shelly({}) == {}


def test_clean_host_accepts_ip_and_host_with_port():
    assert clean_host("192.168.1.50") == "192.168.1.50"
    assert clean_host("192.168.1.50:8080") == "192.168.1.50:8080"
    assert clean_host("prise-salon.local") == "prise-salon.local"
    assert clean_host("  192.168.1.50  ") == "192.168.1.50"


def test_clean_host_rejects_scheme_path_space_and_bad_port():
    assert clean_host("http://evil.example/x") == ""
    assert clean_host("") == ""
    assert clean_host(None) == ""
    assert clean_host("a b") == ""
    assert clean_host("host:70000") == ""
    assert clean_host("host:") == ""
    assert clean_host("-leading") == ""


# -----------------------------------------------------------------------------
# Power meter: configuration
# -----------------------------------------------------------------------------
@pytest.fixture
def meter(tmp_path, monkeypatch):
    """A meter bound to a temporary config, with the poller disabled."""
    monkeypatch.setattr(meter_module, "CONFIG_FILE", tmp_path / "power_meter_config.json")
    monkeypatch.setattr(PowerMeter, "start", lambda self: None)
    return PowerMeter()


def test_meter_persists_config_and_masks_the_password(meter):
    meter.update({"enabled": True, "driver": "shelly", "host": "192.168.1.20", "password": "secret"})

    assert meter.config()["password"] == "••••"
    assert meter.config(mask=False)["password"] == "secret"

    saved = meter_module.atomic_read_json(meter_module.CONFIG_FILE, {})
    assert saved == {
        "enabled": True,
        "driver": "shelly",
        "host": "192.168.1.20",
        "username": "",
        "password": "secret",
    }

    status = meter.status()
    assert status["enabled"] is True
    assert status["driver"] == "shelly"
    assert status["host"] == "192.168.1.20"
    assert status["state"] == "waiting"


def test_meter_status_flags_a_stored_password(meter):
    meter.update({"enabled": True, "host": "192.168.1.20", "password": "secret"})
    assert meter.status()["has_password"] is True


def test_meter_cannot_be_enabled_without_a_host(meter):
    meter.update({"enabled": True, "host": ""})
    status = meter.status()
    assert status["enabled"] is False
    assert status["configured"] is False
    assert status["state"] == "disabled"


def test_meter_rejects_an_invalid_host_and_keeps_the_mask(meter):
    meter.update({"enabled": True, "host": "192.168.1.20", "password": "secret"})
    meter.update({"host": "http://evil.example/x"})
    status = meter.status()
    assert status["host"] == ""
    assert status["enabled"] is False

    # The UI echoes the mask back; it must never overwrite the stored secret.
    meter.update({"host": "192.168.1.20", "enabled": True, "password": "••••"})
    assert meter.config(mask=False)["password"] == "secret"


def test_meter_uses_a_fresh_reading_and_drops_a_stale_one(meter):
    meter.update({"enabled": True, "host": "192.168.1.20"})
    meter._last = {"watts": 41.5, "voltage": 230.0, "error": ""}
    meter._last_at = time.time()
    assert meter.instant_watts() == 41.5
    assert meter.status()["state"] == "ok"

    meter._last_at = time.time() - (meter_module.STALE_SECONDS + 5.0)
    assert meter.instant_watts() is None
    assert meter.status()["state"] == "waiting"


def test_meter_reports_offline_after_a_failed_poll(meter):
    meter.update({"enabled": True, "host": "192.168.1.20"})
    meter._last = {"error": "ConnectTimeout: plug unreachable"}
    meter._last_at = 0.0
    status = meter.status()
    assert status["state"] == "offline"
    assert status["watts"] is None
    assert "unreachable" in status["error"]


def test_disabled_meter_never_sends_a_request(meter, monkeypatch):
    def _boom(url):
        raise AssertionError("a disabled meter must not reach the network")

    monkeypatch.setattr(meter, "_http_get", _boom)
    assert meter.poll_once() == {"ok": False, "error": "disabled"}
    assert meter.instant_watts() is None


def test_meter_dispatches_the_right_url_per_driver():
    assert meter_module._request_url("tasmota", "10.0.0.2") == "http://10.0.0.2/cm?cmnd=Status%208"
    assert meter_module._request_url("shelly", "10.0.0.2") == "http://10.0.0.2/rpc/Shelly.GetStatus"
    assert meter_module._fallback_url("shelly", "10.0.0.2") == "http://10.0.0.2/status"
    assert meter_module._fallback_url("tasmota", "10.0.0.2") is None


# -----------------------------------------------------------------------------
# Target power regulator
# -----------------------------------------------------------------------------
@pytest.fixture
def regulator(tmp_path, monkeypatch):
    """An enabled regulator at 45 W ± 5 W with recorded profile changes."""
    monkeypatch.setattr(target_module, "CONFIG_FILE", tmp_path / "power_target.json")
    monkeypatch.setattr(target_module, "audit_record", lambda *args, **kwargs: None)
    monkeypatch.setattr(PowerTargetRegulator, "start", lambda self: None)

    applied: list[tuple[str, str]] = []

    def fake_apply(profile, **kwargs):
        from core.cpu_optimizer import cpu_optimizer

        applied.append((profile, kwargs.get("source", "")))
        cpu_optimizer.current_profile = profile

    monkeypatch.setattr("core.power_profiles.apply_profile_now", fake_apply)

    regulator = PowerTargetRegulator()
    regulator.update({"enabled": True, "target_watts": 45.0, "hysteresis_watts": 5.0})
    regulator.applied = applied  # type: ignore[attr-defined]
    return regulator


def test_ladder_goes_from_stock_to_supreme(regulator):
    assert LADDER == ["STOCK_GAMING", "LIGHT_ECO", "ULTRA_ECO", "SUPREME_ECO"]


def test_disabled_regulator_never_steps(regulator, monkeypatch):
    regulator.update({"enabled": False})
    monkeypatch.setattr(regulator, "_watts", lambda: 200.0)
    for _ in range(5):
        assert regulator.step() is None
    assert regulator.applied == []


def test_regulator_steps_down_after_two_cycles_above_the_target(regulator, monkeypatch):
    from core.cpu_optimizer import cpu_optimizer

    cpu_optimizer.current_profile = "STOCK_GAMING"
    monkeypatch.setattr(regulator, "_watts", lambda: 80.0)
    monkeypatch.setattr(regulator, "_blocked_reason", lambda: "")

    assert regulator.step() is None, "one cycle is not enough"
    assert regulator.step() == "LIGHT_ECO"
    assert regulator.applied == [("LIGHT_ECO", "regulator")]

    # The counters reset after a step: the next change needs two fresh cycles.
    assert regulator.step() is None
    assert regulator.step() == "ULTRA_ECO"


def test_regulator_never_climbs_past_supreme(regulator, monkeypatch):
    from core.cpu_optimizer import cpu_optimizer

    cpu_optimizer.current_profile = "SUPREME_ECO"
    monkeypatch.setattr(regulator, "_watts", lambda: 200.0)
    monkeypatch.setattr(regulator, "_blocked_reason", lambda: "")
    for _ in range(6):
        assert regulator.step() is None
    assert regulator.applied == []


def test_regulator_climbs_back_only_after_six_quiet_cycles(regulator, monkeypatch):
    from core.cpu_optimizer import cpu_optimizer

    cpu_optimizer.current_profile = "ULTRA_ECO"
    monkeypatch.setattr(regulator, "_watts", lambda: 20.0)
    monkeypatch.setattr(regulator, "_blocked_reason", lambda: "")

    for _ in range(5):
        assert regulator.step() is None
    assert regulator.step() == "LIGHT_ECO"
    assert regulator.applied == [("LIGHT_ECO", "regulator")]


def test_regulator_ignores_a_comfortable_reading(regulator, monkeypatch):
    from core.cpu_optimizer import cpu_optimizer

    cpu_optimizer.current_profile = "LIGHT_ECO"
    monkeypatch.setattr(regulator, "_watts", lambda: 45.0)
    monkeypatch.setattr(regulator, "_blocked_reason", lambda: "")
    for _ in range(8):
        assert regulator.step() is None
    assert regulator.applied == []


def test_regulator_stands_aside_for_night_mode_and_thermal_clamp(regulator, monkeypatch):
    from core.cpu_optimizer import cpu_optimizer

    cpu_optimizer.current_profile = "STOCK_GAMING"
    monkeypatch.setattr(regulator, "_watts", lambda: 200.0)
    monkeypatch.setattr(regulator, "_blocked_reason", lambda: "night_mode")
    for _ in range(5):
        assert regulator.step() is None
    assert regulator.applied == []
    assert regulator.status()["blocked_by"] == "night_mode"


def test_regulator_needs_a_measurement(regulator, monkeypatch):
    monkeypatch.setattr(regulator, "_watts", lambda: None)
    monkeypatch.setattr(regulator, "_blocked_reason", lambda: "")
    for _ in range(3):
        assert regulator.step() is None
    assert regulator.status()["reason"] == "no_measurement"


def test_regulator_status_exposes_the_ladder_position(regulator):
    from core.cpu_optimizer import cpu_optimizer

    cpu_optimizer.current_profile = "ULTRA_ECO"
    status = regulator.status()
    assert status["rung"] == 2
    assert status["min_rung"] is True
    assert status["ladder"] == LADDER
    assert status["target_watts"] == 45.0
    assert status["hysteresis_watts"] == 5.0


def test_regulator_clamps_out_of_range_settings(regulator):
    status = regulator.update({"target_watts": 5.0, "hysteresis_watts": 500.0})
    assert status["target_watts"] == 10.0
    assert status["hysteresis_watts"] == 100.0


# -----------------------------------------------------------------------------
# Audit log
# -----------------------------------------------------------------------------
@pytest.fixture
def audit_file(tmp_path, monkeypatch):
    path = tmp_path / "audit_log.jsonl"
    monkeypatch.setattr(audit_log, "LOG_FILE", path)
    return path


def test_audit_entries_come_back_newest_first(audit_file):
    audit_log.record("dashboard", "profile_change", "STOCK → ULTRA", before="STOCK_GAMING", after="ULTRA_ECO")
    audit_log.record("regulator", "target_power_step", "60 W vs cible 45 W", before="ULTRA_ECO", after="SUPREME_ECO")

    entries = audit_log.entries()
    assert [item["action"] for item in entries] == ["target_power_step", "profile_change"]
    assert entries[1]["before"] == "STOCK_GAMING"
    assert entries[1]["after"] == "ULTRA_ECO"
    assert entries[0]["source"] == "regulator"
    assert isinstance(entries[0]["ts"], float)


def test_audit_limit_and_clear(audit_file):
    for index in range(6):
        audit_log.record("test", "action", str(index))
    assert len(audit_log.entries(limit=3)) == 3
    assert audit_log.count() == 6

    audit_log.clear()
    assert audit_log.entries() == []
    assert audit_log.count() == 0
    assert not audit_file.exists()


def test_audit_write_failure_never_raises(tmp_path, monkeypatch):
    blocker = tmp_path / "blocker"
    blocker.write_text("not a directory", encoding="utf-8")
    # The parent of the log is a regular file: mkdir() raises OSError.
    monkeypatch.setattr(audit_log, "LOG_FILE", blocker / "audit_log.jsonl")

    audit_log.record("test", "action")  # must not raise
    assert audit_log.entries() == []


def test_audit_skips_corrupt_lines(audit_file):
    audit_file.write_text('{"action": "ok"}\nnot json\n\n{"action": "second"}\n', encoding="utf-8")
    assert [item["action"] for item in audit_log.entries()] == ["second", "ok"]


# -----------------------------------------------------------------------------
# Energy per application
# -----------------------------------------------------------------------------
def _tracker(wh: dict[str, float], day: str | None = None) -> AppEnergyTracker:
    tracker = AppEnergyTracker.__new__(AppEnergyTracker)
    tracker._lock = threading.Lock()
    tracker._wh = dict(wh)
    tracker._cpu_w = {}
    tracker._gpu_w = {}
    tracker._proc_cpu = {}
    tracker._last_wall = 0.0
    tracker._day = day or date.today().isoformat()
    tracker._samples = 0
    tracker._started_at = 0.0
    tracker._last_sample_at = 0.0
    tracker._last_flush = time.time()
    tracker._thread = None
    tracker._running = False
    return tracker


def test_app_energy_ranks_by_watt_hours_and_computes_shares():
    tracker = _tracker({"chrome.exe": 3.0, "game.exe": 6.0, "idle.exe": 1.0})
    data = tracker.top()
    assert [row["name"] for row in data["apps"]] == ["game.exe", "chrome.exe", "idle.exe"]
    assert data["total_wh"] == 10.0
    assert data["apps"][0]["wh"] == 6.0
    assert data["apps"][0]["share_pct"] == 60.0
    assert round(sum(row["share_pct"] for row in data["apps"]), 1) == 100.0
    assert set(data) == {"date", "samples", "window_hours", "total_wh", "apps"}


def test_app_energy_respects_the_limit():
    tracker = _tracker({f"app{index}.exe": float(index) for index in range(1, 30)})
    assert len(tracker.top(limit=4)["apps"]) == 4
    assert tracker.top(limit=4)["apps"][0]["name"] == "app29.exe"


def test_app_energy_empty_state():
    data = _tracker({}).top()
    assert data["apps"] == []
    assert data["total_wh"] == 0.0


def test_app_energy_rolls_over_at_midnight(tmp_path, monkeypatch):
    import core.app_energy as app_energy_module

    monkeypatch.setattr(app_energy_module, "STATE_FILE", tmp_path / "app_energy.json")
    tracker = _tracker({"chrome.exe": 9.0}, day="2000-01-01")
    data = tracker.top()
    assert data["date"] == date.today().isoformat()
    assert data["apps"] == []
    assert data["total_wh"] == 0.0


def test_app_energy_shares_are_normalised():
    assert AppEnergyTracker._shares({}) == {}
    assert AppEnergyTracker._shares({"a": 1.0, "b": 3.0}) == {"a": 0.25, "b": 0.75}


# -----------------------------------------------------------------------------
# Monthly summary (used by the PNG report)
# -----------------------------------------------------------------------------
def test_monthly_summary_aggregates_samples_and_co2(tmp_path, monkeypatch):
    monkeypatch.setattr(energy_module, "DB_FILE", tmp_path / "energy.db")
    monkeypatch.setattr(energy_module, "CONFIG_FILE", tmp_path / "energy.json")
    history = energy_module.EnergyHistory()
    history.set_config({"tariff_eur_kwh": 0.25, "co2_g_per_kwh": 100.0})

    now = int(time.time())
    with history._db() as conn:
        for offset, wh in ((3600, 500.0), (7200, 250.0)):
            conn.execute(
                "INSERT INTO samples (ts, wall_w, cpu_w, gpu_w, cpu_temp, gpu_temp, wh, saved_wh, profile) "
                "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (now - offset, 45.0, 20.0, 15.0, 50.0, 40.0, wh, 0.0, "ULTRA_ECO"),
            )

    data = history.monthly(30)
    assert data["kwh"] == 0.75
    assert data["cost_eur"] == 0.188
    assert data["co2_kg"] == 0.075
    assert data["samples"] == 2
    assert data["profiles"][0]["profile"] == "ULTRA_ECO"
    assert len(data["series"]) == 1
    assert data["series"][0]["kwh"] == 0.75


def test_monthly_report_png_is_a_png():
    pytest.importorskip("PIL")
    from core.monthly_report import build_image

    payload = build_image(30)
    assert payload[:8] == b"\x89PNG\r\n\x1a\n"
    assert len(payload) > 10_000


# -----------------------------------------------------------------------------
# Route contract (Windows-only backend, like tests/test_routes.py)
# -----------------------------------------------------------------------------
pytest.importorskip("ui.web_dashboard", reason="Windows-only backend dependencies")


def _route(path: str, method: str):
    from ui.web_dashboard import app

    for route in app.routes:
        if getattr(route, "path", "") == path and method in getattr(route, "methods", set()):
            return route
    return None


def test_insight_routes_target_the_real_handlers():
    assert _route("/api/power/meter", "GET").endpoint.__name__ == "get_power_meter"
    assert _route("/api/power/meter", "POST").endpoint.__name__ == "set_power_meter"
    assert _route("/api/power/meter/test", "POST").endpoint.__name__ == "test_power_meter"
    assert _route("/api/energy/apps", "GET").endpoint.__name__ == "get_energy_apps"
    assert _route("/api/energy/apps/reset", "POST").endpoint.__name__ == "reset_energy_apps"
    assert _route("/api/power/target", "GET").endpoint.__name__ == "get_power_target"
    assert _route("/api/power/target", "POST").endpoint.__name__ == "set_power_target"
    assert _route("/api/report/month", "GET").endpoint.__name__ == "get_month_summary"
    assert _route("/api/report/month.png", "GET").endpoint.__name__ == "get_month_png"
    assert _route("/api/audit", "GET").endpoint.__name__ == "get_audit"
    assert _route("/api/audit/clear", "POST").endpoint.__name__ == "clear_audit"


def test_insight_get_routes_answer_with_the_documented_keys(monkeypatch, tmp_path):
    from fastapi.testclient import TestClient

    from core import auth as kixou_auth
    from ui.web_dashboard import app

    monkeypatch.setattr(kixou_auth, "matches", lambda candidate: True)
    monkeypatch.setattr(kixou_auth, "is_rate_limited", lambda client: False)
    monkeypatch.setattr(audit_log, "LOG_FILE", tmp_path / "audit_log.jsonl")

    client = TestClient(app)
    meter = client.get("/api/power/meter").json()
    assert {
        "enabled",
        "configured",
        "driver",
        "host",
        "state",
        "watts",
        "voltage",
        "measured_at",
        "age_seconds",
        "error",
    } <= set(meter)

    target = client.get("/api/power/target").json()
    assert {"enabled", "target_watts", "hysteresis_watts", "profile", "ladder", "rung", "reason"} <= set(target)
    assert target["ladder"] == LADDER

    apps = client.get("/api/energy/apps").json()
    assert {"date", "samples", "window_hours", "total_wh", "apps"} <= set(apps)

    audit = client.get("/api/audit").json()
    assert "entries" in audit and isinstance(audit["entries"], list)


def test_power_target_post_is_clamped_by_the_regulator(tmp_path, monkeypatch):
    """The route forwards to the regulator, which owns the validation."""
    from ui.routers import insights
    from ui.routers.models import PowerTargetRequest

    received: dict = {}

    monkeypatch.setattr(insights.power_target, "update", lambda values: received.update(values) or {})
    monkeypatch.setattr(insights.power_target, "status", lambda: {"enabled": True})

    result = asyncio.run(insights.set_power_target(PowerTargetRequest(enabled=True, target_watts=38.0)))
    assert received == {"enabled": True, "target_watts": 38.0}
    assert json.loads(result.body) == {"enabled": True}
