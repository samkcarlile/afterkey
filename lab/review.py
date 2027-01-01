"""Summaries, reproducible failure windows and exploratory reconciliation."""

from collections import defaultdict

from .metrics import counts, match, score
from .store import load


def summarize(root, combine=False):
    rows = defaultdict(list)
    for ident, case in load(root / "report.json")["cases"].items():
        for name, result in case["models"].items():
            rows[name].append(result["metrics"])
        if combine:
            ref, a, b = [
                load(root / ident / f"{k}.json")["notes"]
                for k in ("reference", "kasper", "transkun")
            ]
            pairs = match(a, b)
            used = set(pairs.values())
            rows["union"].append(
                score(ref, a + [n for j, n in enumerate(b) if j not in used])
            )
            rows["intersection"].append(score(ref, [a[i] for i in pairs]))

    def micro(items):
        total = sum(v["hits"] + v["missed"] for v in items)
        predicted = sum(v["hits"] + v["phantom"] for v in items)
        return counts(sum(v["hits"] for v in items), total, predicted)

    return {
        name: {
            **micro(items),
            "octave_errors": sum(v["octave_errors"] for v in items),
            "onsets": {
                ms: micro([v["onsets_ms"][ms] for v in items])["f1"]
                for ms in items[0]["onsets_ms"]
            },
            "chords": [sum(v["chords"][k] for v in items) for k in ("hits", "total")],
            "repeats": [sum(v["repeats"][k] for v in items) for k in ("hits", "total")],
            "sections": {
                key: micro([v["sections"][key] for v in items])
                for key in items[0]["sections"]
            },
        }
        for name, items in rows.items()
    }


def failures(root):
    windows = defaultdict(list)
    for ident, case in load(root / "report.json")["cases"].items():
        ref = load(root / ident / "reference.json")["notes"]
        for name, result in case["models"].items():
            pred = load(root / ident / f"{name}.json")["notes"]
            for kind, notes in [("missed", ref), ("phantom", pred)]:
                for i in result["metrics"][kind + "_ids"]:
                    n = notes[i]
                    start = int(n["start"] // 5) * 5
                    windows[(ident, case["clip"]["name"], start)].append(
                        dict(model=name, error=kind, **n)
                    )
    for (ident, condition, start), errors in sorted(
        windows.items(), key=lambda x: -len(x[1])
    ):
        yield {
            "case": str(root / ident),
            "condition": condition,
            "start": start,
            "end": start + 5,
            "errors": errors,
        }


def disagreements(a, b, duration):
    """Reference-free five-second listening windows ordered by unmatched attacks."""
    pairs = match(a, b)
    used = set(pairs.values())
    unique = {
        "kasper": [n for i, n in enumerate(a) if i not in pairs],
        "transkun": [n for j, n in enumerate(b) if j not in used],
    }
    windows = defaultdict(list)
    for model, events in unique.items():
        for note in events:
            start = int(note["start"] // 5) * 5
            windows[start].append({"only": model, **note})
    return {
        "shared": len(pairs),
        "kasper_only": len(unique["kasper"]),
        "transkun_only": len(unique["transkun"]),
        "agreement": 2 * len(pairs) / (len(a) + len(b)) if a or b else None,
        "windows": [
            {
                "start": s,
                "end": min(duration, s + 5),
                "count": len(events),
                "events": sorted(events, key=lambda n: n["start"]),
            }
            for s, events in sorted(
                windows.items(), key=lambda pair: (-len(pair[1]), pair[0])
            )
        ],
    }
