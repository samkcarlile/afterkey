"""Adapter discovery, inference identity and subprocess lifecycle."""

import os
import platform
import subprocess
import time
from functools import lru_cache

import psutil

from . import store
from .locations import cache_root
from .samples import ROOT
from .store import digest, load, save


def models():
    return {
        p.parent.name: load(p) for p in sorted(ROOT.glob("adapters/*/options.json"))
    }


def worker(model, jobs, config, progress):
    base = ROOT / "adapters" / model
    request = jobs[0][1] / "request.json"
    save(
        request,
        {
            "config": config,
            "jobs": [
                {"audio": str(audio), "output": str(folder / "raw.json")}
                for audio, folder in jobs
            ],
        },
    )
    log = request.with_name("worker.log")
    start = time.monotonic()
    peak = 0
    with log.open("w") as f:
        proc = psutil.Popen(
            [str(base / ".venv/bin/python"), str(base / "worker.py"), str(request)],
            cwd=ROOT,
            env=dict(
                os.environ,
                KEYFRAME_PROBABILITIES=str(cache_root(store.DATA) / "probabilities"),
            ),
            stdout=f,
            stderr=subprocess.STDOUT,
        )
        while proc.poll() is None:
            try:
                peak = max(peak, proc.memory_info().rss)
            except psutil.NoSuchProcess:
                pass
            time.sleep(0.15)
    if proc.returncode:
        raise RuntimeError(f"{model} failed. See {log}\n" + log.read_text()[-1500:])
    return {
        "batch_wall_s": time.monotonic() - start,
        "batch_size": len(jobs),
        "peak_worker_rss_mb": peak / 1e6,
        "platform": platform.platform(),
    }


def fingerprint_model(model):
    if model not in models():
        raise ValueError("Unknown model")
    base = ROOT / "adapters" / model
    return digest(
        *sorted(
            p
            for p in base.iterdir()
            if p.suffix in (".py", ".json", ".lock", ".txt", ".sh")
        )
    )


@lru_cache(maxsize=128)
def _audio_digest(audio, device, inode, size, modified, changed):
    # Reuse canonical hashes across models and recent-list refreshes.
    return digest(audio)


def inference_key(clip, model, config=None, *, fingerprint=None):
    audio = store.DATA / "clips" / clip["id"] / "input.wav"
    stat = audio.stat()
    audio_hash = _audio_digest(
        audio,
        stat.st_dev,
        stat.st_ino,
        stat.st_size,
        stat.st_mtime_ns,
        stat.st_ctime_ns,
    )
    return digest(
        model, audio_hash, config or {}, fingerprint or fingerprint_model(model)
    )
