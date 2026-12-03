"""Schema tests for the telemetry snapshot contract.

The default snapshot is what the WebSocket sends before the first hardware
sample lands, so the frontend must always be able to read these keys.
"""

from __future__ import annotations

from core.telemetry_engine import TelemetryEngine


def _snapshot() -> dict:
    # Bypass __init__ (it probes LHM/NVML/WMI) and call the pure builder.
    engine = TelemetryEngine.__new__(TelemetryEngine)
    return engine._generate_default_snapshot()


def test_top_level_sections():
    snap = _snapshot()
    assert {"timestamp", "power", "cpu", "gpu", "storage", "network"} <= set(snap)


def test_power_section():
    power = _snapshot()["power"]
    for key in (
        "total_wall_watts",
        "cpu_package_watts",
        "gpu_board_watts",
        "cumulative_wh_saved",
        "lifetime_wh_saved",
        "baseline_watts",
    ):
        assert key in power
        assert isinstance(power[key], (int, float))


def test_cpu_threads_match_thread_count():
    cpu = _snapshot()["cpu"]
    assert cpu["active_threads_count"] + cpu["parked_threads_count"] == len(cpu["threads"])
    for thread in cpu["threads"]:
        assert {"thread_id", "ccd", "usage_pct", "frequency_mhz", "is_parked"} <= set(thread)


def test_gpu_and_network_sections():
    snap = _snapshot()
    assert {"core_temp_c", "power_watts", "utilization_pct"} <= set(snap["gpu"])
    assert {"upstream_interface", "hotspot_interface", "hotspot_status"} <= set(snap["network"])


def test_lifetime_savings_round_trip(tmp_path, monkeypatch):
    import core.telemetry_engine as telemetry_module

    target = tmp_path / "energy_saved.json"
    monkeypatch.setattr(telemetry_module, "SAVED_ENERGY_FILE", target)

    engine = TelemetryEngine.__new__(TelemetryEngine)
    engine._lifetime_wh_saved = 12.5
    engine._flush_lifetime_wh_saved()
    assert engine._load_lifetime_wh_saved() == 12.5

    target.write_text('{"wh_saved": "not-a-number"}', encoding="utf-8")
    assert engine._load_lifetime_wh_saved() == 0.0
