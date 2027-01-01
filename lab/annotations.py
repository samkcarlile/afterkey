"""Validated, optimistic edits to a recording's complete annotation list."""

from pathlib import Path
from typing import Literal

from pydantic import BaseModel, Field, TypeAdapter

from .store import digest, load, lock, save


class Annotation(
    BaseModel, strict=True, allow_inf_nan=False, extra="forbid", frozen=True
):
    pitch: int = Field(ge=21, le=108)
    start: float = Field(ge=0)
    end: float = Field(gt=0)
    text: str
    model: str
    kind: Literal["missing", "incorrect"]


class Conflict(Exception):
    """Another writer changed the flags or their revision is unknown."""


class InvalidAnnotation(ValueError):
    """An edit must refer to a nonempty time interval."""


_flags = TypeAdapter(list[Annotation])


def _state(items):
    flags = _flags.validate_python(items)
    if any(flag.end <= flag.start for flag in flags):
        raise InvalidAnnotation("Empty annotation")
    data = [flag.model_dump() for flag in flags]
    return {"annotations": data, "annotation_revision": digest(data)}


def read(root: Path):
    """A failed read never grants a revision that can authorize a write."""
    path = root / "annotations.json"
    try:
        return _state(load(path))
    except FileNotFoundError:
        if not path.is_symlink():
            return _state([])
    except (ValueError, OSError):
        pass
    return {"annotations": [], "annotation_revision": None}


def replace(root: Path, items: list[Annotation], revision: str):
    state = _state(items)
    with lock("annotations-" + root.name):
        if not revision or revision != read(root)["annotation_revision"]:
            raise Conflict(
                "Flags changed or unavailable. Review the latest flags before saving again."
            )
        save(root / "annotations.json", state["annotations"])
    return state
