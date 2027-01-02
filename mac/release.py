"""Local by default. Only explicit, mutually exclusive actions use external services."""

import argparse
import fcntl
import hashlib
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from ffmpeg_release import VERSION, prepare_ffmpeg

BUILD = Path("mac/.build")
APP = BUILD / "distribution/Afterkey.app"
REPO = "samkcarlile/afterkey"
SOURCE = f"FFmpeg-{VERSION}-source.zip"


def run(*args):
    print("+", *args, flush=True)
    subprocess.run(args, check=True)


def read(*args):
    return subprocess.check_output(args, text=True).strip()


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def local_checks():
    if (
        platform.system() != "Darwin"
        or platform.machine() != "arm64"
        or int(platform.mac_ver()[0].split(".")[0]) < 15
    ):
        yield "Use Apple Silicon on macOS 15 or newer."
    for tool in [
        "git",
        "swift",
        "cargo",
        "rustc",
        "ffmpeg",
        "make",
        "codesign",
        "hdiutil",
        "ditto",
        "sandbox-exec",
        "plutil",
        "shasum",
        "strip",
        "install_name_tool",
        "otool",
        "lipo",
        "vtool",
    ]:
        if not shutil.which(tool):
            yield f"Missing {tool}. See README setup and select full Xcode."
    if not shutil.which("xcrun") or subprocess.call(
        ["xcrun", "--find", "coremlcompiler"], stdout=subprocess.DEVNULL
    ):
        yield "Select full Xcode with coremlcompiler."
    if subprocess.call([sys.executable, "-c", "import mido, soundfile, pytest"]):
        yield "Restore the project Python environment with ./setup."
    for member in ("s42", "s137"):
        if (
            not (
                Path("adapters/kasper/.cache") / f"{member}.mlpackage/Manifest.json"
            ).is_file()
            or not (Path("kit/.build/models") / f"{member}.mlmodelc").is_dir()
        ):
            yield f"Missing {member}. Run ./afterkey prepare."
    for key, expected in json.loads(Path("lab/samples.json").read_text()).items():
        sample = Path(".lab/samples") / key
        if key.startswith("salamander/") and (
            not sample.is_file() or digest(sample) != expected
        ):
            yield f"Restore {key} with ./setup."
    if shutil.which("rustc"):
        docs = (
            Path(read("rustc", "--print", "sysroot"))
            / "share/doc/rust/COPYRIGHT-library.html"
        )
        if not docs.is_file():
            yield "Install rust-docs for the active Rust toolchain."
    archive = BUILD / "ffmpeg.tar.xz"
    if not archive.is_file():
        yield "Run ./mac/build-audio once to cache the pinned FFmpeg archive."
    elif f"{digest(archive)}  ffmpeg.tar.xz" not in Path("mac/build-audio").read_text():
        yield "FFmpeg archive checksum mismatch. Quarantine it and rerun ./mac/build-audio."
    if not all(
        (Path(".lab/suite") / name).is_file()
        for name in ["salamander.wav", "fluid-room.m4a"]
    ):
        yield "Generate synthetic fixtures with ./piano fixtures."


def inputs_digest():
    paths = [
        "adapters/kasper/assets.json",
        "kit/rust/Cargo.lock",
        "lab/samples.json",
        "mac/package.py",
        "mac/build-audio",
        "mac/Notices.md",
        "mac/ffmpeg.md",
        "mac/ffmpeg_release.py",
        "mac/licenses.py",
        "mac/Resources/Afterkey.icns",
    ]
    pins = "".join(f"{digest(Path(path))}  {path}\n" for path in paths)
    return hashlib.sha256(pins.encode()).hexdigest()


def blockers(version, draft=False):
    review = json.loads(Path("mac/clearance.json").read_text())
    if review.get("version") != version or not version:
        yield "No matching release version in mac/clearance.json."
    for field in (
        "kasper_decoder_permission",
        "kasper_converted_ensemble_permission",
        "distribution_review",
    ):
        if not re.fullmatch(r"[0-9a-f]{64}", str(review.get(field))):
            yield f"Missing reviewed evidence SHA-256 for {field}. See mac/Redistribution.md."
    current = inputs_digest()
    if review.get("inputs_sha256") != current:
        yield f"Review distribution inputs. Current inputs_sha256 is {current}."
    if "Local use only" in Path("mac/Notices.md").read_text():
        yield "Replace the local-only Kasper warning with approved terms."
    if (
        read("git", "status", "--porcelain")
        or read("git", "rev-parse", "--is-shallow-repository") != "false"
    ):
        yield "Use a clean, full Git checkout."
    identity = os.getenv("AFTERKEY_SIGN_IDENTITY", "")
    if not re.fullmatch(r"Developer ID Application: .+ \([A-Z0-9]{10}\)", identity):
        yield "Set AFTERKEY_SIGN_IDENTITY to the full Developer ID Application name."
    elif f'"{identity}"' not in read(
        "security", "find-identity", "-v", "-p", "codesigning"
    ):
        yield "Developer ID identity unavailable. Check your login Keychain and private key."
    bundle = os.getenv("AFTERKEY_BUNDLE_ID", "")
    if not re.fullmatch(
        r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+){2,}", bundle
    ) or bundle.startswith("local."):
        yield "Set AFTERKEY_BUNDLE_ID to a permanent reverse-DNS identifier."
    if not draft and not re.fullmatch(
        r"[A-Za-z0-9_.-]+", os.getenv("AFTERKEY_NOTARY_PROFILE", "")
    ):
        yield "Set AFTERKEY_NOTARY_PROFILE to a stored Keychain profile name."
    for tool in ("notarytool", "stapler"):
        if not shutil.which("xcrun") or subprocess.call(
            ["xcrun", "--find", tool], stdout=subprocess.DEVNULL
        ):
            yield f"Missing Xcode tool {tool}."


