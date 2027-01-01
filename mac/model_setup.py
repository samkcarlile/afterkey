"""Install only the pinned ensemble data. Progress is a line protocol for Swift."""

import errno
import fcntl
import hashlib
import shutil
import ssl
import sys
import tarfile
import tempfile
import urllib.request
from http.client import HTTPException
from pathlib import Path

from lab import workers
from lab.samples import ROOT
from lab.store import load

PINS = load(ROOT / "adapters/kasper/assets.json")
VERSION = PINS["version"]
NAME = f"audio_to_midi_checkpoints_{VERSION}_ensemble"
URL = (
    f"https://github.com/kasper0406/audio-to-midi/releases/download/{VERSION}/"
    f"Audio2Midi_JaxCheckpoint_{VERSION}_Ensemble.tgz"
)
SIZE = load(ROOT / "mac/ensemble.json")["bytes"]


def report(message):
    print(message, flush=True)


def download(target):
    context = ssl.create_default_context(cafile=str(ROOT / "kasper/certifi/cacert.pem"))
    with (
        urllib.request.urlopen(URL, context=context, timeout=30) as response,
        target.open("xb") as out,
    ):
        if not response.url.startswith("https://"):
            raise ValueError()
        while chunk := response.read(512 * 1024):
            if out.tell() + len(chunk) > SIZE:
                raise ValueError()
            out.write(chunk)
            report(f"download {out.tell()}")
        if out.tell() != SIZE:
            raise ValueError()


def unpack(archive, stage):
    report("verify")
    with archive.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != PINS["archive"]:
            raise ValueError()
    with tarfile.open(archive, "r:gz") as tar:
        for member in tar:
            path = Path(member.name)
            if not path.parts or path.parts[0] != NAME or ".." in path.parts:
                raise ValueError()
            if member.isdir():
                continue
            if not member.isfile():
                raise ValueError()
            dest = stage / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            with tar.extractfile(member) as source, dest.open("xb") as out:
                shutil.copyfileobj(source, out)
    workers.verify_weights("kasper", weights=stage)


def ready(weights, stage):
    report("prepare")
    from lab.audio import convert

    audio = stage / "tone.wav"
    convert(ROOT / "samples/salamander/60.mp3", audio, end=2)
    workers.worker("kasper", [(audio, stage)], {}, report, weights=weights)
    if not load(stage / "raw.json")["notes"]:
        raise workers.WorkerError()


def valid():
    try:
        workers.verify_weights("kasper", weights=workers.MODELS)
        return True
    except workers.WorkerError:
        return False


def install():
    models = workers.MODELS
    models.mkdir(parents=True, exist_ok=True)
    with (models / ".install.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        for old in models.glob(".setup-*"):
            if old.is_dir() and not old.is_symlink():
                shutil.rmtree(old)
        with tempfile.TemporaryDirectory(dir=models, prefix=".setup-") as tmp:
            stage = Path(tmp)
            if valid():
                ready(models, stage)
                return
            if shutil.disk_usage(stage).free < 4 * SIZE:
                raise OSError(errno.ENOSPC, "Disk full")
            archive = stage / "model.tgz"
            download(archive)
            unpack(archive, stage)
            ready(stage, stage)
            dest = models / NAME
            if dest.exists() or dest.is_symlink():
                # Only a corrupt copy of this version can be here.
                dest.rename(stage / "damaged")
            (stage / NAME).rename(dest)


if __name__ == "__main__":
    if "check" in sys.argv:
        sys.exit(0 if valid() else 1)
    try:
        install()
    except (urllib.error.URLError, HTTPException, TimeoutError, ConnectionError):
        sys.exit("Check your internet connection and try again.")
    except OSError as exc:
        sys.exit(
            "Free up disk space and try again."
            if exc.errno == errno.ENOSPC
            else "Check Application Support permissions and try again."
        )
    except (ValueError, tarfile.TarError):
        sys.exit("The download was incomplete or damaged. Try again.")
    except workers.WorkerError:
        sys.exit(
            "Kasper couldn’t finish preparing. Check available space and try again."
        )
