"""Lean 4 snippet runner for the Kixou dashboard.

The phone only sends source text: the Lean toolchain runs on the PC in a
private temporary directory, with a hard timeout, capped output and one
execution at a time so the low-power PC stays protected.
"""

from __future__ import annotations

import json
import logging
import os
import re
import shutil
import signal
import subprocess
import tempfile
import threading
import time
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

logger = logging.getLogger("Kixou.LeanRunner")

BASE_DIR = Path(__file__).resolve().parent.parent
MAX_CODE_CHARS = 30_000
DEFAULT_TIMEOUT_SEC = 20
MIN_TIMEOUT_SEC = 1
MAX_TIMEOUT_SEC = 60
MAX_OUTPUT_CHARS = 60_000
MAX_STDOUT_BYTES = MAX_OUTPUT_CHARS * 4
MAX_STDERR_BYTES = MAX_OUTPUT_CHARS * 4
MAX_MEMORY_MB = 2048

_MAIN_DEF = re.compile(
    r"(?m)^[ \t]*(?:(?:@\[[^\]\n]*\][ \t]*)|(?:(?:private|protected|partial|unsafe|noncomputable)[ \t]+))*def[ \t]+main\b"
)
_CHAR_LITERAL_RE = re.compile(r"'(?:\\.|[^'\\\n])'")
_VERSION_RE = re.compile(r"version\s+([0-9][0-9A-Za-z.+-]*)")
_ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]")


def code_error(code: str) -> Optional[str]:
    """Return the user-facing validation error for a snippet, or ``None``."""
    source = code if isinstance(code, str) else ""
    if not source.strip():
        return "Le code est vide."
    if len(source) > MAX_CODE_CHARS:
        return f"Code trop long ({len(source)} caractères, maximum {MAX_CODE_CHARS})."
    return None


def _strip_lean_noise(source: str) -> str:
    """Blank out comments and literals before scanning for ``def main``.

    Newlines are kept so line-anchored patterns still work. Lean block
    comments nest, and a docstring ``/-- ... -/`` is a block comment too.
    """
    out: List[str] = []
    i = 0
    n = len(source)
    while i < n:
        ch = source[i]
        if ch == "-" and source.startswith("--", i):
            while i < n and source[i] != "\n":
                i += 1
            out.append(" ")
            continue
        if ch == "/" and source.startswith("/-", i):
            depth = 1
            i += 2
            out.append(" ")
            while i < n and depth:
                if source.startswith("/-", i):
                    depth += 1
                    i += 2
                elif source.startswith("-/", i):
                    depth -= 1
                    i += 2
                else:
                    if source[i] == "\n":
                        out.append("\n")
                    i += 1
            continue
        if ch == '"':
            out.append('"')
            i += 1
            while i < n:
                c = source[i]
                if c == "\\" and i + 1 < n:
                    if source[i + 1] == "\n":
                        out.append("\n")
                    i += 2
                    continue
                i += 1
                if c == '"':
                    break
                if c == "\n":
                    out.append("\n")
            out.append('"')
            continue
        if ch == "'" and (i == 0 or not (source[i - 1].isalnum() or source[i - 1] in "_'!?")):
            char_match = _CHAR_LITERAL_RE.match(source, i)
            if char_match:
                out.append("''")
                i = char_match.end()
                continue
        out.append(ch)
        i += 1
    return "".join(out)


def _has_main_def(source: str) -> bool:
    """True when ``source`` declares ``def main`` outside comments and literals."""
    return bool(_MAIN_DEF.search(_strip_lean_noise(source)))


def _lean_candidates() -> List[Path]:
    """Every place where a Lean executable may live on the PC."""
    names = ("lean.exe", "lean") if os.name == "nt" else ("lean",)
    candidates: List[Path] = []

    configured = os.environ.get("KIXOU_LEAN_BIN", "").strip().strip('"')
    if configured:
        path = Path(configured).expanduser()
        if path.is_dir():
            candidates.extend(path / name for name in names)
        else:
            candidates.append(path)

    found = shutil.which("lean")
    if found:
        candidates.append(Path(found))

    homes: List[Path] = []
    elan_home = os.environ.get("ELAN_HOME", "").strip()
    if elan_home:
        homes.append(Path(elan_home).expanduser())
    homes.append(Path.home() / ".elan")
    homes.append(BASE_DIR / ".elan")
    for home in homes:
        candidates.extend(home / "bin" / name for name in names)

    local_app_data = os.environ.get("LOCALAPPDATA", "").strip()
    if local_app_data:
        candidates.extend(Path(local_app_data) / "Programs" / "lean" / "bin" / name for name in names)

    return candidates


