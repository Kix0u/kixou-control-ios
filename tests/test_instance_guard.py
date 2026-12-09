"""Offline tests for the single-instance server lock."""

from __future__ import annotations

from core.instance_guard import InstanceGuard


def test_acquire_release_and_second_guard_is_refused(tmp_path):
    lock = tmp_path / "logs" / "server.lock"
    first = InstanceGuard(lock)
    assert first.acquire() is True
    assert first.acquired is True
    assert lock.exists()

    second = InstanceGuard(lock)
    assert second.acquire() is False

    first.release()
    assert first.acquired is False
    assert second.acquire() is True
    second.release()


def test_context_manager_releases_lock(tmp_path):
    lock = tmp_path / "server.lock"
    with InstanceGuard(lock) as guard:
        assert guard.acquired is True
    assert guard.acquired is False

    # The lock is free again.
    again = InstanceGuard(lock)
    assert again.acquire() is True
    again.release()
