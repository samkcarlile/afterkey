"""Sign and verify the app, each nested Mach-O and the outer disk image."""

import os
import plistlib
import re
import subprocess
import sys
from pathlib import Path

IDENTITY = os.environ.get("AFTERKEY_SIGN_IDENTITY", "-")
LOCAL = IDENTITY == "-"
BUNDLE_ID = os.environ.get("AFTERKEY_BUNDLE_ID", "local.pianolab.Afterkey")
TEAM = re.fullmatch(r"Developer ID Application: .+ \(([A-Z0-9]{10})\)", IDENTITY)

if not LOCAL and not TEAM:
    sys.exit("Use the full Developer ID Application identity including (TEAMID), or -")
if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", BUNDLE_ID):
    sys.exit("Expected a reverse-DNS AFTERKEY_BUNDLE_ID")


def items(app):
    contents = app / "Contents"
    yield contents / "MacOS/ffmpeg", BUNDLE_ID + ".ffmpeg"
    yield contents / "Frameworks/libafterkey_kasper.dylib", BUNDLE_ID + ".kasper"
    yield app, BUNDLE_ID


def sign(path, identifier):
    command = ["codesign", "--force", "--sign", IDENTITY, "--identifier", identifier]
    if not LOCAL:
        command += ["--timestamp"]
        if path.suffix != ".dmg":
            command += ["--options", "runtime"]
    subprocess.run([*command, path], check=True)


def verify(path, identifier):
    command = ["codesign", "--verify", "--strict"]
    if path.suffix == ".app":
        command += ["--deep"]
    if TEAM:
        # Require Apple's Developer ID intermediate and Application leaf.
        command += [
            (
                "-R=anchor apple generic and "
                "certificate 1[field.1.2.840.113635.100.6.2.6] exists and "
                "certificate leaf[field.1.2.840.113635.100.6.1.13] exists and "
                f'certificate leaf[subject.OU] = "{TEAM[1]}"'
            )
        ]
    subprocess.run([*command, path], check=True)
    details = subprocess.check_output(
        ["codesign", "-dvvv", path], stderr=subprocess.STDOUT, text=True
    )
    expected = [f"Identifier={identifier}"]
    if LOCAL:
        expected.append("Signature=adhoc")
    else:
        expected.append(f"Authority={IDENTITY}")
        if not re.search(r"^Timestamp=.+$", details, re.MULTILINE):
            sys.exit(f"Missing secure timestamp for {path}")
        if path.suffix != ".dmg":
            expected.append(f"TeamIdentifier={TEAM[1]}")
            if not re.search(r"flags=\S+\(runtime\)", details):
                sys.exit(f"Missing hardened runtime for {path}")
    for line in expected:
        if line not in details.splitlines():
            sys.exit(f"Signature mismatch for {path}, expected {line}")


def verify_app(app):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    expected = {"CFBundleIdentifier": BUNDLE_ID, "AfterkeyLocalBuild": LOCAL}
    if "AFTERKEY_VERSION" in os.environ:
        expected["CFBundleShortVersionString"] = os.environ["AFTERKEY_VERSION"]
    if "AFTERKEY_BUILD" in os.environ:
        expected["CFBundleVersion"] = os.environ["AFTERKEY_BUILD"]
    for key, value in expected.items():
        if info.get(key) != value:
            sys.exit(f"Unexpected {key} in {app}, expected {value!r}. Repackage first.")
    for path, identifier in items(app):
        verify(path, identifier)


if __name__ == "__main__":
    action, filename = sys.argv[1:]
    image = Path(filename)
    if image.suffix != ".dmg" or action not in {"sign", "verify"}:
        sys.exit("Expected sign|verify IMAGE.dmg")
    if not LOCAL:
        if action == "sign":
            sign(image, BUNDLE_ID + ".dmg")
        verify(image, BUNDLE_ID + ".dmg")
