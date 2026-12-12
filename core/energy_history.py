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
        self.config: Dict[str, Any] = {"tariff_eur_kwh": 0.2516, "co2_g_per_kwh": 56.0}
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
        return {
            "tariff_eur_kwh": float(self.config.get("tariff_eur_kwh", 0.2516)),
            "co2_g_per_kwh": float(self.config.get("co2_g_per_kwh", 56.0)),
        }

    def set_config(self, updates: Dict[str, Any]) -> Dict[str, Any]:
        if "tariff_eur_kwh" in updates:
            try:
                self.config["tariff_eur_kwh"] = max(0.0, float(updates["tariff_eur_kwh"]))
            except (TypeError, ValueError):
                pass
        if "co2_g_per_kwh" in updates:
            try:
                # French grid intensity is around 56 gCO2/kWh; a user on another
                # grid can raise it up to a coal-heavy 1000 g/kWh.
                self.config["co2_g_per_kwh"] = max(0.0, min(1000.0, float(updates["co2_g_per_kwh"])))
            except (TypeError, ValueError):
                pass
        self._save_config()
        return self.get_config()

    # --------------------------------------------------------------------- db
    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(str(DB_FILE), timeout=5.0)
        # WAL is a persistent database setting (applied once in _init_db); only
        # the per-connection durability pragma has to be re-applied here.
        # Re-running `PRAGMA journal_mode=WAL` on every connect took a write
        # lock for nothing, which the 10 s sampler paid on each insert.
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
                conn.execute("PRAGMA journal_mode=WAL")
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
                        saved_wh REAL,
                        profile TEXT
                    )
                    """
                )
                columns = {row[1] for row in conn.execute("PRAGMA table_info(samples)")}
                if "profile" not in columns:
                    conn.execute("ALTER TABLE samples ADD COLUMN profile TEXT")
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
        profile = "UNKNOWN"
        try:
            from core.cpu_optimizer import cpu_optimizer

            profile = str(cpu_optimizer.current_profile or "UNKNOWN")
        except Exception:
            pass
        try:
            with self._db() as conn:
                conn.execute(
                    "INSERT OR REPLACE INTO samples "
                    "(ts, wall_w, cpu_w, gpu_w, cpu_temp, gpu_temp, wh, saved_wh, profile) "
                    "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    (
                        int(now),
                        wall,
                        float(power.get("cpu_package_watts", 0.0) or 0.0),
                        float(power.get("gpu_board_watts", 0.0) or 0.0),
                        float(cpu.get("package_temp_c", 0.0) or 0.0),
                        float(gpu.get("core_temp_c", 0.0) or 0.0),
                        wh,
                        saved,
                        profile,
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
    def _aggregate(
        self, conn: sqlite3.Connection, since_ts: float, bucket_seconds: int, offset_seconds: int = 0
    ) -> List[Dict[str, Any]]:
        """Groups samples into buckets.

        ``offset_seconds`` shifts the bucket grid so daily bars start at local
        midnight instead of UTC midnight (France is one or two hours off, which
        put part of a day in the neighbouring bar).
        """
        try:
            rows = conn.execute(
                """
                SELECT ((ts + ?) / ?) * ? - ? AS bucket,
                       SUM(wh) AS kwh_raw,
                       AVG(wall_w) AS avg_w,
                       MAX(wall_w) AS peak_w
                FROM samples
                WHERE ts >= ?
                GROUP BY bucket
                ORDER BY bucket
                """,
                (offset_seconds, bucket_seconds, bucket_seconds, offset_seconds, int(since_ts)),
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

    @staticmethod
    def _empty_totals() -> Dict[str, Any]:
        return {"kwh": 0.0, "avg_w": 0.0, "peak_w": 0.0, "samples": 0}

    def _totals_for(self, conn: sqlite3.Connection, windows: Dict[str, float]) -> Dict[str, Dict[str, Any]]:
        """Aggregate several time windows in a single table scan.

        ``summary`` used to open four SQLite connections and rescan the samples
        table three times (today / week / window). One conditional aggregate
        keeps the exact same output while touching the table only once, and the
        caller now shares a single connection with the chart query.
        """
        labels = list(windows.items())
        selects: List[str] = []
        params: List[float] = []
        for _, since_ts in labels:
            selects.append(
                "SUM(CASE WHEN ts >= ? THEN wh ELSE 0 END),"
                "COUNT(CASE WHEN ts >= ? THEN 1 END),"
                "AVG(CASE WHEN ts >= ? THEN wall_w END),"
                "MAX(CASE WHEN ts >= ? THEN wall_w END)"
            )
            params.extend([int(since_ts)] * 4)

        try:
            row = conn.execute("SELECT " + ", ".join(selects) + " FROM samples", params).fetchone()
        except Exception as exc:
            logger.debug(f"energy totals: {exc}")
            row = None

        result: Dict[str, Dict[str, Any]] = {}
        for index, (label, _) in enumerate(labels):
            if row is None:
                result[label] = self._empty_totals()
                continue
            base = index * 4
            result[label] = {
                "kwh": round((row[base] or 0.0) / 1000.0, 4),
                "avg_w": round(row[base + 2] or 0.0, 1),
                "peak_w": round(row[base + 3] or 0.0, 1),
                "samples": int(row[base + 1] or 0),
            }
        return result

    def summary(self, days: int = 1) -> Dict[str, Any]:
        days = 7 if int(days) >= 7 else 1
        now = time.time()
        since = now - days * 86400
        bucket = 300 if days == 1 else 3600

        midnight = datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
        today_ts = midnight.timestamp()
        week_ts = (midnight - timedelta(days=6)).timestamp()
        tariff = float(self.config.get("tariff_eur_kwh", 0.2516))

        # One connection, one scan for the three totals and one grouped scan
        # for the chart, instead of the previous four short-lived connections.
        try:
            with self._db() as conn:
                totals = self._totals_for(
                    conn,
                    {"today": today_ts, "week": week_ts, "window": since},
                )
                series = self._aggregate(conn, since, bucket)
        except Exception as exc:
            logger.debug(f"energy summary: {exc}")
            totals = {label: self._empty_totals() for label in ("today", "week", "window")}
            series = []

        day_totals = totals["today"]
        week_totals = totals["week"]
        window = totals["window"]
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

    def profile_impact(self, days: int = 7) -> Dict[str, Any]:
        """Average wall power per profile, to prove what each eco tier saves.

        Samples are tagged with the active profile at capture time, so this is
        a real measurement window, not a theoretical estimate.
        """
        days = max(1, min(RETENTION_DAYS, int(days or 7)))
        since = int(time.time() - days * 86400)
        try:
            with self._db() as conn:
                rows = conn.execute(
                    """
                    SELECT profile, COUNT(*), AVG(wall_w), MIN(wall_w), MAX(wall_w), AVG(cpu_w), AVG(gpu_w)
                    FROM samples
                    WHERE ts >= ? AND profile IS NOT NULL AND profile != ''
                    GROUP BY profile
                    ORDER BY AVG(wall_w) ASC
                    """,
                    (since,),
                ).fetchall()
        except Exception as exc:
            logger.debug(f"energy profile impact: {exc}")
            rows = []

        profiles: List[Dict[str, Any]] = [
            {
                "profile": str(row[0]),
                "samples": int(row[1] or 0),
                "avg_w": round(float(row[2] or 0.0), 1),
                "min_w": round(float(row[3] or 0.0), 1),
                "max_w": round(float(row[4] or 0.0), 1),
                "avg_cpu_w": round(float(row[5] or 0.0), 1),
                "avg_gpu_w": round(float(row[6] or 0.0), 1),
                "saved_vs_stock_w": 0.0,
            }
            for row in rows
        ]
        baseline = next((item["avg_w"] for item in profiles if item["profile"] == "STOCK_GAMING"), None)
        if baseline is not None:
            for item in profiles:
                if item["profile"] != "STOCK_GAMING":
                    item["saved_vs_stock_w"] = round(baseline - item["avg_w"], 1)
        return {
            "days": days,
            "baseline_w": round(baseline, 1) if baseline is not None else None,
            "profiles": profiles,
        }

    def monthly(self, days: int = 30) -> Dict[str, Any]:
        """Day-by-day totals for the monthly report and the CO2 estimate.

        ``summary()`` is tuned for the 24 h / 7 d charts and clamps its range;
        the report needs a real month and a per-day series, so it runs its own
        grouped query on the same connection helper.
        """
        days = max(1, min(365, int(days or 30)))
        since = int(time.time() - days * 86400)
        tariff = float(self.config.get("tariff_eur_kwh", 0.2516))
        co2_factor = float(self.config.get("co2_g_per_kwh", 56.0))
        series: List[Dict[str, Any]] = []
        profiles: List[Dict[str, Any]] = []
        totals = self._empty_totals()
        # Align day buckets on local midnight (UTC buckets split the evening).
        local_offset = int(-time.timezone) + (3600 if time.localtime().tm_isdst > 0 else 0)
        try:
            with self._db() as conn:
                totals = self._totals_for(conn, {"window": since})["window"]
                for row in self._aggregate(conn, since, 86400, local_offset):
                    series.append(
                        {
                            "date": datetime.fromtimestamp(row["t"]).strftime("%Y-%m-%d"),
                            "kwh": row["kwh"],
                            "avg_w": row["avg_w"],
                            "peak_w": row["peak_w"],
                        }
                    )
                rows = conn.execute(
                    """
                    SELECT profile, COUNT(*), AVG(wall_w), MAX(wall_w)
                    FROM samples
                    WHERE ts >= ? AND profile IS NOT NULL AND profile != ''
                    GROUP BY profile
                    ORDER BY AVG(wall_w) ASC
                    """,
                    (since,),
                ).fetchall()
                profiles = [
                    {
                        "profile": str(row[0]),
                        "samples": int(row[1] or 0),
                        "avg_w": round(float(row[2] or 0.0), 1),
                        "peak_w": round(float(row[3] or 0.0), 1),
                    }
                    for row in rows
                ]
        except Exception as exc:
            logger.debug(f"energy monthly: {exc}")

        kwh = round(totals["kwh"], 4)
        # Coverage matters: a 30-day window with 7 days of samples must not be
        # presented as a full month of consumption.
        covered_hours = round(totals["samples"] * SAMPLE_SECONDS / 3600.0, 1)
        return {
            "days": days,
            "since": since,
            "covered_hours": covered_hours,
            "covered_days": round(covered_hours / 24.0, 1),
            "kwh": kwh,
            "cost_eur": round(kwh * tariff, 3),
            "co2_kg": round(kwh * co2_factor / 1000.0, 3),
            "avg_w": totals["avg_w"],
            "peak_w": totals["peak_w"],
            "samples": totals["samples"],
            "tariff_eur_kwh": tariff,
            "co2_g_per_kwh": co2_factor,
            "series": series,
            "profiles": profiles,
        }

    def export_csv(self, days: int = 7) -> str:
        since = int(time.time() - max(1, min(90, int(days))) * 86400)
        buffer = io.StringIO()
        writer = csv.writer(buffer, delimiter=";")
        writer.writerow(
            [
                "timestamp",
                "datetime",
                "wall_watts",
                "cpu_watts",
                "gpu_watts",
                "cpu_temp_c",
                "gpu_temp_c",
                "energy_wh",
                "profile",
            ]
        )
        try:
            with self._db() as conn:
                cursor = conn.execute(
                    "SELECT ts, wall_w, cpu_w, gpu_w, cpu_temp, gpu_temp, wh, profile "
                    "FROM samples WHERE ts >= ? ORDER BY ts",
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
                            row[7] or "",
                        ]
                    )
        except Exception as exc:
            logger.debug(f"energy export: {exc}")
        return buffer.getvalue()


energy_history = EnergyHistory()
