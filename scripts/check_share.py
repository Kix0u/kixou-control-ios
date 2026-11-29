"""
Headless smoke test for the hotspot QR and signed file-sharing endpoints.

Runs the FastAPI app in-process (no server) and checks:
  * ``GET /api/hotspot/share`` returns an SSID and a WIFI: payload (or a
    graceful "unavailable" answer when Windows masks the passphrase) ;
  * ``POST /api/dropzone/share`` creates a signed link ;
  * the public ``/d/<token>`` download works without the access token ;
  * tampered, expired and traversal attempts are refused.

Usage:  python scripts/check_share.py
"""

import asyncio
import json
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

import ui.web_dashboard as w  # noqa: E402
from core import auth as kixou_auth  # noqa: E402
from core.share_links import sign_share_token  # noqa: E402

TOKEN = kixou_auth.current_token()
FAILS = []


def check(name, condition, detail=""):
    print(("PASS " if condition else "FAIL ") + name + (("  -> " + str(detail)) if detail and not condition else ""))
    if not condition:
        FAILS.append(name)


async def call(method, path, body=b"", auth=True, headers=None):
    sent = {"status": None, "body": b"", "headers": []}
    hdrs = [("x-kixou-token", TOKEN)] if auth else []
    if headers:
        hdrs.extend(headers)
    scope = {
        "type": "http",
        "asgi": {"version": "3.0"},
        "http_version": "1.1",
        "method": method,
        "scheme": "http",
        "path": path,
        "raw_path": path.encode(),
        "query_string": b"",
        "root_path": "",
        "headers": [(k.encode(), v.encode()) for k, v in hdrs],
        "client": ("127.0.0.1", 4321),
        "server": ("127.0.0.1", 8080),
    }
    done = {"v": False}
    blocker = asyncio.Event()

    async def receive():
        if not done["v"]:
            done["v"] = True
            return {"type": "http.request", "body": body, "more_body": False}
        # FileResponse listens for a disconnect: never send one, the listener
        # task is cancelled as soon as the response completes.
        await blocker.wait()
        return {"type": "http.disconnect"}

    async def send(message):
        if message["type"] == "http.response.start":
            sent["status"] = message["status"]
            sent["headers"] = [(k.decode(), v.decode()) for k, v in message.get("headers", [])]
        elif message["type"] == "http.response.body":
            sent["body"] += message.get("body", b"")

    await w.app(scope, receive, send)
    return sent


async def main():
    check("public prefix /d/", kixou_auth.is_public_path("/d/abc"))

    r = await call("GET", "/api/hotspot/share")
    data = json.loads(r["body"] or b"{}")
    check("hotspot share status 200", r["status"] == 200, r["status"])
    check("hotspot share has ssid", bool(data.get("ssid")), data)
    if data.get("available"):
        check("wifi payload format", str(data.get("payload", "")).startswith("WIFI:T:WPA;S:"), data.get("payload"))
    else:
        check("wifi payload omitted when unavailable", data.get("payload") is None, data)

    w.file_dropzone.ensure_storage()
    sample = w.file_dropzone.target_dir / "kixou-share-test.txt"
    sample.write_text("kixou share payload", encoding="utf-8")
    try:
        body = json.dumps({"filename": sample.name, "ttl_seconds": 120}).encode()
        r = await call("POST", "/api/dropzone/share", body=body,
                       headers=[("content-type", "application/json")])
        data = json.loads(r["body"] or b"{}")
        check("share create 200", r["status"] == 200, (r["status"], data))
        path = data.get("path", "")
        check("share path starts with /d/", path.startswith("/d/"), path)

        r = await call("GET", path, auth=False)
        check("public download 200", r["status"] == 200, r["status"])
        check("public download body", r["body"] == b"kixou share payload", r["body"][:60])
        check("no-store header", any(k.lower() == "cache-control" and "no-store" in v.lower()
                                     for k, v in r["headers"]), r["headers"])

        tampered = path[:-3] + ("aaa" if not path.endswith("aaa") else "bbb")
        r = await call("GET", tampered, auth=False)
        check("tampered link 404", r["status"] == 404, r["status"])

        expired = "/d/" + sign_share_token(sample.name, int(time.time()) - 5)
        r = await call("GET", expired, auth=False)
        check("expired link 410", r["status"] == 410, r["status"])

        r = await call("POST", "/api/dropzone/share",
                       body=json.dumps({"filename": "..\\..\\auth_token.txt"}).encode(),
                       headers=[("content-type", "application/json")])
        check("traversal refused", r["status"] == 404, r["status"])
    finally:
        try:
            sample.unlink()
        except OSError:
            pass

    print("ALL CHECKS PASSED" if not FAILS else "FAILURES: " + ", ".join(FAILS))
    return 1 if FAILS else 0


sys.exit(asyncio.run(main()))
