"""Shared file-based experiment store. No network access."""

import fcntl
import hashlib
import json
import math
import os
import platform
import shutil
import subprocess
import sys
import tempfile
import time
import uuid
from contextlib import contextmanager
from datetime import UTC, datetime
from functools import lru_cache
from pathlib import Path

import psutil
import soundfile as sf

from .audio import SR, convert, crop, from_midi, match_level, midi, synth
from .locations import cache_root, experiments, selected_store
from .metrics import score
from .samples import ROOT

# An isolated collection can still use the checkout's read-only instrument bank.
DATA = selected_store()


def load(path):
    return json.loads(Path(path).read_text())


@contextmanager
def atomic(path):
    suffix = ".tmp" if path.suffix == ".json" else path.suffix
    tmp = path.with_name(f".{uuid.uuid4().hex}{suffix}")
    try:
        yield tmp
        tmp.replace(path)
    finally:
        tmp.unlink(missing_ok=True)


def save(path, obj):
    with atomic(path) as tmp:
        tmp.write_text(json.dumps(obj, indent=2, allow_nan=False))


@contextmanager
def _lock(name):
    # Share reservations with CLI processes. Closing the file releases the lock.
    locks = DATA / ".locks"
    locks.mkdir(parents=True, exist_ok=True)
    with (locks / name).open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def digest(*parts):
    h = hashlib.sha256()
    for part in parts:
        if isinstance(part, Path):
            with part.open("rb") as f:
                h.update(hashlib.file_digest(f, "sha256").digest())
        else:
            h.update(json.dumps(part, sort_keys=True).encode())
    return h.hexdigest()


def models():
    return {
        p.parent.name: load(p) for p in sorted(ROOT.glob("adapters/*/options.json"))
    }


def inspect(path):
    return json.loads(
        subprocess.check_output(
            [
                "ffprobe",
                "-protocol_whitelist",
                "file",
                "-v",
                "error",
                "-of",
                "json",
                "-show_format",
                "-show_streams",
                str(path),
            ]
        )
    )


def prepare(path, start=0, end=None, kind="real", name=None):
    path = Path(path)
    sha = digest(path)
    with _lock("source-" + sha):
        return _prepare(path, sha, start, end, kind, name or path.name)


def _prepare(path, sha, start, end, kind, name):
    ident = digest(sha, float(start), float(end) if end is not None else None, kind, 1)[
        :20
    ]
    folder = DATA / "clips" / ident
    folder.mkdir(parents=True, exist_ok=True)
    src = DATA / "sources" / sha
    src.parent.mkdir(exist_ok=True)
    if not src.exists():
        with atomic(src) as tmp:
            shutil.copyfile(path, tmp)
    manifest = folder / "clip.json"
    audio = folder / "input.wav"
    original = folder / "original.wav"
    clip = load(manifest) if manifest.exists() else None
    if manifest.exists() and (not isinstance(clip, dict) or clip.get("id") != ident):
        raise ValueError("Recording identity mismatch")
    if clip and audio.exists():
        if clip.get("playback_lufs") != -24 or not original.exists():
            x, _ = sf.read(audio)
            with atomic(original) as tmp:
                sf.write(tmp, match_level(x, -24), SR)
            clip["playback_lufs"] = -24
            save(manifest, clip)
        return clip
    if clip:
        name = clip["name"]
    meta = inspect(src)
    with atomic(audio) as tmp:
        convert(src, tmp, start, end)
    x, _ = sf.read(audio)
    with atomic(original) as tmp:
        sf.write(tmp, match_level(x, -24), SR)
    meta["format"]["filename"] = name
    clip = {
        "id": ident,
        "name": name,
        "full_recording": kind == "real" and start == 0 and end is None,
        "playback_lufs": -24,
        "kind": kind,
        "start": start,
        "duration": len(x) / SR,
        "source": sha,
        "metadata": meta,
    }
    save(manifest, clip)
    return clip


