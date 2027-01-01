import io
import json
import os
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier, Event

import numpy as np
import pytest
import soundfile as sf
from fastapi.testclient import TestClient

from lab import api, core, pipeline, results, store, workers
from lab.audio import SR, note


@pytest.fixture
def client(tmp_path, monkeypatch):
    monkeypatch.setattr(store, "DATA", tmp_path)
    with TestClient(api.app) as client:
        yield client


def recording():
    buf = io.BytesIO()
    sf.write(buf, np.zeros(SR), SR, format="WAV")
    return buf.getvalue()


def upload(client, name="take.wav", data=None):
    return (
        client.post("/api/clips", files={"file": (name, data or recording())})
        .raise_for_status()
        .json()
    )


def submit(client, clip, configs=None):
    return (
        client.post(
            f"/api/clips/{clip['id']}/run", json={"configs": configs or {"kasper": {}}}
        )
        .raise_for_status()
        .json()["job"]
    )


def wait(client, job, timeout=10):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        state = client.get("/api/jobs/" + job).raise_for_status().json()
        if state["status"] != "running":
            return state
        time.sleep(0.02)
    pytest.fail("job timed out")


def predict(model, jobs, config, progress):
    for _, folder in jobs:
        core.save(
            folder / "raw.json",
            {
                "notes": [note(60, 0.1, 0.7)],
                "version": "stub",
                "config": config,
                "seconds": 1,
            },
        )
    return {"peak_worker_rss_mb": 1}


def test_duplicate_submissions(client, monkeypatch):
    calls = []
    release = Event()
    barrier = Barrier(2)

    def blocked(*args):
        calls.append(args[0])
        assert release.wait(10)
        return predict(*args)

    def simultaneous(_):
        barrier.wait(5)
        return submit(client, clip)

    monkeypatch.setattr(pipeline, "worker", blocked)
    clip = upload(client)
    try:
        with ThreadPoolExecutor(2) as pool:
            jobs = list(pool.map(simultaneous, range(2)))
    finally:
        release.set()
    states = [wait(client, job) for job in jobs]
    assert calls == ["kasper"]
    assert jobs[0] == jobs[1]
    assert states[0]["status"] == "done"


def test_mixed_requests(client, monkeypatch):
    calls = []
    entered, release = Event(), Event()

    def blocked(model, *args):
        calls.append(model)
        entered.set()
        assert release.wait(10)
        return predict(model, *args)

    monkeypatch.setattr(pipeline, "worker", blocked)
    clip = upload(client)
    browser = submit(client, clip, {"kasper": {}, "transkun": {}})
    try:
        assert entered.wait(5)
        native = submit(client, clip)
        assert native != browser
        assert client.get("/api/jobs/" + native).json()["stage"] == "processing"
        assert client.get("/api/jobs/" + browser).json()["stage"] == "processing"
    finally:
        release.set()
    both, single = wait(client, browser), wait(client, native)
    assert sorted(calls) == ["kasper", "transkun"]
    assert single["status"] == both["status"] == "done"
    assert set(both["results"]) == {"kasper", "transkun"}
    assert single["results"] == {"kasper": both["results"]["kasper"]}
    assert set(client.get("/api/recents").json()[0]["results"]) == set(both["results"])


