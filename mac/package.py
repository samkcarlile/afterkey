"""Build-time only. Assemble an explicit offline native bundle and sign inside out."""

import hashlib
import json
import plistlib
import re
import shutil
import subprocess
import sys
from pathlib import Path

import signing
from ffmpeg_release import SOURCE as ffmpeg
from ffmpeg_release import component_notices
from licenses import bundle_rust

stage, swift = map(Path, sys.argv[1:3])
version, build = sys.argv[3:]
if not re.fullmatch(
    r"(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}", version
) or not re.fullmatch("[1-9][0-9]*", build):
    sys.exit("Expected a release version and positive numeric build")
app = stage / "Afterkey.app"
contents = app / "Contents"
root = contents / "Resources"
adapter = Path("adapters/kasper")


def copy(src, dest):
    dest.parent.mkdir(exist_ok=True, parents=True)
    shutil.copyfile(src, dest)
    shutil.copymode(src, dest)


def verify(path, expected):
    if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
        sys.exit(f"Missing or unexpected asset: {path}. Check mac/Beta.md.")


binary = contents / "MacOS/Afterkey"
decoder = contents / "Frameworks/libafterkey_kasper.dylib"
tool = contents / "MacOS/ffmpeg"
copy(swift, binary)
copy(Path("mac/.build/native-engine/release") / decoder.name, decoder)
copy(ffmpeg / "ffmpeg", tool)
subprocess.run(["strip", "-S", binary, decoder], check=True)
subprocess.run(
    ["install_name_tool", "-id", "@rpath/" + decoder.name, decoder], check=True
)
info = plistlib.loads(Path("mac/Info.plist").read_bytes())
info.update(
    CFBundleShortVersionString=version,
    CFBundleVersion=build,
    CFBundleIdentifier=signing.BUNDLE_ID,
    AfterkeyLocalBuild=signing.LOCAL,
    Standalone=True,
)
if signing.LOCAL:
    info.update(CFBundleName="Afterkey Local", CFBundleDisplayName="Afterkey Local")
(contents / "Info.plist").write_bytes(plistlib.dumps(info))
copy("mac/Resources/Afterkey.icns", root / "Afterkey.icns")

# Pin the actual exported tensors. Package manifests include random UUIDs
# and the surrounding model metadata includes a conversion date.
models = root / "Models"
models.mkdir()
weights = {
    "s42": "44cc7a6f492d6bbd210aac5347466a238023b394360f5fd21dd6b9ec614a345d",
    "s137": "9b50b98348016b72d0bf84b63ccd6ab57ffafe1dc615f2e7c087c065997f2856",
}
for name, expected in weights.items():
    package = adapter / ".cache" / f"{name}.mlpackage"
    verify(package / "Data/com.apple.CoreML/weights/weight.bin", expected)
    subprocess.run(["xcrun", "coremlcompiler", "compile", package, models], check=True)
    verify(models / f"{name}.mlmodelc/weights/weight.bin", expected)

pins = json.loads(Path("lab/samples.json").read_text())
for key in range(21, 109, 3):
    sample = Path(f".lab/samples/salamander/{key}.mp3")
    verify(sample, pins[f"salamander/{key}.mp3"])
    copy(sample, root / "Salamander" / sample.name)

for name in ("LICENSE.md", "COPYING.LGPLv2.1"):
    copy(ffmpeg / name, root / "Notices/FFmpeg" / name)
copy("mac/ffmpeg.md", root / "Notices/FFmpeg/README.md")
shutil.copyfile("mac/build-audio", root / "Notices/FFmpeg/build-audio")
(root / "Notices/FFmpeg/Components.txt").write_text(component_notices())
copy("LICENSE", root / "Notices/Afterkey-MIT.txt")
copy("mac/Notices.md", root / "Notices/README.md")
copy(adapter / "assets.json", root / "Notices/kasper.json")
copy("kit/rust/Cargo.lock", root / "Notices/Cargo.lock")

bundle_rust(root / "Notices/Rust")

for file in (tool, decoder, binary):
    subprocess.run(["lipo", file, "-verify_arch", "arm64"], check=True)
    commands = subprocess.check_output(["vtool", "-show-build", file], text=True)
    if not re.search(r"minos 15\.0(?:\.0)?$", commands, re.MULTILINE):
        sys.exit(f"Expected macOS 15.0 deployment target for {file}")
    deps = subprocess.check_output(["otool", "-arch", "arm64", "-L", file], text=True)
    linked = [line.strip() for line in deps.splitlines() if line.startswith("\t")]
    if file == decoder and linked and linked[0].startswith(f"@rpath/{decoder.name} "):
        linked.pop(0)  # LC_ID_DYLIB is the decoder's own install name.
    if not linked or any(
        not line.startswith(("/usr/lib/", "/System/Library/")) for line in linked
    ):
        sys.exit(f"Non-portable dependencies: {deps}")
    if bytes(Path.home()) in file.read_bytes():
        sys.exit(f"Private build path in {file}")

for path, identifier in signing.items(app):
    signing.sign(path, identifier)
signing.verify_app(app)
dest = Path("mac/.build/distribution/Afterkey.app")
dest.parent.mkdir(exist_ok=True)
if dest.exists():
    dest.rename(stage / "previous.app")
app.rename(dest)
print(dest.resolve())
