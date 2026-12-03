"""Tests for the persisted "profile to apply after a remote wake-up" store.

The iPhone sends the magic packet while the PC is off, so the choice has to be
persisted on disk and replayed once, right after the mandatory STOCK restore of
the next Windows boot.
"""

from __future__ import annotations

import pytest

wake_profile = pytest.importorskip("core.wake_profile")


@pytest.fixture()
def store(tmp_path, monkeypatch):
    monkeypatch.setattr(wake_profile, "STORE_FILE", tmp_path / "wake_profile.json")
    return wake_profile


def test_default_is_keep(store):
    data = store.load()
    assert data["profile"] == store.KEEP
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
    assert store.load()["profile"] == store.KEEP


def test_clear_cancels_a_pending_request(store):
    store.save(store.ULTRA_ECO)
    store.clear()
    assert store.load()["profile"] == store.KEEP


def test_keep_applies_nothing(store, monkeypatch):
    power_profiles = pytest.importorskip("core.power_profiles")
    monkeypatch.setattr(
        power_profiles,
        "apply_profile_now",
        lambda profile: pytest.fail(f"KEEP must not apply {profile}"),
    )
    assert store.apply_on_boot() is None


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


def test_apply_on_boot_is_one_shot(store, monkeypatch):
    power_profiles = pytest.importorskip("core.power_profiles")
    applied = []
    monkeypatch.setattr(power_profiles, "apply_profile_now", applied.append)

    monkeypatch.setattr(store, "_boot_time", lambda: 1_000.0)
    store.save(store.STOCK)
    assert store.apply_on_boot() == store.STOCK

    # One-shot: the next boot is not affected by the previous choice.
    assert store.load()["profile"] == store.KEEP
    monkeypatch.setattr(store, "_boot_time", lambda: 5_000.0)
    assert store.apply_on_boot() is None
    assert applied == [store.STOCK]
