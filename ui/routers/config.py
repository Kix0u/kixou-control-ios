"""Configuration bundle, energy history, alerts and native push."""

from __future__ import annotations

import asyncio
import logging
import time
from typing import Any, Dict, Optional, Tuple

from fastapi import Request
from fastapi.responses import JSONResponse, Response

from core import config_bundle
from core.alert_hub import alert_hub
from core.energy_history import energy_history
from core.push_apns import apns
from core.telemetry_engine import BASELINE_STOCK_IDLE_WATTS, telemetry_engine
from ui.routers.deps import app, cache, cached_call
from ui.routers.models import (
    AlertsConfigRequest,
    ApnsRegisterRequest,
    ApnsUnregisterRequest,
    EnergyConfigRequest,
    PushSubscribeRequest,
    PushUnsubscribeRequest,
)

logger = logging.getLogger("Kixou.WebDashboard")


# -----------------------------------------------------------------------------
# Full configuration backup / restore
# -----------------------------------------------------------------------------
@app.get("/api/config/export")
async def export_config(include_secrets: bool = True):
    """Downloads the full configuration bundle (v2).

    Unlike the historical v1 export this includes every persistent JSON store:
    scenes, boot/wake profiles, hardware limits, automation rules, alert
    channels, energy tariff, watchdog thresholds, Wi-Fi mode and known devices.
    """
    payload = await asyncio.to_thread(config_bundle.export_bundle, include_secrets)
    return JSONResponse(
        content=payload,
        headers={
            "Content-Disposition": f'attachment; filename="{config_bundle.bundle_filename()}"',
            "Cache-Control": "no-store",
        },
    )


# Expected shape of state_backup.json. Unknown keys are dropped and known keys
# are type-checked so an imported config cannot smuggle junk into the state.
_STATE_SCHEMA: Dict[str, Any] = {
    "boot_mode": str,
    "original_power_scheme_guid": str,
    "eco_power_scheme_guid": (str, type(None)),
    "disabled_pnp_instances": list,
    "disabled_secondary_adapters": list,
    "wake_disabled_devices": list,
    "hard_lock_screen": bool,
    "input_blocked": bool,
    "power_button_locked": bool,
    "chassis_led_off": bool,
    "original_pbutton_action": int,
    "original_sbutton_action": int,
    "original_gpu_clocks": dict,
    "network_mode": str,
    "hotspot_mac_whitelist": list,
    "force_stock_on_boot": (bool, type(None)),
    "last_stock_boot": (int, float, type(None)),
    "last_saved_timestamp": (int, float),
}


# Lists of hardware identifiers that end up inside PowerShell one-liners.
_STRING_LIST_FIELDS = {
    "disabled_pnp_instances",
    "disabled_secondary_adapters",
    "wake_disabled_devices",
    "hotspot_mac_whitelist",
}


def _sanitize_state_backup(state_data: Dict[str, Any]) -> Tuple[Optional[Dict[str, Any]], Optional[str]]:
    """Returns ``(clean_state, error)``.

    Unknown keys are discarded (forward/backward compatibility) while the type of
    every known key is enforced. ``bool`` is rejected where an ``int`` is
    expected because ``isinstance(True, int)`` is true in Python.
    """
    clean: Dict[str, Any] = {}
    for key, value in state_data.items():
        expected = _STATE_SCHEMA.get(key)
        if expected is None:
            continue
        if key in _STRING_LIST_FIELDS:
            strings = config_bundle.clean_string_list(value)
            if strings is None:
                return None, f"Type invalide pour '{key}'"
            clean[key] = strings
            continue
        if isinstance(value, bool) and expected is int:
            return None, f"Type invalide pour '{key}'"
        if not isinstance(value, expected):
            return None, f"Type invalide pour '{key}'"
        clean[key] = value
    if not clean:
        return None, "Aucun champ de configuration reconnu"
    return clean, None


@app.post("/api/config/import/preview")
async def preview_config_import(req: Request):
    """Validates a bundle and lists the files it would change (no write)."""
    if int(req.headers.get("content-length") or 0) > config_bundle.MAX_TOTAL_BYTES * 2:
        return JSONResponse(status_code=413, content={"error": "Sauvegarde trop volumineuse"})
    try:
        payload = await req.json()
    except Exception:
        return JSONResponse(status_code=400, content={"error": "JSON invalide"})
    result = await asyncio.to_thread(config_bundle.preview_bundle, payload, _sanitize_state_backup)
    if not result.get("ok"):
        return JSONResponse(status_code=400, content=result)
    return result


@app.post("/api/config/import")
async def import_config(req: Request):
    """Restores a v1 or v2 configuration bundle after full validation."""
    if int(req.headers.get("content-length") or 0) > config_bundle.MAX_TOTAL_BYTES * 2:
        return JSONResponse(status_code=413, content={"error": "Sauvegarde trop volumineuse"})
    try:
        payload = await req.json()
    except Exception:
        return JSONResponse(status_code=400, content={"error": "JSON invalide"})
    try:
        result = await asyncio.to_thread(config_bundle.apply_bundle, payload, _sanitize_state_backup)
    except config_bundle.BundleError as exc:
        return JSONResponse(status_code=400, content={"error": str(exc)})
    except Exception as exc:
        return JSONResponse(status_code=400, content={"error": str(exc)})
    return result


