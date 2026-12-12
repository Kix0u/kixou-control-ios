"""Schema tests for the telemetry snapshot contract.

The default snapshot is what the WebSocket sends before the first hardware
sample lands, so the frontend must always be able to read these keys.
"""

from __future__ import annotations

from core.telemetry_engine import TelemetryEngine, _lhm_group, _lhm_sensor_target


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


class _FakeSensor:
    def __init__(self, name, sensor_type, value):
        self.Name = name
        self.SensorType = sensor_type
        self.Value = value


class _FakeHardware:
    """Minimal stand-in for a LibreHardwareMonitor ``IHardware`` node."""

    def __init__(self, name, hw_type, sensors, identifier=""):
        self.Name = name
        self.HardwareType = hw_type
        self.Identifier = identifier or f"/{hw_type.lower()}/0"
        self.Sensors = sensors
        self.SubHardware = []
        self.updates = 0

    def Update(self):
        self.updates += 1


class _FakeComputer:
    def __init__(self, hardware):
        self.Hardware = hardware


def _engine_with(hardware) -> TelemetryEngine:
    engine = TelemetryEngine.__new__(TelemetryEngine)
    engine._lhm_computer = _FakeComputer(hardware)
    engine._lhm_nodes = {}
    engine._lhm_values = {}
    return engine


def test_lhm_groups_decide_the_refresh_rate():
    assert _lhm_group("cpu", "amd ryzen 9 5900x") == "cpu"
    assert _lhm_group("gpunvidia", "nvidia geforce rtx 4060 ti") == "gpu"
    assert _lhm_group("storage", "samsung ssd 990 pro") == "storage"
    assert _lhm_group("motherboard", "12103-32205-1966") == "other"


def test_lhm_sensor_mapping_keeps_the_dashboard_keys():
    assert _lhm_sensor_target("cpu", "package", "power")[0] == "cpu_package_power"
    assert _lhm_sensor_target("cpu", "ccd1 (tdie)", "temperature")[0] == "cpu_ccd0_temp"
    key, rule = _lhm_sensor_target("cpu", "vcore", "voltage")
    assert key == "cpu_vcore" and rule[0] == "range"
    assert _lhm_sensor_target("gpu", "gpu hot spot", "temperature")[0] == "gpu_hotspot_temp"
    assert _lhm_sensor_target("gpu", "gpu memory controller load", "load")[0] == "gpu_memory_controller_load"
    assert _lhm_sensor_target("storage", "temperature", "temperature")[0] == "nvme_temp"
    # A motherboard sensor must never be mislabelled as an NVMe reading.
    assert _lhm_sensor_target("other", "chipset", "temperature") is None


def test_lhm_sweep_is_throttled_per_group():
    cpu = _FakeHardware("AMD Ryzen 9 5900X", "Cpu", [_FakeSensor("Package", "Power", 42.5)])
    engine = _engine_with([cpu])

    assert engine._read_lhm_sensors()["cpu_package_power"] == 42.5
    assert cpu.updates == 1

    # Second read inside the 2 s window: cached, no new sensor sweep.
    engine._read_lhm_sensors()
    assert cpu.updates == 1

    # Once the interval has elapsed the node is refreshed again.
    engine._lhm_nodes[str(cpu.Identifier)]["at"] = 0.0
    engine._read_lhm_sensors()
    assert cpu.updates == 2


def test_unreported_hardware_is_never_updated():
    board = _FakeHardware("B550", "Motherboard", [_FakeSensor("Chipset", "Temperature", 55.0)])
    gpu = _FakeHardware("NVIDIA GeForce RTX 4060 Ti", "GpuNvidia", [_FakeSensor("GPU Core", "Temperature", 61.0)])
    engine = _engine_with([board, gpu])

    values = engine._read_lhm_sensors()
    assert values["gpu_core_temp"] == 61.0
    assert board.updates == 0, "a node with no reported sensor must not cost an Update()"
    assert gpu.updates == 1


def test_only_the_server_persists_lifetime_savings(tmp_path, monkeypatch):
    import core.telemetry_engine as telemetry_module

    target = tmp_path / "energy_saved.json"
    monkeypatch.setattr(telemetry_module, "SAVED_ENERGY_FILE", target)

    engine = TelemetryEngine.__new__(TelemetryEngine)
    engine._lifetime_wh_saved = 5.0
    engine._persist_savings = False
    engine._last_saved_flush = 0.0
    engine._maybe_flush_lifetime_wh_saved()
    assert not target.exists(), "the TUI copy must stay read-only"

    engine._persist_savings = True
    engine._last_saved_flush = 0.0
    engine._maybe_flush_lifetime_wh_saved()
    assert target.exists()
