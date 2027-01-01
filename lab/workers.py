"""Adapter discovery, inference identity and subprocess lifecycle."""

import hashlib
import json
import os
import platform
import subprocess
import sys
import time
from functools import lru_cache
from pathlib import Path

import psutil

from . import store
from .locations import PACKAGED, cache_root
from .samples import ROOT
from .store import digest, load, save

MODELS = Path.home() / "Library/Application Support/Afterkey/Models"
SUPPORTED_MODELS = ("kasper",) if PACKAGED else ("kasper", "transkun")


def models():
    return {
        name: load(path)
        for name in SUPPORTED_MODELS
        if (path := ROOT / "adapters" / name / "options.json").is_file()
    }


class WorkerError(RuntimeError):
    """Safe to show to users. Subprocess details stay in the private cache."""


def verify_upstream(model):
    base = ROOT / "adapters" / model
    pin = load(base / "assets.json")["commit"]
    if PACKAGED:
        manifest = load(ROOT / "manifest.json")
        if (
            manifest["commit"] != pin
            or not manifest["files"]
            or any(
                _sha(ROOT / name) != expected
                for name, expected in manifest["files"].items()
            )
        ):
            raise WorkerError("Reinstall Afterkey to restore Kasper.")
        return
    try:

        def git(*args):
            return subprocess.check_output(
                ["git", "--no-optional-locks", "-C", str(base / "upstream"), *args],
                stderr=subprocess.DEVNULL,
                text=True,
            ).strip()

        if git("rev-parse", "HEAD") == pin and not git(
            "status", "--porcelain", "-uall"
        ):
            return
    except (OSError, subprocess.CalledProcessError):
        pass
    raise WorkerError(f"Check {model} upstream revision and local changes.")


def _sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def verify_weights(model, checkpoint=None, *, weights=None):
    base = ROOT / "adapters" / model
    assets = load(base / "assets.json")
    weights = weights or (MODELS if PACKAGED else base / "weights")
    try:
        if model == "kasper":
            root = weights / f"audio_to_midi_checkpoints_{assets['version']}_ensemble"
            files = {
                str(p.relative_to(weights)): _sha(p)
                for p in root.rglob("*")
                if p.is_file()
            }
            if digest(files) == assets["extracted"]:
                return
        else:
            name = checkpoint or load(base / "options.json")["defaults"]["checkpoint"]
            pin = assets["checkpoints"][name]
            if (
                _sha(weights / f"{name}.pt") == pin["weights"]
                and _sha(weights / f"{name}.conf") == pin["conf"]
            ):
                return
    except (OSError, KeyError):
        pass
    if PACKAGED:
        raise WorkerError("Check Kasper Setup in Settings.")
    raise WorkerError(f"Check {model} checkpoint files. Run the adapter setup.")


def stages(model, config=None):
    """Pinned inputs determine reuse. Verify actual assets before inference."""
    if model not in SUPPORTED_MODELS:
        raise ValueError("Unknown model")
    base = ROOT / "adapters" / model
    options = load(base / "options.json")
    defaults = options["defaults"]
    assets = load(base / "assets.json")
    checkpoint = (config or {}).get("checkpoint", defaults["checkpoint"])
    if not isinstance(checkpoint, str) or checkpoint not in options["checkpoints"]:
        raise ValueError("Invalid checkpoint")
    if model == "kasper":
        inference = digest(assets, base / "probabilities.py", base / "requirements.txt")
        decoder = digest(base / "worker.py", defaults)
        # v0.1 only relocated cache and checkpoint paths. Keep existing saved
        # versions current for this exact worker/defaults pair. Any subsequent
        # code or preset change still produces its own decoder key.
        if (
            decoder
            == "7b92cc18dd04030b611cbf85fac3d9124f71833eb72cfd2b54156368c81919ae"
        ):
            decoder = "f9275d76cb88888c37d92bb2013b867f5005a0c0187de4e30554acc0d465855f"
        return {
            "upstream": assets["commit"],
            "inference": inference,
            "decoder": decoder,
        }
    pin = assets["checkpoints"][checkpoint]
    return {
        "upstream": assets["commit"],
        "inference": digest(
            assets["commit"],
            pin["weights"],
            pin["conf"],
            base / "worker.py",
            base / "uv.lock",
            defaults,
        ),
    }


def fingerprint_model(model, config=None):
    try:
        return digest(stages(model, config))
    except (
        OSError,
        KeyError,
        TypeError,
        IndexError,
        AttributeError,
        json.JSONDecodeError,
    ) as exc:
        raise WorkerError(f"Check {model} adapter files. Run ./mac/doctor.") from exc


def worker(model, jobs, config, progress, *, weights=None):
    base = ROOT / "adapters" / model
    try:
        revisions = stages(model, config)
        verify_upstream(model)
        verify_weights(model, config.get("checkpoint"), weights=weights)
    except (OSError, KeyError, ValueError) as exc:
        raise WorkerError(f"Check {model} adapter files and configuration.") from exc
    command = [str(base / ".venv/bin/python"), str(base / "worker.py")]
    env = os.environ.copy()
    if PACKAGED:
        command = [sys.executable, "-IBS", str(ROOT / "runtime.py"), "worker"]
        env["AFTERKEY_CACHE"] = str(cache_root(store.DATA) / "kasper")
        env["AFTERKEY_MODEL_DIRECTORY"] = str(weights or MODELS)
    elif not os.access(base / ".venv/bin/python", os.X_OK):
        raise WorkerError(f"Missing {model} environment. Run the adapter setup.")
    request = jobs[0][1] / "request.json"
    save(
        request,
        {
            "config": config,
            "inference_revision": revisions["inference"],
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
            [*command, str(request)],
            cwd=ROOT,
            env=dict(
                env,
                KEYFRAME_PROBABILITIES=str(
                    (request.parent if weights else cache_root(store.DATA))
                    / "probabilities"
                ),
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
        if PACKAGED:
            raise WorkerError(
                "Kasper failed. Check Diagnostics and repair in Settings."
            )
        raise WorkerError(f"{model} failed. Check model settings and run ./mac/doctor.")
    return {
        "stages": revisions,
        "batch_wall_s": time.monotonic() - start,
        "batch_size": len(jobs),
        "peak_worker_rss_mb": peak / 1e6,
        "platform": platform.platform(),
    }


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
        model, audio_hash, config or {}, fingerprint or fingerprint_model(model, config)
    )
