"""Contracts consumed by native queue, recents and audition."""

import time
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf
from fastapi.testclient import TestClient

from lab import api, pipeline, recordings, results, store
from lab.audio import SR, midi, note


@pytest.fixture
def library(tmp_path, monkeypatch):
    monkeypatch.setattr(store, "DATA", tmp_path)
    audio = tmp_path / "silence.wav"
    sf.write(audio, np.zeros(SR), SR)
    clip = recordings.prepare(audio)
    with TestClient(api.app) as client:
        yield client, clip


def save_version(clip, index):
    key = f"version{index}"
    folder = store.DATA / "clips" / clip["id"] / "results" / key
    folder.mkdir(parents=True)
    data = {
        "id": key,
        "clip": clip["id"],
        "model": "kasper",
        "notes": [note(36 + index % 48, 0.1, 0.2)],
    }
    midi(data["notes"], folder / "notes.mid")
    store.save(folder / "result.json", data | {"created_ns": index, "version": "old"})
    return data


def test_selected_notes_only(library, monkeypatch):
    client, clip = library
    selected = save_version(clip, 1)
    save_version(clip, 2)
    monkeypatch.setattr(results, "history", lambda *a: pytest.fail("loaded history"))
    url = f"/api/clips/{clip['id']}/results/"
    assert client.get(url + selected["id"]).raise_for_status().json() == selected
    assert client.get(url + "missing").status_code == 404


def test_recents_warm_refresh_avoids_reloading_history(library, monkeypatch):
    client, clip = library
    for i in range(100):
        save_version(clip, i)

    def preferred():
        [row] = client.get("/api/recents").raise_for_status().json()
        return row["results"]["kasper"]["id"]

    assert preferred() == "version99"
    reads = set()
    read = Path.read_text

    def track(path, *args, **kwargs):
        if path.name == "result.json":
            reads.add(path.parent.name)
        return read(path, *args, **kwargs)

    monkeypatch.setattr(Path, "read_text", track)
    assert preferred() == "version99"
    assert reads <= {"version99"}
    save_version(clip, 100)
    assert preferred() == "version100"
    root = store.DATA / "clips" / clip["id"] / "results"
    (root / "version100" / "result.json").write_text("{")
    assert preferred() == "version99"


@pytest.fixture
def jobs(library, monkeypatch):
    client, clip = library
    calls = []

    def predict(model, jobs, config, progress):
        calls.append(model)
        for _, folder in jobs:
            store.save(
                folder / "raw.json",
                {"notes": [], "version": "stub", "seconds": 1, "config": config},
            )
        return {}

    monkeypatch.setattr(pipeline, "worker", predict)
    monkeypatch.setattr(results, "synth", lambda *a: np.zeros(SR))

    def complete(*models):
        response = client.post(
            f"/api/clips/{clip['id']}/run", json={"configs": {m: {} for m in models}}
        )
        job = response.raise_for_status().json()["job"]
        for _ in range(100):
            state = client.get("/api/jobs/" + job).raise_for_status().json()
            if state["status"] != "running":
                return state
            time.sleep(0.02)
        pytest.fail("worker did not finish")

    return complete, calls


def test_job_reports_reuse_per_model(jobs):
    complete, calls = jobs
    for models, expected in [
        (("kasper",), {"kasper": False}),
        (("kasper", "transkun"), {"kasper": True, "transkun": False}),
        (("kasper", "transkun"), {"kasper": True, "transkun": True}),
    ]:
        state = complete(*models)
        assert state["status"] == "done"
        assert state["cached"] == expected
    assert calls == ["kasper", "transkun"]


def test_render_failure_keeps_inference_reuse_evidence(jobs, monkeypatch):
    complete, calls = jobs

    def unavailable(*args):
        raise RuntimeError("no renderer")

    monkeypatch.setattr(results, "synth", unavailable)
    for reused in (False, True):
        state = complete("kasper")
        assert state["status"] == "error"
        assert state["results"]["kasper"]
        assert state["cached"] == {"kasper": reused}
    assert calls == ["kasper"]


def test_recents_repairs_missing_midi_once_per_deletion(library, monkeypatch):
    client, clip = library
    version = save_version(clip, 1)
    path = store.DATA / "clips" / clip["id"] / "results" / version["id"] / "notes.mid"
    original = path.read_bytes()
    writes = []

    def write(notes, target):
        writes.append(target)
        midi(notes, target)

    monkeypatch.setattr(results, "midi", write)
    for count in (1, 2):
        path.unlink()
        [row] = client.get("/api/recents").raise_for_status().json()
        assert row["results"]["kasper"]["note_count"] == 1
        assert path.read_bytes() == original
        assert len(writes) == count


def test_local_playback_requires_current_audio(library):
    client, clip = library
    selected = save_version(clip, 1)
    key = selected["id"]
    root = store.DATA / "clips" / clip["id"]
    folder = root / "results" / key
    url = f"/api/clips/{clip['id']}/results/{key}"

    def local():
        return client.get(url, headers={"X-Keyframe-Playback": "local"})

    assert local().status_code == 404
    store.save(folder / "result.json", selected | {"renderer": results._renderer()})
    sf.write(folder / "piano.wav", np.zeros(SR), SR)
    assert local().json() == selected | {"audio_store": "legacy"}
    render = results.render_path(clip, key, writing=True)
    (folder / "piano.wav").replace(render)
    assert local().json() == selected | {"audio_store": "collection"}
    sf.write(render, np.zeros(30), SR)
    assert local().status_code == 404
    assert client.get(url).json() == selected
