"""Test the simulated release driver and isolated offline FFmpeg cache."""

import json
import os
import subprocess
import sys
from pathlib import Path

import pytest


@pytest.fixture
def driver(tmp_path, monkeypatch):
    monkeypatch.syspath_prepend(str(Path("mac").resolve()))
    import release

    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(release, "local_checks", list)
    monkeypatch.setattr(
        release, "read", lambda *args: "" if "status" in args else "123"
    )
    monkeypatch.setattr(
        release,
        "prepare_ffmpeg",
        lambda folder: (folder / release.SOURCE).write_bytes(b"source"),
    )
    monkeypatch.setenv(
        "AFTERKEY_SIGN_IDENTITY", "Developer ID Application: Example (ABCDEFGHIJ)"
    )
    monkeypatch.setenv("AFTERKEY_BUNDLE_ID", "org.example.Afterkey")
    monkeypatch.setenv("AFTERKEY_NOTARY_PROFILE", "test")
    monkeypatch.setattr(sys, "argv", ["release", "0.2.0", "--build", "13"])
    calls = []

    def simulate(args, **kwargs):
        args = list(args)
        calls.append(list(args))
        if args[:2] == ["./mac/dmg", "--stage"]:
            folder = args[2]
            label = "-local-13" if os.environ["AFTERKEY_SIGN_IDENTITY"] == "-" else ""
            (folder / f"Afterkey-0.2.0{label}-arm64.dmg").write_bytes(b"image")
        if args[:3] == ["xcrun", "notarytool", "log"]:
            args[4].write_text('{"issues":null}')
        if args[:3] == ["xcrun", "stapler", "staple"]:
            args[3].write_bytes(b"stapled")
        return subprocess.CompletedProcess(
            args,
            0,
            json.dumps(
                {"status": "Accepted", "id": "abcd1234-1234-1234-1234-123456789abc"}
            ),
        )

    monkeypatch.setattr(subprocess, "run", simulate)
    return release, calls


def test_local_ignores_credentials(driver):
    release, calls = driver
    release.main()
    assert os.environ["AFTERKEY_SIGN_IDENTITY"] == "-"
    assert "AFTERKEY_BUNDLE_ID" not in os.environ
    assert not any(c[0] in {"xcrun", "gh", "security", "spctl"} for c in calls)
    folder = release.BUILD / "releases/local/0.2.0-13"
    assert "LOCAL ONLY" in (folder / "Release.md").read_text()
    assert "local-13" in (folder / "SHA256SUMS.txt").read_text()


@pytest.mark.parametrize(
    "args",
    [
        ["0.02.0"],
        ["../0.2.0"],
        ["1.2.3", "--build", "0"],
        ["1.2.3", "--not"],
        ["1.2.3", "--notarize", "--github-draft", "a" * 64],
    ],
)
def test_reject_bad_arguments(driver, args):
    release, calls = driver
    sys.argv[1:] = args
    with pytest.raises(SystemExit):
        release.main()
    assert not calls


@pytest.mark.parametrize("action", [["--notarize"], ["--github-draft", "a" * 64]])
def test_missing_permission_blocks_both(driver, action, monkeypatch):
    release, calls = driver
    monkeypatch.setattr(release, "inputs_digest", lambda: "a" * 64)
    Path("mac").mkdir()
    Path("mac/clearance.json").write_text(
        json.dumps({"version": "0.2.0", "inputs_sha256": "a" * 64})
    )
    Path("mac/Notices.md").write_text("Reviewed")
    monkeypatch.setattr(subprocess, "call", lambda *a, **kw: 0)
    monkeypatch.setattr(
        release,
        "read",
        lambda *a: (
            f'"{os.environ["AFTERKEY_SIGN_IDENTITY"]}"'
            if "security" in a
            else "false"
            if "rev-parse" in a
            else ""
        ),
    )
    monkeypatch.setattr(release.shutil, "which", lambda tool: tool)
    sys.argv.extend(action)
    with pytest.raises(SystemExit, match="No external"):
        release.main()
    assert not calls

    # The same review stops being valid if any pinned input changes.
    review = json.loads(Path("mac/clearance.json").read_text())
    for key in [
        "kasper_decoder_permission",
        "kasper_converted_ensemble_permission",
        "distribution_review",
    ]:
        review[key] = "b" * 64
    Path("mac/clearance.json").write_text(json.dumps(review))
    assert not list(release.blockers("0.2.0"))
    monkeypatch.setattr(release, "inputs_digest", lambda: "c" * 64)
    with pytest.raises(SystemExit, match="No external"):
        release.main()
    assert not calls


