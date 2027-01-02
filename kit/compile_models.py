"""Development build only. Publish an entire compiled ensemble in one rename."""

import fcntl
import hashlib
import os
import subprocess
import tempfile
from pathlib import Path

build = Path(".build")
sources = Path("../adapters/kasper/.cache")
members = ("s42", "s137")


def fingerprint():
    digest = hashlib.sha256(
        subprocess.check_output(["xcrun", "coremlcompiler", "version"])
    )
    digest.update(subprocess.check_output(["sw_vers", "-buildVersion"]))
    for name in members:
        package = sources / f"{name}.mlpackage"
        if not package.is_dir():
            raise SystemExit(f"Missing {package.name}. Run ./afterkey prepare.")
        for file in sorted(package.rglob("*")):
            if file.is_file():
                digest.update(os.fsencode(file.relative_to(sources)) + b"\0")
                with file.open("rb") as stream:
                    digest.update(hashlib.file_digest(stream, "sha256").digest())
    return digest.hexdigest()


def compile_models():
    key = fingerprint()
    generation = build / f"models-{key}"
    current = build / "models"
    with tempfile.TemporaryDirectory(dir=build) as folder:
        stage = Path(folder)
        if not generation.is_dir():
            output = stage / "compiled"
            output.mkdir()
            for name in members:
                package = sources / f"{name}.mlpackage"
                subprocess.run(
                    ["xcrun", "coremlcompiler", "compile", package, output], check=True
                )
            if key != fingerprint():
                raise SystemExit(
                    "Model packages changed during compilation. Rerun ./afterkey prepare."
                )
            output.rename(generation)
        if current.resolve() != generation.resolve():
            # Keep prior generations usable by any already-running clients.
            link = stage / "next"
            link.symlink_to(generation.name)
            link.replace(current)
    print(f"Core ML ensemble ready ({key[:12]})")


if __name__ == "__main__":
    build.mkdir(exist_ok=True)
    with (build / "models.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        compile_models()
