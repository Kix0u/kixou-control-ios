"""HTML shell, favicon, service worker and PWA manifest."""

from __future__ import annotations

import asyncio
import hashlib
import re
from typing import Any, Dict, Optional, Tuple

from fastapi import Request, Response
from fastapi.responses import FileResponse, HTMLResponse

from ui.routers.deps import (
    ASSET_VERSION,
    DEFAULT_HOTSPOT_IP,
    STATIC_DIR,
    _net_ctx,
    _server_config,
    app,
    templates,
)


def _template_context(scheme: str = "http", server_port: Optional[int] = None) -> Dict[str, Any]:
    from core.system_profile import get_system_profile

    profile = get_system_profile()
    return {
        "hostname": "Kixou",
        "cpu_name": profile.get("cpu_name", "CPU"),
        "cpu_cores": profile.get("cpu_cores", 0),
        "cpu_threads": profile.get("cpu_threads", 0),
        "gpu_name": profile.get("gpu_name", "GPU"),
        "wifi_name": profile.get("wifi_name", "Wi-Fi"),
        "wan_name": profile.get("wan_name", "Ethernet"),
        "lan_ip": _net_ctx.get("lan_ip") or "192.168.1.60",
        "hotspot_ip": _net_ctx.get("hotspot_ip") or DEFAULT_HOTSPOT_IP,
        "ethernet_mac": _net_ctx.get("ethernet_mac") or "00:00:00:00:00:00",
        "network_category": _net_ctx.get("network_category") or "Private",
        "network_mode": _net_ctx.get("network_mode") or "LAN_HOTSPOT",
        "asset_version": ASSET_VERSION,
        "scheme": scheme,
        "server_port": int(server_port or _server_config["port"]),
    }


_html_cache: Dict[Tuple[Tuple[str, str], ...], Tuple[str, str]] = {}
_html_template = templates.env.get_template("index.html")


@app.get("/", response_class=HTMLResponse)
@app.get("/index.html", response_class=HTMLResponse)
async def serve_index(request: Request):
    scheme = request.url.scheme or "http"
    port = request.url.port or _server_config["port"]
    context = _template_context(scheme=scheme, server_port=port)
    key = tuple(sorted((k, str(v)) for k, v in context.items()))
    cached = _html_cache.get(key)
    if cached is None:
        html = _html_template.render(**context)
        etag = '"' + hashlib.md5(html.encode("utf-8")).hexdigest()[:20] + '"'
        cached = (html, etag)
        _html_cache.clear()
        _html_cache[key] = cached

    html, etag = cached
    headers = {
        "ETag": etag,
        "Cache-Control": "no-cache, must-revalidate",
        "X-Kixou-Version": ASSET_VERSION,
    }
    client_etag = (request.headers.get("if-none-match") or "").strip()
    if client_etag.startswith("W/"):
        client_etag = client_etag[2:]
    if client_etag and client_etag.strip('"') == etag.strip('"'):
        return Response(status_code=304, headers=headers)
    return HTMLResponse(content=html, headers=headers)


@app.get("/favicon.ico", include_in_schema=False)
async def favicon():
    icon = STATIC_DIR / "icon.png"
    if icon.exists():
        return FileResponse(str(icon), media_type="image/png", headers={"Cache-Control": "public, max-age=86400"})
    return Response(status_code=204)


@app.get("/sw.js", include_in_schema=False)
async def service_worker():
    sw = STATIC_DIR / "sw.js"
    if not sw.exists():
        return Response(status_code=204)
    source = await asyncio.to_thread(sw.read_text, encoding="utf-8")
    # Tie the SW cache name to the asset fingerprint so a deploy invalidates it.
    version = f"kixou-{ASSET_VERSION}"
    source = re.sub(r'const VERSION = "[^"]*";', f'const VERSION = "{version}";', source, count=1)
    return Response(
        content=source,
        media_type="application/javascript",
        headers={
            "Cache-Control": "no-cache",
            "Service-Worker-Allowed": "/",
        },
    )


@app.get("/manifest.json", include_in_schema=False)
async def manifest_json():
    manifest = STATIC_DIR / "manifest.json"
    if not manifest.exists():
        return Response(status_code=204)
    return FileResponse(
        str(manifest), media_type="application/manifest+json", headers={"Cache-Control": "public, max-age=3600"}
    )