def notarize(image, work):
    auth = ["--keychain-profile", os.environ["AFTERKEY_NOTARY_PROFILE"]]
    print("Submitting signed disk image to Apple…")
    result = subprocess.run(
        [
            "xcrun",
            "notarytool",
            "submit",
            image,
            *auth,
            "--wait",
            "--timeout",
            "45m",
            "--output-format",
            "json",
        ],
        text=True,
        check=False,
        stdout=subprocess.PIPE,
    )
    (work / "submission.json").write_text(result.stdout)
    try:
        response = json.loads(result.stdout)
    except ValueError:
        raise SystemExit(
            f"No usable notary response. Check credentials and {work}/submission.json."
        )
    job = response.get("id", "")
    status = response.get("status")
    print("Apple submission", job, status, response.get("message", ""))
    if not re.fullmatch(r"[0-9a-fA-F-]{36}", job):
        raise SystemExit(
            "Missing notarization ID. Check notarytool history before retrying."
        )
    if status in ("Accepted", "Invalid", "Rejected"):
        log = work / "notary-log.json"
        run("xcrun", "notarytool", "log", job, log, *auth)
        for issue in json.loads(log.read_text()).get("issues") or []:
            print(issue.get("severity"), issue.get("path"), issue.get("message"))
    if result.returncode or status != "Accepted":
        raise SystemExit(
            f"Notarization failed or pending. Inspect {work} and check notarytool info {job}."
        )
    run("xcrun", "stapler", "staple", image)
    verify_final(image)
    return job


def verify_final(image):
    run("xcrun", "stapler", "validate", image)
    run("./mac/dmg", "--verify", image)
    run(
        "spctl",
        "--assess",
        "--type",
        "open",
        "--context",
        "context:primary-signature",
        "--verbose=4",
        image,
    )


def notes(version, build, local):
    title = (
        "LOCAL ONLY — ad hoc signed, unnotarized. Do not distribute.\n\n"
        if local
        else ""
    )
    return (
        title
        + f"""# Afterkey {version} (build {build})

Transcribe piano recordings on your Mac with both Kasper ensemble models.
Compare the original with the piano preview and drag MIDI into your DAW.
No model setup or network connection required.

**Apple Silicon · macOS 15 or later.** Quit any running copy, open the DMG,
drag Afterkey to Applications and launch it there. Drop a recording on the
menu bar icon. Existing native libraries are preserved.

Download the DMG, source ZIP and SHA256SUMS.txt together and run
`shasum -a 256 -c SHA256SUMS.txt` in that folder to verify both files.

Includes [FFmpeg](https://ffmpeg.org/) {VERSION} under LGPL 2.1 or later.
Corresponding source and build instructions are in **{SOURCE}**.
See Contents/Resources/Notices in the app for all credits and terms.
"""
    )


def checksums(image):
    paths = [image, image.parent / SOURCE]
    return "".join(f"{digest(path)}  {path.name}\n" for path in paths)


