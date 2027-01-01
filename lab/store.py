"""Atomic files, process locks and content identity for one collection."""

import fcntl
import hashlib
import json
import tempfile
import uuid
from contextlib import contextmanager
from pathlib import Path

from .locations import selected_store

# An isolated collection can still use the checkout's read-only instrument bank.
DATA = selected_store()


def load(path):
    return json.loads(Path(path).read_text())


@contextmanager
def atomic(path):
    suffix = ".tmp" if path.suffix == ".json" else path.suffix
    tmp = path.with_name(f".{uuid.uuid4().hex}{suffix}")
    try:
        yield tmp
        tmp.replace(path)
    finally:
        tmp.unlink(missing_ok=True)


def save(path, obj):
    with atomic(path) as tmp:
        tmp.write_text(json.dumps(obj, indent=2, allow_nan=False))


@contextmanager
def lock(name):
    # Share reservations with CLI processes. Closing the file releases the lock.
    locks = DATA / ".locks"
    locks.mkdir(parents=True, exist_ok=True)
    with (locks / name).open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def digest(*parts):
    h = hashlib.sha256()
    for part in parts:
        if isinstance(part, Path):
            with part.open("rb") as f:
                h.update(hashlib.file_digest(f, "sha256").digest())
        else:
            h.update(json.dumps(part, sort_keys=True).encode())
    return h.hexdigest()


def collection_id():
    DATA.mkdir(parents=True, exist_ok=True)
    marker = DATA / "collection_id"
    if not marker.exists():
        # Publish a complete ID once, even on simultaneous first connections.
        with tempfile.NamedTemporaryFile(dir=DATA, mode="w") as f:
            f.write(uuid.uuid4().hex + "\n")
            f.flush()
            try:
                marker.hardlink_to(f.name)
            except FileExistsError:
                pass
    return uuid.UUID(marker.read_text().strip()).hex
