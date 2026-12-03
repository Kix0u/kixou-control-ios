"""
Kixou Control Center - Energy History & Cost
Persists one telemetry sample every 10 seconds in SQLite and exposes daily /
weekly aggregates with an electricity tariff, plus CSV export.
"""

from __future__ import annotations

import csv
import io
import logging
import sqlite3
import threading
import time
from contextlib import contextmanager
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any, Dict, List, Optional

from core.telemetry_engine import telemetry_engine
from core.state_store import get_state_store

logger = logging.getLogger("Kixou.EnergyHistory")

BASE_DIR = Path(__file__).resolve().parent.parent
DB_FILE = BASE_DIR / "energy_history.db"
CONFIG_FILE = BASE_DIR / "energy_config.json"

SAMPLE_SECONDS = 10.0
RETENTION_DAYS = 35


class EnergyHistory:
    def __init__(self) -> None:
        self._running = False
        self._thread: Optional[threading.Thread] = None
        self._last_sample_ts = 0.0
        self._last_prune = 0.0
        self.config: Dict[str, Any] = {"tariff_eur_kwh": 0.2516}
        self._load_config()
        self._init_db()

    # ------------------------------------------------------------------ config
    def _load_config(self) -> None:
        try:
            data = get_state_store(CONFIG_FILE).load()
            if isinstance(data, dict):
                self.config.update(data)
        except Exception as exc:
            logger.debug(f"energy config load: {exc}")

    def _save_config(self) -> None:
        try:
            get_state_store(CONFIG_FILE).save(self.config)
        except Exception as exc:
            logger.error(f"energy config save: {exc}")

    def get_config(self) -> Dict[str, Any]:
        return {"tariff_eur_kwh": float(self.config.get("tariff_eur_kwh", 0.2516))}

    def set_config(self, updates: Dict[str, Any]) -> Dict[str, Any]:
        if "tariff_eur_kwh" in updates:
            try:
                self.config["tariff_eur_kwh"] = max(0.0, float(updates["tariff_eur_kwh"]))
            except (TypeError, ValueError):
                pass
        self._save_config()
        return self.get_config()

    # --------------------------------------------------------------------- db
    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(str(DB_FILE), timeout=5.0)
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute("PRAGMA synchronous=NORMAL")
        return conn

    @contextmanager
    def _db(self):
        conn = self._connect()
        try:
            yield conn
            conn.commit()
        finally:
            conn.close()

    def _init_db(self) -> None:
        try:
            with self._db() as conn:
                conn.execute(
                    """
                    CREATE TABLE IF NOT EXISTS samples (
                        ts INTEGER PRIMARY KEY,
                        wall_w REAL NOT NULL,
                        cpu_w REAL NOT NULL,
                        gpu_w REAL NOT NULL,
                        cpu_temp REAL,
                        gpu_temp REAL,
                        wh REAL NOT NULL,
                        saved_wh REAL
                    )
                    """
                )
                # `ts INTEGER PRIMARY KEY` is already an index; the old explicit
                # index was redundant and only slowed inserts / wasted space.
                conn.execute("DROP INDEX IF EXISTS idx_samples_ts")
        except Exception as exc:
            logger.error(f"energy db init: {exc}")

    # ------------------------------------------------------------------ thread
    def start(self) -> None:
        if self._running:
            return
        self._running = True
        self._thread = threading.Thread(target=self._loop, name="KixouEnergySampler", daemon=True)
        self._thread.start()
        logger.info("[+] Energy history sampler started.")

    def stop(self) -> None:
        self._running = False

    def _loop(self) -> None:
        while self._running:
            try:
                self.sample_once()
                now = time.time()
                if now - self._last_prune > 3600:
                    self._last_prune = now
                    self.prune()
            except Exception as exc:
                logger.debug(f"energy sample error: {exc}")
            time.sleep(SAMPLE_SECONDS)

    # ------------------------------------------------------------------ sample
    def sample_once(self) -> None:
        snapshot = telemetry_engine.get_latest_telemetry()
        now = time.time()
        if now - self._last_sample_ts < 5.0:
            return
        power = snapshot.get("power", {}) or {}
        cpu = snapshot.get("cpu", {}) or {}
        gpu = snapshot.get("gpu", {}) or {}
        wall = float(power.get("total_wall_watts", 0.0) or 0.0)
        dt = min(60.0, max(0.0, now - self._last_sample_ts)) if self._last_sample_ts else 0.0
        self._last_sample_ts = now
        wh = wall * (dt / 3600.0)
        saved = float(power.get("lifetime_wh_saved", power.get("cumulative_wh_saved", 0.0)) or 0.0)
        try:
            with self._db() as conn:
                conn.execute(
                    "INSERT OR REPLACE INTO samples (ts, wall_w, cpu_w, gpu_w, cpu_temp, gpu_temp, wh, saved_wh) "
                    "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                    (
                        int(now),
                        wall,
                        float(power.get("cpu_package_watts", 0.0) or 0.0),
                        float(power.get("gpu_board_watts", 0.0) or 0.0),
                        float(cpu.get("package_temp_c", 0.0) or 0.0),
                        float(gpu.get("core_temp_c", 0.0) or 0.0),
                        wh,
                        saved,
                    ),
                )
        except Exception as exc:
            logger.debug(f"energy insert: {exc}")

    def prune(self) -> None:
        cutoff = int(time.time() - RETENTION_DAYS * 86400)
        try:
            with self._db() as conn:
                conn.execute("DELETE FROM samples WHERE ts < ?", (cutoff,))
        except Exception as exc:
            logger.debug(f"energy prune: {exc}")

    # ----------------------------------------------------------------- summary
    def _aggregate(self, since_ts: float, bucket_seconds: int) -> List[Dict[str, Any]]:
        try:
            with self._db() as conn:
                rows = conn.execute(
                    """
                    SELECT (ts / ?) * ? AS bucket,
                           SUM(wh) AS kwh_raw,
                           AVG(wall_w) AS avg_w,
                           MAX(wall_w) AS peak_w
                    FROM samples
                    WHERE ts >= ?
                    GROUP BY bucket
                    ORDER BY bucket
                    """,
                    (bucket_seconds, bucket_seconds, int(since_ts)),
                ).fetchall()
        except Exception as exc:
            logger.debug(f"energy aggregate: {exc}")
            return []
        return [
            {
                "t": int(row[0]),
                "kwh": round((row[1] or 0.0) / 1000.0, 4),
                "avg_w": round(row[2] or 0.0, 1),
                "peak_w": round(row[3] or 0.0, 1),
            }
            for row in rows
        ]

    def _totals(self, since_ts: float) -> Dict[str, Any]:
        try:
            with self._db() as conn:
                row = conn.execute(
                    "SELECT SUM(wh), AVG(wall_w), MAX(wall_w), COUNT(*) FROM samples WHERE ts >= ?",
                    (int(since_ts),),
                ).fetchone()
        except Exception as exc:
            logger.debug(f"energy totals: {exc}")
            return {"kwh": 0.0, "avg_w": 0.0, "peak_w": 0.0, "samples": 0}
        return {
            "kwh": round((row[0] or 0.0) / 1000.0, 4),
            "avg_w": round(row[1] or 0.0, 1),
            "peak_w": round(row[2] or 0.0, 1),
            "samples": int(row[3] or 0),
        }

    def summary(self, days: int = 1) -> Dict[str, Any]:
        days = 7 if int(days) >= 7 else 1
        now = time.time()
        since = now - days * 86400
        bucket = 300 if days == 1 else 3600

        midnight = datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
        today_ts = midnight.timestamp()
        week_ts = (midnight - timedelta(days=6)).timestamp()

        day_totals = self._totals(today_ts)
        week_totals = self._totals(week_ts)
        window = self._totals(since)
        tariff = float(self.config.get("tariff_eur_kwh", 0.2516))

        series = self._aggregate(since, bucket)
        # Fill the graph so the x-axis is stable when data is sparse.
        return {
            "range": "week" if days == 7 else "day",
            "days": days,
            "bucket_seconds": bucket,
            "series": series,
            "window": {
                **window,
                "cost_eur": round(window["kwh"] * tariff, 3),
            },
            "today": {
                **day_totals,
                "cost_eur": round(day_totals["kwh"] * tariff, 3),
            },
            "week": {
                **week_totals,
                "cost_eur": round(week_totals["kwh"] * tariff, 3),
            },
            "tariff_eur_kwh": tariff,
        }

    def export_csv(self, days: int = 7) -> str:
        since = int(time.time() - max(1, min(90, int(days))) * 86400)
        buffer = io.StringIO()
        writer = csv.writer(buffer, delimiter=";")
        writer.writerow(
            ["timestamp", "datetime", "wall_watts", "cpu_watts", "gpu_watts", "cpu_temp_c", "gpu_temp_c", "energy_wh"]
        )
        try:
            with self._db() as conn:
                cursor = conn.execute(
                    "SELECT ts, wall_w, cpu_w, gpu_w, cpu_temp, gpu_temp, wh FROM samples WHERE ts >= ? ORDER BY ts",
                    (since,),
                )
                for row in cursor:
                    writer.writerow(
                        [
                            row[0],
                            time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(row[0])),
                            row[1],
                            row[2],
                            row[3],
                            row[4],
                            row[5],
                            round(row[6], 6),
                        ]
                    )
        except Exception as exc:
            logger.debug(f"energy export: {exc}")
        return buffer.getvalue()


energy_history = EnergyHistory()
