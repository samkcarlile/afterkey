"""The public Python/CLI entry point and the HTTP queue share the same store."""

from concurrent.futures import ThreadPoolExecutor
from threading import Event

import numpy as np
import soundfile as sf

from lab import core, pipeline, store
from lab.audio import SR, note
from lab.jobs import JobQueue


def prediction(folder, config, pitch):
    core.save(
        folder / "raw.json",
        {
            "notes": [note(pitch, 0.1, 0.5)],
            "config": config,
            "version": "synthetic",
            "seconds": 1,
        },
    )


def test_cli_and_job_share_inference_without_rewriting_history(tmp_path, monkeypatch):
    monkeypatch.setattr(store, "DATA", tmp_path)
    source = tmp_path / "silence.wav"
    sf.write(source, np.zeros(SR), SR)
    clip = core.prepare(source, kind="synthetic")
    started, release = Event(), Event()
    calls = []

    def worker(model, jobs, config, progress):
        calls.append(model)
        started.set()
        assert release.wait(10)
        for _, folder in jobs:
            prediction(folder, config, 60)
        return {"peak_worker_rss_mb": 1}

    monkeypatch.setattr(pipeline, "worker", worker)
    queue = JobQueue()
    with ThreadPoolExecutor(max_workers=1) as pool:
        cli = pool.submit(core.run, [clip], "kasper")
        try:
            assert started.wait(10)
            job = queue.submit(clip, {"kasper": {}})
            assert queue.get(job)["status"] == "running"
        finally:
            release.set()
            queue.pool.shutdown(wait=True)
        [first] = cli.result(timeout=10)

    assert not first["cached"]
    assert queue.get(job)["status"] == "done"
    assert queue.get(job)["results"] == {"kasper": first["id"]}
    folder = tmp_path / "clips" / clip["id"] / "results" / first["id"]

    def snapshot():
        return [
            (path.read_bytes(), path.stat().st_mtime_ns)
            for path in (folder / "result.json", folder / "notes.mid")
        ]

    before = snapshot()
    [repeat] = core.run([clip], "kasper")
    assert repeat["cached"] and repeat["id"] == first["id"]
    assert calls == ["kasper"]
    assert snapshot() == before


def test_batch_reuses_each_clips_saved_version_for_identical_audio(
    tmp_path, monkeypatch
):
    monkeypatch.setattr(store, "DATA", tmp_path)
    source = tmp_path / "silence.wav"
    sf.write(source, np.zeros(SR), SR)
    clips = [core.prepare(source, kind="synthetic", end=end) for end in (None, 1)]
    assert clips[0]["id"] != clips[1]["id"]
    assert len({core.inference_key(clip, "kasper") for clip in clips}) == 1

    pitches = iter([60, 72])

    def worker(model, jobs, config, progress):
        for _, folder in jobs:
            prediction(folder, config, next(pitches))
        return {"peak_worker_rss_mb": 1}

    monkeypatch.setattr(pipeline, "worker", worker)
    for clip in clips:
        core.run([clip], "kasper", refresh=True)

    before = [core.history(clip) for clip in clips]
    for batch, expected in [(clips, [60, 72]), (clips[::-1], [72, 60])]:
        results = core.run(batch, "kasper")
        assert all(result["cached"] for result in results)
        assert [r["notes"][0]["pitch"] for r in results] == expected
        assert [core.history(clip) for clip in clips] == before


def test_worker_reservation_released_after_invalid_output(tmp_path, monkeypatch):
    monkeypatch.setattr(store, "DATA", tmp_path)
    source = tmp_path / "silence.wav"
    sf.write(source, np.zeros(SR), SR)
    clip = core.prepare(source, kind="synthetic")
    attempts = []

    def worker(model, jobs, config, progress):
        attempts.append(model)
        for _, folder in jobs:
            prediction(folder, config, 300 if len(attempts) == 1 else 64)
        return {}

    monkeypatch.setattr(pipeline, "worker", worker)
    queue = JobQueue()
    try:
        for expected in ["error", "done"]:
            job = queue.submit(clip, {"kasper": {}})
            queue.pool.submit(lambda: None).result(timeout=10)
            assert queue.get(job)["status"] == expected
            assert not queue.active and not queue.pending
        assert attempts == ["kasper", "kasper"]
    finally:
        queue.pool.shutdown()
