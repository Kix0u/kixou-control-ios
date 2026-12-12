"""Power meter, per-app energy, target power, monthly report and audit log."""

from __future__ import annotations

import asyncio
import json
import time
from typing import Any, Dict

from fastapi.responses import JSONResponse, Response

from core import audit_log
from core.app_energy import app_energy
from core.monthly_report import build_image
from core.power_meter import power_meter
from core.power_target import power_target
from ui.routers.deps import app, cache
from ui.routers.models import PowerMeterRequest, PowerTargetRequest


def _json(content: Any, headers: Dict[str, str] | None = None) -> JSONResponse:
    # ``cache_policy_middleware`` already sets no-store on every /api/ route.
    return JSONResponse(content=content, headers=headers or None)


# -----------------------------------------------------------------------------
# Local smart-plug power meter
# -----------------------------------------------------------------------------
@app.get("/api/power/meter")
async def get_power_meter():
    return _json(power_meter.status())


@app.post("/api/power/meter")
async def set_power_meter(req: PowerMeterRequest):
    values = req.model_dump(exclude_none=True)
    power_meter.update(values)
    audit_log.record(
        "dashboard",
        "power_meter_config",
        f"Prise {values.get('driver', '?')} {values.get('host', '')}".strip(),
        after=power_meter.config(),
    )
    # The header of every dashboard reads the meter through the snapshot.
    cache.drop_prefix("telemetry")
    return _json(power_meter.status())


@app.post("/api/power/meter/test")
async def test_power_meter():
    result = await asyncio.to_thread(power_meter.test)
    return _json(result)


# -----------------------------------------------------------------------------
# Energy per application
# -----------------------------------------------------------------------------
@app.get("/api/energy/apps")
async def get_energy_apps(limit: int = 12):
    return _json(app_energy.top(limit))


@app.post("/api/energy/apps/reset")
async def reset_energy_apps():
    await asyncio.to_thread(app_energy.reset)
    return _json({"status": "ok"})


# -----------------------------------------------------------------------------
# Target wall power regulator
# -----------------------------------------------------------------------------
@app.get("/api/power/target")
async def get_power_target():
    return _json(power_target.status())


@app.post("/api/power/target")
async def set_power_target(req: PowerTargetRequest):
    values = req.model_dump(exclude_none=True)
    power_target.update(values)
    return _json(power_target.status())


# -----------------------------------------------------------------------------
# Monthly report (PNG) and its JSON summary
# -----------------------------------------------------------------------------
@app.get("/api/report/month")
async def get_month_summary(days: int = 30):
    from core.energy_history import energy_history

    data = await asyncio.to_thread(energy_history.monthly, days)
    return _json(data)


@app.get("/api/report/month.png")
async def get_month_png(days: int = 30):
    try:
        payload = await asyncio.to_thread(build_image, days)
    except Exception as exc:
        return JSONResponse(status_code=500, content={"error": f"Rapport impossible : {exc}"})
    filename = f"kixou-rapport-{time.strftime('%Y%m')}.png"
    return Response(
        content=payload,
        media_type="image/png",
        headers={
            "Content-Disposition": f'inline; filename="{filename}"',
            "Cache-Control": "no-store",
        },
    )


# -----------------------------------------------------------------------------
# Hardware action audit log
# -----------------------------------------------------------------------------
@app.get("/api/audit")
async def get_audit(limit: int = 50):
    return _json({"entries": await asyncio.to_thread(audit_log.entries, limit)})


@app.post("/api/audit/clear")
async def clear_audit():
    await asyncio.to_thread(audit_log.clear)
    return _json({"status": "ok"})


@app.get("/api/audit/export.json")
async def export_audit(limit: int = 400):
    entries = await asyncio.to_thread(audit_log.entries, limit)
    payload = json.dumps({"entries": entries}, ensure_ascii=False, indent=2).encode("utf-8")
    filename = f"kixou-audit-{time.strftime('%Y%m%d-%H%M')}.json"
    return Response(
        content=payload,
        media_type="application/json; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="{filename}"', "Cache-Control": "no-store"},
    )
