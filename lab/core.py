"""Shared file-based experiment store. No network access."""

import hashlib
import json
import platform
import shutil
import subprocess
import sys
import time
import uuid
from datetime import UTC, datetime
from pathlib import Path

import psutil
import soundfile as sf

from .audio import SR, convert, crop, from_midi, match_level, midi, synth
from .metrics import score
from .samples import DATA, ROOT


def load(path):
    return json.loads(Path(path).read_text())


def save(path, obj):
    tmp = path.with_suffix("." + uuid.uuid4().hex)
    tmp.write_text(json.dumps(obj, indent=2, allow_nan=False))
    tmp.replace(path)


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
    ident = digest(sha, float(start), float(end) if end is not None else None, kind, 1)[
        :20
    ]
    folder = DATA / "clips" / ident
    folder.mkdir(parents=True, exist_ok=True)
    if (folder / "clip.json").exists() and (folder / "input.wav").exists():
        clip = load(folder / "clip.json")
        if clip.get("playback_lufs") != -24 or not (folder / "original.wav").exists():
            x, _ = sf.read(folder / "input.wav")
            sf.write(folder / "original.wav", match_level(x, -24), SR)
            clip["playback_lufs"] = -24
            save(folder / "clip.json", clip)
        return clip
    src = DATA / "sources" / sha
    src.parent.mkdir(exist_ok=True)
    if not src.exists():
        shutil.copyfile(path, src)
    meta = inspect(src)
    convert(src, folder / "input.wav", start, end)
    x, _ = sf.read(folder / "input.wav")
    sf.write(folder / "original.wav", match_level(x, -24), SR)
    meta["format"]["filename"] = name or path.name
    clip = {
        "id": ident,
        "name": name or path.name,
        "playback_lufs": -24,
        "kind": kind,
        "start": start,
        "duration": len(x) / SR,
        "source": sha,
        "metadata": meta,
    }
    save(folder / "clip.json", clip)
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


def run(clips, model, config=None, refresh=False, progress=print):
    if model not in models():
        raise ValueError("Unknown model")
    base = ROOT / "adapters" / model
    config = config or {}
    fingerprint = digest(
        *sorted(
            p
            for p in base.iterdir()
            if p.suffix in (".py", ".json", ".lock", ".txt", ".sh")
        )
    )
    jobs = {}
    outputs = []
    for clip in clips:
        audio = DATA / "clips" / clip["id"] / "input.wav"
        key = digest(model, digest(audio), config, fingerprint)
        folder = DATA / "cache" / key
        folder.mkdir(parents=True, exist_ok=True)
        if (
            refresh
            or not (folder / "profile.json").exists()
            or not (folder / "raw.json").exists()
        ):
            jobs[key] = (audio, folder)
        outputs.append((clip, key, folder))
    if jobs:
        progress(f"{model} · processing {len(jobs)} clip(s)")
        profile = worker(model, list(jobs.values()), config, progress)
        for _, folder in jobs.values():
            load(folder / "raw.json")
            save(folder / "profile.json", profile)
    results = []
    for clip, key, folder in outputs:
        raw = load(folder / "raw.json")
        notes = raw["notes"]
        if any(
            not (
                0 <= n["start"] < n["end"]
                and 21 <= n["pitch"] <= 108
                and 0 <= n["velocity"] <= 127
            )
            for n in notes
        ):
            raise ValueError(f"Invalid worker output {folder}")
        result = dict(
            id=key,
            model=model,
            clip=clip["id"],
            requested=config,
            fingerprint=fingerprint,
            cached=key not in jobs,
            **load(folder / "profile.json"),
            **raw,
        )
        progress(f"{model} · rendering {clip['name']}")
        dest = DATA / "clips" / clip["id"] / "results" / key
        dest.mkdir(exist_ok=True, parents=True)
        midi(notes, dest / "notes.mid")
        if (
            refresh
            or not (dest / "piano.wav").exists()
            or not (dest / "result.json").exists()
            or load(dest / "result.json").get("renderer")
            != digest(ROOT / "lab/audio.py", ROOT / "lab/samples.py")
        ):
            sf.write(dest / "piano.wav", synth(notes, clip["duration"]), SR)
        result["renderer"] = digest(ROOT / "lab/audio.py", ROOT / "lab/samples.py")
        save(dest / "result.json", result)
        results.append(result)
    return results


def experiment(clips, configs, refs=None, refresh=False, label="run"):
    if not label.replace("-", "").replace("_", "").isalnum():
        raise ValueError("Invalid label")
    root = DATA / "runs" / f"{datetime.now(UTC):%Y%m%dT%H%M%S%fZ}-{label}"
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
