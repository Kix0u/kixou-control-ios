"""Screen streamer, remote input, app launcher and web terminal."""

from __future__ import annotations

import asyncio
import json
import logging
import time
from typing import Any, Dict

from fastapi import WebSocket, WebSocketDisconnect
from fastapi.responses import JSONResponse, Response

from core import auth as kixou_auth
from core.app_terminal import app_terminal_manager
from core.screen_streamer import screen_streamer
from ui.routers.deps import _websocket_origin_ok, app, cache, cached_call
from ui.routers.models import (
    CustomAppRequest,
    DisplayModeRequest,
    ScreenButtonRequest,
    ScreenClickRequest,
    ScreenKeyRequest,
    ScreenMoveRequest,
    ScreenScrollRequest,
    ScreenTextRequest,
    TerminalExecRequest,
)

logger = logging.getLogger("Kixou.WebDashboard")


def _quality_preset(value: str) -> str:
    value = (value or "medium").strip().lower()
    if value in ("low", "medium", "high"):
        return value
    try:
        number = int(value)
    except ValueError:
        return "medium"
    if number <= 45:
        return "low"
    if number <= 72:
        return "medium"
    return "high"


@app.get("/api/screen/monitors")
async def get_screen_monitors():
    monitors = await cached_call("screen.monitors", 30.0, screen_streamer.get_monitors_info)
    return {"monitors": monitors}


@app.get("/api/screen/frame")
async def get_screen_frame(monitor: int = 1, quality: str = "medium", peek: bool = False):
    """Captures on demand: zero idle overhead when the tab is closed."""
    frame_bytes, mime = await asyncio.to_thread(
        screen_streamer.capture_frame,
        monitor_idx=monitor,
        quality_preset=_quality_preset(quality),
        wake_and_peek=peek,
    )
    return Response(
        content=frame_bytes,
        media_type=mime,
        headers={"Cache-Control": "no-store, no-cache, must-revalidate"},
    )


@app.post("/api/screen/peek")
async def peek_screen():
    await asyncio.to_thread(
        screen_streamer.capture_frame,
        monitor_idx=1,
        quality_preset="low",
        wake_and_peek=True,
    )
    return {"status": "ok"}


@app.websocket("/ws/screen")
async def screen_stream_endpoint(websocket: WebSocket):
    """Pushes JPEG frames over one socket so the iPhone gets a live view.

    The client sends JSON hints (``fps``, ``quality``, ``monitor``, ``paused``)
    and receives raw JPEG bytes.  Frames are captured in a worker thread and
    paced to the requested FPS so a slow capture never floods the hotspot.
    """
    candidate = (
        websocket.headers.get(kixou_auth.HEADER_NAME)
        or websocket.cookies.get(kixou_auth.COOKIE_NAME)
        or websocket.query_params.get(kixou_auth.QUERY_NAME)
    )
    if not kixou_auth.matches(candidate):
        client = websocket.client.host if websocket.client else "unknown"
        kixou_auth.register_failure(client)
        await websocket.accept()
        await websocket.close(code=4401, reason="auth required")
        return
    client = websocket.client.host if websocket.client else "unknown"
    kixou_auth.clear_failures(client)
    if not _websocket_origin_ok(websocket):
        await websocket.accept()
        await websocket.close(code=4403, reason="origin refused")
        return

    try:
        fps = max(1, min(15, int(websocket.query_params.get("fps", "8"))))
    except (TypeError, ValueError):
        fps = 8
    state: Dict[str, Any] = {
        "fps": fps,
        "quality": _quality_preset(websocket.query_params.get("quality", "medium")),
        "monitor": 1,
        "paused": False,
        "closed": False,
    }
    try:
        state["monitor"] = max(0, int(websocket.query_params.get("monitor", "1")))
    except (TypeError, ValueError):
        pass

    await websocket.accept()

    async def _reader() -> None:
        try:
            while True:
                raw = await websocket.receive_text()
                try:
                    hint = json.loads(raw)
                except (ValueError, TypeError):
                    hint = None
                if not isinstance(hint, dict):
                    continue
                if hint.get("type") == "ping":
                    await websocket.send_text('{"type":"pong"}')
                    continue
                if "fps" in hint:
                    try:
                        state["fps"] = max(1, min(15, int(hint["fps"])))
                    except (TypeError, ValueError):
                        pass
                if "quality" in hint:
                    state["quality"] = _quality_preset(str(hint["quality"]))
                if "monitor" in hint:
                    try:
                        state["monitor"] = max(0, int(hint["monitor"]))
                    except (TypeError, ValueError):
                        pass
                if "paused" in hint:
                    state["paused"] = bool(hint["paused"])
        except Exception:
            pass
        finally:
            state["closed"] = True

    reader = asyncio.create_task(_reader())
    try:
        await websocket.send_json(
            {
                "type": "ready",
                "fps": state["fps"],
                "quality": state["quality"],
                "monitor": state["monitor"],
            }
        )
        while not state["closed"]:
            if state["paused"]:
                await asyncio.sleep(0.15)
                continue
            started = time.perf_counter()
            try:
                frame_bytes, _mime = await asyncio.to_thread(
                    screen_streamer.capture_frame,
                    monitor_idx=int(state["monitor"]),
                    quality_preset=str(state["quality"]),
                    wake_and_peek=False,
                )
            except Exception as exc:
                # A transient capture error (locked session, monitor hot-plug,
                # mss hiccup) must not tear down the whole socket: keep it open
                # and retry on the next tick so the client recovers on its own.
                logger.debug(f"Screen frame capture failed: {exc}")
                await asyncio.sleep(0.5)
                continue
            if not frame_bytes:
                await asyncio.sleep(0.2)
                continue
            await websocket.send_bytes(frame_bytes)
            budget = 1.0 / max(1, int(state["fps"]))
            elapsed = time.perf_counter() - started
            if elapsed < budget:
                await asyncio.sleep(budget - elapsed)
    except (WebSocketDisconnect, RuntimeError):
        pass
    except Exception as exc:
        logger.debug(f"Screen stream ended: {exc}")
    finally:
        reader.cancel()
        try:
            await reader
        except (asyncio.CancelledError, Exception):
            pass
        try:
            await websocket.close()
        except Exception:
            pass


