"""One store selection policy for the native launcher, API and CLI."""

import os
import sys
import uuid
from pathlib import Path

PACKAGED = (Path(__file__).resolve().parents[1] / "runtime.py").is_file()
LAB = Path(__file__).resolve().parents[1] / ".lab"


def support_root(home):
    """Resume an existing library or unfinished copy without moving any files."""
    parent = home / "Library/Application Support"
    current, legacy = parent / "Afterkey", parent / "Keyframe"
    for name in ("active", "Library/.migration.json"):
        for folder in (current, legacy):
            try:
                (folder / name).lstat()
            except FileNotFoundError:
                continue
            return folder
    return current


SUPPORT = support_root(Path.home())
CACHES = Path.home() / "Library/Caches" / SUPPORT.name


def stable_store():
    marker = SUPPORT / "active"
    library = SUPPORT / "Library"
    identity = library / "collection_id"
    if any(path.is_symlink() or not path.is_file() for path in (marker, identity)):
        raise ValueError("Missing Afterkey library identity")
    expected = marker.read_text().strip()
    if (
        library.is_symlink()
        or uuid.UUID(expected).hex != expected
        or identity.read_text().strip() != expected
    ):
        raise ValueError("Active Afterkey library mismatch")
    return library.resolve()


def selected_store():
    if explicit := os.environ.get("PIANO_LAB_DATA"):
        return Path(explicit).resolve()
    try:
        (SUPPORT / "active").lstat()
    except FileNotFoundError:
        if not PACKAGED:
            return LAB
        # Never adopt an unverified copy or replace a marker.
        library = SUPPORT / "Library"
        library.mkdir(parents=True, mode=0o700)
        identity = library / "collection_id"
        with identity.open("x") as f:
            f.write(uuid.uuid4().hex + "\n")
        import tempfile

        with tempfile.NamedTemporaryFile(dir=SUPPORT, mode="w") as tmp:
            tmp.write(identity.read_text())
            tmp.flush()
            (SUPPORT / "active").hardlink_to(tmp.name)
    return stable_store()


def cache_root(store):
    if store == (SUPPORT / "Library").resolve():
        return CACHES
    return store / "cache"


def experiments(store):
    return LAB if store == (SUPPORT / "Library").resolve() else store


def migrate(source, activate=False):
    from .migration import copy_library

    marker = SUPPORT / "active"
    if marker.exists() or marker.is_symlink():
        raise ValueError("A library is already selected")
    destination = SUPPORT / "Library"
    if activate and not (destination / ".migration.json").is_file():
        raise ValueError("Copy and verify the library before activation")
    report = copy_library(source, destination)
    if activate:
        # Atomic, no replacement. The source is never renamed or removed.
        import tempfile

        with tempfile.NamedTemporaryFile(dir=SUPPORT, mode="w") as tmp:
            tmp.write(report["collection_id"] + "\n")
            tmp.flush()
            marker.hardlink_to(tmp.name)
    return report


if __name__ == "__main__":
    try:
        print(stable_store() if "--stable" in sys.argv else selected_store())
    except (OSError, ValueError):
        sys.exit("Check Afterkey library selection and permissions.")