def draft(image, version, build, commit, tested):
    folder = image.parent
    sums = folder / "SHA256SUMS.txt"
    body = folder / "Release.md"
    record = json.loads((folder / "manifest.json").read_text())
    files = [image, folder / SOURCE, sums, body]
    if (
        any(p.is_symlink() or not p.is_file() for p in files)
        or record.get("commit") != commit
        or record.get("mode") != "notarized"
        or record.get("version") != version
        or record.get("build") != build
    ):
        raise SystemExit("Expected an intact notarized candidate from this commit.")
    if (
        tested != digest(image)
        or sums.read_text() != checksums(image)
        or record["checksums"] != sums.read_text()
        or body.read_text() != notes(version, build, False)
    ):
        raise SystemExit(
            "Candidate changed or clean Mac SHA-256 mismatch. Stop and investigate."
        )
    verify_final(image)
    tag = f"v{version}"
    repo = f"github.com/{REPO}"
    run("gh", "auth", "status", "--hostname", "github.com")
    api = ["gh", "api", "--hostname", "github.com"]
    base = f"repos/{REPO}/git"
    target = json.loads(read(*api, f"{base}/ref/tags/{tag}"))["object"]
    if target["type"] == "tag":  # Peel an annotated tag.
        target = json.loads(read(*api, f"{base}/tags/{target['sha']}"))["object"]
    if target["type"] != "commit" or target["sha"] != commit:
        raise SystemExit("Remote tag does not match the tested commit.")
    run(
        "gh",
        "release",
        "create",
        tag,
        "--repo",
        repo,
        "--draft",
        "--verify-tag",
        "--title",
        f"Afterkey {version}",
        "--notes-file",
        body,
        *files[:3],
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("version", nargs="?", help="MAJOR.MINOR.PATCH")
    parser.add_argument(
        "--build", help="positive integer, defaults to Git commit count"
    )
    actions = parser.add_mutually_exclusive_group()
    actions.add_argument(
        "--doctor",
        action="store_true",
        help="local prerequisites and external blockers only",
    )
    actions.add_argument(
        "--notarize", action="store_true", help="sign, timestamp and upload to Apple"
    )
    actions.add_argument(
        "--github-draft",
        metavar="TESTED_DMG_SHA256",
        help="upload existing clean-Mac-tested candidate to GitHub as a draft",
    )
    args = parser.parse_args()
    version = args.version
    if not (args.doctor and version is None) and not re.fullmatch(
        r"(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}", version or ""
    ):
        parser.error("expected a version like 0.2.0")
    build = (
        args.build
        if args.build is not None
        else read("git", "rev-list", "--count", "HEAD")
    )
    if not re.fullmatch("[1-9][0-9]*", build):
        parser.error("expected a positive build number")
    external = args.notarize or args.github_draft is not None
    if args.github_draft is not None and not re.fullmatch(
        "[0-9a-f]{64}", args.github_draft
    ):
        parser.error("supply the SHA-256 of the exact DMG tested on a clean Mac")
    problems = list(local_checks())
    for problem in problems:
        print("LOCAL:", problem)
    if args.doctor or external:
        blocked = list(blockers(version, bool(args.github_draft)))
        if not shutil.which("gh") and not args.notarize:
            blocked.append("Install GitHub CLI before preparing a draft.")
        for problem in blocked:
            print("BLOCKED:", problem)
        if external and blocked:
            raise SystemExit("No external action taken.")
    if problems:
        raise SystemExit("Fix local prerequisites first. See mac/Beta.md.")
    if args.doctor:
        print(
            "Local prerequisites present. Default build",
            build,
            "· service access untested.",
        )
        return
    os.environ.update(AFTERKEY_VERSION=version, AFTERKEY_BUILD=build)
    if not external:
        os.environ["AFTERKEY_SIGN_IDENTITY"] = "-"
        os.environ.pop("AFTERKEY_BUNDLE_ID", None)
        print("LOCAL ONLY · no distribution, Apple submission or GitHub operations")
    commit = read("git", "rev-parse", "HEAD")
    mode = "notarized" if external else "local"
    root = BUILD / "releases" / mode
    root.mkdir(parents=True, exist_ok=True)
    dest = root / f"{version}-{build}"
    label = version if external else f"{version}-local-{build}"
    name = f"Afterkey-{label}-arm64.dmg"
    if args.github_draft:
        draft(dest / name, version, build, commit, args.github_draft)
        return
    if external and dest.exists():
        raise SystemExit("Candidate already exists. Choose a new --build.")
    work = Path(tempfile.mkdtemp(prefix="pending-", dir=root))
    print("Working directory", work)
    run(
        sys.executable,
        "-m",
        "pytest",
        "-q",
        "tests/test_mac_release.py",
        "tests/test_mac_signing.py",
        "tests/test_mac_licenses.py",
    )
    run("./mac/release-tests")
    prepare_ffmpeg(work)
    run("./mac/package", version, build)
    run(sys.executable, "mac/test-package.py", APP)
    run("./mac/dmg", "--stage", work)
    image = work / name
    if external and (
        read("git", "status", "--porcelain")
        or commit != read("git", "rev-parse", "HEAD")
    ):
        raise SystemExit("Checkout changed during build. Refusing submission.")
    job = notarize(image, work) if external else None
    sums = checksums(image)
    (work / "SHA256SUMS.txt").write_text(sums)
    subprocess.run(
        ["shasum", "-a", "256", "-c", "SHA256SUMS.txt"], cwd=work, check=True
    )
    (work / "Release.md").write_text(notes(version, build, not external))
    record = {
        "mode": mode,
        "version": version,
        "build": build,
        "commit": commit,
        "submission": job,
        "checksums": sums,
    }
    (work / "manifest.json").write_text(json.dumps(record, indent=2) + "\n")
    if dest.exists():
        dest = root / f"{version}-{build}-{work.name.removeprefix('pending-')}"
    work.rename(dest)
    print(mode, dest.resolve(), "\n" + sums)


if __name__ == "__main__":
    BUILD.mkdir(exist_ok=True)
    with (BUILD / "release.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            sys.exit("Another release is running.")
        try:
            main()
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            sys.exit(f"Release stopped: {error}")
