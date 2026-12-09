"""Diagnostics, power actions, process manager and local HTTPS."""

from __future__ import annotations

import asyncio
import logging
import subprocess
from typing import Any, Dict, List

import psutil
from fastapi.responses import FileResponse, JSONResponse

from core.boot_manager import MODE_HEADLESS_ECO, MODE_STOCK_HOTSPOT, MODE_STOCK_RESTORE
from core.https_manager import CA_CERT_FILE as HTTPS_CA_FILE
from core.https_manager import https_manager
from core.self_diagnostics import self_diagnostics
from core.system_shedder import system_shedder
from ui.routers.deps import BASE_DIR, _net_ctx, app, boot_manager, cache, cached_call
from ui.routers.models import KillProcessRequest, RebootRequest, ShutdownRequest

logger = logging.getLogger("Kixou.WebDashboard")


# -----------------------------------------------------------------------------
# Diagnostics
# -----------------------------------------------------------------------------
@app.post("/api/diagnostics/run")
@app.get("/api/diagnostics/run")
async def run_diagnostics_endpoint():
    report = await cached_call("diagnostics", 5.0, self_diagnostics.run_all)
    return JSONResponse(content=report, headers={"Cache-Control": "no-store"})


@app.post("/api/system/emergency-shutdown")
async def emergency_shutdown():
    """Instant forced PC shutdown (0s delay)."""
    subprocess.Popen(["shutdown", "/s", "/f", "/t", "0"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return {"status": "shutting_down"}


@app.get("/api/system/restore-dryrun")
async def restore_dryrun():
    """Checks that emergency_restore scripts, state_backup.json and hotspot services are ready."""
    checks = []
    for fname in ("emergency_restore.bat", "emergency_restore.ps1", "state_backup.json"):
        p = BASE_DIR / fname
        checks.append({"name": fname, "ok": p.exists(), "detail": "Présent" if p.exists() else "Manquant"})

    ps_svc = (
        "Get-Service WlanSvc,icssvc,SharedAccess -ErrorAction SilentlyContinue | "
        'ForEach-Object { "$($_.Name)=$($_.Status)" }'
    )
    try:
        res = await asyncio.to_thread(
            subprocess.run,
            ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_svc],
            capture_output=True,
            text=True,
            timeout=5,
        )
        for line in (res.stdout or "").splitlines():
            if "=" in line:
                svc, st = line.strip().split("=", 1)
                checks.append({"name": f"Service {svc}", "ok": st.lower() == "running", "detail": st})
    except Exception as exc:
        checks.append({"name": "Services Windows", "ok": False, "detail": str(exc)})

    return {"ok": all(c["ok"] for c in checks), "checks": checks}


# -----------------------------------------------------------------------------
# Power, boot & session
# -----------------------------------------------------------------------------
@app.post("/api/system/reboot")
async def trigger_reboot(req: RebootRequest):
    if req.mode not in (MODE_STOCK_RESTORE, MODE_HEADLESS_ECO, MODE_STOCK_HOTSPOT):
        return JSONResponse(status_code=400, content={"error": f"Invalid reboot mode: {req.mode}"})
    asyncio.create_task(_async_reboot(req.mode))
    return {"status": "ok", "message": f"Reboot initiated in mode: {req.mode}"}


async def _async_reboot(mode: str):
    await asyncio.sleep(1.0)
    await asyncio.to_thread(boot_manager.reboot_pc, mode)


@app.post("/api/system/shutdown")
async def trigger_shutdown(req: ShutdownRequest):
    await asyncio.to_thread(boot_manager.shutdown_pc, req.timer_seconds)
    return {"status": "ok", "timer_seconds": req.timer_seconds}


@app.post("/api/system/shutdown-cancel")
@app.post("/api/system/shutdown/cancel")
async def cancel_shutdown():
    await asyncio.to_thread(boot_manager.cancel_shutdown)
    return {"status": "ok"}


@app.post("/api/system/sleep")
async def trigger_sleep():
    asyncio.create_task(_async_sleep())
    return {"status": "ok"}


async def _async_sleep():
    await asyncio.sleep(1.0)
    await asyncio.to_thread(boot_manager.sleep_pc)


@app.post("/api/system/hibernate")
async def trigger_hibernate():
    asyncio.create_task(_async_hibernate())
    return {"status": "ok"}


async def _async_hibernate():
    await asyncio.sleep(1.0)
    await asyncio.to_thread(boot_manager.hibernate_pc)


@app.post("/api/system/lock")
async def trigger_lock():
    await asyncio.to_thread(boot_manager.lock_session)
    return {"status": "ok"}


# -----------------------------------------------------------------------------
# Process manager
# -----------------------------------------------------------------------------
def _get_top_processes(limit: int = 25) -> List[Dict[str, Any]]:
    procs: List[Dict[str, Any]] = []
    for proc in psutil.process_iter(["pid", "name", "status"]):
        try:
            info = proc.info
            with proc.oneshot():
                cpu_percent = proc.cpu_percent(interval=None)
                memory_mb = round(proc.memory_info().rss / (1024 * 1024), 1)
            procs.append(
                {
                    "pid": info.get("pid"),
                    "name": info.get("name") or "unknown",
                    "cpu_percent": round(cpu_percent, 1),
                    "memory_mb": memory_mb,
                    "status": info.get("status", "running"),
                }
            )
        except (psutil.NoSuchProcess, psutil.AccessDenied, psutil.ZombieProcess):
            continue
    procs.sort(key=lambda item: (item["cpu_percent"], item["memory_mb"]), reverse=True)
    return procs[:limit]


@app.get("/api/processes")
@app.get("/api/processes/top")
async def get_processes():
    procs = await cached_call("processes.top", 2.0, _get_top_processes)
    return {"processes": procs}


@app.post("/api/processes/kill")
async def kill_process(req: KillProcessRequest):
    try:
        proc = psutil.Process(req.pid)
        await asyncio.to_thread(proc.terminate)
        cache.drop("processes.top", "apps.list")
        return {"status": "ok", "pid": req.pid}
    except Exception as exc:
        return JSONResponse(status_code=500, content={"error": str(exc)})


@app.post("/api/processes/shed-bloat")
@app.post("/api/processes/shed")
async def shed_bloat():
    result = await asyncio.to_thread(system_shedder.shed_services_and_bloat)
    cache.drop("processes.top")
    return result


@app.post("/api/processes/restore-bloat")
@app.post("/api/processes/restore")
async def restore_bloat():
    result = await asyncio.to_thread(system_shedder.restore_services_and_bloat)
    cache.drop("processes.top")
    return result


# -----------------------------------------------------------------------------
# Local HTTPS (service worker, PWA install, Web Push on iOS)
# -----------------------------------------------------------------------------
@app.get("/api/https/status")
async def https_status():
    lan_ip = _net_ctx.get("lan_ip") or ""
    hotspot_ip = _net_ctx.get("hotspot_ip") or ""
    return await asyncio.to_thread(https_manager.status, lan_ip, hotspot_ip)


@app.post("/api/https/generate")
async def https_generate():
    lan_ip = _net_ctx.get("lan_ip") or ""
    hotspot_ip = _net_ctx.get("hotspot_ip") or ""
    return await asyncio.to_thread(https_manager.generate, lan_ip, hotspot_ip)


@app.get("/api/https/ca")
async def https_download_ca():
    if not HTTPS_CA_FILE.exists():
        return JSONResponse(status_code=404, content={"error": "Certificat absent"})
    return FileResponse(
        str(HTTPS_CA_FILE),
        media_type="application/x-x509-ca-cert",
        filename="kixou-ca.crt",
        headers={"Cache-Control": "no-store"},
    )
