import argparse
import json
from pathlib import Path

from .audio import convert, crop, midi
from .core import DATA, experiment, inspect, load, models, prepare, truth
from .locations import SUPPORT, experiments, migrate
from .plot import visualize
from .recordings import read_manifest, recordings
from .review import disagreements, failures, summarize
from .suite import ensure_suite, generate
from .workers import WorkerError


def compare(a, b):
    left, right = [load(path / "report.json")["cases"] for path in [a, b]]
    if left.keys() != right.keys():
        raise ValueError("Clip sets differ")
    if not any(left[k]["models"].keys() & right[k]["models"].keys() for k in left):
        raise ValueError("No models in common")
    for key, case in left.items():
        if case["reference"] != right[key]["reference"]:
            raise ValueError("References differ")
        for name, m in case["models"].items():
            other = right[key]["models"].get(name)
            if not other:
                continue
            if "metrics" not in m:
                from .metrics import score

                old, new = [
                    load(root / key / f"{name}.json")["notes"] for root in (a, b)
                ]
                print(
                    json.dumps(
                        {
                            "clip": key,
                            "model": name,
                            "relative_to_first_run": score(old, new),
                        }
                    )
                )
                continue
            before, after = m["metrics"], other["metrics"]
            print(
                json.dumps(
                    {
                        "clip": case["clip"]["name"],
                        "model": name,
                        "delta": {
                            k: after[k] - before[k]
                            for k in (
                                "precision",
                                "recall",
                                "f1",
                                "missed",
                                "phantom",
                                "octave_errors",
                                "offset_f1",
                            )
                            if before[k] is not None and after[k] is not None
                        },
                        "chord_delta": after["chords"]["hits"]
                        - before["chords"]["hits"],
                        "repeat_delta": after["repeats"]["hits"]
                        - before["repeats"]["hits"],
                        "new_misses": sorted(
                            set(after["missed_ids"]) - set(before["missed_ids"])
                        ),
                        "recovered": sorted(
                            set(before["missed_ids"]) - set(after["missed_ids"])
                        ),
                    }
                )
            )


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("models")
    sub.add_parser("clips")
    for command in ["library-copy", "library-activate"]:
        sub.add_parser(command).add_argument("source", type=Path)
    sub.add_parser("disagreements").add_argument("run", type=Path)
    stored = sub.add_parser("stored")
    stored.add_argument("ids", nargs="+")
    stored.add_argument("--config", type=json.loads, default={})
    stored.add_argument("--label", default="personal")
    sub.add_parser("fixtures")
    sub.add_parser("inspect").add_argument("audio", type=Path)
    render = sub.add_parser("render")
    render.add_argument("midi", type=Path)
    render.add_argument("out", type=Path)
    render.add_argument(
        "--bank", choices=["salamander", "fluid", "kite"], default="salamander"
    )
    summary = sub.add_parser("summary")
    summary.add_argument("run", type=Path)
    summary.add_argument("--combine", action="store_true")
    sub.add_parser("failures").add_argument("run", type=Path)
    diff = sub.add_parser("compare")
    for key in ["before", "after"]:
        diff.add_argument(key, type=Path)
    for name in ["run", "bench", "plot", "extract", "import"]:
        p = sub.add_parser(name)
        p.add_argument("--start", type=float, default=0)
        p.add_argument("--end", type=float)
        if name in ("plot", "extract"):
            p.add_argument("case", type=Path)
            if name == "plot":
                p.add_argument("--other", type=Path)
            else:
                p.add_argument("out", type=Path)
        if name in ("run", "import"):
            p.add_argument("audio", type=Path)
        if name == "run":
            p.add_argument("--reference", type=Path)
        if name == "bench":
            p.add_argument("--condition", default="*")
            p.add_argument(
                "--suite", choices=["primary", "kite", "all"], default="primary"
            )
        if name in ("run", "bench"):
            p.add_argument(
                "--models", nargs="+", choices=models(), default=list(models())
            )
            p.add_argument("--config", type=json.loads, default={})
            p.add_argument("--refresh", action="store_true")
            p.add_argument("--label", default=name)
    a = parser.parse_args()
    if a.cmd == "models":
        print(json.dumps(models(), indent=2))
    elif a.cmd in ("library-copy", "library-activate"):
        print("Destination", SUPPORT / "Library", flush=True)
        try:
            print(json.dumps(migrate(a.source, a.cmd == "library-activate")))
        except (OSError, ValueError) as error:
            parser.error(str(error))
    elif a.cmd == "clips":
        for _, c in recordings():
            print(
                json.dumps(
                    {k: c[k] for k in ["id", "name", "kind", "start", "duration"]}
                )
            )
    elif a.cmd == "stored":
        if any(not k.isalnum() for k in a.ids) or set(a.config) - models().keys():
            parser.error("Unknown clip ID or model")
        clips = [read_manifest(DATA / "clips" / k) for k in a.ids]
        if len({c["kind"] for c in clips}) != 1:
            parser.error("Keep personal and synthetic runs separate")
        experiment(clips, {m: a.config.get(m, {}) for m in models()}, label=a.label)
    elif a.cmd == "disagreements":
        for ident, case in load(a.run / "report.json")["cases"].items():
            if not {"kasper", "transkun"} <= case["models"].keys():
                parser.error("Run both models first")
            notes = [
                load(a.run / ident / f"{name}.json")["notes"]
                for name in ("kasper", "transkun")
            ]
            print(
                json.dumps(
                    {"id": ident, **disagreements(*notes, case["clip"]["duration"])}
                )
            )
    elif a.cmd == "render":
        import soundfile as sf

        from .audio import SR, from_midi, synth

        notes = from_midi(a.midi)
        if not notes or any(not 21 <= n["pitch"] <= 108 for n in notes):
            parser.error("Expected notes in the piano range")
        sf.write(a.out, synth(notes, max(n["end"] for n in notes) + 0.3, a.bank), SR)
    elif a.cmd == "inspect":
        print(json.dumps(inspect(a.audio), indent=2))
    elif a.cmd == "fixtures":
        print(generate())
    elif a.cmd == "summary":
        print(json.dumps(summarize(a.run, a.combine), indent=2))
    elif a.cmd == "failures":
        for row in failures(a.run):
            print(json.dumps(row))
    elif a.cmd == "compare":
        compare(a.before, a.after)
    elif a.cmd == "plot":
        visualize(a.case, a.start, a.end, a.other)
    elif a.cmd == "extract":
        a.out.mkdir(parents=True, exist_ok=False)
        case = load(a.case.parent / "report.json")["cases"][a.case.name]
        store = experiments(DATA) if case["clip"]["kind"] == "synthetic" else DATA
        convert(
            store / "clips" / a.case.name / "input.wav",
            a.out / "excerpt.wav",
            a.start,
            a.end,
        )
        for p in a.case.glob("*.json"):
            midi(
                crop(load(p)["notes"], a.start, a.end or float("inf")),
                a.out / (p.stem + ".mid"),
            )
    elif a.cmd == "import":
        print(json.dumps(prepare(a.audio, a.start, a.end)))
    else:
        if set(a.config) - set(a.models):
            parser.error("Scope config by selected model name")
        refs = {}
        if a.cmd == "bench":
            root = ensure_suite()
            clips = [
                prepare(p, a.start, a.end, "synthetic")
                for p in sorted(root.iterdir())
                if p.suffix in (".wav", ".m4a")
                and p.match(a.condition)
                and (
                    a.suite == "all" or p.name.startswith("kite") == (a.suite == "kite")
                )
            ]
            if not clips:
                parser.error("No matching conditions")
            for c in clips:
                refs[c["id"]] = truth(root / "truth.json", c)
        else:
            clips = [prepare(a.audio, a.start, a.end)]
            if a.reference:
                refs[clips[0]["id"]] = truth(a.reference, clips[0])
        experiment(
            clips, {m: a.config.get(m, {}) for m in a.models}, refs, a.refresh, a.label
        )


if __name__ == "__main__":
    try:
        main()
    except WorkerError as exc:
        raise SystemExit(str(exc)) from None
