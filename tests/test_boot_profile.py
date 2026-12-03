"""Tests for the persisted "profile to apply at every Windows boot" store.

The dashboard and the iPhone let the user pick the profile the PC should start
with. The choice lives on disk (the service boots before any client connects)
and is replayed once per Windows boot, right after the mandatory STOCK restore.
"""

from __future__ import annotations

import pytest

boot_profile = pytest.importorskip("core.boot_profile")


@pytest.fixture()
def store(tmp_path, monkeypatch):
    monkeypatch.setattr(boot_profile, "STORE_FILE", tmp_path / "boot_profile.json")
    return boot_profile


def test_default_is_stock(store):
    data = store.load()
    assert data["profile"] == store.STOCK
    assert data["applied_boot"] == 0.0


def test_save_and_load_roundtrip(store):
    assert store.save("ultra_eco")["profile"] == store.ULTRA_ECO
    assert store.load()["profile"] == store.ULTRA_ECO


def test_supreme_eco_is_a_valid_choice(store):
    assert store.save("supreme_eco")["profile"] == store.SUPREME_ECO
    assert store.load()["profile"] == store.SUPREME_ECO


def test_supreme_eco_is_a_valid_choice(store):
    assert store.save("supreme_eco")["profile"] == store.SUPREME_ECO
    assert store.load()["profile"] == store.SUPREME_ECO


def test_invalid_profile_is_rejected(store):
    assert store.save("TURBO") is None
    assert store.load()["profile"] == store.STOCK


def test_corrupt_store_falls_back_to_stock(store):
    store.STORE_FILE.write_text("{not json", encoding="utf-8")
    assert store.load()["profile"] == store.STOCK


def test_stock_applies_nothing_but_is_marked(store, monkeypatch):
    power_profiles = pytest.importorskip("core.power_profiles")
    monkeypatch.setattr(
        power_profiles,
        "apply_profile_now",
        lambda profile: pytest.fail(f"STOCK must not re-apply {profile}"),
    )
    monkeypatch.setattr(store, "_boot_time", lambda: 1_000.0)

    assert store.apply_on_boot() == store.STOCK
    assert store.load()["applied_boot"] == 1_000.0


def test_apply_on_boot_runs_once_per_boot(store, monkeypatch):
    power_profiles = pytest.importorskip("core.power_profiles")
    applied = []
    monkeypatch.setattr(power_profiles, "apply_profile_now", applied.append)
    monkeypatch.setattr(store, "_boot_time", lambda: 1_000.0)

    store.save(store.LIGHT_ECO)
    assert store.apply_on_boot() == store.LIGHT_ECO
    assert applied == [store.LIGHT_ECO]

    # A service restart during the same Windows session must not re-apply it.
    assert store.apply_on_boot() is None
    assert applied == [store.LIGHT_ECO]


def test_choice_is_durable_across_boots(store, monkeypatch):
    power_profiles = pytest.importorskip("core.power_profiles")
    applied = []
    monkeypatch.setattr(power_profiles, "apply_profile_now", applied.append)

    store.save(store.ULTRA_ECO)
    monkeypatch.setattr(store, "_boot_time", lambda: 1_000.0)
    assert store.apply_on_boot() == store.ULTRA_ECO

    # Unlike the remote-wake request, the preference is not cleared: the next
    # Windows boot starts in ULTRA_ECO again.
    assert store.load()["profile"] == store.ULTRA_ECO
    monkeypatch.setattr(store, "_boot_time", lambda: 5_000.0)
    assert store.apply_on_boot() == store.ULTRA_ECO
    assert applied == [store.ULTRA_ECO, store.ULTRA_ECO]


def test_failed_apply_is_not_marked(store, monkeypatch):
    power_profiles = pytest.importorskip("core.power_profiles")

    def boom(_profile):
        raise RuntimeError("hardware unavailable")

    monkeypatch.setattr(power_profiles, "apply_profile_now", boom)
    monkeypatch.setattr(store, "_boot_time", lambda: 1_000.0)

    store.save(store.ULTRA_ECO)
    assert store.apply_on_boot() is None
    # Not marked: a later service restart in the same boot retries.
    assert store.load()["applied_boot"] == 0.0


def test_failed_apply_is_not_marked(store, monkeypatch):
    power_profiles = pytest.importorskip("core.power_profiles")

    def boom(_profile):
        raise RuntimeError("hardware unavailable")

    monkeypatch.setattr(power_profiles, "apply_profile_now", boom)
    monkeypatch.setattr(store, "_boot_time", lambda: 1_000.0)

    store.save(store.ULTRA_ECO)
    assert store.apply_on_boot() is None
    # Not marked as applied: a later service restart in the same boot retries.
    assert store.load()["applied_boot"] == 0.0