@pytest.mark.parametrize("status", ["Invalid", "In Progress", "Rejected", "broken"])
def test_notary_failure(driver, status, monkeypatch, tmp_path):
    release, calls = driver
    original = subprocess.run

    def failed(args, **kwargs):
        result = original(args, **kwargs)
        if args[2] == "submit":
            result.stdout = (
                result.stdout.replace("Accepted", status) if status != "broken" else ""
            )
            result.returncode = 1
        return result

    monkeypatch.setattr(subprocess, "run", failed)
    with pytest.raises(SystemExit):
        release.notarize(tmp_path / "test.dmg", tmp_path)
    assert (tmp_path / "notary-log.json").exists() == (
        status in {"Invalid", "Rejected"}
    )
    assert all(c[1] == "notarytool" for c in calls)


def test_notarize_then_draft(driver, monkeypatch):
    release, calls = driver
    monkeypatch.setattr(release, "blockers", lambda *a: [])
    monkeypatch.setattr(release.shutil, "which", lambda tool: tool)
    sys.argv.append("--notarize")
    release.main()
    assert [c[2] for c in calls if c[0] == "xcrun"] == [
        "submit",
        "log",
        "staple",
        "validate",
    ]
    assert not any(c[0] == "gh" for c in calls)
    folder = release.BUILD / "releases/notarized/0.2.0-13"
    image = next(folder.glob("*.dmg"))
    assert image.read_bytes() == b"stapled"
    assert (folder / "SHA256SUMS.txt").read_text() == release.checksums(image)
    sys.argv[-1:] = ["--github-draft", release.digest(image)]
    tag = {"object": {"type": "commit", "sha": "wrong"}}
    monkeypatch.setattr(
        release, "read", lambda *args: json.dumps(tag) if args[0] == "gh" else "123"
    )
    with pytest.raises(SystemExit, match="Remote tag"):
        release.main()
    tag["object"]["sha"] = "123"
    (folder / release.SOURCE).write_bytes(b"changed")
    with pytest.raises(SystemExit, match="Candidate changed"):
        release.main()
    assert not any(c[:3] == ["gh", "release", "create"] for c in calls)
    (folder / release.SOURCE).write_bytes(b"source")
    release.main()
    command = calls[-1]
    assert command[:4] == ["gh", "release", "create", "v0.2.0"]
    assert "--draft" in command and "--verify-tag" in command
    assert command[-3:] == [image, folder / release.SOURCE, folder / "SHA256SUMS.txt"]


def test_ffmpeg_offline_cache(tmp_path, monkeypatch):
    """Old unversioned caches must neither satisfy nor block a new pin."""
    monkeypatch.syspath_prepend(str(Path("mac").resolve()))
    from ffmpeg_release import ARCHIVE, SOURCE, VERSION

    script = tmp_path / "build-audio"
    script.write_bytes(Path("mac/build-audio").read_bytes())
    cache = tmp_path / ".build"
    cache.mkdir()
    (cache / "ffmpeg.tar.xz").write_bytes(b"old")
    for message in (f"Missing .build/{ARCHIVE.name}", f"{ARCHIVE.name}: FAILED"):
        result = subprocess.run(
            ["bash", script, "--offline"], check=False, text=True, capture_output=True
        )
        assert result.returncode != 0
        assert message in result.stdout + result.stderr
        assert not (cache / SOURCE.name).exists()
        (cache / ARCHIVE.name).write_bytes(b"corrupt")
    assert f"audio={SOURCE}/ffmpeg" in Path("mac/package").read_text()
    for notice in ("mac/Notices.md", "mac/ffmpeg.md"):
        assert f"FFmpeg-{VERSION}-source.zip" in Path(notice).read_text()
