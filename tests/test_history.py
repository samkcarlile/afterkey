"""Read legacy versions without invoking a worker or warming the cache."""

import os

import numpy as np
import pytest
import soundfile as sf
from fastapi.testclient import TestClient

from lab import api, core, pipeline, results, store, workers
from lab.audio import SR, midi, note


@pytest.fixture
def library(tmp_path, monkeypatch):
    monkeypatch.setattr(store, "DATA", tmp_path)
    monkeypatch.setattr(
        workers, "fingerprint_model", lambda model, config=None: "today"
    )
    monkeypatch.setattr(
        pipeline, "worker", lambda *args: pytest.fail("unexpected inference")
    )
    source = tmp_path / "silence.wav"
    sf.write(source, np.zeros(SR), SR)
    clip = core.prepare(source)
    with TestClient(api.app) as client:
        yield client, clip


def legacy(clip, version, pitch, overrides=None):
    """Write the pre-history format with no inference_key or MIDI checksum."""
    requested = overrides or {}
    key = core.inference_key(clip, "kasper", requested, fingerprint=version)
    folder = store.DATA / "clips" / clip["id"] / "results" / key
    folder.mkdir(parents=True)
    notes = [note(pitch, 0.1, 0.5)]
    midi(notes, folder / "notes.mid")
    path = folder / "result.json"
    core.save(
        path,
        {
            "model": "kasper",
            "id": key,
            "clip": clip["id"],
            "notes": notes,
            "requested": requested,
            "config": {"checkpoint": "ensemble", **requested},
            "version": version,
            "fingerprint": version,
        },
    )
    # Give successive versions distinct timestamps independent of filesystem precision.
    os.utime(path, (pitch, pitch))
    return key


def assert_preferred(client, clip, key, current):
    [recent] = client.get("/api/recents").raise_for_status().json()
    summary = recent["results"]["kasper"]
    assert summary["id"] == key
    assert summary["current_default"] is current
    assert not summary["audio_available"]
    detail = client.get("/api/clips/" + clip["id"]).raise_for_status().json()
    assert [r["id"] for r in detail["results"] if r["preferred"]] == [key]
    assert [r["id"] for r in detail["results"] if r["current_default"]] == (
        [key] if current else []
    )
    return {r["id"]: r for r in detail["results"]}


def test_changed_defaults_and_empty_cache(library, monkeypatch):
    client, clip = library
    first = legacy(clip, "old", 60)
    previous = legacy(clip, "yesterday", 61)
    custom = legacy(clip, "yesterday", 62, {"onset_threshold": 0.3})
    results = assert_preferred(client, clip, previous, False)
    assert results[first]["version"] == "old"
    assert results[custom]["config"]["onset_threshold"] == 0.3
    assert results[custom]["notes"] == [note(62, 0.1, 0.5)]
    path = "/api/clips/" + clip["id"] + "/midi/"
    exports = {k: client.get(path + k).raise_for_status().content for k in results}
    assert len(set(exports.values())) == 3

    # Switching back to old software makes the oldest saved default current again.
    monkeypatch.setattr(workers, "fingerprint_model", lambda model, config=None: "old")
    assert_preferred(client, clip, first, True)
    monkeypatch.setattr(
        workers, "fingerprint_model", lambda model, config=None: "today"
    )
    today = legacy(clip, "today", 63)
    assert_preferred(client, clip, today, True)
    for key, data in exports.items():
        assert client.get(path + key).content == data
    assert not (store.DATA / "cache").exists()


def test_override_only_and_missing_input(library):
    client, clip = library
    legacy(clip, "today", 60, {"onset_threshold": 0.3})
    latest = legacy(clip, "today", 61, {"onset_threshold": 0.4})
    assert_preferred(client, clip, latest, False)
    (store.DATA / "clips" / clip["id"] / "input.wav").unlink()
    assert_preferred(client, clip, latest, False)


def test_repair_legacy_audio_preserves_order_and_exact_midi(library, monkeypatch):
    client, clip = library
    old = legacy(clip, "old", 60)
    latest = legacy(clip, "yesterday", 61)
    before = assert_preferred(client, clip, latest, False)
    url = "/api/clips/" + clip["id"]
    exported = client.get(f"{url}/midi/{old}").raise_for_status().content
    monkeypatch.setattr(results, "synth", lambda notes, duration: np.zeros(SR))
    assert client.post(f"{url}/render/{old}").raise_for_status().json() == {"id": old}
    assert client.get(f"{url}/audio/{old}").content.startswith(b"RIFF")
    after = assert_preferred(client, clip, latest, False)
    assert after[old]["audio_available"]
    for field in (
        "notes",
        "config",
        "version",
        "requested",
        "fingerprint",
        "created_ns",
    ):
        assert after[old][field] == before[old][field]
    assert client.get(f"{url}/midi/{old}").content == exported
    assert client.post(f"{url}/render/missing").status_code == 404


def test_report_can_reuse_legacy_notes_without_profile(library):
    _, clip = library
    key = legacy(clip, "today", 60)
    run = core.experiment([clip], {"kasper": {}})
    entry = core.load(run / "report.json")["cases"][clip["id"]]["models"]["kasper"]
    assert entry["id"] == key and entry["cached"]
    assert entry["batch_wall_s"] is None
    assert (run / clip["id"] / "kasper.mid").read_bytes().startswith(b"MThd")


def test_missing_adapter_metadata_preserves_history(library, monkeypatch):
    client, clip = library
    saved = legacy(clip, "yesterday", 60)

    def unavailable(*args):
        raise workers.WorkerError("Check kasper adapter files.")

    monkeypatch.setattr(workers, "fingerprint_model", unavailable)
    assert_preferred(client, clip, saved, False)
    url = "/api/clips/" + clip["id"]
    response = client.post(f"{url}/run", json={"configs": {"kasper": {}}})
    assert response.status_code == 409
    assert response.json()["detail"] == "Check kasper adapter files."
    assert client.get(f"{url}/midi/{saved}").content.startswith(b"MThd")