def find_lean() -> Optional[Path]:
    """Return the first usable Lean executable, or ``None``."""
    seen = set()
    for candidate in _lean_candidates():
        try:
            key = str(candidate).lower()
            if key in seen:
                continue
            seen.add(key)
            if candidate.is_file():
                return candidate
        except OSError:
            continue
    return None


def _diagnostic_from_line(line: str) -> Optional[Dict[str, Any]]:
    """Decode one ``lean --json`` message, ignoring ordinary program output."""
    stripped = line.strip()
    if not stripped.startswith("{") or not stripped.endswith("}"):
        return None
    try:
        message = json.loads(stripped)
    except (TypeError, ValueError):
        return None
    if not isinstance(message, dict):
        return None
    if not {"severity", "data", "pos", "fileName", "kind"}.issubset(message):
        return None
    if not isinstance(message.get("pos"), dict):
        return None
    return message


def format_stdout(raw: str) -> Tuple[str, List[Dict[str, Any]], int, int]:
    """Turn Lean JSON diagnostics into readable text plus structured rows.

    Returns ``(text, diagnostics, error_count, warning_count)``. In ``--run``
    mode program output is plain text and stays untouched; in check mode every
    ``#eval`` / ``#check`` result arrives as an information diagnostic.
    """
    out_lines: List[str] = []
    diagnostics: List[Dict[str, Any]] = []
    errors = 0
    warnings = 0
    for line in raw.splitlines():
        message = _diagnostic_from_line(line)
        if message is None:
            out_lines.append(_ANSI_RE.sub("", line))
            continue
        severity = str(message.get("severity") or "information").lower()
        text = str(message.get("data") or "")
        pos = message.get("pos") or {}
        try:
            line_no = int(pos.get("line", 0)) + 1
            column_no = int(pos.get("column", 0)) + 1
        except (TypeError, ValueError):
            line_no, column_no = 1, 1
        body = text.rstrip("\n")
        if severity == "information":
            if not body:
                continue
            formatted = body
        else:
            if severity == "error":
                errors += 1
            elif severity == "warning":
                warnings += 1
            formatted = f"Main.lean:{line_no}:{column_no}: {severity}: {body}"
        diagnostics.append(
            {
                "severity": severity,
                "line": line_no,
                "column": column_no,
                "message": body,
                "kind": str(message.get("kind") or ""),
            }
        )
        out_lines.extend(formatted.split("\n"))
    return "\n".join(out_lines), diagnostics, errors, warnings


def _drain_stream(stream: Any, limit: int, sink: Dict[str, Any]) -> None:
    """Read a child pipe, keep at most ``limit`` bytes and discard the rest.

    Draining without storing protects the PC's memory and disk from a program
    that prints in a loop; the child never blocks on a full pipe either.
    """
    data = bytearray()
    truncated = False
    try:
        while True:
            chunk = stream.read(8192)
            if not chunk:
                break
            remaining = limit - len(data)
            if remaining > 0:
                data.extend(chunk[:remaining])
            if len(chunk) > max(remaining, 0):
                truncated = True
    except (OSError, ValueError):
        pass
    sink["data"] = data.decode("utf-8", errors="replace")
    sink["truncated"] = truncated


