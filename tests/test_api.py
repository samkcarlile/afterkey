import io
import time

import mido
import numpy as np
import soundfile as sf
from fastapi.testclient import TestClient

from lab import api, core
from lab.audio import SR, note


def test_collection(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "DATA", tmp_path)
    monkeypatch.setattr(api, "DATA", tmp_path)
    calls = []

    def stub(model, jobs, config, progress):
        calls.append(model)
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

    monkeypatch.setattr(core, "worker", stub)
    client = TestClient(api.app)
    assert (
        client.get("/api/clips", headers={"origin": "https://example.com"}).status_code
        == 403
    )
    buf = io.BytesIO()
    sf.write(buf, np.zeros(SR), SR, format="WAV")
    r = client.post("/api/clips", files={"file": ("test.wav", buf.getvalue())})
    assert r.status_code == 200
    ident = r.json()["id"]
    path = "/api/clips/" + ident
    assert client.get(path + "/audio/original").content[:4] == b"RIFF"
    assert client.get(path + "/audio/missing").status_code == 404

    def submit(config):
        job = client.post(path + "/run", json={"configs": {"kasper": config}}).json()[
            "job"
        ]
        for _ in range(100):
            state = client.get("/api/jobs/" + job).json()
            if state["status"] != "running":
                break
            time.sleep(0.05)
        assert state["status"] == "done", state
        return client.get(path).json()["results"][0]

    result = submit({})
    assert submit({})["cached"] and len(calls) == 1
    assert submit({"onset_threshold": 0.3})["id"] != result["id"] and len(calls) == 2
    assert client.get(path + "/audio/" + result["id"]).content[:4] == b"RIFF"
    body = client.get(path + "/midi/" + result["id"] + "?start=0.3&end=0.5").content
    assert mido.MidiFile(file=io.BytesIO(body)).length == 0.2
    items = [
        {
            "pitch": 60,
            "start": 0.2,
            "end": 0.3,
            "text": "test",
            "model": "kasper",
            "kind": "incorrect",
        }
    ]
    headers = {"If-Match": client.get(path).json()["annotation_revision"]}
    assert (
        client.put(path + "/annotations", json=items, headers=headers).status_code
        == 200
    )
    assert client.get(path).json()["annotations"] == items


def test_flag_conflicts_and_unreadable_annotations(tmp_path, monkeypatch):
    from concurrent.futures import ThreadPoolExecutor

    monkeypatch.setattr(core, "DATA", tmp_path)
    monkeypatch.setattr(api, "DATA", tmp_path)
    root = tmp_path / "clips" / "take"
    root.mkdir(parents=True)
    core.save(
        root / "clip.json",
        {"id": "take", "name": "take", "duration": 1, "kind": "real", "start": 0},
    )
    client = TestClient(api.app)
    path = "/api/clips/take"
    edit = path + "/annotations"
    initial = client.get(path).json()["annotation_revision"]
    assert client.put(edit, json=[]).status_code == 428

    def update(text):
        flag = {
            "pitch": 60,
            "start": 0,
            "end": 1,
            "text": text,
            "model": "kasper",
            "kind": "missing",
        }
        return client.put(edit, json=[flag], headers={"If-Match": initial})

    with ThreadPoolExecutor(2) as pool:
        responses = list(pool.map(update, ["first", "second"]))
    assert sorted(r.status_code for r in responses) == [200, 409]
    winner = next(r.json() for r in responses if r.is_success)
    assert winner["annotation_revision"] != initial
    detail = client.get(path).json()
    assert all(detail[k] == v for k, v in winner.items())

    for bad in ("{", "null", "[{}]"):
        (root / "annotations.json").write_text(bad)
        assert client.get(path).json()["annotation_revision"] is None
        assert update("third").status_code == 409
        assert (root / "annotations.json").read_text() == bad


def test_broken_items_are_isolated(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "DATA", tmp_path)
    monkeypatch.setattr(api, "DATA", tmp_path)
    client = TestClient(api.app)
    assert client.post("/api/clips", files={"file": ("bad", b"bad")}).status_code == 422
    buf = io.BytesIO()
    sf.write(buf, np.zeros(SR), SR, format="WAV")
    good = client.post("/api/clips", files={"file": ("good", buf.getvalue())}).json()
    root = tmp_path / "clips" / good["id"]
    core.save(root / "last_used.json", {})
    bad_result = root / "results" / "bad"
    bad_result.mkdir(parents=True)
    (bad_result / "result.json").write_text("{")
    for i, bad in enumerate(["{", "null", "{}", '{"id": "other"}']):
        folder = root.parent / f"bad{i}"
        folder.mkdir()
        (folder / "clip.json").write_text(bad)
        assert client.get(f"/api/clips/bad{i}").status_code == 409
    assert client.get("/api/clips").json() == [good]
    assert [r["id"] for r in client.get("/api/recents").json()] == [good["id"]]
    assert client.get("/api/clips/" + good["id"]).json()["results"] == []
