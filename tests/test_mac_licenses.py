"""Exercise release notice handling without a toolchain or live registry."""

import hashlib
import io
import tarfile

import pytest

from mac import licenses


def test_crate_notices(tmp_path, monkeypatch):
    monkeypatch.setattr(licenses, "CARGO_HOME", tmp_path)
    archive = tmp_path / "registry/cache/test/demo-1.crate"
    archive.parent.mkdir(parents=True)

    def build(terms):
        with tarfile.open(archive, "w:gz") as tar:
            for name, text in {
                "Cargo.toml": f'[package]\nlicense = "{terms}"',
                "LICENSE-MIT": "sample MIT terms",
                "NOTICE": "additional notice",
                "src/lib.rs": "// Copyright additional contributor\nprivate code",
            }.items():
                entry = tarfile.TarInfo("demo-1/" + name)
                entry.size = len(text)
                tar.addfile(entry, io.BytesIO(text.encode()))
        return hashlib.sha256(archive.read_bytes()).hexdigest()

    checksum = build("MIT")
    notice = licenses.crate_notice("demo-1", checksum)
    assert "sample MIT terms" in notice
    assert "additional notice" in notice
    assert "Copyright additional contributor" in notice
    assert "private code" not in notice
    with pytest.raises(SystemExit, match="modified Cargo archive"):
        licenses.crate_notice("demo-1", "0" * 64)
    for terms in ("unknown", "(MIT OR Apache-2.0) AND Unicode-3.0"):
        with pytest.raises(SystemExit, match="Review demo-1"):
            licenses.crate_notice("demo-1", build(terms))