def test_repair_retry_and_settings(client, tmp_path, monkeypatch):
    calls = []

    def flaky(model, *args):
        calls.append(model)
        if len(calls) == 1:
            raise RuntimeError(f"Private error at {tmp_path}")
        return predict(model, *args)

    monkeypatch.setattr(pipeline, "worker", flaky)
    clip = upload(client)
    path = f"/api/clips/{clip['id']}"
    failed = wait(client, submit(client, clip))
    assert failed["status"] == failed["stage"] == "error"
    assert str(tmp_path) not in failed["message"]
    with monkeypatch.context() as patch:

        def no_audio(*args):
            raise RuntimeError("renderer unavailable")

        patch.setattr(results, "synth", no_audio)
        partial = wait(client, submit(client, clip))
        assert partial["status"] == "error"
        key = partial["results"]["kasper"]
        assert client.get(path + "/audio/" + key).status_code == 404
        assert client.get("/api/recents").json()[0]["results"]["kasper"] == {
            "id": key,
            "note_count": 1,
            "audio_available": False,
            "current_default": True,
        }
        midi = client.get(path + "/midi/" + key).content
        assert midi.startswith(b"MThd")
    repaired = wait(client, submit(client, clip))
    assert repaired["status"] == "done"
    assert client.get(path + "/audio/" + key).content.startswith(b"RIFF")
    dest = tmp_path / "clips" / clip["id"] / "results" / key
    (dest / "notes.mid").unlink()
    assert client.get(path + "/midi/" + key).content == midi
    assert "kasper" in client.get("/api/recents").json()[0]["results"]
    assert wait(client, submit(client, clip))["results"] == {"kasper": key}
    assert client.get(path + "/midi/" + key).content == midi
    # Even without the worker cache, a published result can restore the MIDI.
    (tmp_path / "cache" / key / "raw.json").unlink()
    (dest / "notes.mid").unlink()
    assert wait(client, submit(client, clip))["status"] == "done"
    assert (dest / "notes.mid").read_bytes() == midi
    assert len(calls) == 2
    alt = wait(client, submit(client, clip, {"kasper": {"onset_threshold": 0.3}}))
    assert alt["results"]["kasper"] != key
    assert client.get("/api/recents").json()[0]["results"]["kasper"]["id"] == key
    hit = client.get("/api/jobs/" + submit(client, clip)).json()
    assert hit["stage"] == hit["status"] == "done"
    assert (
        next(r for r in client.get(path).json()["results"] if r["preferred"])["id"]
        == key
    )
    assert len(calls) == 3
    monkeypatch.setattr(
        workers, "fingerprint_model", lambda model, config=None: "new revision"
    )
    assert wait(client, submit(client, clip))["results"]["kasper"] != key
    assert len(calls) == 4


def test_concurrent_import_and_metadata(client, monkeypatch):
    calls = []

    def counted(*args):
        calls.append(args[0])
        return predict(*args)

    monkeypatch.setattr(pipeline, "worker", counted)
    with ThreadPoolExecutor(2) as pool:
        a, b = pool.map(lambda name: upload(client, name), ["first.wav", "second.wav"])
    assert a == b
    assert a["full_recording"]
    # Different container bytes, identical PCM.
    buf = io.BytesIO()
    sf.write(buf, np.zeros(SR), SR, format="FLAC")
    c = upload(client, "other.flac", buf.getvalue())
    assert c["id"] != a["id"]
    jobs = [submit(client, clip) for clip in [a, c]]
    keys = [wait(client, job)["results"]["kasper"] for job in jobs]
    assert keys[0] == keys[1]
    assert calls == ["kasper"]
    for clip in [a, c]:
        assert client.get(f"/api/clips/{clip['id']}/midi/{keys[0]}").content.startswith(
            b"MThd"
        )
    assert upload(client, "renamed.wav") == a
    assert [r["id"] for r in client.get("/api/recents").json()] == [a["id"], c["id"]]


def test_legacy_recents(client, tmp_path, monkeypatch):
    monkeypatch.setattr(pipeline, "worker", predict)
    source = tmp_path / "fixture.wav"
    source.write_bytes(recording())
    for options in [{}, {"end": 0.5}, {"start": 0.2}, {"kind": "synthetic"}]:
        clip = core.prepare(source, **options)
        clip.pop("full_recording")
        core.save(tmp_path / "clips" / clip["id"] / "clip.json", clip)
        if not options:
            full = clip
    assert len(client.get("/api/clips").json()) == 4
    rows = client.get("/api/recents").json()
    assert [row["id"] for row in rows] == [full["id"]]
    assert rows[0]["results"] == {}
    state = wait(client, submit(client, full, {"transkun": {}}))
    assert state["status"] == "done"
    assert set(client.get("/api/recents").json()[0]["results"]) == {"transkun"}
    for i in range(12):
        item = dict(full, id=f"legacy{i}")
        folder = tmp_path / "clips" / item["id"]
        folder.mkdir()
        core.save(folder / "clip.json", item)
    assert len(client.get("/api/recents").json()) == 10


