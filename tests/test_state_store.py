"""Unit tests for the shared atomic JSON state store (pure Python, CI-safe)."""

from __future__ import annotations

import json
import threading

from core.state_store import atomic_read_json, atomic_write_json, get_state_store


def test_shared_instance_per_path(tmp_path):
    path = tmp_path / "state.json"
    assert get_state_store(path) is get_state_store(path)


def test_update_merges_and_persists(tmp_path):
    store = get_state_store(tmp_path / "state.json")
    store.update(lambda data: data.update({"night_mode_active": True}))
    store.update(lambda data: data.update({"qos_settings": {"enabled": True}}))

    on_disk = json.loads((tmp_path / "state.json").read_text(encoding="utf-8"))
    assert on_disk["night_mode_active"] is True
    assert on_disk["qos_settings"] == {"enabled": True}
    assert store.load() == on_disk


def test_bom_tolerant_read(tmp_path):
    path = tmp_path / "state.json"
    path.write_bytes(b"\xef\xbb\xbf" + json.dumps({"a": 1}).encode("utf-8"))
    assert get_state_store(path).load() == {"a": 1}


def test_corrupt_file_returns_empty(tmp_path):
    path = tmp_path / "state.json"
    path.write_text("{not json", encoding="utf-8")
    assert get_state_store(path).load() == {}


def test_concurrent_updates_do_not_lose_keys(tmp_path):
    store = get_state_store(tmp_path / "state.json")

    def worker(index: int) -> None:
        store.update(lambda data, i=index: data.update({f"key_{i}": i}))

    threads = [threading.Thread(target=worker, args=(i,)) for i in range(40)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()

    data = json.loads((tmp_path / "state.json").read_text(encoding="utf-8"))
    assert len([k for k in data if k.startswith("key_")]) == 40


def test_patch_section(tmp_path):
    store = get_state_store(tmp_path / "state.json")
    store.patch("qos_settings", {"enabled": True})
    store.patch("qos_settings", {"cap_preset": "5mbps"})
    assert store.load()["qos_settings"] == {"enabled": True, "cap_preset": "5mbps"}


def test_atomic_write_and_read_roundtrip(tmp_path):
    path = tmp_path / "sub" / "list.json"
    payload = [{"endpoint": "https://push/1"}, {"endpoint": "https://push/2"}]
    atomic_write_json(path, payload)
    assert atomic_read_json(path) == payload
    # No stray temp file left behind.
    assert not list(path.parent.glob("*.tmp"))


def test_atomic_read_missing_and_corrupt(tmp_path):
    assert atomic_read_json(tmp_path / "missing.json", default=[]) == []
    bad = tmp_path / "bad.json"
    bad.write_text("{not json", encoding="utf-8")
    assert atomic_read_json(bad, default={"a": 1}) == {"a": 1}
