"""
Kixou Control Center - Wi-Fi 6 Bidirectional File Dropzone & Clipboard Bridge
High-speed local file transfer (~50-80 MB/s over 5GHz Wi-Fi 6 AP) and clipboard sync.
Storage defaults to <Desktop>\\Kixou_Dropzone and can be overridden with KIXOU_DROPZONE.
"""

import os
import sys
import time
import mimetypes
import logging
import subprocess
from pathlib import Path
from typing import Dict, Any, List, Optional
import psutil

logger = logging.getLogger("Kixou.Dropzone")


def _interactive_user_home() -> Optional[Path]:
    """Home of the desktop user, even when Python runs as SYSTEM.

    A SYSTEM process resolves ``Path.home()`` to
    ``C:\\Windows\\system32\\config\\systemprofile``, which made the dropzone
    look empty. Prefer the account actually logged on to the console.
    """
    env_user = os.environ.get("USERNAME", "")
    home = Path.home()
    service_account = (
        env_user.upper() in {"SYSTEM", "LOCAL SERVICE", "NETWORK SERVICE"} or "systemprofile" in str(home).lower()
    )
    if not service_account:
        return home
    try:
        import psutil

        sessions = [
            entry
            for entry in psutil.users()
            if entry.name and entry.name.upper() not in {"SYSTEM", "LOCAL SERVICE", "NETWORK SERVICE"}
        ]
        if sessions:
            candidate = Path(os.environ.get("SystemDrive", "C:")) / "Users" / sessions[-1].name
            if candidate.exists():
                return candidate
    except Exception:
        pass
    public = Path(os.environ.get("SystemDrive", "C:")) / "Users" / "Public"
    return public if public.exists() else None


def _default_dropzone() -> Path:
    """Resolve the dropzone without hardcoding a specific Windows user."""
    override = os.environ.get("KIXOU_DROPZONE")
    if override:
        return Path(override).expanduser()
    home = _interactive_user_home()
    if home is None:
        home = Path.home()
    desktop = home / "Desktop"
    base = desktop if desktop.exists() else home
    return base / "Kixou_Dropzone"


DROPZONE_DIR = _default_dropzone()
MIN_FREE_SPACE_BYTES = 5 * 1024 * 1024 * 1024  # 5.0 GB safe threshold
# Upper bound for a single upload; override with KIXOU_MAX_UPLOAD_GB.
MAX_UPLOAD_BYTES = int(float(os.environ.get("KIXOU_MAX_UPLOAD_GB", "8")) * (1024**3))

# Never auto-launch these from the web UI unless KIXOU_ALLOW_EXECUTE=1.
BLOCKED_EXECUTE_EXTENSIONS = {
    ".exe",
    ".bat",
    ".cmd",
    ".com",
    ".scr",
    ".msi",
    ".ps1",
    ".psm1",
    ".vbs",
    ".vbe",
    ".js",
    ".jse",
    ".wsf",
    ".wsh",
    ".lnk",
    ".reg",
    ".hta",
}


