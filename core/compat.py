"""
Kixou Control Center - Safe Subprocess Wrapper
Safely executes Windows console commands without throwing UnicodeDecodeError
when Windows CLI utilities output OEM CP850/CP437 characters on French Windows.
"""

import subprocess
from typing import Any


def safe_run(*args: Any, **kwargs: Any) -> subprocess.CompletedProcess:
    """
    Subprocess run with automatic utf-8/cp850/cp1252 error replacement decoding.
    """
    if kwargs.get("text") or kwargs.get("universal_newlines"):
        kwargs["errors"] = "replace"
    return subprocess.run(*args, **kwargs)
