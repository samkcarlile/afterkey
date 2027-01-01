"""Acquire the pinned model source and verify each checkpoint from its model card."""
import hashlib
import json
import subprocess
from io import BytesIO
from pathlib import Path
from zipfile import ZipFile

assets = json.loads(Path("assets.json").read_text())
commit = assets["commit"]
repo = "https://github.com/Yujia-Yan/Transkun.git"
source = Path("upstream")
if not source.exists():
    subprocess.run(["git", "init", str(source)], check=True)
    subprocess.run(["git", "-C", str(source), "fetch", "--depth=1", repo, commit], check=True)
    subprocess.run(["git", "-C", str(source), "checkout", "--detach", commit], check=True)

git = ["git", "--no-optional-locks", "-C", str(source)]
revision = subprocess.check_output([*git, "rev-parse", "HEAD"], text=True).strip()
if revision != commit or subprocess.check_output([*git, "status", "--porcelain", "-uall"]):
    raise RuntimeError(f"Expected a clean upstream checkout of {commit}")

Path("weights").mkdir(exist_ok=True)
for name, spec in assets["checkpoints"].items():
    archive = None
    for suffix, key, filename in [("pt", "weights", "checkpoint.pt"), ("conf", "conf", "model.conf")]:
        target = Path(f"weights/{name}.{suffix}")
        if target.exists() and hashlib.sha256(target.read_bytes()).hexdigest() == spec[key]:
            continue
        if name == "noext":
            content = (source / "transkun" / "pretrained" / f"2.0.{suffix}").read_bytes()
        else:
            if archive is None:
                url = f"https://drive.usercontent.google.com/download?id={spec['id']}&export=download&confirm=t"
                print(f"Downloading {name}", flush=True)
                archive = ZipFile(BytesIO(subprocess.check_output(["curl", "-fLsS", "--retry", "3", url])))
            member, = [p for p in archive.namelist() if p.endswith("/" + filename)]
            content = archive.read(member)
        if hashlib.sha256(content).hexdigest() != spec[key]:
            raise RuntimeError(f"Unexpected checksum for {target}")
        target.write_bytes(content)
    print(f"Verified {name}")