def truth(path, clip):
    path = Path(path)
    ref = load(path) if path.suffix.lower() == ".json" else {"notes": from_midi(path)}
    a = clip["start"]
    return {
        "notes": crop(ref["notes"], a, a + clip["duration"]),
        "sections": {
            k: [s - a, e - a] for k, (s, e) in ref.get("sections", {}).items()
        },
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
                KEYFRAME_PROBABILITIES=str(cache_root(DATA) / "probabilities"),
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


class RenderError(RuntimeError):
    """The result and MIDI are published, but the listening copy failed."""


def _fingerprint(model):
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
    audio = DATA / "clips" / clip["id"] / "input.wav"
    stat = audio.stat()
    audio_hash = _audio_digest(
        audio,
        stat.st_dev,
        stat.st_ino,
        stat.st_size,
        stat.st_mtime_ns,
        stat.st_ctime_ns,
    )
    return digest(model, audio_hash, config or {}, fingerprint or _fingerprint(model))


def _renderer():
    return digest(ROOT / "lab/audio.py", ROOT / "lab/samples.py")


def _destination(clip, key):
    return DATA / "clips" / clip["id"] / "results" / key


def _predictions(path):
    try:
        raw = load(path)
        json.dumps(raw, allow_nan=False)
        if (
            not isinstance(raw.get("created_ns", 0), int)
            or not isinstance(raw.get("requested", {}), dict)
            or not isinstance(raw.get("config", {}), dict)
            or not isinstance(raw.get("version", ""), str)
            or not isinstance(raw.get("seconds", 0), (int, float))
        ):
            return None
        if isinstance(raw["notes"], list) and all(
            0 <= n["start"] < n["end"]
            and math.isfinite(n["end"])
            and type(n["pitch"]) is int
            and type(n["velocity"]) is int
            and 21 <= n["pitch"] <= 108
            and 0 <= n["velocity"] <= 127
            for n in raw["notes"]
        ):
            return raw
    except (OSError, ValueError, KeyError, TypeError, OverflowError, AttributeError):
        pass
    return None


def _published(clip, key):
    result = _predictions(_destination(clip, key) / "result.json")
    if (
        result
        and result.get("model") in ("kasper", "transkun")
        and result.get("id") == key
        and result.get("clip") == clip["id"]
    ):
        return result
    return None


def current_key(clip, key):
    # Only a refresh with changed predictions needs an indirection.
    try:
        selected = load(_destination(clip, key) / "current.json")
        if isinstance(selected, str) and selected.isalnum():
            result = _published(clip, selected)
            if result and result.get("inference_key") == key:
                return selected
    except (OSError, ValueError):
        pass
    return key


def midi_result(clip, key):
    result = _published(clip, key)
    if not result:
        return None
    path = _destination(clip, key) / "notes.mid"
    try:
        if (
            result.get("midi_digest")
            and path.exists()
            and digest(path) == result["midi_digest"]
        ):
            return result
        # Legacy results have no checksum. Compare the complete canonical export.
        with tempfile.TemporaryDirectory(dir=path.parent) as folder:
            tmp = Path(folder) / "notes.mid"
            midi(result["notes"], tmp)
            if not path.exists() or path.read_bytes() != tmp.read_bytes():
                tmp.replace(path)
        return result
    except (OSError, ValueError, OverflowError):
        return None


def render_path(clip, key, result=None, *, writing=False):
    path = cache_root(DATA) / "renders" / clip["id"] / key / "piano.wav"
    if writing:
        path.parent.mkdir(parents=True, exist_ok=True)
    elif not path.is_file() and not (result or _published(clip, key) or {}).get(
        "cached_render"
    ):
        return _destination(clip, key) / "piano.wav"
    return path


def rendered(clip, key, result):
    if not result or result.get("renderer") != _renderer():
        return False
    try:
        info = sf.info(render_path(clip, key, result))
        return info.samplerate == SR and info.frames == round(SR * clip["duration"])
    except (OSError, sf.SoundFileError):
        return False


def ready_result(clip, key):
    result = midi_result(clip, key)
    return result if rendered(clip, key, result) else None


def default_keys(clip):
    keys = {}
    for model in models():
        try:
            keys[model] = current_key(clip, inference_key(clip, model))
        except OSError:
            continue  # An unavailable model/input never hides history.
    return keys


def history(clip):
    """Newest first. Creation order is independent of cache hits and repairs."""
    folder = DATA / "clips" / clip["id"] / "results"
    keys = default_keys(clip)
    versions = []
    for path in folder.glob("*/result.json"):
        key = path.parent.name
        if not key.isalnum():
            continue
        try:
            modified = path.stat().st_mtime_ns
        except OSError:
            continue
        if result := midi_result(clip, key):
            versions.append(
                result
                | {
                    "created_ns": result.get("created_ns", modified),
                    "current_default": keys.get(result["model"]) == key,
                    "audio_available": rendered(clip, key, result),
                    "preferred": False,
                }
            )
    versions.sort(key=lambda r: (r["created_ns"], r["id"]), reverse=True)
    for model in {r["model"] for r in versions}:
        preferred = max(
            (r for r in versions if r["model"] == model),
            key=lambda r: (r["current_default"], not r.get("requested")),
        )
        preferred["preferred"] = True
    return versions


def repair_render(clip, key):
    with _lock("worker"):
        result = midi_result(clip, key)
        if result and not rendered(clip, key, result):
            _render(clip, result)
        return result


def _render(clip, result):
    dest = _destination(clip, result["id"])
    with atomic(render_path(clip, result["id"], writing=True)) as tmp:
        sf.write(tmp, synth(result["notes"], clip["duration"]), SR)
    result["renderer"] = _renderer()
    result["cached_render"] = True
    manifest = dest / "result.json"
    if manifest.exists() and "created_ns" not in result:
        result["created_ns"] = manifest.stat().st_mtime_ns
    save(manifest, result)


def _cached(clip, key):
    if saved := _published(clip, current_key(clip, key)):
        return saved
    folder = cache_root(DATA) / key
    try:
        profile = load(folder / "profile.json")
        raw = _predictions(folder / "raw.json")
        if isinstance(profile, dict) and raw:
            return profile | raw
    except (FileNotFoundError, ValueError):
        pass
    return None


def _publish(clip, result, refresh):
    base = key = result["id"]
    previous = _published(clip, key)
    if previous and previous["notes"] != result["notes"]:
        key = result["id"] = digest(base, result["notes"])
    result["inference_key"] = base
    dest = _destination(clip, key)
    dest.mkdir(exist_ok=True, parents=True)
    previous = midi_result(clip, key)
    if previous:
        # Preserve the saved document and its provenance, including on CLI hits.
        document = previous
    else:
        with atomic(dest / "notes.mid") as tmp:
            midi(result["notes"], tmp)
        result["midi_digest"] = digest(dest / "notes.mid")
        result["created_ns"] = time.time_ns()
        document = result
    failure = None
    if refresh or not rendered(clip, key, previous):
        try:
            _render(clip, document)
        except Exception as exc:  # noqa: BLE001 - publish MIDI before propagating render failure
            failure = exc
            if not previous:
                save(dest / "result.json", result | {"renderer": None})
    result["renderer"] = document.get("renderer")
    pointer = _destination(clip, base) / "current.json"
    if key != base or pointer.exists():
        save(pointer, key)
    if failure is not None:
        error = RenderError("Audio rendering failed. MIDI is available.")
        error.result_id = key
        raise error from failure


def run(clips, model, config=None, refresh=False, progress=print):
    with _lock("worker"):
        return _run(clips, model, config or {}, refresh, progress)


def _run(clips, model, config, refresh, progress):
    fingerprint = _fingerprint(model)
    jobs = {}
    outputs = []
    predictions = {}
    for clip in clips:
        key = inference_key(clip, model, config, fingerprint=fingerprint)
        outputs.append((clip, key))
        if key in predictions:
            continue
        if not refresh and (cached := _cached(clip, key)):
            predictions[key] = cached
            jobs.pop(key, None)
        else:
            audio = DATA / "clips" / clip["id"] / "input.wav"
            pending = cache_root(DATA) / key / "pending"
            pending.mkdir(parents=True, exist_ok=True)
            (pending / "raw.json").unlink(missing_ok=True)
            jobs[key] = (audio, pending)
    if jobs:
        progress(f"{model} · processing {len(jobs)} clip(s)")
        profile = worker(model, list(jobs.values()), config, progress)
        for key, (_, pending) in jobs.items():
            path = pending / "raw.json"
            raw = _predictions(path)
            if not raw:
                raise ValueError(f"Invalid worker output {pending}")
            predictions[key] = profile | raw
            path.replace(pending.parent / "raw.json")
            save(pending.parent / "profile.json", profile)
    results = []
    for clip, key in outputs:
        result = dict(
            predictions[key],
            id=key,
            model=model,
            clip=clip["id"],
            requested=config,
            fingerprint=fingerprint,
            cached=key not in jobs,
        )
        progress(f"{model} · rendering {clip['name']}")
        _publish(clip, result, refresh)
        results.append(result)
    return results


def experiment(clips, configs, refs=None, refresh=False, label="run"):
    if not label.replace("-", "").replace("_", "").isalnum():
        raise ValueError("Invalid label")
    root = experiments(DATA) / "runs" / f"{datetime.now(UTC):%Y%m%dT%H%M%S%fZ}-{label}"
    root.mkdir(parents=True)
    report = {
        "label": label,
        "ffmpeg": subprocess.check_output(
            ["ffmpeg", "-version"], text=True
        ).splitlines()[0],
        "python": sys.version,
        "platform": platform.platform(),
        "command": sys.argv,
        "configs": configs,
        "code": digest(*sorted((ROOT / "lab").glob("*.py")), ROOT / "uv.lock"),
        "cases": {},
    }
    for clip in clips:
        case = root / clip["id"]
        case.mkdir()
        ref = (refs or {}).get(clip["id"])
        if ref is not None:
            save(case / "reference.json", ref)
        report["cases"][clip["id"]] = {
            "clip": clip,
            "reference": digest(ref),
            "models": {},
        }
    for model, config in configs.items():
        for result in run(clips, model, config, refresh):
            ident = result["clip"]
            case = root / ident
            save(case / f"{model}.json", result)
            midi(result["notes"], case / f"{model}.mid")
            ref = (refs or {}).get(ident)
            entry = {
                k: result[k]
                for k in (
                    "id",
                    "config",
                    "version",
                    "renderer",
                    "fingerprint",
                    "seconds",
                    "cached",
                    "peak_worker_rss_mb",
                    "batch_wall_s",
                    "batch_size",
                )
            }
            if ref is not None:
                entry["metrics"] = score(ref["notes"], result["notes"], ref["sections"])
            report["cases"][ident]["models"][model] = entry
            print(
                ident,
                model,
                len(result["notes"]),
                entry.get("metrics", {}).get("f1"),
                flush=True,
            )
            save(root / "report.json", report)
    print(root)
    return root
