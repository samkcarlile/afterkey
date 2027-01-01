"""Offline instrument preparation. See README for attribution."""

import hashlib
import json
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT if (ROOT / "runtime.py").is_file() else ROOT / ".lab"
BANKS = {
    "kite": "gleitz/midi-js-soundfonts/044fab8e1456bfafc5776e86dfd6bb8697149aef/MusyngKite/acoustic_grand_piano-mp3",
    "salamander": "Tonejs/audio/efd8296360f9526e379bfbe5c1698ff54d6a1d34/salamander",
    "fluid": "gleitz/midi-js-soundfonts/044fab8e1456bfafc5776e86dfd6bb8697149aef/FluidR3_GM/acoustic_grand_piano-mp3",
}


CHECKSUMS = json.loads(Path(__file__).with_suffix(".json").read_text())


def fetch(pair):
    bank, k = pair
    name = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"][
        k % 12
    ] + str(k // 12 - 1)
    if bank == "salamander":
        name = name.replace("Gb", "Fs").replace("Eb", "Ds")
    path = DATA / "samples" / bank / f"{k}.mp3"
    path.parent.mkdir(exist_ok=True, parents=True)
    expected = CHECKSUMS[f"{bank}/{k}.mp3"]
    if not path.exists() or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
        tmp = path.with_suffix(".part")
        subprocess.run(
            [
                "curl",
                "--retry",
                "3",
                "-fsSL",
                f"https://raw.githubusercontent.com/{BANKS[bank]}/{name}.mp3",
                "-o",
                tmp,
            ],
            check=True,
        )
        if hashlib.sha256(tmp.read_bytes()).hexdigest() != expected:
            raise ValueError(f"Sample checksum failed: {path}")
        tmp.replace(path)


if __name__ == "__main__":
    with ThreadPoolExecutor(8) as pool:
        list(pool.map(fetch, [(b, k) for b in BANKS for k in range(21, 109, 3)]))
