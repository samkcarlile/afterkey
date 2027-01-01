"""Canonical mono audio, MIDI and local sampled piano."""

import math
import subprocess
from functools import lru_cache

import mido
import numpy as np
import pyloudnorm as loud
import soundfile as sf
from scipy import signal

from .samples import DATA

SR = 44100


def convert(source, target, start=0, end=None):
    if start < 0 or (end is not None and end <= start):
        raise ValueError("Invalid range")
    args = [
        "ffmpeg",
        "-nostdin",
        "-protocol_whitelist",
        "file",
        "-loglevel",
        "error",
        "-y",
        "-i",
        str(source),
        "-ss",
        str(start),
    ]
    if end is not None:
        args += ["-t", str(end - start)]
    subprocess.run(
        args
        + [
            "-map",
            "0:a:0",
            "-ar",
            str(SR),
            "-ac",
            "1",
            "-c:a",
            "pcm_s16le",
            str(target),
        ],
        check=True,
    )
    if not sf.info(target).frames:
        raise ValueError("Empty audio range")


def note(pitch, start, end, velocity=80):
    return {
        "pitch": int(pitch),
        "start": float(start),
        "end": float(end),
        "velocity": int(velocity),
    }


def crop(notes, start, end):
    return [
        note(
            n["pitch"],
            max(0, n["start"] - start),
            min(n["end"], end) - start,
            n["velocity"],
        )
        for n in notes
        if n["start"] < end and n["end"] > start
    ]


def midi(notes, path):
    f = mido.MidiFile(type=0, ticks_per_beat=1000)
    track = f.add_track()
    events = []
    for n in notes:
        a = round(n["start"] * 2000)
        b = max(a + 1, round(n["end"] * 2000))
        events.extend([(a, n["pitch"], max(1, n["velocity"])), (b, n["pitch"], 0)])
    last = 0
    for t, p, v in sorted(events):
        track.append(
            mido.Message(
                "note_on" if v else "note_off", note=p, velocity=v, time=t - last
            )
        )
        last = t
    f.save(path)


def from_midi(path):
    active = {}
    t = 0
    out = []
    for m in mido.MidiFile(path):
        t += m.time
        if m.type not in ("note_on", "note_off"):
            continue
        key = (m.channel, m.note)
        if key in active:
            a, v = active.pop(key)
            if t > a:
                out.append(note(m.note, a, t, v))
        if m.type == "note_on" and m.velocity:
            active[key] = (t, m.velocity)
    return sorted(out, key=lambda n: n["start"])


@lru_cache(176)
def sample(bank, pitch):
    key = 3 * round(pitch / 3)
    x, sr = sf.read(
        DATA / "samples" / bank / f"{key}.mp3", always_2d=True, dtype="float32"
    )
    x = x.mean(axis=1)
    # Remove encoder padding and leading silence, retain attack.
    x = x[
        max(0, np.argmax(abs(x) > 0.02 * max(abs(x).max(), 1e-6)) - int(0.002 * sr)) :
    ]
    step = sr / SR * 2 ** ((pitch - key) / 12)
    return np.interp(np.arange(0, len(x), step), np.arange(len(x)), x).astype("float32")


def match_level(x, target=-22):
    if not len(x) or abs(x).max() == 0:
        return x
    db = loud.Meter(SR).integrated_loudness(np.pad(x, (0, max(0, SR // 2 - len(x)))))
    return (
        x * min(10 ** ((target - db) / 20), 0.97 / abs(x).max())
        if math.isfinite(db)
        else x
    )


def synth(notes, duration, bank="salamander", target=-24):
    x = np.zeros(round(SR * duration), "float32")
    tail = round(0.16 * SR)
    fade = np.exp(-np.arange(tail) * 7 / tail)
    for n in notes:
        i = round(n["start"] * SR)
        if i >= len(x):
            continue
        hold = max(1, round(n["end"] * SR) - i)
        y = (
            sample(bank, n["pitch"])[: min(len(x) - i, hold + tail)]
            * (n["velocity"] / 100) ** 1.35
        )
        if len(y) > hold:
            y[hold:] *= fade[: len(y) - hold]
        x[i : i + len(y)] += y
    return match_level(x, target)


def degrade(x, path):
    rng = np.random.default_rng(104)
    ir = rng.standard_normal(SR) * np.exp(-np.arange(SR) * 9 / SR)
    ir[:550] = 0
    ir *= 0.48 / np.linalg.norm(ir)
    ir[0] = 1
    wet = signal.fftconvolve(x, ir)[: len(x)]
    wet = signal.sosfilt(
        signal.butter(2, [105, 7600], fs=SR, btype="bandpass", output="sos"), wet
    )
    wet += rng.normal(0, 0.002, len(x))
    wet = match_level(np.tanh(4 * wet))
    subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-loglevel",
            "error",
            "-f",
            "f32le",
            "-ac",
            "1",
            "-ar",
            str(SR),
            "-i",
            "-",
            "-c:a",
            "aac",
            "-b:a",
            "64k",
            str(path),
        ],
        input=wet.astype("<f4").tobytes(),
        check=True,
    )
