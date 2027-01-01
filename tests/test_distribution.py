import hashlib
import tarfile
import uuid

import pytest

from lab import locations, workers
from mac import model_setup as setup


def test_standalone_marker(monkeypatch, tmp_path):
    monkeypatch.delenv("PIANO_LAB_DATA", raising=False)
    monkeypatch.setattr(locations, "PACKAGED", True)
    monkeypatch.setattr(locations, "SUPPORT", tmp_path)
    library = locations.selected_store()
    assert library == locations.selected_store() == tmp_path / "Library"
    marker = tmp_path / "active"
    marker.write_text(uuid.uuid4().hex)
    with pytest.raises(ValueError):
        locations.selected_store()
    marker.unlink()
    with pytest.raises(FileExistsError):
        locations.selected_store()


@pytest.mark.parametrize(
    "name", ["../other", setup.NAME + "/../other", setup.NAME + "/link"]
)
def test_archive_paths(monkeypatch, tmp_path, name):
    archive = tmp_path / "model.tgz"
    with tarfile.open(archive, "w:gz") as tar:
        info = tarfile.TarInfo(name)
        if name.endswith("link"):
            info.type = tarfile.SYMTYPE
            info.linkname = "../other"
        tar.addfile(info)
    with pytest.raises(ValueError):
        setup.unpack(archive, tmp_path)
    monkeypatch.setitem(
        setup.PINS, "archive", hashlib.sha256(archive.read_bytes()).hexdigest()
    )
    with pytest.raises(ValueError):
        setup.unpack(archive, tmp_path)
    assert not (tmp_path / "other").exists()


def test_repair(monkeypatch, tmp_path):
    monkeypatch.setattr(workers, "MODELS", tmp_path)
    old = tmp_path / "previous"
    old.write_bytes(b"working")
    dest = tmp_path / setup.NAME
    dest.mkdir()
    (dest / "bad").touch()
    monkeypatch.setattr(
        setup, "download", lambda archive: archive.write_bytes(b"broken")
    )
    with pytest.raises(ValueError):
        setup.install()
    assert (dest / "bad").exists() and old.read_bytes() == b"working"
    monkeypatch.setattr(setup, "valid", lambda: True)
    monkeypatch.setattr(
        setup, "download", lambda archive: pytest.fail("network access")
    )
    monkeypatch.setattr(setup, "ready", lambda *args: None)
    setup.install()


def test_storage_failure_before_download(tmp_path, monkeypatch):
    from types import SimpleNamespace

    monkeypatch.setattr(workers, "MODELS", tmp_path)
    monkeypatch.setattr(setup.shutil, "disk_usage", lambda _: SimpleNamespace(free=0))
    monkeypatch.setattr(setup, "download", lambda _: pytest.fail("unexpected download"))
    with pytest.raises(OSError, match="Disk full"):
        setup.install()
    assert not (tmp_path / setup.NAME).exists()


def test_packaged_revision_and_manifest(monkeypatch, tmp_path):
    from lab.store import save

    monkeypatch.setattr(workers, "PACKAGED", True)
    monkeypatch.setattr(workers, "ROOT", tmp_path)
    adapter = tmp_path / "adapters/kasper"
    adapter.mkdir(parents=True)
    save(adapter / "assets.json", {"commit": "pinned"})
    code = adapter / "worker.py"
    code.write_text("original")
    files = {str(code.relative_to(tmp_path)): workers._sha(code)}
    manifest = tmp_path / "manifest.json"
    save(manifest, {"commit": "other", "files": files})
    with pytest.raises(workers.WorkerError):
        workers.verify_upstream("kasper")
    save(manifest, {"commit": "pinned", "files": files})
    workers.verify_upstream("kasper")
    code.write_text("changed")
    with pytest.raises(workers.WorkerError):
        workers.verify_upstream("kasper")
