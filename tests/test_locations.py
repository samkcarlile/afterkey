import uuid

import numpy as np
import pytest
import soundfile as sf

from lab import core, locations, pipeline, store
from lab.audio import SR, note


def test_offline_switch_and_reuse(monkeypatch, tmp_path):
    source = tmp_path / "legacy"
    support = tmp_path / "support"
    cache = tmp_path / "caches"
    monkeypatch.delenv("PIANO_LAB_DATA", raising=False)
    monkeypatch.setattr(locations, "SUPPORT", support)
    monkeypatch.setattr(locations, "CACHES", cache)
    monkeypatch.setattr(locations, "LAB", source)
    monkeypatch.setattr(store, "DATA", source)
    fixture = tmp_path / "fixture.wav"
    sf.write(fixture, np.zeros(SR), SR)
    clip = core.prepare(fixture)
    core.save(source / "clips" / clip["id"] / "annotations.json", [])
    (source / "collection_id").write_text(uuid.uuid4().hex)

    def worker(model, jobs, config, progress):
        for _, folder in jobs:
            core.save(
                folder / "raw.json",
                {
                    "notes": [note(60, 0.1, 0.2)],
                    "config": {},
                    "version": "test",
                    "seconds": 1,
                },
            )
        return {}

    monkeypatch.setattr(pipeline, "worker", worker)
    [before] = core.run([clip], "kasper")
    midi = source / "clips" / clip["id"] / "results" / before["id"] / "notes.mid"
    original = midi.read_bytes()
    with pytest.raises(ValueError):
        locations.migrate(source, activate=True)
    report = locations.migrate(source)
    assert locations.selected_store() == source
    assert report == locations.migrate(source, activate=True)
    library = locations.selected_store()
    assert library == support / "Library"
    assert (library / midi.relative_to(source)).read_bytes() == original
    assert locations.experiments(library) == source
    assert locations.cache_root(library) == cache
    monkeypatch.setattr(store, "DATA", library)
    monkeypatch.setattr(
        pipeline, "worker", lambda *args: pytest.fail("unexpected inference")
    )
    assert core.prepare(fixture) == clip
    [after] = core.run([clip], "kasper")
    assert after["id"] == before["id"] and after["cached"]
    assert core.render_path(clip, after["id"]).is_relative_to(cache)
    cache.rename(tmp_path / "evicted")
    assert not core.history(clip)[0]["audio_available"]
    assert (
        (library / midi.relative_to(source)).read_bytes()
        == midi.read_bytes()
        == original
    )
    (support / "active").write_text(uuid.uuid4().hex)
    with pytest.raises(ValueError):
        locations.selected_store()
    monkeypatch.setenv("PIANO_LAB_DATA", str(tmp_path / "scratch"))
    assert locations.selected_store() == tmp_path / "scratch"


def test_upgrade_keeps_legacy_library_and_interrupted_copy(tmp_path):
    parent = tmp_path / "Library/Application Support"
    current, legacy = parent / "Afterkey", parent / "Keyframe"
    assert locations.support_root(tmp_path) == current
    (legacy / "Library").mkdir(parents=True)
    (legacy / "Library/.migration.json").touch()
    assert locations.support_root(tmp_path) == legacy
    (legacy / "active").touch()
    current.mkdir()
    assert locations.support_root(tmp_path) == legacy
    # A damaged current marker must still fail validation, never fall back.
    (current / "active").symlink_to("missing")
    assert locations.support_root(tmp_path) == current
