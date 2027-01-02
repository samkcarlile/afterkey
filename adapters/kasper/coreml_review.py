"""Summarize full-take comparisons and create private A/B excerpts in .lab."""

import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from lab.audio import convert, crop, midi
from lab.metrics import match, score
from lab.store import load, save


def accuracy(reference, notes):
    ref = reference["notes"]
    metrics = score(ref, notes, reference["sections"])
    quiet = [i for i, n in enumerate(ref) if n["velocity"] <= 40]
    return {
        **{
            k: metrics[k]
            for k in ("missed", "phantom", "chords", "repeats", "offset_f1")
        },
        "quiet_missed": sum(i not in metrics["pairs"] for i in quiet),
        "quiet_total": len(quiet),
    }


def changes(a, b):
    pairs = match(a, b)
    deltas = {k: [] for k in ("start", "end", "velocity")}
    flags = []
    for i, j in pairs.items():
        for k, values in deltas.items():
            values.append(abs(a[i][k] - b[j][k]))
        if (
            deltas["start"][-1] >= 0.01
            or deltas["end"][-1] >= 0.01
            or deltas["velocity"][-1] >= 4
        ):
            anchor = "end" if deltas["end"][-1] >= 0.01 else "start"
            flags.append((min(a[i][anchor], b[j][anchor]), i, j))
    for i in set(range(len(a))) - pairs.keys():
        flags.append((a[i]["start"], i, None))
    for j in set(range(len(b))) - set(pairs.values()):
        flags.append((b[j]["start"], None, j))
    return {
        "matches": len(pairs),
        "jax_only": len(a) - len(pairs),
        "coreml_only": len(b) - len(pairs),
        "max_delta": {k: max(v, default=0) for k, v in deltas.items()},
        "velocity_changes": sum(v > 0 for v in deltas["velocity"]),
        "flags": sorted(flags, key=lambda f: f[0]),
    }


def review(run, cpu_only):
    lab = run.parent.parent
    out = lab / ("ensemble-cpu" if cpu_only else "ensemble") / run.name
    summary = {}
    for clip, meta in load(run / "report.json")["cases"].items():
        case = out / clip
        info = meta["clip"]
        baseline = load(run / clip / "kasper.json")
        candidate = load(case / "coreml.json")
        if candidate["baseline_id"] != baseline["id"]:
            raise ValueError("Mismatched comparison")
        tracks = {"jax": baseline["notes"], "coreml": candidate["notes"]}
        result = changes(*tracks.values())
        if (run / clip / "reference.json").exists():
            ref = load(run / clip / "reference.json")
            result["scores"] = {k: accuracy(ref, v) for k, v in tracks.items()}
        for name, notes in tracks.items():
            midi(notes, case / f"{name}.mid")
        for index, (t, i, j) in enumerate(result["flags"]):
            start = max(0, min(t - 2, info["duration"] - 5))
            end = min(start + 5, info["duration"])
            passage = case / f"listen-{index}"
            passage.mkdir(exist_ok=True)
            convert(
                lab / "clips" / clip / "input.wav", passage / "excerpt.wav", start, end
            )
            for name, notes in tracks.items():
                midi(crop(notes, start, end), passage / f"{name}.mid")
            save(
                passage / "change.json",
                {
                    "start": start,
                    "end": end,
                    "listen_at": t - start,
                    "jax": None if i is None else tracks["jax"][i],
                    "coreml": None if j is None else tracks["coreml"][j],
                },
            )
        summary[clip] = result
        print(
            info["name"] if info["kind"] == "synthetic" else "private",
            json.dumps(result),
        )
    save(out / "summary.json", summary)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("runs", type=Path, nargs="+")
    parser.add_argument("--cpu-only", action="store_true")
    args = parser.parse_args()
    for path in args.runs:
        review(path, args.cpu_only)
