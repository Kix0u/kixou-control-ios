"""Diagnostics, power actions, process manager and local HTTPS."""

from __future__ import annotations

import asyncio
import logging
import os
import subprocess
import time
from typing import Any, Dict, List

import psutil
from fastapi.responses import FileResponse, JSONResponse

from core.boot_manager import MODE_HEADLESS_ECO, MODE_STOCK_HOTSPOT, MODE_STOCK_RESTORE
from core.gpu_processes import sample_process_gpu, visible_window_pids
from core.https_manager import CA_CERT_FILE as HTTPS_CA_FILE
from core.https_manager import https_manager
from core.self_diagnostics import self_diagnostics
from core.system_shedder import system_shedder
from core.telemetry_engine import telemetry_engine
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
def _get_top_processes(limit: int = 120, apps_only: bool = False) -> List[Dict[str, Any]]:
    """Every running task with its CPU, RAM, GPU and VRAM share.

    Windows publishes per-process GPU memory and engine time through the WDDM
    performance counters (``core.gpu_processes``). Rows are sorted by combined
    load, so a game or a browser that uses the GPU appears next to a CPU hog.
    """
    gpu_usage = sample_process_gpu()
    window_pids = visible_window_pids()
    procs: List[Dict[str, Any]] = []
    for proc in psutil.process_iter(["pid", "name", "status"]):
        try:
            info = proc.info
            pid = int(info.get("pid") or 0)
            if pid <= 0:
                continue
            with proc.oneshot():
                cpu_percent = proc.cpu_percent(interval=None)
                memory_mb = round(proc.memory_info().rss / (1024 * 1024), 1)
                threads = proc.num_threads()
                create_time = proc.create_time()
            has_window = pid in window_pids
            if apps_only and not has_window:
                continue
            gpu = gpu_usage.get(pid, {})
            procs.append(
                {
                    "pid": pid,
                    "name": info.get("name") or "unknown",
                    "cpu_percent": round(cpu_percent, 1),
                    "memory_mb": memory_mb,
                    "gpu_percent": round(float(gpu.get("gpu_percent", 0.0)), 1),
                    "vram_mb": round(float(gpu.get("vram_mb", 0.0)), 1),
                    "shared_gpu_mb": round(float(gpu.get("shared_gpu_mb", 0.0)), 1),
                    "threads": int(threads),
                    "has_window": has_window,
                    "status": info.get("status", "running"),
                    "uptime_sec": max(0, int(time.time() - create_time)),
                }
            )
        except (psutil.NoSuchProcess, psutil.AccessDenied, psutil.ZombieProcess):
            continue
    procs.sort(
        key=lambda item: (item["gpu_percent"] * 2 + item["cpu_percent"], item["memory_mb"]),
        reverse=True,
    )
    return procs[:limit]


def _get_system_usage() -> Dict[str, Any]:
    """CPU/RAM/GPU totals shown above the process table."""
    snapshot = telemetry_engine.get_latest_telemetry() or {}
    cpu = snapshot.get("cpu") or {}
    memory = snapshot.get("memory") or {}
    gpu = snapshot.get("gpu") or {}
    cpu_percent = float(cpu.get("total_usage_pct") or 0.0)
    if not snapshot:
        cpu_percent = float(psutil.cpu_percent(interval=None))
    if not memory or not memory.get("total_mb"):
        vm = psutil.virtual_memory()
        memory = {
            "total_mb": round(vm.total / (1024 * 1024), 1),
            "used_mb": round((vm.total - vm.available) / (1024 * 1024), 1),
            "available_mb": round(vm.available / (1024 * 1024), 1),
            "percent": round(float(vm.percent), 1),
        }
    try:
        threads = psutil.cpu_count(logical=True) or 0
        physical = psutil.cpu_count(logical=False) or 0
    except Exception:
        threads, physical = 0, 0
    return {
        "cpu": {
            "percent": round(cpu_percent, 1),
            "threads": threads,
            "physical_cores": physical,
            "frequency_mhz": int(cpu.get("avg_frequency_mhz") or 0),
            "model": cpu.get("model") or "",
        },
        "memory": memory,
        "gpu": gpu,
        "process_count": len(psutil.pids()),
        "updated_at": time.time(),
    }


@app.get("/api/processes")
@app.get("/api/processes/top")
async def get_processes(limit: int = 120, apps_only: bool = False):
    safe_limit = max(1, min(int(limit or 120), 400))
    procs = await cached_call(
        f"processes.top.{safe_limit}.{int(apps_only)}", 2.0, _get_top_processes, safe_limit, apps_only
    )
    summary = await cached_call("processes.summary", 2.0, _get_system_usage)
    return {"processes": procs, "summary": summary, "updated_at": time.time()}


@app.post("/api/processes/kill")
async def kill_process(req: KillProcessRequest):
    if req.pid <= 0 or req.pid == os.getpid():
        return JSONResponse(status_code=400, content={"error": "PID refusé"})
    try:
        proc = psutil.Process(req.pid)
        name = proc.name()
        await asyncio.to_thread(proc.terminate)
        try:
            await asyncio.to_thread(proc.wait, 2.0)
        except psutil.TimeoutExpired:
            pass
        cache.drop_prefix("processes.")
        cache.drop("apps.list")
        return {"status": "ok", "pid": req.pid, "name": name}
    except Exception as exc:
        return JSONResponse(status_code=500, content={"error": str(exc)})


@app.post("/api/processes/shed-bloat")
@app.post("/api/processes/shed")
async def shed_bloat():
    result = await asyncio.to_thread(system_shedder.shed_services_and_bloat)
    cache.drop_prefix("processes.")
    return result


@app.post("/api/processes/restore-bloat")
@app.post("/api/processes/restore")
async def restore_bloat():
    result = await asyncio.to_thread(system_shedder.restore_services_and_bloat)
    cache.drop_prefix("processes.")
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