# -----------------------------------------------------------------------------
# Energy history & cost
# -----------------------------------------------------------------------------
@app.get("/api/energy/savings")
async def get_energy_savings(kwh_price: float = 0.25):
    """Estimates kWh and EUR saved compared to the stock idle baseline."""
    snapshot = telemetry_engine.get_latest_telemetry() or {}
    power = snapshot.get("power", {}) or {}
    try:
        current_w = float(power.get("total_wall_watts", 0.0) or 0.0)
    except (TypeError, ValueError):
        current_w = 0.0
    baseline_w = BASELINE_STOCK_IDLE_WATTS
    saved_w = max(0.0, baseline_w - current_w) if current_w > 0 else 0.0
    saved_kwh_per_day = (saved_w * 24.0) / 1000.0
    saved_eur_per_day = saved_kwh_per_day * max(0.0, kwh_price)
    return {
        "current_w": round(current_w, 1),
        "baseline_w": baseline_w,
        "saved_w": round(saved_w, 1),
        "saved_kwh_day": round(saved_kwh_per_day, 2),
        "saved_eur_day": round(saved_eur_per_day, 2),
        "saved_eur_month": round(saved_eur_per_day * 30.0, 2),
        "cumulative_wh_saved": round(float(power.get("cumulative_wh_saved", 0.0) or 0.0), 2),
        "lifetime_wh_saved": round(float(power.get("lifetime_wh_saved", 0.0) or 0.0), 2),
        "kwh_price": kwh_price,
    }


@app.get("/api/energy/impact")
async def get_energy_impact(days: int = 7):
    """Measured average wall power per profile (real samples, not a guess)."""
    data = await cached_call(f"energy.impact.{days}", 30.0, energy_history.profile_impact, days)
    return JSONResponse(content=data, headers={"Cache-Control": "no-store"})


@app.get("/api/energy/summary")
async def get_energy_summary(days: int = 1):
    summary = await cached_call(f"energy.{days}", 20.0, energy_history.summary, days)
    return JSONResponse(
        content={**summary, "config": energy_history.get_config()}, headers={"Cache-Control": "no-store"}
    )


@app.get("/api/energy/config")
async def get_energy_config():
    return energy_history.get_config()


@app.post("/api/energy/config")
async def set_energy_config(req: EnergyConfigRequest):
    updates = {"tariff_eur_kwh": req.tariff_eur_kwh}
    if req.co2_g_per_kwh is not None:
        updates["co2_g_per_kwh"] = req.co2_g_per_kwh
    config = energy_history.set_config(updates)
    cache.drop("energy.1")
    cache.drop("energy.7")
    return config


@app.get("/api/energy/export.csv")
async def export_energy_csv(days: int = 7):
    csv_text = await asyncio.to_thread(energy_history.export_csv, days)
    filename = f"kixou-energy-{time.strftime('%Y%m%d-%H%M')}.csv"
    return Response(
        content=csv_text.encode("utf-8"),
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )


# -----------------------------------------------------------------------------
# Alerts (Telegram / Discord / ntfy / Web Push)
# -----------------------------------------------------------------------------
@app.get("/api/alerts/config")
async def get_alerts_config():
    config = alert_hub.get_config()
    # Never echo full secrets back to the UI.
    for key in ("telegram_token", "discord_webhook"):
        if config.get(key):
            config[key] = "••••" + str(config[key])[-6:]
    config["push"] = alert_hub.push_status()
    return JSONResponse(content=config, headers={"Cache-Control": "no-store"})


@app.post("/api/alerts/config")
async def set_alerts_config(req: AlertsConfigRequest):
    updates = {key: value for key, value in req.model_dump(exclude_none=True).items()}
    # Ignore masked secrets coming back from the UI.
    for key in ("telegram_token", "discord_webhook"):
        if isinstance(updates.get(key), str) and updates[key].startswith("••••"):
            updates.pop(key, None)
    config = alert_hub.update_config(updates)
    for key in ("telegram_token", "discord_webhook"):
        if config.get(key):
            config[key] = "••••" + str(config[key])[-6:]
    return config


@app.post("/api/alerts/test")
async def test_alerts():
    return await asyncio.to_thread(alert_hub.test)


@app.get("/api/alerts/push/status")
async def push_status():
    return alert_hub.push_status()


@app.post("/api/alerts/push/subscribe")
async def push_subscribe(req: PushSubscribeRequest):
    return alert_hub.subscribe(req.subscription)


@app.post("/api/alerts/push/unsubscribe")
async def push_unsubscribe(req: PushUnsubscribeRequest):
    return alert_hub.unsubscribe(req.endpoint)


# -----------------------------------------------------------------------------
# Native iOS push (APNs)
# -----------------------------------------------------------------------------
@app.get("/api/push/apns/status")
async def apns_status():
    return apns.status()


@app.post("/api/push/apns/register")
async def apns_register(req: ApnsRegisterRequest):
    try:
        result = await asyncio.to_thread(apns.register, req.token, req.environment, req.platform or "ios")
    except ValueError as exc:
        return JSONResponse(status_code=400, content={"error": str(exc)})
    return result


@app.post("/api/push/apns/unregister")
async def apns_unregister(req: ApnsUnregisterRequest):
    return await asyncio.to_thread(apns.unregister, req.token)


@app.post("/api/push/apns/test")
async def apns_test():
    result = await asyncio.to_thread(
        apns.send_alert,
        "Kixou · Test iOS",
        "Les notifications natives sont opérationnelles.",
        "/",
        "test",
    )
    return result
