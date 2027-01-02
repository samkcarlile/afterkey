"""Relocate the standalone app and exercise native first use and repeat offline."""

import hashlib
import json
import plistlib
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import mido
import signing
import soundfile as sf
from ffmpeg_release import VERSION


def exercise(app, home):
    signing.verify_app(app)
    contents = app / "Contents"
    root = contents / "Resources"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    assert info["Standalone"] and not ({"Checkout", "FFmpeg", "ToolPath"} & info.keys())
    assert info["LSMinimumSystemVersion"] == "15.0"
    pins = json.loads(Path("lab/samples.json").read_text())
    samples = {
        f"salamander/{p.name}": hashlib.sha256(p.read_bytes()).hexdigest()
        for p in (root / "Salamander").glob("*.mp3")
    }
    assert samples == {k: v for k, v in pins.items() if k.startswith("salamander/")}
    assert {p.name for p in (root / "Models").iterdir()} == {
        "s42.mlmodelc",
        "s137.mlmodelc",
    }
    for notice in (
        "README.md",
        "Afterkey-MIT.txt",
        "kasper.json",
        "Cargo.lock",
        "Rust/Crates.txt",
        "Rust/COPYRIGHT-library.html",
        "FFmpeg/Components.txt",
        "FFmpeg/README.md",
        "FFmpeg/build-audio",
        "FFmpeg/LICENSE.md",
        "FFmpeg/COPYING.LGPLv2.1",
    ):
        assert (root / "Notices" / notice).stat().st_size > 0, notice
    for file in contents.rglob("*"):
        assert file.name not in {".lab", ".git", ".venv", "raw.json", "result.json"}
        assert file.suffix.lower() not in {
            ".wav",
            ".mid",
            ".midi",
            ".m4a",
            ".flac",
            ".pt",
            ".tgz",
            ".py",
            ".pyc",
            ".so",
        }
        assert not file.is_symlink()

    env = {"HOME": str(home), "PATH": "/usr/bin:/bin", "TMPDIR": str(home)}
    profile = home / "offline.sb"
    profile.write_text(
        "(version 1)(allow default)(deny network-outbound)"
        f"(deny file-read* (subpath {json.dumps(str(Path.cwd()))}))"
    )
    library = home / "Native Library"
    sample = root / "Salamander/60.mp3"
    sandbox = ["/usr/bin/sandbox-exec", "-f", profile]
    tool = contents / "MacOS/ffmpeg"
    version = subprocess.check_output(
        [*sandbox, tool, "-version"], cwd=home, env=env, text=True, timeout=30
    )
    assert version.startswith(f"ffmpeg version {VERSION} ")
    assert "--disable-network" in version
    # Long recordings use the Rust bridge's f32le pipe fallback. A short
    # inference alone would never detect a missing FFmpeg muxer or protocol.
    raw = subprocess.check_output(
        [
            *sandbox,
            tool,
            "-nostdin",
            "-v",
            "error",
            "-protocol_whitelist",
            "file",
            "-i",
            sample,
            "-ac",
            "1",
            "-ar",
            "16000",
            "-f",
            "f32le",
            "pipe:1",
        ],
        cwd=home,
        env=env,
        timeout=30,
    )
    assert len(raw) >= 16000 * 4 and len(raw) % 4 == 0
    command = [
        *sandbox,
        contents / "MacOS/Afterkey",
        "--smoke",
        sample,
        library,
    ]
    previous = None
    for run in ("First launch", "Relaunch"):
        start = time.monotonic()
        data = subprocess.check_output(command, cwd=home, env=env, timeout=120)
        current = json.loads(data)
        assert any(note["pitch"] == 60 for note in current["notes"])
        if previous is not None:
            assert current == previous
        previous = current
        version = current["version"]
        clip = library / "recordings" / version["clip"]
        result = clip / "versions" / version["result"]
        midi = mido.MidiFile(result / "notes.mid")
        assert any(
            m.type == "note_on" and m.note == 60 and m.velocity > 0 for m in midi
        )
        original, rate = sf.read(clip / "original.wav")
        piano, piano_rate = sf.read(result / "piano.wav")
        assert rate == piano_rate == 44100 and len(original) == len(piano)
        assert original.ndim == piano.ndim == 1
        assert max(abs(original)) > 0.001 and max(abs(piano)) > 0.001
        print(f"{run} offline {time.monotonic() - start:.2f}s", flush=True)
    subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True)


if __name__ == "__main__":
    if not __debug__:
        sys.exit("Disable Python optimization to enable all package assertions.")
    with tempfile.TemporaryDirectory() as directory:
        home = Path(directory).resolve()
        relocated = home / "Local Apps/Afterkey.app"
        relocated.parent.mkdir()
        subprocess.run(["ditto", sys.argv[1], relocated], check=True)
        exercise(relocated, home)