class FileDropzone:
    """Manages local dropzone files, disk space guard, and Windows clipboard."""

    def __init__(self, target_dir: Path = DROPZONE_DIR):
        self.target_dir = target_dir
        self.ensure_storage()

    def ensure_storage(self) -> None:
        """Ensures the Dropzone directory exists."""
        try:
            self.target_dir.mkdir(parents=True, exist_ok=True)
        except Exception as e:
            logger.error(f"Failed to create Dropzone directory {self.target_dir}: {e}")

    def get_disk_guard_status(self) -> Dict[str, Any]:
        """Returns disk space metrics and upload safety status."""
        try:
            usage = psutil.disk_usage(str(self.target_dir.anchor or "C:\\"))
            free_gb = round(usage.free / (1024**3), 2)
            total_gb = round(usage.total / (1024**3), 2)
            used_pct = usage.percent
            can_upload = usage.free >= MIN_FREE_SPACE_BYTES
            return {
                "free_gb": free_gb,
                "total_gb": total_gb,
                "used_pct": used_pct,
                "can_upload": can_upload,
                "threshold_gb": round(MIN_FREE_SPACE_BYTES / (1024**3), 1),
            }
        except Exception as e:
            logger.warning(f"Disk usage query error: {e}")
            return {"free_gb": 10.0, "total_gb": 932.0, "used_pct": 50.0, "can_upload": True, "threshold_gb": 5.0}

    def list_files(self) -> List[Dict[str, Any]]:
        """Returns metadata for all files in the dropzone."""
        self.ensure_storage()
        files = []
        try:
            for entry in self.target_dir.iterdir():
                if entry.is_file():
                    stat = entry.stat()
                    mime, _ = mimetypes.guess_type(str(entry))
                    files.append(
                        {
                            "name": entry.name,
                            "size_bytes": stat.st_size,
                            "size_mb": round(stat.st_size / (1024 * 1024), 2),
                            "mtime": stat.st_mtime,
                            "formatted_time": time.strftime("%Y-%m-%d %H:%M", time.localtime(stat.st_mtime)),
                            "mime_type": mime or "application/octet-stream",
                        }
                    )
            files.sort(key=lambda x: x["mtime"], reverse=True)
        except Exception as e:
            logger.error(f"Error listing dropzone files: {e}")
        return files

    def get_file_path(self, filename: str) -> Optional[Path]:
        """Returns the safe absolute path for a filename, preventing traversal attacks."""
        safe_name = Path(filename).name
        target = self.target_dir / safe_name
        if target.exists() and target.is_file():
            return target
        return None

    def delete_file(self, filename: str) -> bool:
        """Safely removes a file from the dropzone."""
        path = self.get_file_path(filename)
        if path:
            try:
                path.unlink()
                logger.info(f"[+] Deleted dropzone file: {filename}")
                return True
            except Exception as e:
                logger.error(f"Error deleting file {filename}: {e}")
        return False

    def open_folder_on_pc(self) -> bool:
        """Opens Kixou_Dropzone in Windows Explorer."""
        self.ensure_storage()
        try:
            subprocess.Popen(["explorer.exe", str(self.target_dir.resolve())])
            return True
        except Exception as e:
            logger.error(f"Error opening folder: {e}")
            return False

    def execute_file_on_pc(self, filename: str) -> bool:
        """Launches or opens a file with its default Windows application.

        Executables and scripts are refused by default because the dropzone is
        reachable from any paired device; set KIXOU_ALLOW_EXECUTE=1 to opt in.
        """
        path = self.get_file_path(filename)
        if not path:
            return False
        suffix = path.suffix.lower()
        if suffix in BLOCKED_EXECUTE_EXTENSIONS and os.environ.get("KIXOU_ALLOW_EXECUTE") != "1":
            logger.warning("[!] Refused to execute %s (blocked extension %s).", filename, suffix)
            return False
        try:
            os.startfile(str(path.resolve()))
            logger.info(f"[+] Executed file on PC: {filename}")
            return True
        except Exception as e:
            logger.error(f"Error executing file {filename}: {e}")
        return False

    # -------------------------------------------------------------------------
    # Bidirectional Clipboard Sync
    # -------------------------------------------------------------------------
    def get_clipboard_text(self) -> str:
        """Reads text from Windows clipboard via win32clipboard with PowerShell fallback."""
        try:
            import win32clipboard
            import win32con

            win32clipboard.OpenClipboard()
            try:
                if win32clipboard.IsClipboardFormatAvailable(win32con.CF_UNICODETEXT):
                    data = win32clipboard.GetClipboardData(win32con.CF_UNICODETEXT)
                    return data or ""
                elif win32clipboard.IsClipboardFormatAvailable(win32con.CF_TEXT):
                    raw = win32clipboard.GetClipboardData(win32con.CF_TEXT)
                    return raw.decode("utf-8", errors="replace") if isinstance(raw, bytes) else str(raw)
            finally:
                win32clipboard.CloseClipboard()
        except Exception:
            pass

        # Fallback to PowerShell
        try:
            res = subprocess.run(
                ["powershell", "-NoProfile", "-Command", "Get-Clipboard"],
                capture_output=True,
                text=True,
                errors="replace",
                check=False,
            )
            return res.stdout.strip()
        except Exception as e:
            logger.debug(f"Clipboard read fallback error: {e}")
            return ""

    def set_clipboard_text(self, text: str) -> bool:
        """Writes text into Windows clipboard."""
        try:
            import win32clipboard
            import win32con

            win32clipboard.OpenClipboard()
            try:
                win32clipboard.EmptyClipboard()
                win32clipboard.SetClipboardData(win32con.CF_UNICODETEXT, text)
                return True
            finally:
                win32clipboard.CloseClipboard()
        except Exception:
            pass

        # Fallback to clip.exe
        try:
            p = subprocess.Popen(["clip.exe"], stdin=subprocess.PIPE, text=True, errors="replace")
            p.communicate(input=text)
            return p.returncode == 0
        except Exception as e:
            logger.error(f"Clipboard write error: {e}")
            return False


# Singleton instance
file_dropzone = FileDropzone()