@app.post("/api/screen/click")
async def remote_screen_click(req: ScreenClickRequest):
    success = await asyncio.to_thread(
        screen_streamer.click_at,
        x_pct=req.x_pct,
        y_pct=req.y_pct,
        button=req.button,
        double=req.double,
        monitor_idx=req.monitor_idx,
    )
    return {"status": "ok" if success else "error"}


@app.post("/api/screen/key")
async def remote_screen_key(req: ScreenKeyRequest):
    action = req.action or req.key or ""
    success = await asyncio.to_thread(screen_streamer.send_key_shortcut, action)
    return {"status": "ok" if success else "error", "action": action}


@app.post("/api/screen/text")
@app.post("/api/screen/type")
async def remote_screen_text(req: ScreenTextRequest):
    success = await asyncio.to_thread(screen_streamer.send_text_string, req.text)
    return {"status": "ok" if success else "error"}


# -----------------------------------------------------------------------------
# Application launcher & terminal
# -----------------------------------------------------------------------------
@app.get("/api/apps/list")
async def get_apps_list():
    apps = await cached_call("apps.list", 1.5, app_terminal_manager.get_all_apps_status)
    return {"apps": apps}


@app.post("/api/apps/launch/{app_id}")
async def launch_application(app_id: str):
    success = await asyncio.to_thread(app_terminal_manager.launch_app, app_id)
    cache.drop("apps.list")
    return {"status": "ok" if success else "error"}


@app.post("/api/apps/close/{app_id}")
@app.post("/api/apps/kill/{app_id}")
async def close_application(app_id: str):
    success = await asyncio.to_thread(app_terminal_manager.close_app, app_id)
    cache.drop("apps.list")
    return {"status": "ok" if success else "error"}


@app.post("/api/apps/custom/add")
@app.post("/api/apps/custom")
async def add_custom_app(req: CustomAppRequest):
    entry = await asyncio.to_thread(
        app_terminal_manager.add_custom_app, req.name, req.launch_path, req.icon or "terminal"
    )
    cache.drop("apps.list")
    return {"status": "ok", "app": entry}


@app.post("/api/apps/custom/delete/{app_id}")
@app.delete("/api/apps/custom/{app_id}")
async def delete_custom_app(app_id: str):
    success = await asyncio.to_thread(app_terminal_manager.delete_custom_app, app_id)
    cache.drop("apps.list")
    return {"status": "ok" if success else "error"}


@app.post("/api/terminal/exec")
async def execute_terminal_command(req: TerminalExecRequest):
    return await asyncio.to_thread(app_terminal_manager.execute_terminal_command, req.command, req.shell_type)


@app.post("/api/terminal/kill")
async def kill_terminal_command():
    success = await asyncio.to_thread(app_terminal_manager.kill_running_command)
    return {"status": "ok" if success else "error"}


# -----------------------------------------------------------------------------
# Trackpad & multi-monitor
# -----------------------------------------------------------------------------
@app.post("/api/screen/move")
async def screen_move(req: ScreenMoveRequest):
    ok = await asyncio.to_thread(screen_streamer.move_relative, req.dx, req.dy)
    return {"status": "ok" if ok else "error"}


@app.post("/api/screen/scroll")
async def screen_scroll(req: ScreenScrollRequest):
    ok = await asyncio.to_thread(screen_streamer.scroll, req.amount)
    return {"status": "ok" if ok else "error"}


@app.post("/api/screen/button")
async def screen_button(req: ScreenButtonRequest):
    action = (req.action or "click").lower()
    if action == "click":
        ok = await asyncio.to_thread(screen_streamer.click_current, req.button)
    else:
        ok = await asyncio.to_thread(screen_streamer.mouse_button, req.button, action == "down")
    return {"status": "ok" if ok else "error"}


@app.post("/api/screen/display")
async def screen_display_mode(req: DisplayModeRequest):
    ok = await asyncio.to_thread(screen_streamer.set_display_mode, req.mode)
    return {"status": "ok" if ok else "error", "mode": req.mode}
