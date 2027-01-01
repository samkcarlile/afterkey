import shutil
import subprocess
from pathlib import Path


def test_cleanup_levels(tmp_path):
    root = tmp_path / "sample checkout"
    root.mkdir()
    script = root / "clean"
    shutil.copy(Path(__file__).resolve().parents[1] / "clean", script)

    def run(*args):
        return subprocess.run(
            [script, *args], cwd=tmp_path, capture_output=True, check=False
        )

    keep = [
        ".lab/clips/take",
        "mac/.build/images/latest.dmg",
        "adapters/kasper/weights/model.tgz",
        "adapters/transkun/upstream/code",
    ]
    env = [
        ".venv/bin/python",
        "adapters/kasper/.venv/bin/python",
        "web/node_modules/vite",
    ]
    cache = [".uv-cache/wheel", "adapters/transkun/.uv-cache/wheel"]
    build = ["mac/.build/decoder/object", "web/dist/index.html"]

    def intact(paths):
        return all((root / name).is_file() for name in paths)

    for name in keep + env + cache + build:
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.touch()
    (root / "mac/.build/release").symlink_to("images")
    assert run("--deep", "--dry-run").returncode == 0
    assert run("--unknown").returncode != 0
    assert intact(build + cache + env + keep)
    assert run().returncode == 0
    assert intact(cache + env + keep) and not any((root / p).exists() for p in build)
    assert run("--caches").returncode == 0
    assert intact(env + keep) and not any((root / p).exists() for p in cache)
    assert run("--deep").returncode == 0
    assert intact(keep) and not any((root / p).exists() for p in env)
    assert run().returncode == 0

    (root / "mac/.build").rename(root / "elsewhere")
    (root / "mac/.build").symlink_to(root / "elsewhere")
    assert run().returncode != 0
