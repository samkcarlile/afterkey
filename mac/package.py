"""Assemble only distribution inputs in a new bundle, then sign inside out."""

import hashlib
import json
import plistlib
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

stage, swift = map(Path, sys.argv[1:3])
version, build = sys.argv[3:]
if (
    not re.fullmatch(r"(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}", version)
    or not build.isdecimal()
):
    sys.exit("Expected a release version and numeric build")
app = stage / "Afterkey.app"
contents = app / "Contents"
root = contents / "Resources"
python = Path(sys.base_prefix)
ffmpeg = Path("mac/.build/ffmpeg-7.1.1")
adapter = Path("adapters/kasper")


def copy(src, dest):
    dest.parent.mkdir(exist_ok=True, parents=True)
    shutil.copyfile(src, dest)
    shutil.copymode(src, dest)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


copy(swift, contents / "MacOS/Afterkey")
subprocess.run(["strip", "-S", contents / "MacOS/Afterkey"], check=True)
info = plistlib.loads(Path("mac/Info.plist").read_bytes())
release = json.loads(Path("mac/ensemble.json").read_text())
if release["version"] != json.loads((adapter / "assets.json").read_text())["version"]:
    raise ValueError("Update the ensemble download metadata")
copy("mac/ensemble.json", root / "mac/ensemble.json")
info.update(
    ModelBytes=release["bytes"],
    CFBundleShortVersionString=version,
    CFBundleVersion=build,
    Standalone=True,
)
(contents / "Info.plist").write_bytes(plistlib.dumps(info))
copy("mac/Resources/Afterkey.icns", root / "Afterkey.icns")
copy("mac/runtime.py", root / "runtime.py")
for name in ("service", "diagnostics", "model_setup"):
    file = Path(f"mac/{name}.py")
    copy(file, root / file)
for name in [
    "__init__",
    "annotations",
    "api",
    "audio",
    "jobs",
    "listening",
    "locations",
    "pipeline",
    "recent",
    "recordings",
    "results",
    "samples",
    "store",
    "workers",
]:
    copy(f"lab/{name}.py", root / f"lab/{name}.py")
copy("lab/samples.json", root / "lab/samples.json")
sys.path.insert(0, str(Path.cwd()))
from lab import samples

for k in range(21, 109, 3):
    samples.fetch(("salamander", k))
    file = Path(f"samples/salamander/{k}.mp3")
    copy(Path(".lab") / file, root / file)
shutil.copytree("web/dist", root / "web")
for file in ("bin/python3.12", "lib/libpython3.12.dylib"):
    copy(python / file, root / file)
shutil.copytree(
    python / "lib/python3.12",
    root / "lib/python3.12",
    ignore=shutil.ignore_patterns(
        "site-packages",
        "__pycache__",
        "test",
        "ensurepip",
        "idlelib",
        "tkinter",
        "config-*",
    ),
)
for config in (root / "lib/python3.12").glob("_sysconfigdata*.py"):
    config.write_text(config.read_text().replace(str(python), "/python"))
for group in ("api", "kasper"):
    shutil.copytree(
        stage / group,
        root / group,
        ignore=shutil.ignore_patterns("__pycache__", "bin", "*.pyc", ".lock", "tests"),
    )
for name in ("ffmpeg", "ffprobe"):
    copy(ffmpeg / name, root / "bin" / name)
for name in ("LICENSE.md", "COPYING.LGPLv2.1"):
    copy(ffmpeg / name, root / "Notices/FFmpeg" / name)
copy("LICENSE", root / "Notices/Afterkey-MIT.txt")
copy("docs/assets.md", root / "Notices/assets.md")
copy("mac/Notices.md", root / "Notices/README.md")
for name in (
    "worker.py",
    "probabilities.py",
    "assets.json",
    "options.json",
    "requirements.txt",
):
    copy(adapter / name, root / adapter / name)
for name in [
    "infer",
    "labels",
    "eval_metrics",
    "model",
    "rope",
    "audio_to_midi_dataset",
    "checkpointing",
    "optim_utils",
    "normuon",
    "losses",
    "stems",
]:
    copy(stage / f"{name}.py", root / adapter / "upstream" / f"{name}.py")
decoder = root / "kasper/modelutil.so"
copy("mac/.build/decoder/release/libmodelutil.dylib", decoder)
subprocess.run(
    ["install_name_tool", "-id", "@loader_path/modelutil.so", decoder], check=True
)


def sign(file):
    if file.suffix == ".dylib" or file.name == "_message.abi3.so":
        subprocess.run(
            ["install_name_tool", "-id", "@loader_path/" + file.name, file],
            check=True,
            stderr=subprocess.PIPE,
        )
    deps = subprocess.check_output(["otool", "-arch", "arm64", "-L", file], text=True)
    if not any(line.startswith("\t") for line in deps.splitlines()):
        raise ValueError(deps)
    for line in deps.splitlines():
        if line.startswith("\t") and not line.strip().startswith(
            (
                "/usr/lib/",
                "/System/Library/",
                "@loader_path/",
                "@rpath/",
                "@executable_path/",
            )
        ):
            raise ValueError((file, line))
    subprocess.run(
        ["codesign", "-f", "-s", "-", file], check=True, stderr=subprocess.PIPE
    )


native = [
    p
    for p in root.rglob("*")
    if p.suffix in (".so", ".dylib") or p.parent == root / "bin"
]
native.append(contents / "MacOS/Afterkey")
with ThreadPoolExecutor(8) as pool:
    list(pool.map(sign, native))
files = {
    str(p.relative_to(root)): sha(p)
    for p in [decoder, *(root / adapter).rglob("*")]
    if p.is_file()
}
commit = json.loads((adapter / "assets.json").read_text())["commit"]
(root / "manifest.json").write_text(json.dumps({"commit": commit, "files": files}))
subprocess.run(["codesign", "-f", "-s", "-", app], check=True)
subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True)
dest = Path("mac/.build/distribution/Afterkey.app")
dest.parent.mkdir(exist_ok=True)
if dest.exists():
    dest.rename(stage / "previous.app")
app.rename(dest)
print(dest.resolve())
