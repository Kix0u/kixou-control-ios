"""Lean 4 snippet execution endpoints."""

from __future__ import annotations

import asyncio

from fastapi.responses import JSONResponse

from core.lean_runner import code_error, lean_runner
from ui.routers.deps import app
from ui.routers.models import LeanRunRequest


@app.get("/api/lean/status")
async def lean_status():
    return await asyncio.to_thread(lean_runner.status)


@app.post("/api/lean/run")
async def lean_run(req: LeanRunRequest):
    message = code_error(req.code)
    if message:
        return JSONResponse(status_code=400, content=lean_runner.error_result("error", message))
    return await asyncio.to_thread(lean_runner.run, req.code, req.timeout_sec)


@app.post("/api/lean/stop")
async def lean_stop():
    return await asyncio.to_thread(lean_runner.stop)
