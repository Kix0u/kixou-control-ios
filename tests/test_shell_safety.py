"""PowerShell literal escaping for values coming from config or the UI."""

from __future__ import annotations

import pytest

from core.shell_safety import ps_single_quote


def test_apostrophes_are_doubled():
    assert ps_single_quote("Val's iPhone") == "Val''s iPhone"


def test_newlines_cannot_split_the_command():
    assert ps_single_quote("ok\nRemove-Item C:\\") == "ok Remove-Item C:\\"
    assert ps_single_quote("a\r\nb") == "a  b"


@pytest.mark.parametrize("value", [42, 3.5, True])
def test_non_strings_are_stringified(value):
    assert ps_single_quote(value) == str(value)


def test_none_becomes_an_empty_string():
    assert ps_single_quote(None) == ""


def test_existing_quotes_stay_literal():
    assert ps_single_quote("a''b") == "a''''b"
    assert ps_single_quote('say "hi"') == 'say "hi"'
