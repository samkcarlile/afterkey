"""Render an original repeated chord and verify all three installed models."""
import json
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent


def main():
    with TemporaryDirectory() as tmp:
        audio = Path(tmp) / "check.wav"
        subprocess.run([str(ROOT / ".venv/bin/python"), "-c", """
from lab.audio import synth, note, sf, SR
import sys
notes = [note(p, t, t+0.55) for p in [55, 60, 64] for t in [0.25, 1.4]]
sf.write(sys.argv[1], synth(notes, 3), SR, subtype="PCM_16")
""", str(audio)], cwd=ROOT, check=True)
        for name in json.loads((HERE / "options.json").read_text())["checkpoints"]:
            output = Path(tmp) / f"{name}.json"
            job = {"audio": str(audio), "output": str(output)}
            request = Path(tmp) / "request.json"
            request.write_text(json.dumps({"config": {"checkpoint": name}, "jobs": [job]}))
            subprocess.run([str(HERE / ".venv/bin/python"), str(HERE / "worker.py"),
                            str(request)], check=True)
            result = json.loads(output.read_text())
            notes = result["notes"]
            print(name, [(n["pitch"], round(n["start"], 3)) for n in notes],
                  f'{result["peak_rss_bytes"] / 1024**2:.1f} MiB', flush=True)
            for t in [0.25, 1.4]:
                detected = {n["pitch"] for n in notes if abs(n["start"] - t) <= 0.05}
                assert len(detected & {55, 60, 64}) >= 2, f"{name} failed at {t}s"


if __name__ == "__main__":
    main()
