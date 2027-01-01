"""Offline, copy-only migration. Activation is a separate decision."""

import json
import os
import re
import shutil
import stat
import tempfile
import uuid
from pathlib import Path

from .store import digest, load


def _checked(path):
    try:
        mode = path.lstat().st_mode
    except FileNotFoundError:
        return path
    if not (stat.S_ISREG(mode) or stat.S_ISDIR(mode)):
        raise ValueError("Migration rejects symbolic links and special files")
    return path


def _children(folder):
    if _checked(folder).exists():
        for child in sorted(folder.iterdir()):
            yield _checked(child)


def _tree(folder):
    for path in _children(folder):
        if path.is_dir():
            yield from _tree(path)
        else:
            yield path


def _inventory(source):
    """Select only real imports and their dependencies, never whole lab trees."""
    sources = _checked(source / "sources")
    for folder in _children(source / "clips"):
        if not folder.is_dir():
            continue
        manifest = _checked(folder / "clip.json")
        if not manifest.exists():
            # Failed imports may leave an empty folder. Don't skip orphaned edits.
            if any(_tree(folder)):
                raise ValueError("Recording manifest missing")
            continue
        clip = load(manifest)
        if not isinstance(clip, dict) or clip.get("id") != folder.name:
            raise ValueError("Recording identity mismatch")
        if clip.get("kind") == "synthetic":
            continue
        sha = clip.get("source")
        if (
            clip.get("kind") != "real"
            or not folder.name.isalnum()
            or not isinstance(sha, str)
            or not re.fullmatch("[a-f0-9]{64}", sha)
        ):
            raise ValueError("Invalid recording metadata")
        yield _checked(sources / sha)
        yield manifest
        for name in ("input.wav", "original.wav", "annotations.json", "last_used.json"):
            path = _checked(folder / name)
            if path.exists():
                yield path
        for version in _children(folder / "results"):
            if not version.is_dir():
                continue
            result = _checked(version / "result.json")
            data = load(result)
            if (
                not isinstance(data, dict)
                or not version.name.isalnum()
                or data.get("clip") != folder.name
                or data.get("id") != version.name
                or not isinstance(data.get("notes"), list)
            ):
                raise ValueError("Transcription identity mismatch")
            yield result
            for name in ("notes.mid", "current.json"):
                path = _checked(version / name)
                if path.exists():
                    yield path
    yield from _tree(source / "exports")
    yield from _tree(source / "afterkey-pending")
    yield from _tree(source / "keyframe-pending")


def _publish(stage, target, *, data=None, source=None, expected=None):
    """Stage privately on the same filesystem, then link without replacing."""
    target.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    # Interrupted staging files must never enter the collection.
    with tempfile.NamedTemporaryFile(dir=stage, prefix=".afterkey-copy-") as temp:
        if source is not None:
            with source.open("rb") as stream:
                shutil.copyfileobj(stream, temp)
            temp.flush()
            if digest(Path(temp.name)) != expected:
                raise ValueError("Source changed during migration")
            # Legacy versions use manifest mtime for ordering.
            modified = source.stat().st_mtime_ns
            os.utime(temp.name, ns=(modified, modified))
        else:
            temp.write(data)
            temp.flush()
        target.hardlink_to(temp.name)


def _snapshot(source):
    files = {}
    for path in sorted(set(_inventory(source))):
        if not path.is_file():
            raise ValueError("Missing or non-regular library file")
        checksum = digest(path)
        if path.parent == source / "sources" and path.name != checksum:
            raise ValueError("Source checksum mismatch")
        files[str(path.relative_to(source))] = checksum

    marker = _checked(source / "collection_id")
    original = uuid.UUID(marker.read_text().strip()).hex if marker.exists() else None
    snapshot = digest(str(source), original, files)
    return original, files, snapshot


def copy_library(source: Path, destination: Path):
    """Resume only the same offline snapshot. Never change an existing file."""
    for root in (source, destination):
        for path in (root, *root.parents):
            if path not in (Path("/tmp"), Path("/var")):
                _checked(path)
    source = source.resolve(strict=True)
    destination = destination.resolve()
    if (
        source.is_relative_to(destination)
        or destination.is_relative_to(source)
        or not (source / "clips").is_dir()
    ):
        raise ValueError("Choose separate source and destination libraries")

    original, files, snapshot = _snapshot(source)
    receipt = destination / ".migration.json"
    destination.mkdir(parents=True, exist_ok=True, mode=0o700)
    if _checked(receipt).exists():
        state = load(receipt)
        if not isinstance(state, dict) or state.get("snapshot") != snapshot:
            raise ValueError("Migration snapshot differs. Choose an empty destination.")
        ident = uuid.UUID(str(state.get("collection_id"))).hex
        if original == ident:
            raise ValueError("Collection identity mismatch")
    else:
        if any(destination.iterdir()):
            raise ValueError("Choose an empty migration destination")
        # Never let an old service appear to be attached to the migrated store.
        ident = uuid.uuid4().hex
        state = {"snapshot": snapshot, "collection_id": ident}
        _publish(destination.parent, receipt, data=json.dumps(state).encode())

    for relative, checksum in files.items():
        target = destination
        for part in Path(relative).parts:
            target = _checked(target / part)
        if not target.exists():
            _publish(
                destination.parent, target, source=source / relative, expected=checksum
            )
        if not target.is_file() or digest(target) != checksum:
            raise ValueError("Destination differs. Existing files were preserved.")

    identity = _checked(destination / "collection_id")
    if not identity.exists():
        _publish(destination.parent, identity, data=(ident + "\n").encode())
    if identity.read_text().strip() != ident:
        raise ValueError("Collection identity mismatch")
    expected = set(files) | {"collection_id", ".migration.json"}
    if {str(path.relative_to(destination)) for path in _tree(destination)} != expected:
        raise ValueError("Unexpected migration destination contents")
    if _snapshot(source)[2] != snapshot:
        raise ValueError("Source changed during migration")
    return {
        "collection_id": ident,
        "recordings": sum(
            p.startswith("clips/") and p.endswith("/clip.json") for p in files
        ),
        "transcriptions": sum(
            p.startswith("clips/") and p.endswith("/result.json") for p in files
        ),
        "files": len(files),
    }
