"""Pure helpers of the native Windows replacement layer.

The actual CfgMgr32/PowrProf/Firewall calls need an elevated Windows session;
these tests lock down the GUID conversion, instance matching and rule contract
without touching the machine.
"""

from __future__ import annotations

import pytest

win_power = pytest.importorskip("core.win_power")
win_device = pytest.importorskip("core.win_device")
win_firewall = pytest.importorskip("core.win_firewall")


def test_guid_string_roundtrip():
    value = "54533251-82be-4824-96c1-47b60b740d00"
    guid = win_power.guid_from_string(value)
    assert win_power.guid_to_string(guid) == value


def test_guid_from_string_accepts_braces_and_uppercase():
    value = "{8C5E7FDA-E8BF-4A96-9A85-A6E23A8C635C}"
    assert win_power.guid_to_string(win_power.guid_from_string(value)) == value.strip("{}").lower()


def test_instance_prefix_matching_is_case_insensitive():
    instance = r"USB\VID_1B1C&PID_1BBD&MI_00\7&1A73F81&0&0000"
    assert win_device.matches_instance(instance, ("usb", "hid"))
    assert not win_device.matches_instance(instance, ("pci",))


def test_firewall_specs_cover_every_required_port():
    specs = win_firewall._specs(r"C:\Python\python.exe")
    names = {spec["name"] for spec in specs}
    assert {
        "Kixou_Allow_LAN_8080",
        "Kixou_LAN_And_Hotspot_8080",
        "Kixou_HTTPS_8443",
        "Kixou_mDNS_5353",
        "Kixou_Discovery_5354",
        "Kixou_Python_Binary",
        "Kixou_Python_Inbound",
    } <= names
    ports = {spec.get("port") for spec in specs}
    assert {8080, 8443, 5353, 5354} <= ports


def test_firewall_specs_skip_program_rules_without_a_python_path():
    names = {spec["name"] for spec in win_firewall._specs(None)}
    assert "Kixou_Python_Binary" not in names
    assert "Kixou_Python_Inbound" not in names


def test_block_remote_ip_installs_in_and_out_block_rules(monkeypatch):
    captured = []
    monkeypatch.setattr(win_firewall, "_policy", lambda: object())
    monkeypatch.setattr(
        win_firewall,
        "_add_rule",
        lambda policy, spec: captured.append(spec) or True,
    )

    assert win_firewall.block_remote_ip("192.168.137.66", "AABBCCDDEEFF")

    assert {spec["direction"] for spec in captured} == {
        win_firewall.NET_FW_RULE_DIR_IN,
        win_firewall.NET_FW_RULE_DIR_OUT,
    }
    assert all(spec["action"] == win_firewall.NET_FW_ACTION_BLOCK for spec in captured)
    assert all(spec["remote_addresses"] == "192.168.137.66" for spec in captured)
    assert {spec["name"] for spec in captured} == {
        "Kixou_Block_In_AABBCCDDEEFF",
        "Kixou_Block_Out_AABBCCDDEEFF",
    }
