"""Hard policy tests: every Windows boot starts in STOCK, once."""

from __future__ import annotations

from unittest import mock

import pytest

pytest.importorskip("psutil", reason="Runtime dependency not installed in the lint job")
pytest.importorskip("winreg", reason="Windows-only boot manager")

import psutil  # noqa: E402

from core.boot_manager import MODE_STOCK_RESTORE, BootManager  # noqa: E402


def _boot_manager(tmp_path) -> BootManager:
    manager = BootManager()
    manager.state_file = tmp_path / "state_backup.json"
    return manager


def _patch_hardware():
    return (
        mock.patch("core.cpu_optimizer.cpu_optimizer.apply_stock_mode", return_value=True),
        mock.patch("core.gpu_optimizer.gpu_optimizer.reset_to_stock", return_value=True),
        mock.patch("core.hardware_limits.hardware_limits.reset_limits", return_value={}),
    )


def test_stock_restored_once_per_windows_boot(tmp_path):
    manager = _boot_manager(tmp_path)
    manager.save_state({"boot_mode": "HEADLESS_ECO_HOTSPOT", "last_stock_boot": 0.0})
    cpu, gpu, limits = _patch_hardware()

    with mock.patch.object(manager, "restore_all_to_stock", return_value=True) as restore, cpu, gpu, limits:
        assert manager.ensure_stock_on_boot() is True
        assert restore.call_count == 1

        state = manager.load_state()
        assert state["boot_mode"] == MODE_STOCK_RESTORE
        assert abs(float(state["last_stock_boot"]) - psutil.boot_time()) < 300

        # A service restart during the same Windows session must not wipe the
        # user's live tuning.
        assert manager.ensure_stock_on_boot() is False
        assert restore.call_count == 1


def test_next_boot_applies_stock_again(tmp_path):
    manager = _boot_manager(tmp_path)
    manager.save_state({"boot_mode": "STOCK_HOTSPOT", "last_stock_boot": 0.0})
    cpu, gpu, limits = _patch_hardware()

    with mock.patch.object(manager, "restore_all_to_stock", return_value=True) as restore, cpu, gpu, limits:
        # Simulate a marker left by a *previous* Windows boot.
        manager.update_state_field("last_stock_boot", psutil.boot_time() - 3600)
        assert manager.ensure_stock_on_boot() is True
        assert restore.call_count == 1


def test_stock_boot_profile_clears_custom_limits(tmp_path, monkeypatch):
    manager = _boot_manager(tmp_path)
    manager.save_state({"boot_mode": "STOCK_HOTSPOT", "last_stock_boot": 0.0})
    monkeypatch.setattr(
        "core.boot_profile.load",
        lambda: {"profile": "STOCK_GAMING", "applied_boot": 0.0},
    )
    cpu, gpu, limits = _patch_hardware()

    with (
        mock.patch.object(manager, "restore_all_to_stock", return_value=True),
        cpu,
        gpu,
        limits as limits_mock,
    ):
        assert manager.ensure_stock_on_boot() is True
        limits_mock.assert_called_once()


def test_eco_boot_profile_keeps_custom_limits(tmp_path, monkeypatch):
    manager = _boot_manager(tmp_path)
    manager.save_state({"boot_mode": "STOCK_HOTSPOT", "last_stock_boot": 0.0})
    monkeypatch.setattr(
        "core.boot_profile.load",
        lambda: {"profile": "ULTRA_ECO", "applied_boot": 0.0},
    )
    cpu, gpu, limits = _patch_hardware()

    with (
        mock.patch.object(manager, "restore_all_to_stock", return_value=True),
        cpu,
        gpu,
        limits as limits_mock,
    ):
        assert manager.ensure_stock_on_boot() is True
        limits_mock.assert_not_called()


def test_on_system_boot_applies_stock_policy_only(tmp_path):
    manager = _boot_manager(tmp_path)
    manager.save_state({"boot_mode": "HEADLESS_ECO_HOTSPOT"})

    with (
        mock.patch.object(manager, "ensure_stock_on_boot", return_value=True) as ensure,
        mock.patch(
            "core.network_fortress.network_fortress.enable_wake_on_lan",
            return_value=True,
        ) as wol,
        mock.patch(
            "core.network_fortress.network_fortress.ensure_firewall_rules",
            return_value=True,
        ),
    ):
        manager.on_system_boot()

    ensure.assert_called_once()
    wol.assert_called_once()
    assert manager.load_state()["boot_mode"] == MODE_STOCK_RESTORE


def test_desktop_user_never_returns_system(monkeypatch):
    from types import SimpleNamespace

    manager = BootManager()
    monkeypatch.setenv("USERNAME", "SYSTEM")
    monkeypatch.setenv("USERDOMAIN", "NT AUTHORITY")
    monkeypatch.setattr(
        "psutil.users",
        lambda: [SimpleNamespace(name="valki", host="KIXOU")],
    )

    assert manager.interactive_desktop_user() == "KIXOU\\valki"
