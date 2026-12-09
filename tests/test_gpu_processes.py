"""Unit tests for the WDDM per-process GPU aggregation (no driver access)."""

from __future__ import annotations

import sys

import pytest

from core import gpu_processes as gpu


def test_instance_pid_parses_wddm_names():
    assert gpu._instance_pid("pid_4242_luid_0x00000000_0x0000ABCD_phys_0_eng_0_engtype_3D") == 4242
    assert gpu._instance_pid("pid_7_luid_0x0_phys_0") == 7
    assert gpu._instance_pid("not-a-counter") is None
    assert gpu._instance_pid("pid_notanumber") is None


def test_aggregate_sums_instances_and_caps_gpu_load():
    megabyte = 1024 * 1024
    values = {
        gpu._GPU_ENGINE_COUNTER: [
            ("pid_100_luid_0x0_phys_0_eng_0_engtype_3D", 40.0),
            ("pid_100_luid_0x0_phys_0_eng_1_engtype_Copy", 10.0),
            ("pid_200_luid_0x0_phys_0_eng_0_engtype_3D", 250.0),
            ("pid_300_luid_0x0_phys_0_eng_0_engtype_3D", -2.0),
        ],
        gpu._GPU_DEDICATED_COUNTER: [
            ("pid_100_luid_0x0_phys_0", 512 * megabyte),
            ("pid_100_luid_0x1_phys_0", 256 * megabyte),
            ("pid_200_luid_0x0_phys_0", -1),
        ],
    }

    result = gpu._aggregate_gpu_values(values)

    assert result[100]["gpu_percent"] == 50.0
    assert result[100]["vram_mb"] == 768.0
    assert result[200]["gpu_percent"] == 100.0
    assert result[200]["vram_mb"] == 0.0
    assert 300 not in result


@pytest.mark.skipif(sys.platform != "win32", reason="Windows only")
def test_sample_falls_back_to_nvidia_smi(monkeypatch):
    monkeypatch.setattr(
        gpu,
        "_read_counters",
        lambda paths: {path: [] for path in paths},
    )
    monkeypatch.setattr(
        gpu,
        "_nvidia_smi_apps",
        lambda: {42: {"gpu_percent": 0.0, "vram_mb": 512.0, "shared_gpu_mb": 0.0}},
    )

    assert gpu.sample_process_gpu()[42]["vram_mb"] == 512.0
