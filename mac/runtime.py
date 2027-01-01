"""Private interpreter entry point. Always run with -IBS."""

import os
import runpy
import sys
from pathlib import Path

root = Path(__file__).resolve().parent
action = sys.argv.pop(1)
os.environ["PATH"] = str(root / "bin") + ":/usr/bin:/bin"
if action == "worker":
    sys.path.extend(map(str, (root / "kasper", root / "adapters/kasper")))
    runpy.run_module("worker", run_name="__main__")
else:
    sys.path.extend(map(str, (root, root / "api")))
    runpy.run_module(
        {
            "library": "lab.locations",
            "serve": "mac.service",
            "doctor": "mac.diagnostics",
            "setup": "mac.model_setup",
        }[action],
        run_name="__main__",
    )
