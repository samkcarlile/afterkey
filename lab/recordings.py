"""Content-addressed recording import and playback preparation."""

import json
import shutil
import subprocess
from pathlib import Path
from typing import Literal

import soundfile as sf
from pydantic import BaseModel, Field

from . import store
from .audio import SR, convert, match_level
from .store import atomic, digest, load, lock, save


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
    with lock("source-" + sha):
        return _prepare(path, sha, start, end, kind, name or path.name)


def _prepare(path, sha, start, end, kind, name):
    ident = digest(sha, float(start), float(end) if end is not None else None, kind, 1)[
        :20
    ]
    folder = store.DATA / "clips" / ident
    folder.mkdir(parents=True, exist_ok=True)
    src = store.DATA / "sources" / sha
    src.parent.mkdir(exist_ok=True)
    if not src.exists():
        with atomic(src) as tmp:
            shutil.copyfile(path, tmp)
    manifest = folder / "clip.json"
    audio = folder / "input.wav"
    original = folder / "original.wav"
    clip = read_manifest(folder) if manifest.exists() else None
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


class Clip(BaseModel, strict=True, allow_inf_nan=False):
    id: str
    kind: Literal["real", "synthetic"]
    name: str
    duration: float = Field(gt=0, lt=2**63)
    start: float = Field(ge=0)
    full_recording: bool = False


def read_manifest(root):
    try:
        data = load(root / "clip.json")
        clip = Clip.model_validate(data)
        if clip.id == root.name and clip.id.isalnum():
            json.dumps(data, allow_nan=False)
            return data
    except (OSError, ValueError):
        pass
    raise ValueError("Recording manifest unavailable")


def newest(folder, pattern):
    entries = []
    for path in folder.glob(pattern):
        try:
            entries.append((path.stat().st_mtime_ns, path.parent))
        except OSError:
            continue
    return sorted(entries, reverse=True)


def recordings():
    for modified, root in newest(store.DATA / "clips", "*/clip.json"):
        try:
            yield modified, read_manifest(root)
        except ValueError:
            continue
