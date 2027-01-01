"""Rebuild Recent ordering from disk, reusing only unchanged metadata."""

import math
import os
from functools import lru_cache
from heapq import nlargest
from pathlib import Path

from . import store
from .recordings import read_manifest


def full_recording(clip):
    if "full_recording" in clip:
        return clip["full_recording"]
    try:
        duration = float(clip["metadata"]["format"]["duration"])
    except (KeyError, TypeError, ValueError, OverflowError):
        return False
    # Allow for encoder delay and container duration rounding on older imports.
    return clip["start"] == 0 and abs(clip["duration"] - duration) <= 0.05


def _stamp(path):
    info = os.stat(path)
    return info.st_mtime_ns, info.st_ctime_ns, info.st_dev, info.st_ino, info.st_size


@lru_cache(maxsize=4096)
def _manifest(root, stamp):
    clip = read_manifest(Path(root))
    if clip["kind"] == "real" and full_recording(clip):
        # Avoid retaining ffprobe metadata for the entire collection.
        return {key: clip[key] for key in ("id", "name", "duration")}


@lru_cache(maxsize=4096)
def _last_used(path, stamp):
    last = float(store.load(path))
    if not math.isfinite(last):
        raise ValueError
    return last


def _candidates():
    # Check both files even on a warm refresh. CLI imports and atomic rewrites
    # inside existing clip directories need not change the parent timestamp.
    try:
        entries = os.scandir(store.DATA / "clips")
    except OSError:
        return
    with entries:
        for entry in entries:
            try:
                stamp = _stamp(entry.path + "/clip.json")
                clip = _manifest(entry.path, stamp)
            except (OSError, ValueError):
                continue
            if clip is None:
                continue
            path = entry.path + "/last_used.json"
            try:
                last = _last_used(path, _stamp(path))
            except (OSError, ValueError, TypeError, OverflowError):
                last = stamp[0] / 1e9
            # Preserve recordings() tie breaks by manifest time then path.
            yield last, stamp[0], entry.name, clip


def recent_recordings():
    for last, _, _, clip in nlargest(10, _candidates()):
        yield last, clip
