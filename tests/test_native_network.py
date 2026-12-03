"""Native network/peripheral paths that can be checked without elevation."""

from __future__ import annotations

import pytest

network_module = pytest.importorskip("core.network_fortress")
peripheral_module = pytest.importorskip("core.peripheral_manager")
wifi_module = pytest.importorskip("core.wifi_security")


def test_connected_clients_only_keeps_hotspot_leases(monkeypatch):
    rows = [
        {"ip": "192.168.137.7", "mac": "AA:BB:CC:DD:EE:FF", "type": "dynamic"},
        {"ip": "192.168.137.1", "mac": "11:22:33:44:55:66", "type": "static"},
        {"ip": "192.168.1.60", "mac": "77:88:99:AA:BB:CC", "type": "dynamic"},
        {"ip": "192.168.137.255", "mac": "FF:FF:FF:FF:FF:FF", "type": "static"},
    ]
    monkeypatch.setattr(network_module.win_net, "get_arp_table", lambda: rows)
    monkeypatch.setattr(network_module.network_fortress, "_resolve_client_hostname", lambda ip: "iPhone")

    clients = network_module.network_fortress.get_connected_clients()

    assert [client["ip"] for client in clients] == ["192.168.137.7"]
    assert clients[0]["hostname"] == "iPhone"
    assert clients[0]["type"] == "dynamic"


def test_pnp_toggle_uses_cfgmgr_and_records_the_instance(monkeypatch):
    recorded = []
    monkeypatch.setattr(peripheral_module.win_device, "find_pnp_devices", lambda **kwargs: [object()])
    monkeypatch.setattr(peripheral_module.win_device, "toggle_devices", lambda devices, enabled: [r"USB\TEST"])
    monkeypatch.setattr(
        peripheral_module.peripheral_manager.boot_mgr,
        "record_disabled_device",
        lambda instance: recorded.append(instance),
    )

    assert peripheral_module.peripheral_manager._toggle_pnp_class_device("Mouse", True, is_mouse=True)
    assert recorded == [r"USB\TEST"]
    assert peripheral_module.peripheral_manager._mouse_mode2_cut is True


def test_wifi_scanner_reads_the_native_neighbour_table(monkeypatch):
    rows = [
        {"ip": "192.168.137.7", "mac": "AA:BB:CC:DD:EE:FF", "type": "dynamic"},
        {"ip": "192.168.137.1", "mac": "11:22:33:44:55:66", "type": "static"},
        {"ip": "192.168.137.255", "mac": "FF:FF:FF:FF:FF:FF", "type": "static"},
        {"ip": "192.168.1.60", "mac": "77:88:99:AA:BB:CC", "type": "dynamic"},
    ]
    monkeypatch.setattr(wifi_module.win_net, "get_arp_table", lambda: rows)
    manager = wifi_module.WifiSecurityManager()
    monkeypatch.setattr(manager, "block_device", lambda *a, **k: True)

    clients = manager.scan_hotspot_clients()

    assert [client["ip"] for client in clients] == ["192.168.137.7"]
    assert clients[0]["mac"] == "aa:bb:cc:dd:ee:ff"
    assert clients[0]["vendor"] == "Unknown Vendor"


def test_wifi_block_uses_the_firewall_com_helper(monkeypatch):
    blocked = []
    manager = wifi_module.WifiSecurityManager()
    monkeypatch.setattr(manager, "save_known_devices", lambda: None)
    monkeypatch.setattr(
        wifi_module.win_firewall,
        "block_remote_ip",
        lambda ip, tag: blocked.append((ip, tag)) or True,
    )

    assert manager.block_device("AA:BB:CC:DD:EE:FF", "192.168.137.7")
    assert blocked == [("192.168.137.7", "aabbccddeeff")]
