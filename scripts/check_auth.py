"""
Headless smoke test for the shared-token authentication.

Runs the FastAPI app in-process (no server, no httpx, no pytest) and checks the
whole pairing flow: public shell, protected API, header / cookie, pairing query
token on the shell only, login endpoint, WebSocket rejection (4401) and
acceptance.

Usage:  python scripts/check_auth.py
"""

import asyncio
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

import ui.web_dashboard as w  # noqa: E402
from core import auth as kixou_auth  # noqa: E402

TOKEN = kixou_auth.current_token()
FAILS = []


def check(name, condition, detail=""):
    print(("PASS " if condition else "FAIL ") + name + (("  -> " + str(detail)) if detail and not condition else ""))
    if not condition:
        FAILS.append(name)


async def call(method, path, query=b"", headers=None, body=b""):
    sent = {"status": None, "headers": [], "body": b""}
    scope = {
        "type": "http",
        "asgi": {"version": "3.0"},
        "http_version": "1.1",
        "method": method,
        "scheme": "http",
        "path": path,
        "raw_path": path.encode(),
        "query_string": query,
        "root_path": "",
        "headers": [(k.lower().encode(), v.encode()) for k, v in (headers or [])],
        "client": ("127.0.0.1", 4321),
        "server": ("127.0.0.1", 8080),
    }
    state = {"done": False}

    async def receive():
        if state["done"]:
            return {"type": "http.disconnect"}
        state["done"] = True
        return {"type": "http.request", "body": body, "more_body": False}

    async def send(message):
        if message["type"] == "http.response.start":
            sent["status"] = message["status"]
            sent["headers"] = [(k.decode(), v.decode()) for k, v in message.get("headers", [])]
        elif message["type"] == "http.response.body":
            sent["body"] += message.get("body", b"")

    await w.app(scope, receive, send)
    sent["cookie"] = next((v for k, v in sent["headers"] if k.lower() == "set-cookie"), "")
    return sent


async def ws_attempt(query=b""):
    sent = []
    queue = asyncio.Queue()
    await queue.put({"type": "websocket.connect"})
    scope = {
        "type": "websocket",
        "asgi": {"version": "3.0"},
        "scheme": "ws",
        "path": "/ws/telemetry",
        "raw_path": b"/ws/telemetry",
        "query_string": query,
        "root_path": "",
        "headers": [],
        "client": ("127.0.0.1", 4321),
        "server": ("127.0.0.1", 8080),
        "subprotocols": [],
    }

    async def receive():
        return await queue.get()

    async def send(message):
        sent.append(message)

    task = asyncio.create_task(w.app(scope, receive, send))
    try:
        await asyncio.wait_for(task, timeout=6)
    except asyncio.TimeoutError:
        task.cancel()
    return sent


async def main():
    r = await call("GET", "/")
    check("GET / is public", r["status"] == 200, r["status"])

    r = await call("GET", "/api/health")
    check("GET /api/health is public", r["status"] == 200, r["status"])
    check("health is cross-origin readable", ("access-control-allow-origin", "*") in r["headers"], r["headers"])

    r = await call("GET", "/api/auth/status")
    check("GET /api/auth/status is public", r["status"] == 200, r["status"])
    check("unpaired status", json.loads(r["body"] or b"{}").get("paired") is False)

    r = await call("GET", "/api/telemetry")
    check("GET /api/telemetry is protected", r["status"] == 401, r["status"])

    r = await call("GET", "/api/telemetry", headers=[("X-Kixou-Token", "wrong")])
    check("wrong header rejected", r["status"] == 401, r["status"])

    r = await call("GET", "/api/telemetry", query=b"token=wrong")
    check("wrong query rejected", r["status"] == 401, r["status"])

    r = await call("GET", "/api/telemetry", headers=[("X-Kixou-Token", TOKEN)])
    check("header token accepted", r["status"] == 200, r["status"])

    r = await call(
        "POST",
        "/api/auth/login",
        body=json.dumps({"token": "wrong"}).encode(),
        headers=[("Content-Type", "application/json")],
    )
    check("login rejects bad token", r["status"] == 401, r["status"])

    r = await call(
        "POST",
        "/api/auth/login",
        body=json.dumps({"token": TOKEN}).encode(),
        headers=[("Content-Type", "application/json")],
    )
    check("login accepts good token", r["status"] == 200, r["status"])
    cookie = r["cookie"].split(";")[0]
    check("login sets kixou_token cookie", cookie.startswith("kixou_token="), r["cookie"])

    r = await call("GET", "/api/telemetry", headers=[("Cookie", cookie)])
    check("cookie unlocks API", r["status"] == 200, r["status"])

    r = await call("GET", "/", query=("token=" + TOKEN).encode())
    check("pairing URL serves the shell", r["status"] == 200, r["status"])
    check("pairing URL stores a cookie", "kixou_token=" in r["cookie"], r["cookie"])

    r = await call("GET", "/api/telemetry", headers=[("Cookie", "kixou_token=bad")])
    check("bad cookie rejected", r["status"] == 401, r["status"])

    msgs = await ws_attempt()
    types = [m["type"] for m in msgs]
    codes = [m.get("code") for m in msgs if m["type"] == "websocket.close"]
    check("WS without token is closed", "websocket.close" in types, types)
    check("WS close code is 4401", 4401 in codes, codes)

    msgs = await ws_attempt(query=("token=" + TOKEN).encode())
    types = [m["type"] for m in msgs]
    check("WS with token is accepted", "websocket.accept" in types, types)

    print()
    if FAILS:
        print("FAILURES:", FAILS)
        return 1
    print("ALL CHECKS PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
