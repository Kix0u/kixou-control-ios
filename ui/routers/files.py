"""File dropzone, shared links and clipboard bridge."""

from __future__ import annotations

import asyncio
import logging
import time
from typing import Any, Dict, List

import aiofiles
from fastapi import File, UploadFile
from fastapi.responses import FileResponse, JSONResponse

from core.file_dropzone import file_dropzone, sanitize_filename
from core.share_links import build_share_link, verify_share_token
from ui.routers.deps import app
from ui.routers.models import ClipboardRequest, OpenFileRequest, RenameFileRequest, ShareFileRequest

logger = logging.getLogger("Kixou.WebDashboard")


def _dropzone_files() -> List[Dict[str, Any]]:
    files = file_dropzone.list_files()
    for entry in files:
        entry.setdefault("filename", entry.get("name", ""))
        entry.setdefault("name", entry.get("filename", ""))
        entry.setdefault("modified", entry.get("formatted_time", ""))
    return files


@app.get("/api/dropzone/guard")
async def get_dropzone_guard():
    return await asyncio.to_thread(file_dropzone.get_disk_guard_status)


@app.get("/api/dropzone/list")
@app.get("/api/dropzone/files")
async def list_dropzone_files():
    files, guard = await asyncio.gather(
        asyncio.to_thread(_dropzone_files),
        asyncio.to_thread(file_dropzone.get_disk_guard_status),
    )
    return {"files": files, "guard": guard}


@app.post("/api/dropzone/upload")
async def upload_dropzone_file(file: UploadFile = File(...)):
    """Streaming chunked upload (1 MiB buffers) with size and free-space guards."""
    guard = await asyncio.to_thread(file_dropzone.get_disk_guard_status)
    if not guard.get("can_upload", True):
        return JSONResponse(
            status_code=507,
            content={"error": "Espace disque insuffisant sur Kixou (seuil de sécurité < 5 Go)."},
        )

    safe_name = sanitize_filename(file.filename or "upload.bin")
    if not safe_name:
        return JSONResponse(status_code=400, content={"error": "Nom de fichier invalide."})
    target_path = file_dropzone.target_dir / safe_name
    max_bytes = getattr(file_dropzone, "MAX_UPLOAD_BYTES", 8 * 1024**3)
    written = 0
    try:
        async with aiofiles.open(target_path, "wb") as out_file:
            while chunk := await file.read(1024 * 1024):
                written += len(chunk)
                if written > max_bytes:
                    await out_file.close()
                    target_path.unlink(missing_ok=True)
                    return JSONResponse(
                        status_code=413,
                        content={"error": f"Fichier trop volumineux (max {max_bytes // (1024**3)} Go)."},
                    )
                await out_file.write(chunk)
        logger.info(f"[+] Dropzone uploaded file: {safe_name}")
        return {"status": "ok", "filename": safe_name, "size": target_path.stat().st_size}
    except Exception as exc:
        logger.error(f"Upload error: {exc}")
        try:
            target_path.unlink(missing_ok=True)
        except OSError:
            pass
        return JSONResponse(status_code=500, content={"error": str(exc)})


@app.get("/api/dropzone/download/{filename}")
async def download_dropzone_file(filename: str):
    file_path = await asyncio.to_thread(file_dropzone.get_file_path, filename)
    if not file_path:
        return JSONResponse(status_code=404, content={"error": "Fichier introuvable"})
    return FileResponse(
        path=str(file_path),
        filename=file_path.name,
        media_type="application/octet-stream",
        headers={"Content-Disposition": f'attachment; filename="{file_path.name}"'},
    )


@app.post("/api/dropzone/share")
async def share_dropzone_file(req: ShareFileRequest):
    """Creates a short-lived signed link that works without the access token."""
    file_path = await asyncio.to_thread(file_dropzone.get_file_path, req.filename)
    if not file_path:
        return JSONResponse(status_code=404, content={"error": "Fichier introuvable"})
    link = build_share_link(file_path.name, req.ttl_seconds)
    return {
        "status": "ok",
        "filename": file_path.name,
        "path": f"/d/{link['token']}",
        "expires_at": link["expires_at"],
        "expires_in": link["expires_in"],
        "size": file_path.stat().st_size,
    }


@app.get("/d/{token}")
async def download_shared_file(token: str):
    """Public download of a file shared through a signed link."""
    verified = verify_share_token(token)
    if not verified:
        return JSONResponse(status_code=404, content={"error": "Lien invalide"})
    filename, expires_at = verified
    if expires_at < time.time():
        return JSONResponse(status_code=410, content={"error": "Lien expiré"})
    file_path = await asyncio.to_thread(file_dropzone.get_file_path, filename)
    if not file_path:
        return JSONResponse(status_code=404, content={"error": "Fichier introuvable"})
    return FileResponse(
        path=str(file_path),
        filename=file_path.name,
        media_type="application/octet-stream",
        headers={"Cache-Control": "no-store"},
    )


@app.post("/api/dropzone/delete/{filename}")
@app.delete("/api/dropzone/file/{filename}")
async def delete_dropzone_file(filename: str):
    success = await asyncio.to_thread(file_dropzone.delete_file, filename)
    return {"status": "ok" if success else "error"}


@app.post("/api/dropzone/rename")
async def rename_dropzone_file(req: RenameFileRequest):
    new_name = await asyncio.to_thread(file_dropzone.rename_file, req.filename, req.new_name)
    if not new_name:
        return JSONResponse(status_code=400, content={"error": "Renommage impossible"})
    return {"status": "ok", "filename": new_name}


@app.post("/api/dropzone/open-folder")
@app.post("/api/dropzone/open_folder")
async def open_dropzone_folder():
    success = await asyncio.to_thread(file_dropzone.open_folder_on_pc)
    return {"status": "ok" if success else "error"}


@app.post("/api/dropzone/execute/{filename}")
@app.post("/api/dropzone/open-file/{filename}")
async def execute_dropzone_file(filename: str):
    success = await asyncio.to_thread(file_dropzone.execute_file_on_pc, filename)
    return {"status": "ok" if success else "error"}


@app.post("/api/dropzone/open_file")
@app.post("/api/dropzone/open-file")
async def execute_dropzone_file_body(req: OpenFileRequest):
    success = await asyncio.to_thread(file_dropzone.execute_file_on_pc, req.filename)
    return {"status": "ok" if success else "error"}


@app.get("/api/clipboard")
async def get_clipboard():
    text = await asyncio.to_thread(file_dropzone.get_clipboard_text)
    return {"text": text}


@app.post("/api/clipboard")
async def set_clipboard(req: ClipboardRequest):
    success = await asyncio.to_thread(file_dropzone.set_clipboard_text, req.text)
    return {"status": "ok" if success else "error"}
