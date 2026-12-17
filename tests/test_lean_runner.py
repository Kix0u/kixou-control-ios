"""Tests for the Lean 4 execution engine.

Pure tests always run; the integration tests use the real toolchain when it is
installed on the machine and are skipped elsewhere.
"""

from __future__ import annotations

import threading
import time

import pytest

from core import lean_runner as lr
from core.lean_runner import LeanRunner, find_lean, format_stdout


def test_format_stdout_keeps_program_output_and_formats_diagnostics():
    raw = "\n".join(
        [
            "Bonjour",
            '{"caption":"","data":"42","endPos":{"column":5,"line":2},"fileName":"Main.lean",'
            '"isSilent":false,"keepFullRange":false,"kind":"[anonymous]","pos":{"column":0,"line":1},'
            '"severity":"information"}',
            '{"caption":"","data":"Type mismatch","fileName":"Main.lean","kind":"[anonymous]",'
            '"pos":{"column":4,"line":2},"severity":"error"}',
            '{"caption":"","data":"unused","fileName":"Main.lean","kind":"linter",'
            '"pos":{"column":1,"line":0},"severity":"warning"}',
            "not json {",
        ]
    )

    text, diagnostics, errors, warnings = format_stdout(raw)

    assert "Bonjour" in text
    assert "\n42\n" in f"\n{text}\n"
    assert "Main.lean:3:5: error: Type mismatch" in text
    assert "Main.lean:1:2: warning: unused" in text
    assert "not json {" in text
    assert (errors, warnings) == (1, 1)
    assert len(diagnostics) == 3
    assert diagnostics[1]["severity"] == "error"
    assert diagnostics[1]["line"] == 3


def test_main_detection_switches_to_run_mode():
    assert lr._has_main_def("def main : IO Unit := pure ()")
    assert lr._has_main_def("partial def main : IO Unit := do\n  pure ()")
    assert lr._has_main_def("@[inline] def main : IO Unit := pure ()")
    assert not lr._has_main_def("-- def main\n#eval 1")
    assert not lr._has_main_def("def principal : Nat := 1")


def test_main_detection_ignores_comments_and_literals():
    assert not lr._has_main_def("/-\ndef main : IO Unit := pure ()\n-/\n#eval 2 + 2")
    assert not lr._has_main_def("/-- Doc\nnested /- def main -/ still -/\n#eval 1")
    assert not lr._has_main_def('def msg : String := "def main"\n#eval 1')
    # A quote character literal must not start a string that hides the next line.
    assert lr._has_main_def("def quote : Char := '\"'\n@[simp] def main : Nat := 5")


def test_empty_and_oversized_code_are_rejected():
    runner = LeanRunner()

    assert runner.run("   ")["status"] == "error"

    result = runner.run("x" * (lr.MAX_CODE_CHARS + 1))
    assert result["status"] == "error"
    assert "trop long" in result["message"]


def test_busy_when_another_run_holds_the_lock(monkeypatch):
    runner = LeanRunner()
    monkeypatch.setattr(
        runner,
        "_probe",
        lambda: {"available": True, "path": "lean", "version": "4.0.0", "full": "Lean"},
    )

    assert runner._run_lock.acquire(blocking=False)
    try:
        result = runner.run("#eval 1")
    finally:
        runner._run_lock.release()

    assert result["status"] == "busy"
    assert result["ok"] is False
    assert set(result) == set(lr.LeanRunner.error_result("error", "x"))


def test_unavailable_without_toolchain(monkeypatch):
    runner = LeanRunner()
    monkeypatch.setattr(lr, "find_lean", lambda: None)

    status = runner.status()
    assert status["available"] is False
    assert status["install_hint"]

    result = runner.run("#eval 1")
    assert result["status"] == "unavailable"
    assert result["ok"] is False


def test_lean_routes_target_the_real_handlers():
    pytest.importorskip("ui.web_dashboard", reason="Windows-only backend dependencies")
    from ui.web_dashboard import app

    def route(path: str, method: str):
        for candidate in app.routes:
            if getattr(candidate, "path", "") == path and method in getattr(candidate, "methods", set()):
                return candidate
        return None

    assert route("/api/lean/status", "GET").endpoint.__name__ == "lean_status"
    assert route("/api/lean/run", "POST").endpoint.__name__ == "lean_run"
    assert route("/api/lean/stop", "POST").endpoint.__name__ == "lean_stop"
    # The run endpoint is a POST-only mutation; GET must not exist.
    assert route("/api/lean/run", "GET") is None


requires_lean = pytest.mark.skipif(find_lean() is None, reason="Lean 4 toolchain not installed")


@requires_lean
def test_real_eval_and_check_output():
    result = LeanRunner().run("#eval 2 + 2\n#check Nat.add_comm\n")

    assert result["status"] == "ok"
    assert result["ok"] is True
    assert result["mode"] == "check"
    assert result["version"]
    assert "4" in result["output"]
    assert "Nat.add_comm" in result["output"]


@requires_lean
def test_real_compile_error_points_to_line():
    result = LeanRunner().run("theorem t : 1 = 2 := by rfl\n")

    assert result["status"] == "error"
    assert result["ok"] is False
    assert result["error_count"] >= 1
    assert "Main.lean:" in result["output"]
    assert "error:" in result["output"]


