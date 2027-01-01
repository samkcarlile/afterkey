"""Exercise the installed service from a temporary home using only bundled tools."""

import hashlib
import io
import json
import plistlib
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import httpx
import mido
import soundfile as sf


def exercise(app, home):
    root = app / "Contents/Resources"
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    assert info["Standalone"] and not ({"Checkout", "ToolPath"} & info.keys())
    assert info["LSMinimumSystemVersion"] == "15.0"
    pins = json.loads((root / "lab/samples.json").read_text())
    samples = {
        str(p.relative_to(root / "samples")): hashlib.sha256(p.read_bytes()).hexdigest()
        for p in root.rglob("*.mp3")
    }
    assert samples == {k: v for k, v in pins.items() if k.startswith("salamander/")}
    for group in ("api", "kasper"):
        assert not (root / group / "torch").exists()
    for file in root.rglob("*"):
        assert file.name not in {
            ".lab",
            ".git",
            ".venv",
            "transkun",
            "weights",
            "raw.json",
            "result.json",
        }
        assert file.suffix.lower() not in {
            ".wav",
            ".mid",
            ".midi",
            ".m4a",
            ".flac",
            ".pt",
            ".tgz",
        }
        assert not file.is_symlink()
    env = {"HOME": str(home), "PATH": "/usr/bin:/bin", "TMPDIR": str(home)}
    command = [root / "bin/python3.12", "-IBS", root / "runtime.py"]

    def execute(*action):
        return subprocess.check_output(
            [*command, *action], cwd=home, env=env, text=True
        ).strip()

    support = home / "Library/Application Support/Afterkey"
    weights = Path("adapters/kasper/weights")
    if "--preinstalled" in sys.argv:
        for folder in weights.glob("audio_to_midi_checkpoints_*_ensemble"):
            shutil.copytree(folder, support / "Models" / folder.name)
    else:
        with subprocess.Popen(
            [*command, "setup"], env=env, cwd=home, stdout=subprocess.PIPE
        ) as attempt:
            assert attempt.stdout.readline().startswith(b"download ")
            attempt.terminate()
            attempt.wait(timeout=10)
        start = time.monotonic()
        output = execute("setup")
        assert "verify" in output and "prepare" in output
        print(
            f"Interrupted download recovered. Setup {time.monotonic() - start:.2f}s",
            flush=True,
        )
    # No service, worker or model validation after setup may use the network.
    # Keep only loopback for the workbench and deny access to the source tree.
    profile = home / "offline.sb"
    profile.write_text(
        "(version 1)(allow default)(deny network-outbound)"
        '(allow network-outbound (remote ip "localhost:*"))'
        f'(deny file-read* (subpath "{Path.cwd()}"))'
    )
    command = ["/usr/bin/sandbox-exec", "-f", profile, *command]
    execute("setup", "check")
    assert Path(execute("library")) == support / "Library"
    print(execute("doctor"), flush=True)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    key = None
    with httpx.Client(
        base_url=f"http://127.0.0.1:{port}", trust_env=False, timeout=60
    ) as client:
        for launch in range(2):
            execute("setup", "check")
            with subprocess.Popen(
                [*command, "serve", str(port)], stdin=subprocess.PIPE, env=env, cwd=home
            ) as proc:
                try:
                    for _ in range(300):
                        assert proc.poll() is None
                        try:
                            health = client.get("/api/health").raise_for_status().json()
                            break
                        except httpx.ConnectError:
                            time.sleep(0.1)
                    else:
                        raise TimeoutError()
                    assert health["standalone"] and health["ready"]
                    assert "Afterkey Workbench" in client.get("/").text
                    assert list(client.get("/api/models").json()) == ["kasper"]
                    if launch:
                        assert (
                            client.get("/api/recents").json()[0]["results"]["kasper"][
                                "id"
                            ]
                            == key
                        )
                        continue
                    start = time.monotonic()
                    audio = (root / "samples/salamander/60.mp3").read_bytes()
                    clip = (
                        client.post(
                            "/api/clips", files={"file": ("Synthetic.mp3", audio)}
                        )
                        .raise_for_status()
                        .json()
                    )
                    base = "/api/clips/" + clip["id"]
                    job = (
                        client.post(base + "/run", json={"configs": {"kasper": {}}})
                        .raise_for_status()
                        .json()["job"]
                    )
                    while time.monotonic() - start < 300:
                        state = client.get("/api/jobs/" + job).json()
                        if state["status"] != "running":
                            break
                        time.sleep(0.25)
                    if state["status"] != "done":
                        for log in home.rglob("worker.log"):
                            print(log.read_text()[-2000:])
                        raise RuntimeError(state["message"])
                    print(
                        f"Import to render {time.monotonic() - start:.2f}s",
                        flush=True,
                    )
                    key = state["results"]["kasper"]
                    for name in ("original", key):
                        data = (
                            client.get(base + "/audio/" + name)
                            .raise_for_status()
                            .content
                        )
                        assert abs(sf.read(io.BytesIO(data))[0]).max() > 0.001
                    data = (
                        client.get(base + "/midi/" + key + "?start=0&end=5")
                        .raise_for_status()
                        .content
                    )
                    assert any(
                        m.type == "note_on" and m.velocity
                        for m in mido.MidiFile(file=io.BytesIO(data))
                    )
                finally:
                    proc.stdin.close()
                    proc.wait(timeout=15)
    subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True)
    print("Relocation, playback files, MIDI, persistence and signature OK")


with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp).resolve()
    app = home / "Moved Afterkey.app"
    subprocess.run(["ditto", sys.argv[1], app], check=True)
    exercise(app, home)
