"""Wake-on-LAN packet contract (shared with the native iOS sender)."""

from __future__ import annotations

import pytest

from core.wake_on_lan import (
    BROADCAST_ADDRESS,
    magic_packet,
    normalize_mac,
    subnet_broadcast,
)


def test_mac_accepts_common_separators():
    assert normalize_mac("e8-9c-25-73-e3-a5") == "E8:9C:25:73:E3:A5"
    assert normalize_mac("E89C2573E3A5") == "E8:9C:25:73:E3:A5"
    assert normalize_mac("E8:9C:25:73:E3:A5") == "E8:9C:25:73:E3:A5"


@pytest.mark.parametrize("value", ["", "nope", "E8:9C:25:73:E3", "E8:9C:25:73:E3:A5:11"])
def test_invalid_mac_is_rejected(value):
    assert normalize_mac(value) is None
    with pytest.raises(ValueError):
        magic_packet(value)


def test_magic_packet_layout():
    packet = magic_packet("E8:9C:25:73:E3:A5")
    assert len(packet) == 102
    assert packet[:6] == b"\xff" * 6
    mac = bytes.fromhex("E89C2573E3A5")
    assert packet[6:] == mac * 16


def test_subnet_broadcast():
    assert subnet_broadcast("192.168.1.60") == "192.168.1.255"
    assert subnet_broadcast("10.0.42.7", prefix=16) == "10.0.255.255"
    assert subnet_broadcast("not-an-ip") == BROADCAST_ADDRESS