class LeanRunner:
    """Runs one Lean snippet at a time in an isolated temporary directory."""

    def __init__(self) -> None:
        self._run_lock = threading.Lock()
        self._state_lock = threading.Lock()
        self._proc: Optional[subprocess.Popen] = None
        self._cancel = threading.Event()
        self._busy = False
        self._probe_cache: Dict[str, Any] = {
            "path": None,
            "mtime": None,
            "at": 0.0,
            "version": None,
        }

    # ------------------------------------------------------------------ probe
    def _read_version(self, lean: Path) -> Optional[str]:
        kwargs: Dict[str, Any] = {}
        if os.name == "nt":
            kwargs["creationflags"] = getattr(subprocess, "CREATE_NO_WINDOW", 0)
        try:
            completed = subprocess.run(
                [str(lean), "--version"],
                stdin=subprocess.DEVNULL,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=20,
                **kwargs,
            )
        except (OSError, subprocess.SubprocessError):
            return None
        output = ((completed.stdout or "") + "\n" + (completed.stderr or "")).strip()
        if completed.returncode != 0 or not output:
            return None
        match = _VERSION_RE.search(output)
        return match.group(1) if match else None

    def _probe(self) -> Dict[str, Any]:
        lean = find_lean()
        if lean is None:
            return {"available": False, "path": None, "version": None}
        try:
            mtime = lean.stat().st_mtime_ns
        except OSError:
            mtime = None
        cached = self._probe_cache
        now = time.monotonic()
        if cached["path"] == str(lean) and cached["mtime"] == mtime and cached["version"] and now - cached["at"] < 60.0:
            return {"available": True, "path": str(lean), "version": cached["version"]}
        version = self._read_version(lean)
        if version is None:
            return {"available": False, "path": str(lean), "version": None}
        cached.update({"path": str(lean), "mtime": mtime, "at": now, "version": version})
        return {"available": True, "path": str(lean), "version": version}

    def status(self) -> Dict[str, Any]:
        info = self._probe()
        with self._state_lock:
            busy = self._busy
        return {
            "available": bool(info["available"]),
            "version": info["version"],
            "busy": busy,
            "timeout_sec": DEFAULT_TIMEOUT_SEC,
            "max_timeout_sec": MAX_TIMEOUT_SEC,
            "max_code_chars": MAX_CODE_CHARS,
            "install_hint": (
                None
                if info["available"]
                else "Installe Lean 4 avec Elan sur le PC (https://elan.lean-lang.org), puis rouvre l'onglet."
            ),
        }

    # ------------------------------------------------------------------ stop
    @staticmethod
    def _kill_process(proc: subprocess.Popen) -> None:
        if proc.poll() is not None:
            return
        if os.name == "nt":
            try:
                subprocess.run(
                    ["taskkill", "/PID", str(proc.pid), "/T", "/F"],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=8,
                    creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
                )
            except (OSError, subprocess.SubprocessError):
                pass
        else:
            try:
                os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
            except OSError:
                pass
        try:
            proc.kill()
        except OSError:
            pass

    def stop(self) -> Dict[str, Any]:
        with self._state_lock:
            proc = self._proc
            if proc is None or proc.poll() is not None:
                return {"ok": False, "stopped": False}
            self._cancel.set()
        self._kill_process(proc)
        return {"ok": True, "stopped": True}

    # ------------------------------------------------------------------- run
    @staticmethod
    def error_result(status: str, message: str, version: Optional[str] = None) -> Dict[str, Any]:
        return {
            "ok": False,
            "status": status,
            "message": message,
            "error": message,
            "returncode": None,
            "duration_ms": 0,
            "stdout": "",
            "stderr": "",
            "output": message,
            "diagnostics": [],
            "warning_count": 0,
            "error_count": 0,
            "truncated": False,
            "timed_out": False,
            "mode": None,
            "version": version,
        }

    def run(self, code: str, timeout_sec: Optional[int] = None) -> Dict[str, Any]:
        source = code if isinstance(code, str) else ""
        timeout = DEFAULT_TIMEOUT_SEC
        if timeout_sec is not None:
            try:
                timeout = int(timeout_sec)
            except (TypeError, ValueError):
                timeout = DEFAULT_TIMEOUT_SEC
            timeout = max(MIN_TIMEOUT_SEC, min(MAX_TIMEOUT_SEC, timeout))
        message = code_error(source)
        if message:
            return self.error_result("error", message)
        if not self._run_lock.acquire(blocking=False):
            return self.error_result("busy", "Un code Lean est déjà en cours d'exécution sur le PC.")
        try:
            info = self._probe()
            if not info["available"]:
                return self.error_result("unavailable", "Lean 4 n'est pas installé ou n'est pas prêt sur le PC.")
            with self._state_lock:
                self._busy = True
                self._cancel.clear()
            return self._execute(Path(info["path"]), source, timeout, info["version"])
        finally:
            with self._state_lock:
                self._busy = False
                self._proc = None
            self._cancel.clear()
            self._run_lock.release()

    def _execute(self, lean: Path, code: str, timeout_sec: int, version: Optional[str]) -> Dict[str, Any]:
        started = time.perf_counter()
        workdir = Path(tempfile.mkdtemp(prefix="kixou_lean_"))
        mode = "run" if _has_main_def(code) else "check"
        source_text = code if code.endswith("\n") else code + "\n"
        try:
            (workdir / "Main.lean").write_text(source_text, encoding="utf-8")
            cmd = [str(lean), "--json", "-M", str(MAX_MEMORY_MB)]
            if mode == "run":
                cmd.append("--run")
            cmd.append("Main.lean")
            env = os.environ.copy()
            env.setdefault("NO_COLOR", "1")
            kwargs: Dict[str, Any] = {}
            if os.name == "nt":
                kwargs["creationflags"] = getattr(subprocess, "CREATE_NO_WINDOW", 0)
            else:
                kwargs["start_new_session"] = True

            timed_out = False
            returncode: Optional[int] = None
            try:
                proc = subprocess.Popen(
                    cmd,
                    cwd=str(workdir),
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    env=env,
                    **kwargs,
                )
            except OSError as exc:
                result = self.error_result("unavailable", f"Impossible de lancer Lean : {exc}", version)
                result["mode"] = mode
                return result
            stdout_sink: Dict[str, Any] = {"data": "", "truncated": False}
            stderr_sink: Dict[str, Any] = {"data": "", "truncated": False}
            readers = [
                threading.Thread(
                    target=_drain_stream,
                    args=(proc.stdout, MAX_STDOUT_BYTES, stdout_sink),
                    daemon=True,
                ),
                threading.Thread(
                    target=_drain_stream,
                    args=(proc.stderr, MAX_STDERR_BYTES, stderr_sink),
                    daemon=True,
                ),
            ]
            with self._state_lock:
                self._proc = proc
            for reader in readers:
                reader.start()
            if self._cancel.is_set():
                self._kill_process(proc)
            try:
                returncode = proc.wait(timeout=timeout_sec)
            except subprocess.TimeoutExpired:
                timed_out = True
                self._kill_process(proc)
                try:
                    returncode = proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    returncode = None
            for reader in readers:
                reader.join(timeout=3)
            for stream in (proc.stdout, proc.stderr):
                try:
                    stream.close()
                except (OSError, ValueError):
                    pass

            duration_ms = int((time.perf_counter() - started) * 1000)
            stdout_raw = str(stdout_sink["data"])
            stderr_raw = str(stderr_sink["data"])
            stdout_truncated = bool(stdout_sink["truncated"])
            stderr_truncated = bool(stderr_sink["truncated"])
            formatted_stdout, diagnostics, error_count, warning_count = format_stdout(stdout_raw)
            stderr_text = _ANSI_RE.sub("", stderr_raw).strip()
            truncated = stdout_truncated or stderr_truncated

            output_parts: List[str] = []
            if formatted_stdout.strip():
                output_parts.append(formatted_stdout.rstrip("\n"))
            if stderr_text:
                output_parts.append(stderr_text)
            output = "\n".join(output_parts).strip("\n")
            if truncated:
                output = (output + "\n… (sortie tronquée)").strip()
            if len(output) > MAX_OUTPUT_CHARS:
                output = output[:MAX_OUTPUT_CHARS].rstrip() + "\n… (sortie tronquée)"
                truncated = True

            stopped = self._cancel.is_set()
            if timed_out:
                status = "timeout"
                message = f"Délai de {timeout_sec} s dépassé : le calcul a été arrêté."
                ok = False
            elif stopped:
                status = "stopped"
                message = "Exécution arrêtée."
                ok = False
            elif returncode == 0:
                status = "ok"
                message = (
                    "Exécution réussie."
                    if not warning_count
                    else f"Exécution réussie avec {warning_count} avertissement(s)."
                )
                ok = True
            else:
                status = "error"
                message = "Le code Lean contient une erreur." if error_count else f"Lean a échoué (code {returncode})."
                ok = False
            if not ok and not output:
                output = message

            result: Dict[str, Any] = {
                "ok": ok,
                "status": status,
                "message": message,
                "returncode": returncode,
                "duration_ms": duration_ms,
                "stdout": formatted_stdout.rstrip("\n"),
                "stderr": stderr_text,
                "output": output,
                "diagnostics": diagnostics,
                "warning_count": warning_count,
                "error_count": error_count,
                "truncated": truncated,
                "timed_out": timed_out,
                "mode": mode,
                "version": version,
            }
            if not ok:
                result["error"] = message
            logger.info("Lean run finished: status=%s mode=%s duration_ms=%s", status, mode, duration_ms)
            return result
        finally:
            shutil.rmtree(workdir, ignore_errors=True)


lean_runner = LeanRunner()
