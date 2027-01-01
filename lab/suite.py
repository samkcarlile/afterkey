import json

import soundfile as sf

from .audio import SR, degrade, midi, note, synth
from .core import DATA
from .samples import BANKS


def fixture():
    notes = []
    sections = {}
    t = 0

    def section(name, duration):
        nonlocal t
        sections[name] = [t, t + duration]
        t += duration
        return t - duration + 0.4

    def add(at, pitches, length, v=85):
        notes.extend(note(p, round(at, 4), round(at + length, 4), v) for p in pitches)

    s = section("range", 29)
    for i in range(88):
        add(s + 0.315 * i, [21 + 37 * i % 88], 0.23, 70 + (13 * i) % 38)
    s = section("voicings", 8)
    for i, c in enumerate(
        [
            [40, 52, 59, 64, 67, 71, 74],
            [43, 52, 59, 62, 64, 71, 76],
            [36, 48, 58, 62, 63, 67, 70, 77],
            [32, 44, 55, 60, 63, 67, 70, 74],
            [37, 49, 59, 63, 65, 68, 70, 75],
            [42, 49, 57, 61, 64, 68, 71, 76],
        ]
    ):
        add(s + 1.18 * i, c, 0.98)
    s = section("arpeggio", 6)
    for i in range(30):
        add(
            s + 0.17 * i,
            [[34, 46, 53, 57, 62, 65, 72, 74, 69, 60][i % 10] + i // 10],
            0.49,
            47 + i * 2,
        )
    s = section("repeats", 6)
    for i in range(16):
        add(s + i * 0.15, [61], 0.11, 62 + 10 * (i % 5))
    for i in range(24):
        add(s + 2.65 + i * 0.1, [72 + i % 2], 0.083, 78)
    s = section("quiet inner", 8)
    for i in range(8):
        add(s + i * 0.88, [38 + i % 3, 50 + i % 3], 0.8, 88)
        add(s + i * 0.88, [57 + i % 4, 64 - i % 3], 0.68, 26 + i * 3)
    for i, p in enumerate(
        [
            76,
            81,
            79,
            74,
            82,
            74,
            79,
            77,
            83,
            81,
            74,
            76,
            77,
            86,
            81,
            79,
            77,
            74,
            79,
            76,
            81,
        ]
    ):
        add(s + i * 0.33, [p], 0.28, 108)
    s = section("sustained", 7)
    for i in range(3):
        for j, p in enumerate([29, 41, 48, 55, 60, 64, 67, 72, 76, 79]):
            add(s + 2 * i + 0.152 * j, [p + i], 1.94 - 0.152 * j, 83 - j * 3)
    s = section("rubato", 8)
    for i, dt in enumerate(
        [
            0,
            0.43,
            0.72,
            1.01,
            1.7,
            2.22,
            2.39,
            2.55,
            2.83,
            3.48,
            4.13,
            4.48,
            5.28,
            5.52,
            5.83,
            6.1,
            6.35,
        ]
    ):
        add(s + dt, [[69, 76, 73, 80, 68, 72, 70][i % 7]], 0.33, 52 + 7 * (i % 8))
        if i % 4 == 0:
            add(s + dt + 0.045, [33 + i, 52 + i // 2, 57 + i // 2], 0.9, 69)
    s = section("octaves", 6)
    for i, p in enumerate([24, 28, 33, 26, 30, 37]):
        add(
            s + i * 0.85,
            [p, p + 19, p + 28] + ([p + 12, p + 24] if i % 2 else []),
            0.76,
            90,
        )
    return sorted(notes, key=lambda n: n["start"]), sections, t


def signature():
    from .core import ROOT, digest

    return digest(
        *(
            ROOT / "lab" / name
            for name in ["audio.py", "samples.py", "samples.json", "suite.py"]
        ),
        ROOT / "uv.lock",
    )


def ensure_suite():
    root = DATA / "suite"
    if (
        not all(
            (root / name).is_file()
            for name in [
                "truth.mid",
                "truth.json",
                "signature",
                "kite.wav",
                "kite-room.m4a",
                "fluid.wav",
                "salamander.wav",
                "fluid-room.m4a",
                "salamander-room.m4a",
            ]
        )
        or (root / "signature").read_text() != signature()
    ):
        return generate()
    return root


def generate():
    root = DATA / "suite"
    root.mkdir(parents=True, exist_ok=True)
    notes, sections, duration = fixture()
    midi(notes, root / "truth.mid")
    (root / "truth.json").write_text(json.dumps({"notes": notes, "sections": sections}))
    for bank in BANKS:
        x = synth(notes, duration, bank, target=-22)
        sf.write(root / f"{bank}.wav", x, SR)
        degrade(x, root / f"{bank}-room.m4a")
    (root / "signature").write_text(signature())
    return root


if __name__ == "__main__":
    print(generate())
