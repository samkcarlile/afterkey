import uuid

import numpy as np
import pytest
import soundfile as sf

from lab import core, locations, migration, store
from lab.audio import SR, midi, note


@pytest.fixture
def mixed(tmp_path, monkeypatch):
    source = tmp_path / "legacy"
    monkeypatch.setattr(store, "DATA", source)
    monkeypatch.setattr(locations, "SUPPORT", tmp_path / "support")
    monkeypatch.setattr(locations, "CACHES", tmp_path / "caches")
    monkeypatch.delenv("PIANO_LAB_DATA", raising=False)
    audio = tmp_path / "fixture.wav"
    sf.write(audio, np.zeros(SR), SR)
    clip = core.prepare(audio)
    core.prepare(audio, end=0.5)
    sf.write(audio, np.zeros(SR * 2), SR)
    core.prepare(audio, kind="synthetic")
    root = source / "clips" / clip["id"]
    core.save(root / "annotations.json", [{"text": "keep this"}])
    core.save(root / "last_used.json", 10)
    result = root / "results" / "old"
    result.mkdir(parents=True)
    notes = [note(62, 0.1, 0.5)]
    midi(notes, result / "notes.mid")
    core.save(
        result / "result.json",
        {"id": "old", "clip": clip["id"], "model": "kasper", "notes": notes},
    )
    core.save(result / "current.json", "old")
    (result / "piano.wav").write_bytes(b"render")
    for name in ("runs", "cache", "exports", "afterkey-pending", "keyframe-pending"):
        (source / name).mkdir()
    (source / "exports" / "take.mid").write_bytes(b"edited")
    (source / "keyframe-pending" / "legacy").touch()
    (source / "afterkey-pending" / clip["id"]).touch()
    (source / "collection_id").write_text(uuid.uuid4().hex)
    return source, locations.SUPPORT / "Library", clip


def test_copy_verify_resume_and_activate(mixed, monkeypatch):
    source, dest, clip = mixed
    original = {p: p.read_bytes() for p in source.rglob("*") if p.is_file()}
    with pytest.raises(ValueError):
        locations.migrate(source, activate=True)

    def interrupted(*args):
        raise OSError("interrupted")

    with monkeypatch.context() as patch:
        patch.setattr(migration.shutil, "copyfileobj", interrupted)
        with pytest.raises(OSError):
            locations.migrate(source)
    assert not (locations.SUPPORT / "active").exists()
    report = locations.migrate(source)
    assert report["collection_id"] != (source / "collection_id").read_text()
    assert report["recordings"] == 2 and report["transcriptions"] == 1
    assert locations.migrate(source) == report
    assert not (locations.SUPPORT / "active").exists()
    assert locations.migrate(source, activate=True) == report
    assert locations.selected_store() == dest
    assert locations.cache_root(dest) == locations.CACHES
    assert len(list((dest / "sources").iterdir())) == 1
    assert len(list((dest / "clips").iterdir())) == 2
    assert not any(dest.rglob("piano.wav"))
    assert not (dest / "runs").exists() and not (dest / "cache").exists()
    for path, data in original.items():
        assert path.read_bytes() == data
    for path in dest.rglob("*"):
        if path.is_file() and path.name not in ("collection_id", ".migration.json"):
            assert path.read_bytes() == original[source / path.relative_to(dest)]
    assert (dest / "exports" / "take.mid").read_bytes() == b"edited"
    assert (dest / "keyframe-pending" / "legacy").is_file()
    assert (dest / "afterkey-pending" / clip["id"]).is_file()
    root = dest / "clips" / clip["id"]
    assert core.load(root / "annotations.json") == [{"text": "keep this"}]
    assert core.load(root / "results/old/current.json") == "old"
    assert (root / "results/old/notes.mid").read_bytes().startswith(b"MThd")
    monkeypatch.setattr(store, "DATA", dest)
    assert core.prepare(source / "sources" / clip["source"]) == clip
    assert core.history(clip)[0]["id"] == "old"


def test_copy_preserves_user_edits(mixed):
    source, dest, _ = mixed
    (source / "collection_id").unlink()
    first = migration.copy_library(source, dest)
    assert migration.copy_library(source, dest) == first
    edited = dest / "exports/take.mid"
    edited.write_bytes(b"changed")
    with pytest.raises(ValueError):
        locations.migrate(source, activate=True)
    assert edited.read_bytes() == b"changed"
    assert not (locations.SUPPORT / "active").exists()


def test_reject_unsafe_copies(mixed, tmp_path):
    source, dest, clip = mixed
    with pytest.raises(ValueError):
        migration.copy_library(source, source / "sub")
    dest.mkdir(parents=True)
    (dest / "exports").symlink_to(source / "exports")
    with pytest.raises(ValueError):
        migration.copy_library(source, dest)
    annotation = source / "clips" / clip["id"] / "annotations.json"
    annotation.unlink()
    annotation.symlink_to(source / "collection_id")
    with pytest.raises(ValueError):
        migration.copy_library(source, tmp_path / "direct")
    annotation.unlink()
    (source / "sources" / clip["source"]).write_bytes(b"tampered")
    with pytest.raises(ValueError, match="checksum"):
        migration.copy_library(source, tmp_path / "direct")


def test_reject_unexpected_files_and_special_markers(mixed):
    import os

    source, dest, _ = mixed
    locations.migrate(source)
    extra = dest / "afterkey-pending" / "unexpected"
    extra.touch()
    with pytest.raises(ValueError, match="Unexpected"):
        locations.migrate(source, activate=True)
    assert not (locations.SUPPORT / "active").exists()
    extra.unlink()
    extra.symlink_to(source / "collection_id")
    with pytest.raises(ValueError, match="symbolic"):
        locations.migrate(source, activate=True)
    marker = source / "collection_id"
    marker.unlink()
    os.mkfifo(marker)
    with pytest.raises(ValueError, match="special"):
        locations.migrate(source, activate=True)


def test_reject_source_changed_during_copy(mixed, monkeypatch):
    source, dest, _ = mixed
    publish = migration._publish

    def change_during_copy(stage, target, **kwargs):
        publish(stage, target, **kwargs)
        if target == dest / "collection_id":
            (source / "exports" / "new").touch()

    monkeypatch.setattr(migration, "_publish", change_during_copy)
    with pytest.raises(ValueError, match="Source changed"):
        locations.migrate(source)
