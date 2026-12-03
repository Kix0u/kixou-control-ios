"""Helpers for embedding untrusted values in Windows shell commands.

The Control Center builds a few PowerShell one-liners by interpolating values
that can originate from a configuration backup (adapter descriptions) or from
the UI (hotspot SSID / passphrase). PowerShell single-quoted strings are
literal, but a lone ``'`` still terminates the string, so every value must be
escaped. Newlines are collapsed because a line break inside a quoted argument
can smuggle a second statement in some command shapes.
"""

from __future__ import annotations

from typing import Any


def ps_single_quote(value: Any) -> str:
    """Return ``value`` safe inside a PowerShell single-quoted string.

    ``'`` becomes ``''`` (the PowerShell escape), while CR/LF and NUL are
    replaced so a value cannot break out of the quoted argument.
    """
    text = str(value if value is not None else "")
    text = text.replace("\r", " ").replace("\n", " ").replace("\x00", "")
    return text.replace("'", "''")


__all__ = ["ps_single_quote"]
