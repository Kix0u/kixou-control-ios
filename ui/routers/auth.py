"""Authentication endpoints (shared-token pairing)."""

from __future__ import annotations

import asyncio

from fastapi import Request
from fastapi.responses import JSONResponse

from core import auth as kixou_auth
from ui.routers.deps import app
from ui.routers.models import AuthLoginRequest


@app.get("/api/auth/status")
async def auth_status(request: Request):
    candidate = (
        request.headers.get(kixou_auth.HEADER_NAME)
        or request.cookies.get(kixou_auth.COOKIE_NAME)
        or request.query_params.get(kixou_auth.QUERY_NAME)
    )
    return JSONResponse(
        content={"auth_required": True, "paired": kixou_auth.matches(candidate)},
        headers={"Cache-Control": "no-store"},
    )


@app.post("/api/auth/login")
async def auth_login(payload: AuthLoginRequest, request: Request):
    client = request.client.host if request.client else "unknown"
    if kixou_auth.is_rate_limited(client):
        return JSONResponse(
            {"error": "Trop de tentatives. Réessaie dans une minute.", "code": "rate_limited"},
            status_code=429,
        )
    token = (payload.token or "").strip()
    if not kixou_auth.matches(token):
        kixou_auth.register_failure(client)
        return JSONResponse(
            {"error": "Jeton invalide.", "code": "invalid_token"},
            status_code=401,
        )
    kixou_auth.clear_failures(client)
    response = JSONResponse({"ok": True})
    response.set_cookie(
        kixou_auth.COOKIE_NAME,
        token,
        max_age=365 * 24 * 3600,
        httponly=True,
        samesite="lax",
        secure=(request.url.scheme == "https"),
        path="/",
    )
    return response


@app.post("/api/auth/logout")
async def auth_logout():
    response = JSONResponse({"ok": True})
    response.delete_cookie(kixou_auth.COOKIE_NAME, path="/")
    return response


@app.post("/api/auth/rotate")
async def auth_rotate(request: Request):
    """Issues a fresh shared secret and revokes the previous one.

    The caller is already authenticated (the middleware checked the old token).
    The new token is returned once and never logged, so the client must store
    it immediately; the cookie is refreshed for the web dashboard.
    """
    token = await asyncio.to_thread(kixou_auth.rotate_token)
    response = JSONResponse({"status": "ok", "token": token})
    response.set_cookie(
        kixou_auth.COOKIE_NAME,
        token,
        max_age=365 * 24 * 3600,
        httponly=True,
        samesite="lax",
        secure=(request.url.scheme == "https"),
        path="/",
    )
    return response
