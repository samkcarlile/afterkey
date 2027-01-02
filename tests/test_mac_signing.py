"""Exercise Developer ID checks without codesign, Keychain or network access."""

import runpy
import subprocess
from pathlib import Path
from unittest.mock import Mock

import pytest

IDENTITY = "Developer ID Application: Test Person (ABCDEFG123)"
DETAILS = f"""Identifier=org.example.Afterkey
Authority={IDENTITY}
TeamIdentifier=ABCDEFG123
Timestamp=Jan 1, 2027
CodeDirectory v=20500 flags=0x10000(runtime)
"""


def test_developer_id_signing(monkeypatch):
    monkeypatch.setenv("AFTERKEY_SIGN_IDENTITY", IDENTITY)
    monkeypatch.setenv("AFTERKEY_BUNDLE_ID", "org.example.Afterkey")
    run = Mock()
    display = Mock(return_value=DETAILS)
    monkeypatch.setattr(subprocess, "run", run)
    monkeypatch.setattr(subprocess, "check_output", display)
    signing = runpy.run_path("mac/signing.py")
    app = Path("Afterkey.app")
    for path, identifier in signing["items"](app):
        signing["sign"](path, identifier)
        command = run.call_args.args[0]
        assert "--timestamp" in command and "runtime" in command
        assert IDENTITY in command and identifier in command
    image = Path("Afterkey.dmg")
    signing["sign"](image, "org.example.Afterkey.dmg")
    command = run.call_args.args[0]
    assert "--timestamp" in command and "runtime" not in command

    signing["verify"](app, "org.example.Afterkey")
    command = run.call_args.args[0]
    assert "--deep" in command and any("ABCDEFG123" in arg for arg in command)
    for missing in DETAILS.splitlines():
        display.return_value = DETAILS.replace(missing, "")
        with pytest.raises(SystemExit):
            signing["verify"](app, "org.example.Afterkey")


def test_reject_development_identity(monkeypatch):
    monkeypatch.setenv("AFTERKEY_SIGN_IDENTITY", "Apple Development: Test (ABCDEFG123)")
    with pytest.raises(SystemExit, match="Developer ID Application"):
        runpy.run_path("mac/signing.py")
