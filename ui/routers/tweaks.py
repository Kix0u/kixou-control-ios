"""Réglages réversibles du PC, résolution, services, caches et plantages.

Toutes les routes vivent derrière l'authentification et la garde anti-CSRF
existantes. Le catalogue est figé dans ``core.pc_tweaks`` : aucune clé de
registre ni aucun nom de service ne vient du client.
"""

from __future__ import annotations

import asyncio

from fastapi.responses import JSONResponse

from core import pc_tweaks
from ui.routers.deps import app
from ui.routers.models import (
    TweakApplyRequest,
    TweakCacheCleanRequest,
    TweakDisplayRequest,
    TweakIdRequest,
    TweakServiceRequest,
)


def _error(message: str, status: int = 400) -> JSONResponse:
    return JSONResponse(status_code=status, content={"error": message})


# -----------------------------------------------------------------------------
# Catalogue et application
# -----------------------------------------------------------------------------
@app.get("/api/tweaks")
async def get_tweaks():
    return await asyncio.to_thread(pc_tweaks.snapshot)


@app.post("/api/tweaks/apply")
async def apply_tweak(req: TweakApplyRequest):
    result = await asyncio.to_thread(pc_tweaks.apply_tweak, req.id, req.value, "api")
    if not result.get("ok"):
        return _error(str(result.get("error") or "Réglage refusé."))
    return result["snapshot"]


@app.post("/api/tweaks/revert")
async def revert_tweak(req: TweakIdRequest):
    result = await asyncio.to_thread(pc_tweaks.revert_tweak, req.id, "api")
    if not result.get("ok"):
        return _error(str(result.get("error") or "Restauration refusée."))
    return result["snapshot"]


@app.post("/api/tweaks/restore")
async def restore_tweaks():
    result = await asyncio.to_thread(pc_tweaks.restore_all, "api")
    if not result.get("ok"):
        return _error(str(result.get("error") or "Restauration refusée."))
    return result["snapshot"]


@app.post("/api/tweaks/restart-explorer")
async def restart_tweak_explorer():
    result = await asyncio.to_thread(pc_tweaks.restart_explorer, "api")
    if not result.get("ok"):
        return _error(str(result.get("error") or "Explorateur non redémarré."))
    return result["snapshot"]


# -----------------------------------------------------------------------------
# Résolution d'écran
# -----------------------------------------------------------------------------
@app.get("/api/tweaks/display")
async def get_tweak_display():
    return await asyncio.to_thread(pc_tweaks.display_status)


@app.post("/api/tweaks/display")
async def set_tweak_display(req: TweakDisplayRequest):
    result = await asyncio.to_thread(pc_tweaks.apply_display, req.width, req.height, req.refresh, "api")
    if not result.get("ok"):
        return _error(str(result.get("error") or "Résolution refusée."))
    return result["display"]


@app.post("/api/tweaks/display/restore")
async def restore_tweak_display():
    result = await asyncio.to_thread(pc_tweaks.restore_display, "api")
    if not result.get("ok"):
        return _error(str(result.get("error") or "Résolution non restaurée."))
    return result["display"]


# -----------------------------------------------------------------------------
# Services (daemons)
# -----------------------------------------------------------------------------
@app.get("/api/tweaks/services")
async def get_tweak_services():
    return await asyncio.to_thread(pc_tweaks.services_status)


@app.post("/api/tweaks/services/{name}")
async def control_tweak_service(name: str, req: TweakServiceRequest):
    result = await asyncio.to_thread(pc_tweaks.control_service, name, req.action, "api")
    if not result.get("ok"):
        return JSONResponse(
            status_code=400,
            content={
                "error": str(result.get("error") or "Service refusé."),
                "services": result.get("services", []),
            },
        )
    return result


# -----------------------------------------------------------------------------
# Nettoyage des caches et plantages récents
# -----------------------------------------------------------------------------
@app.get("/api/tweaks/cache")
async def get_tweak_cache():
    return await asyncio.to_thread(pc_tweaks.scan_cache)


@app.post("/api/tweaks/cache/clean")
async def clean_tweak_cache(req: TweakCacheCleanRequest):
    result = await asyncio.to_thread(pc_tweaks.clean_cache, req.targets, "api")
    if not result.get("ok"):
        return _error(str(result.get("error") or "Nettoyage refusé."))
    return result


@app.get("/api/tweaks/crashes")
async def get_tweak_crashes(limit: int = 12):
    return await asyncio.to_thread(pc_tweaks.list_crashes, limit)
