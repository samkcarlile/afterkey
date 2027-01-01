"""One-to-one pitch/onset evaluation in clip-relative seconds."""

from collections import defaultdict

import numpy as np
from scipy.optimize import linear_sum_assignment


def match(ref, pred, tol=0.05):
    groups = defaultdict(lambda: [[], []])
    for side, events in enumerate([ref, pred]):
        for i, n in enumerate(events):
            groups[n["pitch"]][side].append(i)
    pairs = {}
    for a, b in groups.values():
        if not a or not b:
            continue
        d = abs(
            np.subtract.outer(
                [ref[i]["start"] for i in a], [pred[j]["start"] for j in b]
            )
        )
        valid = d <= tol + 1e-9
        rows, cols = linear_sum_assignment(np.where(valid, d, (1 + tol) * (1 + len(a))))
        pairs.update({a[i]: b[j] for i, j in zip(rows, cols) if valid[i, j]})
    return pairs


def counts(tp, actual, guessed):
    return {
        "hits": tp,
        "missed": actual - tp,
        "phantom": guessed - tp,
        "precision": tp / guessed if guessed else None,
        "recall": tp / actual if actual else None,
        "f1": 2 * tp / (actual + guessed) if actual + guessed else None,
    }


def score(ref, pred, sections=None):
    pairs = match(ref, pred)
    unused = set(range(len(pred))) - set(pairs.values())
    missed = sorted(set(range(len(ref))) - pairs.keys())

    def stats(p):
        return counts(len(p), len(ref), len(pred))

    onset = {str(ms): stats(match(ref, pred, ms / 1000)) for ms in [10, 25, 50, 100]}
    offsets = [abs(ref[i]["end"] - pred[j]["end"]) for i, j in pairs.items()]
    offset_hits = sum(
        int(err <= max(0.05, 0.2 * (ref[i]["end"] - ref[i]["start"])) + 1e-9)
        for i, err in zip(pairs, offsets)
    )
    octaves = []
    free = unused.copy()
    for i in missed:
        j = min(
            (j for j in free if abs(ref[i]["pitch"] - pred[j]["pitch"]) == 12),
            key=lambda j: abs(ref[i]["start"] - pred[j]["start"]),
            default=None,
        )
        if j is not None and abs(ref[i]["start"] - pred[j]["start"]) <= 0.050000001:
            octaves.append([i, j])
            free.remove(j)

    def breakdown(fn):
        bins = defaultdict(lambda: [0, 0, 0])
        for i, n in enumerate(ref):
            row = bins[fn(n)]
            row[0] += int(i in pairs)
            row[1] += 1
            row[2] += int(i in pairs)
        for j in unused:
            bins[fn(pred[j])][2] += 1
        return {key: counts(*v) for key, v in bins.items()}

    starts = np.sort([n["start"] for n in ref])
    ends = np.sort([n["end"] for n in ref])

    def density(n):
        t = n["start"] + 0.005
        k = starts.searchsorted(t, "right") - ends.searchsorted(t, "right")
        return "0-1" if k < 2 else "2-4" if k < 5 else "5+"

    groups = []
    last = {}
    repeated = []
    for i in sorted(range(len(ref)), key=lambda i: ref[i]["start"]):
        n = ref[i]
        t, p = n["start"], n["pitch"]
        if t - last.get(p, -10) <= 0.5:
            repeated.append(i)
        last[p] = t
        if not groups or t - groups[-1][0] > 0.035:
            groups.append((t, []))
        groups[-1][1].append(i)
    chords = [(t, g) for t, g in groups if len(g) >= 3]
    exact = sum(
        all(i in pairs for i in g)
        and not any(t - 0.05 <= pred[j]["start"] <= t + 0.085 for j in unused)
        for t, g in chords
    )

    def rate(h, n):
        return {"hits": h, "total": n, "rate": h / n if n else None}

    def section(n):
        return next(
            (k for k, (a, b) in sections.items() if a <= n["start"] < b), "outside"
        )

    return {
        **stats(pairs),
        "onsets_ms": onset,
        "offset_f1": counts(offset_hits, len(ref), len(pred))["f1"],
        "offset_mae_ms": 1000 * float(np.mean(offsets)) if offsets else None,
        "onset_mae_ms": 1000
        * float(
            np.mean([abs(ref[i]["start"] - pred[j]["start"]) for i, j in pairs.items()])
        )
        if pairs
        else None,
        "octave_errors": len(octaves),
        "octave_pairs": octaves,
        "extra_octave_ids": [
            j
            for j in sorted(free)
            if any(
                abs(ref[i]["pitch"] - pred[j]["pitch"]) == 12
                and abs(ref[i]["start"] - pred[j]["start"]) <= 0.050000001
                for i in pairs
            )
        ],
        "repeats": rate(sum(i in pairs for i in repeated), len(repeated)),
        "chords": rate(exact, len(chords)),
        "polyphony": breakdown(density),
        "pitch": breakdown(
            lambda n: (
                "bass" if n["pitch"] < 48 else "middle" if n["pitch"] < 73 else "treble"
            )
        ),
        "sections": breakdown(section) if sections else {},
        "pairs": pairs,
        "missed_ids": missed,
        "phantom_ids": sorted(unused),
    }
