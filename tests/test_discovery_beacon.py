"""Contract tests for the UDP discovery beacon payload.

The iOS app parses exactly the same ``KIXOU1 {json}`` datagram, so this test
locks the wire format on both sides.
"""

from __future__ import annotations

from core.discovery_beacon import BEACON_PREFIX, beacon_payload, parse_beacon


def test_payload_has_the_expected_prefix():
    payload = beacon_payload(8080)
    assert payload.startswith(BEACON_PREFIX.encode("utf-8"))
    assert b'"service":"kixou"' in payload


def test_round_trip_keeps_the_server_port():
    parsed = parse_beacon(beacon_payload(8443))
    assert parsed is not None
    assert parsed["service"] == "kixou"
    assert parsed["port"] == 8443


def test_custom_name_is_kept():
    parsed = parse_beacon(beacon_payload(8080, name="Bureau"))
    assert parsed is not None
    assert parsed["name"] == "Bureau"


def test_trailing_whitespace_is_tolerated():
    parsed = parse_beacon(beacon_payload(8080) + b"\r\n")
    assert parsed is not None
    assert parsed["port"] == 8080


def test_foreign_datagrams_are_ignored():
    assert parse_beacon(b"") is None
    assert parse_beacon(b"HTTP/1.1 200 OK") is None
    assert parse_beacon(b"KIXOU1 not-json") is None
    assert parse_beacon(b'KIXOU1 {"service":"other","port":8080}') is None
    assert parse_beacon(b'KIXOU1 {"service":"kixou","port":0}') is None
    assert parse_beacon(b'KIXOU1 {"service":"kixou","port":70000}') is None
    assert parse_beacon(b'KIXOU1 {"service":"kixou","port":"abc"}') is None