def test_renamed_after_restart(client, tmp_path, monkeypatch):
    monkeypatch.setattr(pipeline, "worker", predict)
    health = client.get("/api/health").json()
    assert health == {
        "service": "afterkey",
        "api_major": 1,
        "collection_id": health["collection_id"],
        "ready": True,
    }
    assert health["collection_id"] == (tmp_path / "collection_id").read_text().strip()
    clip = upload(client)
    key = wait(client, submit(client, clip))["results"]["kasper"]
    # Start a new interpreter with no in-memory jobs and no usable worker.
    code = """
import json, sys
from fastapi.testclient import TestClient
from lab import store, workers, pipeline, results, api, core

def unexpected(*args):
    calls.append(1)
    raise AssertionError("unexpected worker")

calls = []
pipeline.worker = unexpected
with TestClient(api.app) as client:
    clip = client.post("/api/clips", files={"file": ("renamed.wav", sys.stdin.buffer.read())}).json()
    job = client.post("/api/clips/" + clip["id"] + "/run", json={"configs":{"kasper":{}}}).json()["job"]
    print(json.dumps([client.get("/api/health").json(), clip["id"], client.get("/api/jobs/" + job).json(), calls]))
"""
    other, ident, hit, calls = json.loads(
        subprocess.check_output(
            [sys.executable, "-c", code],
            env=dict(os.environ, PIANO_LAB_DATA=str(tmp_path)),
            input=recording(),
            timeout=20,
        )
    )
    assert other == health and ident == clip["id"]
    assert hit["status"] == "done" and hit["results"] == {"kasper": key}
    assert calls == []


@pytest.mark.skipif(os.getenv("AFTERKEY_MODELS") != "1", reason="opt-in local workers")
def test_actual_models(client):
    from lab.audio import crop, synth
    from lab.suite import fixture

    buf = io.BytesIO()
    sf.write(buf, synth(crop(fixture()[0], 43, 49), 6), SR, format="WAV")
    clip = upload(client, "repeats.wav", buf.getvalue())
    path = "/api/clips/" + clip["id"]
    job = submit(client, clip, {"kasper": {}, "transkun": {}})
    state = wait(client, job, timeout=300)
    assert state["status"] == "done", state
    assert set(state["results"]) == {"kasper", "transkun"}
    detail = client.get(path).json()
    recent = client.get("/api/recents").json()[0]
    for model, key in state["results"].items():
        result = next(r for r in detail["results"] if r["id"] == key)
        assert result["model"] == model and result["notes"] and result["version"]
        assert (
            result["config"]["checkpoint"]
            == core.models()[model]["defaults"]["checkpoint"]
        )
        assert recent["results"][model] == {
            "id": key,
            "note_count": len(result["notes"]),
            "audio_available": True,
            "current_default": True,
        }
        assert client.get(path + "/midi/" + key).content.startswith(b"MThd")
        assert client.get(path + "/audio/" + key).content.startswith(b"RIFF")
    print(json.dumps({"job": job, "state": state, "recent": recent}))


@pytest.mark.parametrize("broken", [True, False])
def test_damaged_midi_and_changed_refresh(client, tmp_path, monkeypatch, broken):
    monkeypatch.setattr(pipeline, "worker", predict)
    clip = upload(client)
    key = wait(client, submit(client, clip))["results"]["kasper"]
    root = tmp_path / "clips" / clip["id"] / "results" / key
    original = (root / "notes.mid").read_bytes()
    audio = core.render_path(clip, key).read_bytes()
    (root / "notes.mid").write_bytes(original[:18])
    path = f"/api/clips/{clip['id']}"
    assert client.get(path + "/midi/" + key).content == original

    def changed(model, jobs, config, progress):
        stats = predict(model, jobs, config, progress)
        for _, folder in jobs:
            raw = core.load(folder / "raw.json")
            raw["notes"][0]["pitch"] += 2
            core.save(folder / "raw.json", raw)
        return stats

    monkeypatch.setattr(pipeline, "worker", changed)
    if broken:
        with monkeypatch.context() as patch:
            patch.setattr(results, "synth", lambda *args: 1 / 0)
            with pytest.raises(core.RenderError) as error:
                core.run([clip], "kasper", refresh=True)
            other = error.value.result_id
    else:
        [revision] = core.run([clip], "kasper", refresh=True)
        other = revision["id"]
    assert other != key
    assert client.get(path + "/midi/" + other).content != original
    assert client.get(path + "/midi/" + key).content == original
    assert client.get(path + "/audio/" + key).content == audio
    assert core.load(root / "result.json")["notes"][0]["pitch"] == 60
    assert wait(client, submit(client, clip))["results"]["kasper"] == other
