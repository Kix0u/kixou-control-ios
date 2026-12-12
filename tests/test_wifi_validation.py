"""MAC and remote-IP validation before firewall rules are created."""

from __future__ import annotations

import pytest

pytest.importorskip("psutil", reason="runtime dependency, not installed in the Linux job")

from core.wifi_security import is_valid_remote_ip, normalize_mac


@pytest.mark.parametrize(
    "mac",
    ["aa:bb:cc:dd:ee:ff", "AA-BB-CC-DD-EE-FF", " 00:11:22:33:44:55 "],
)
def test_valid_macs_are_normalised(mac):
    assert normalize_mac(mac) == mac.strip().lower().replace("-", ":")


@pytest.mark.parametrize(
    "mac",
    ["", "any", "aa:bb:cc:dd:ee", "aa:bb:cc:dd:ee:ff:00", "zz:bb:cc:dd:ee:ff", "aa bb cc dd ee ff", None],
)
def test_invalid_macs_are_rejected(mac):
    assert normalize_mac(mac) is None


@pytest.mark.parametrize(
    "ip",
    ["192.168.137.42", "10.0.0.1", "::1", "fe80::1", "2001:db8::1"],
)
def test_concrete_addresses_are_accepted(ip):
    assert is_valid_remote_ip(ip) is True


@pytest.mark.parametrize(
    "ip",
    ["", None, "any", "localsubnet", "*", "192.168.0.0/24", "192.168.1.999", "0.0.0.0", "::"],
)
def test_wildcards_and_garbage_are_rejected(ip):
    assert is_valid_remote_ip(ip) is False
