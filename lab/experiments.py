"""Reproducible benchmark reports and reference alignment."""

import platform
import subprocess
import sys
from datetime import UTC, datetime
from pathlib import Path

from . import store
from .audio import crop, from_midi, midi
from .locations import experiments
from .metrics import score
from .pipeline import run
from .samples import ROOT
from .store import digest, load, save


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


def experiment(clips, configs, refs=None, refresh=False, label="run"):
    if not label.replace("-", "").replace("_", "").isalnum():
        raise ValueError("Invalid label")
    root = (
        experiments(store.DATA)
        / "runs"
        / f"{datetime.now(UTC):%Y%m%dT%H%M%S%fZ}-{label}"
    )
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
                k: result.get(k)
                for k in (
                    "id",
                    "config",
                    "version",
                    "renderer",
                    "fingerprint",
                    "stages",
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
