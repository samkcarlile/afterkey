import numpy as np
import soundfile as sf
from scipy.signal import stft

from .core import DATA, load
from .locations import experiments
from .metrics import match


def plot(clip, tracks, path, start=0, end=None):
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    end = min(end or clip["duration"], clip["duration"])
    if not 0 <= start < end:
        raise ValueError("Invalid zoom range")
    x, sr = sf.read(
        (experiments(DATA) if clip["kind"] == "synthetic" else DATA)
        / "clips"
        / clip["id"]
        / "input.wav",
        start=int(start * 44100),
        stop=int(end * 44100),
    )
    plt.style.use("dark_background")
    fig, axes = plt.subplots(
        len(tracks) + 2,
        figsize=(16, 5 + 2.25 * len(tracks)),
        sharex=True,
        gridspec_kw={"height_ratios": [1, 3] + [2] * len(tracks)},
        layout="constrained",
    )
    axes[0].plot(np.arange(len(x)) / sr + start, x, color="#89b2dd", lw=0.4)
    axes[0].set_title(
        f"{clip['name']}    /    seconds    •    teal matched    •    coral extra    •    gold missing relative to first track",
        loc="left",
    )
    size = 8192
    hop = min(size, max(256, len(x) // 2200))
    freq, t, z = stft(
        np.pad(x, (0, max(0, size - len(x)))), sr, nperseg=size, noverlap=size - hop
    )
    pitches = np.arange(20, 110, 0.25)
    idx = np.searchsorted(freq, 440 * 2 ** ((pitches - 69) / 12))
    z = 20 * np.log10(1e-7 + abs(z[idx]))
    axes[1].imshow(
        z,
        origin="lower",
        aspect="auto",
        extent=[start - hop / 2 / sr, start + t[-1] + hop / 2 / sr, 20, 110],
        cmap="magma",
        vmin=-82,
        vmax=-20,
    )
    axes[1].set_ylabel("Spectrum + notes")
    ref = next(iter(tracks.values()), [])
    visible = [
        n["pitch"]
        for notes in tracks.values()
        for n in notes
        if n["start"] < end and n["end"] > start
    ]
    for k, (label, notes) in enumerate(tracks.items()):
        ax = axes[k + 2]
        pairs = match(ref, notes)
        hits = set(pairs.values())

        def draw(n, c, y, alpha=1, ax=ax, height=0.78):
            if n["end"] <= start or n["start"] >= end:
                return
            ax.broken_barh(
                [(n["start"], n["end"] - n["start"])],
                (n["pitch"] + y, height),
                facecolor=c,
                edgecolor="#101822",
                lw=0.5,
                alpha=alpha,
            )

        for i, n in enumerate(ref):
            if i not in pairs:
                draw(n, "#ffc352", -0.46, 1, height=0.38)
        for j, n in enumerate(notes):
            c = ("#a5bcff" if k == 0 else "#46dfca") if j in hits else "#ff657e"
            draw(n, c, -0.04 if k else -0.39, height=0.49 if k else 0.78)
            if (k or len(tracks) == 1) and n["start"] < end and n["end"] > start:
                axes[1].plot(
                    [n["start"], n["end"]],
                    [n["pitch"] + 0.32 * k] * 2,
                    color=c,
                    lw=0.85,
                )
        ax.set_ylabel(label)
    for ax in axes[1:]:
        ax.set_yticks(range(24, 109, 6))
        ax.set_ylim(min(visible, default=23) - 3, max(visible, default=106) + 3)
        ax.grid(alpha=0.12)
    axes[0].set_xlim(start, end)
    fig.savefig(path, dpi=125)
    plt.close(fig)


def visualize(case, start, end, other=None):
    clip = load(case.parent / "report.json")["cases"][case.name]["clip"]
    tracks = {}
    for base, prefix in [(case, ""), (other, "B ")]:
        if base:
            for p in sorted(base.glob("*.json"), key=lambda p: p.stem != "reference"):
                if prefix and p.stem == "reference":
                    continue
                tracks[prefix + p.stem] = load(p)["notes"]
    path = case / f"plot-{start}-{end}.png"
    plot(clip, tracks, path, start, end)
    print(path)
