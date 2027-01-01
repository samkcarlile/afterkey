"""Bounded native submissions use the same jobs and cache as web requests."""

from threading import Event

import numpy as np
import pytest
import soundfile as sf
from fastapi.testclient import TestClient

from lab import api, pipeline, results, store
from lab.audio import SR, note
from lab.jobs import JobQueue


@pytest.fixture
def batch(tmp_path, monkeypatch):
    monkeypatch.setattr(store, "DATA", tmp_path)
    monkeypatch.setattr(results, "synth", lambda *args: np.zeros(SR))
    queue = JobQueue()
    monkeypatch.setattr(api, "jobs", queue)
    for i, ident in enumerate("abc"):
        root = tmp_path / "clips" / ident
        root.mkdir(parents=True)
        sf.write(root / "input.wav", np.full(SR, i * 0.01), SR)
        store.save(
            root / "clip.json",
            {
                "id": ident,
                "name": ident,
                "kind": "real",
                "start": 0,
                "duration": 1,
                "full_recording": True,
            },
        )
    with queue.pool, TestClient(api.app) as client:
        yield client, queue


def submit(client, ids):
    return (
        client.post("/api/kasper-batch", json={"clips": list(ids)})
        .raise_for_status()
        .json()["jobs"]
    )


def finish(queue, tickets):
    queue.pool.submit(lambda: None).result(timeout=10)
    assert not queue.active and not queue.pending
    return [queue.get(ticket) for ticket in tickets]


def predict(work):
    for audio, folder in work:
        store.save(
            folder / "raw.json",
            {
                "notes": [note(ord(audio.parent.name), 0.1, 0.5)],
                "version": "fake",
                "config": {},
                "seconds": 1,
            },
        )
    return {}


def test_order_mixed_hits_and_active_tickets(batch, monkeypatch):
    client, queue = batch
    calls = []
    entered, release = Event(), Event()

    def worker(model, work, config, progress):
        calls.append([audio.parent.name for audio, _ in work])
        if len(work) == 2:
            entered.set()
            assert release.wait(10)
        return predict(work)

    monkeypatch.setattr(pipeline, "worker", worker)
    finish(queue, submit(client, "b"))
    try:
        tickets = submit(client, "abc")
        assert entered.wait(5)
        assert queue.get(tickets[1])["status"] == "done"
        assert submit(client, "aca") == [tickets[0], tickets[2], tickets[0]]
        shared = client.post("/api/clips/c/run", json={"configs": {"kasper": {}}})
        assert shared.json()["job"] == tickets[2]
    finally:
        release.set()
    states = finish(queue, tickets)
    assert calls == [["b"], ["a", "c"]]
    assert [state["cached"]["kasper"] for state in states] == [False, True, False]
    for ident, state in zip("abc", states, strict=True):
        key = state["results"]["kasper"]
        assert results.published({"id": ident}, key)["notes"][0]["pitch"] == ord(ident)


def test_no_partial_submission_and_bounded_duration(batch, monkeypatch):
    client, queue = batch
    calls = []

    def worker(model, work, config, progress):
        calls.append(len(work))
        return predict(work)

    monkeypatch.setattr(pipeline, "worker", worker)
    for ids, code in [("", 422), ("abca", 422), ("az", 404)]:
        assert (
            client.post("/api/kasper-batch", json={"clips": list(ids)}).status_code
            == code
        )
    missing = store.DATA / "clips/c/input.wav"
    missing.unlink()
    assert (
        client.post("/api/kasper-batch", json={"clips": ["a", "c"]}).status_code == 409
    )
    assert not queue.jobs and not queue.pending
    manifest = store.DATA / "clips/b/clip.json"
    store.save(manifest, store.load(manifest) | {"duration": 60})
    finish(queue, submit(client, "ab"))
    assert calls == [1, 1]


def test_worker_failure_isolated_and_retryable(batch, monkeypatch):
    client, queue = batch
    broken = True

    def worker(model, work, config, progress):
        if broken and any(audio.parent.name == "b" for audio, _ in work):
            raise RuntimeError("private failure")
        return predict(work)

    monkeypatch.setattr(pipeline, "worker", worker)
    states = finish(queue, submit(client, "abc"))
    assert [state["status"] for state in states] == ["done", "error", "done"]
    assert "private" not in states[1]["message"]
    broken = False
    assert finish(queue, submit(client, "b"))[0]["status"] == "done"


def test_render_failure_keeps_midi_and_cache_evidence(batch, monkeypatch):
    client, queue = batch
    monkeypatch.setattr(pipeline, "worker", lambda model, work, *args: predict(work))

    def synth(notes, duration):
        if notes[0]["pitch"] == ord("b"):
            raise RuntimeError("private failure")
        return np.zeros(SR)

    monkeypatch.setattr(results, "synth", synth)
    for hit in (False, True):
        states = finish(queue, submit(client, "abc"))
        assert [state["status"] for state in states] == ["done", "error", "done"]
        assert all(state["cached"]["kasper"] == hit for state in states)
        key = states[1]["results"]["kasper"]
        assert client.get(f"/api/clips/b/midi/{key}").content.startswith(b"MThd")


def test_lost_input_during_fallback_does_not_fail_same_audio(batch, monkeypatch):
    client, queue = batch
    original = store.DATA / "clips/a/input.wav"
    copy = store.DATA / "clips/b/input.wav"
    copy.write_bytes(original.read_bytes())
    calls = []

    def worker(model, work, config, progress):
        calls.append([audio.parent.name for audio, _ in work])
        if len(calls) == 1:
            original.unlink()
            raise FileNotFoundError
        return predict(work)

    monkeypatch.setattr(pipeline, "worker", worker)
    states = finish(queue, submit(client, "ab"))
    assert calls == [["a"], ["b"]]
    assert [state["status"] for state in states] == ["error", "done"]
