"""Same-origin guard applied to cookie-authenticated mutations."""

from __future__ import annotations

import pytest

from core.auth import is_same_origin


@pytest.mark.parametrize(
    ("origin", "fetch_site", "expected"),
    [
        ("http://192.168.1.10:8080", "same-origin", True),
        ("http://192.168.1.10:8080", "none", True),
        # Non-browser clients (curl, native app) do not send either header.
        (None, None, True),
        (None, "same-origin", True),
        # A cross-site page, even with a leaked cookie, is refused.
        ("http://evil.example", "cross-site", False),
        ("http://evil.example", None, False),
        ("https://kixou.local:8443", "none", False),
        ("null", "cross-site", False),
        ("null", None, False),
        ("http://192.168.1.10:8080", "cross-site", False),
        # Same host, different scheme/port is still another origin.
        ("https://192.168.1.10:8080", "same-origin", False),
        ("http://192.168.1.10:9090", "same-origin", False),
    ],
)
def test_is_same_origin(origin, fetch_site, expected):
    assert is_same_origin(origin, fetch_site, "http", "192.168.1.10:8080") is expected
