"""Behaviour tests for the energy history SQLite layer.

``summary`` is polled by the dashboard and the iPhone, so it must stay cheap:
one connection and one scan for the three totals instead of the four
short-lived connections it used before the Lot 2 refactor.
"""

from __future__ import annotations

import time

import pytest

import core.energy_history as energy_module
from core.energy_history import EnergyHistory


@pytest.fixture()
def history(tmp_path, monkeypatch):
    # The module-level DB path is read by _connect(), so patching it here keeps
    # every query on the temporary database instead of the real one.
    monkeypatch.setattr(energy_module, "DB_FILE", tmp_path / "energy.db")
    return EnergyHistory()


def _insert(history: EnergyHistory, rows) -> None:
    with history._db() as conn:
        conn.executemany(
            "INSERT INTO samples (ts, wall_w, cpu_w, gpu_w, cpu_temp, gpu_temp, wh, saved_wh) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            [(ts, wall, 1.0, 1.0, 40.0, 40.0, wh, 0.0) for ts, wall, wh in rows],
        )


def test_summary_uses_a_single_connection(history, monkeypatch):
    now = int(time.time())
    _insert(
        history,
        [
            (now - 7200, 40.0, 80.0),
            (now - 3600, 60.0, 120.0),
            (now - 60, 80.0, 160.0),
        ],
    )

    connects = []
    original = history._connect

    def counting_connect():
        connects.append(1)
        return original()

    monkeypatch.setattr(history, "_connect", counting_connect)

    data = history.summary(days=1)

    assert len(connects) == 1, "summary must share one connection for all queries"
    assert data["window"]["samples"] == 3
    assert data["window"]["kwh"] == pytest.approx(0.36, abs=1e-4)
    assert data["window"]["avg_w"] == pytest.approx(60.0, abs=0.1)
    assert data["window"]["peak_w"] == 80.0
    assert data["window"]["cost_eur"] == pytest.approx(0.36 * 0.2516, abs=1e-3)
    assert sum(point["kwh"] for point in data["series"]) == pytest.approx(0.36, abs=1e-3)


def test_summary_windows_are_computed_from_the_same_scan(history):
    now = int(time.time())
    _insert(history, [(now - 60, 50.0, 100.0), (now - 30, 50.0, 100.0)])

    data = history.summary(days=1)

    # A one-day window covers both samples; today may or may not depending on
    # the time of day, but it can never exceed the window totals.
    assert data["window"]["samples"] == 2
    assert data["today"]["samples"] <= data["window"]["samples"]
    assert data["week"]["samples"] == data["window"]["samples"]


def test_summary_on_empty_database_returns_zeros(history):
    data = history.summary(days=7)

    assert data["range"] == "week"
    assert data["series"] == []
    assert data["window"] == {
        "kwh": 0.0,
        "avg_w": 0.0,
        "peak_w": 0.0,
        "samples": 0,
        "cost_eur": 0.0,
    }


def test_profile_impact_groups_samples_by_profile(history):
    now = int(time.time())
    with history._db() as conn:
        conn.executemany(
            "INSERT INTO samples "
            "(ts, wall_w, cpu_w, gpu_w, cpu_temp, gpu_temp, wh, saved_wh, profile) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            [
                (now - 300, 50.0, 10.0, 10.0, 40.0, 40.0, 10.0, 0.0, "STOCK_GAMING"),
                (now - 200, 50.0, 10.0, 10.0, 40.0, 40.0, 10.0, 0.0, "STOCK_GAMING"),
                (now - 100, 30.0, 8.0, 5.0, 38.0, 36.0, 5.0, 0.0, "ULTRA_ECO"),
            ],
        )

    data = history.profile_impact(days=1)

    assert data["baseline_w"] == 50.0
    assert [item["profile"] for item in data["profiles"]] == ["ULTRA_ECO", "STOCK_GAMING"]
    ultra = data["profiles"][0]
    assert ultra["avg_w"] == 30.0
    assert ultra["samples"] == 1
    assert ultra["saved_vs_stock_w"] == 20.0


def test_profile_impact_skips_untagged_samples(history):
    now = int(time.time())
    _insert(history, [(now, 40.0, 10.0)])

    assert history.profile_impact(days=1)["profiles"] == []


def test_prune_drops_rows_older_than_retention(history):
    now = int(time.time())
    old = now - (energy_module.RETENTION_DAYS + 1) * 86400
    _insert(history, [(old, 40.0, 10.0), (now, 40.0, 10.0)])

    history.prune()

    with history._db() as conn:
        assert conn.execute("SELECT COUNT(*) FROM samples").fetchone()[0] == 1


def test_export_csv_contains_the_stored_samples(history):
    now = int(time.time())
    _insert(history, [(now, 42.0, 0.5)])

    csv_text = history.export_csv(days=1)

    assert "timestamp;datetime;wall_watts" in csv_text
    assert "42.0" in csv_text


def test_wal_is_enabled_once_on_the_database(history):
    with history._db() as conn:
        mode = conn.execute("PRAGMA journal_mode").fetchone()[0]

    assert str(mode).lower() == "wal"
