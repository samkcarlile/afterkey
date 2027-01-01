"""Saved versions, canonical MIDI, listening renders and selection."""

import json
import math
import tempfile
import time
from functools import lru_cache
from pathlib import Path

import soundfile as sf

from . import store
from .audio import SR, midi, synth
from .locations import cache_root
from .samples import ROOT
from .store import atomic, digest, load, lock, save
from .workers import WorkerError, inference_key


class RenderError(RuntimeError):
    """The result and MIDI are published, but the listening copy failed."""


def _renderer():
    samples = load(ROOT / "lab/samples.json")
    bank = {k: v for k, v in samples.items() if k.startswith("salamander/")}
    return digest(ROOT / "lab/audio.py", bank)


def _destination(clip, key):
    return store.DATA / "clips" / clip["id"] / "results" / key


def read_predictions(path):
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
            type(n["start"]) in (int, float)
            and type(n["end"]) in (int, float)
            and 0 <= n["start"] < n["end"]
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


def published(clip, key):
    result = read_predictions(_destination(clip, key) / "result.json")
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
            result = published(clip, selected)
            if result and result.get("inference_key") == key:
                return selected
    except (OSError, ValueError):
        pass
    return key


def midi_result(clip, key):
    result = published(clip, key)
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
    path = cache_root(store.DATA) / "renders" / clip["id"] / key / "piano.wav"
    if writing:
        path.parent.mkdir(parents=True, exist_ok=True)
    elif not path.is_file() and not (result or published(clip, key) or {}).get(
        "cached_render"
    ):
        return _destination(clip, key) / "piano.wav"
    return path


def rendered(clip, key, result):
    if not result:
        return False
    renderer = _renderer()
    # Same audio code and sample bank as the pre-stage-fingerprint release.
    # Preserve its existing listening copies without accepting later bank changes.
    if result.get("renderer") != renderer and not (
        renderer == "bf2318f80759221d39127f10c40a757f7a3e6ea9b5cbaa20c470f701e21a6b75"
        and result.get("renderer")
        == "ba5fa3bfeed6c2c84745790801264fffbf3910eb9abd95e7157dcb69b54669a0"
    ):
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
    for model in ("kasper", "transkun"):
        try:
            keys[model] = current_key(clip, inference_key(clip, model))
        except (OSError, ValueError, WorkerError):
            continue  # An unavailable model/input never hides history.
    return keys


def _stamp(path):
    info = path.stat()
    return info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns


@lru_cache(maxsize=4096)
def _summary(path, manifest_stamp, midi_stamp):
    # Retain only small metadata. Replacements, edits and deletions invalidate
    # the entry, and listening availability is checked separately on each read.
    key = path.parent.name
    clip = {"id": path.parents[2].name}
    result = midi_result(clip, key)
    if result:
        return {
            k: result[k]
            for k in (
                "model",
                "id",
                "requested",
                "renderer",
                "created_ns",
                "cached_render",
            )
            if k in result
        } | {"note_count": len(result["notes"])}


def history(clip, *, summaries=False):
    """Newest first. Creation order is independent of cache hits and repairs."""
    folder = store.DATA / "clips" / clip["id"] / "results"
    keys = default_keys(clip)
    versions = []
    for path in folder.glob("*/result.json"):
        key = path.parent.name
        if not key.isalnum():
            continue
        try:
            stamp = _stamp(path)
            if summaries:
                try:
                    midi_stamp = _stamp(path.with_name("notes.mid"))
                except FileNotFoundError:
                    midi_result(clip, key)
                    midi_stamp = _stamp(path.with_name("notes.mid"))
                result = _summary(path, stamp, midi_stamp)
            else:
                result = midi_result(clip, key)
        except OSError:
            continue
        if result:
            versions.append(
                result
                | {
                    "created_ns": result.get("created_ns", stamp[2]),
                    "current_default": keys.get(result["model"]) == key,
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
    if summaries:
        versions = [r for r in versions if r["preferred"]]
    for version in versions:
        version["audio_available"] = rendered(clip, version["id"], version)
    return versions


def repair_render(clip, key):
    with lock("worker"):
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


def publish(clip, result, refresh):
    base = key = result["id"]
    previous = published(clip, key)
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
        error.cached = result["cached"]
        raise error from failure