@requires_lean
def test_real_main_runs_in_run_mode():
    result = LeanRunner().run('def main : IO Unit := IO.println "bonjour"\n')

    assert result["status"] == "ok"
    assert result["mode"] == "run"
    assert "bonjour" in result["output"]


@requires_lean
def test_real_huge_output_is_capped():
    code = (
        "def main : IO Unit := do\n"
        "  for i in [0:8000] do\n"
        '    IO.println s!"ligne {i} 012345678901234567890123456789012345678901234567890123456789"\n'
    )
    result = LeanRunner().run(code)

    assert result["status"] == "ok"
    assert result["mode"] == "run"
    assert result["truncated"] is True
    assert "sortie tronquée" in result["output"]
    assert "ligne 0 " in result["output"]
    assert len(result["output"]) <= lr.MAX_OUTPUT_CHARS + 40


@requires_lean
def test_real_timeout_kills_the_process():
    started = time.monotonic()
    result = LeanRunner().run("#eval IO.sleep 5000\n", timeout_sec=1)

    assert result["status"] == "timeout"
    assert result["timed_out"] is True
    assert result["ok"] is False
    assert set(result) == set(lr.LeanRunner.error_result("error", "x"))
    assert result["output"] == result["message"]
    assert "Délai de 1 s dépassé" in result["output"]
    assert time.monotonic() - started < 8


@requires_lean
def test_real_stop_interrupts_running_code():
    runner = LeanRunner()
    outcome = {}
    worker = threading.Thread(
        target=lambda: outcome.setdefault("result", runner.run("#eval IO.sleep 5000\n", timeout_sec=20))
    )
    worker.start()
    deadline = time.monotonic() + 6
    while time.monotonic() < deadline:
        if runner._proc is not None and runner._proc.poll() is None:
            break
        time.sleep(0.05)
    time.sleep(0.25)

    stopped = runner.stop()
    worker.join(timeout=8)

    assert stopped["stopped"] is True
    assert worker.is_alive() is False
    assert outcome["result"]["status"] == "stopped"
    assert outcome["result"]["ok"] is False
    assert outcome["result"]["output"] == "Exécution arrêtée."
    # The runner is immediately reusable after a stop.
    assert runner.status()["busy"] is False


@requires_lean
def test_real_block_comment_with_main_stays_in_check_mode():
    result = LeanRunner().run("/-\ndef main : IO Unit := pure ()\n-/\n#eval 2 + 2\n")

    assert result["status"] == "ok"
    assert result["mode"] == "check"
    assert "4" in result["output"]


@requires_lean
def test_real_attributed_main_runs_as_program():
    result = LeanRunner().run('@[inline] def main : IO Unit := IO.println "ok"\n')

    assert result["status"] == "ok"
    assert result["mode"] == "run"
    assert "ok" in result["output"]


def test_lean_http_routes_auth_validation_and_schema(monkeypatch):
    pytest.importorskip("ui.web_dashboard", reason="Windows-only backend dependencies")
    from fastapi.testclient import TestClient

    from core import auth as kixou_auth
    from ui.web_dashboard import app

    monkeypatch.setattr(kixou_auth, "matches", lambda candidate: candidate == "test-token")
    monkeypatch.setattr(kixou_auth, "is_rate_limited", lambda client: False)
    client = TestClient(app)

    assert client.get("/api/lean/status").status_code == 401
    assert client.post("/api/lean/run", json={"code": "#eval 1"}).status_code == 401
    assert client.post("/api/lean/stop").status_code == 401

    client.cookies.set(kixou_auth.COOKIE_NAME, "test-token")
    cross = client.post(
        "/api/lean/run",
        json={"code": "#eval 1"},
        headers={"Origin": "http://evil.example", "Sec-Fetch-Site": "cross-site"},
    )
    assert cross.status_code == 403
    client.cookies.clear()

    headers = {kixou_auth.HEADER_NAME: "test-token"}
    empty = client.post("/api/lean/run", json={"code": "   "}, headers=headers)
    assert empty.status_code == 400
    body = empty.json()
    assert set(body) == set(lr.LeanRunner.error_result("error", "x"))
    assert body["status"] == "error"
    assert body["output"] == "Le code est vide."

    too_long = client.post("/api/lean/run", json={"code": "x" * (lr.MAX_CODE_CHARS + 1)}, headers=headers)
    assert too_long.status_code == 400
    assert set(too_long.json()) == set(body)
    assert client.post("/api/lean/run", json={"code": 123}, headers=headers).status_code == 422

    captured = {}

    def fake_run(code, timeout_sec=None):
        captured["code"] = code
        captured["timeout"] = timeout_sec
        return {"ok": True, "status": "ok", "output": "42", "mode": "check", "version": "4.0.0"}

    monkeypatch.setattr(lr.lean_runner, "run", fake_run)
    monkeypatch.setattr(lr.lean_runner, "stop", lambda: {"ok": True, "stopped": False})
    ok = client.post("/api/lean/run", json={"code": "#eval 42", "timeout_sec": 9}, headers=headers)
    assert ok.status_code == 200
    assert ok.json()["output"] == "42"
    assert captured == {"code": "#eval 42", "timeout": 9}
    stopped = client.post("/api/lean/stop", headers=headers)
    assert stopped.status_code == 200
    assert stopped.json() == {"ok": True, "stopped": False}
