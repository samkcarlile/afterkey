"""Prepare Rust notices from the same locked, local inputs as kit/build-engine."""

import hashlib
import os
import shutil
import subprocess
import tarfile
import tomllib
from pathlib import Path

CARGO_HOME = Path("adapters/kasper/.cache/cargo").resolve()
# Review new license expressions and their accompanying files before adding them.
TERMS = {
    "MIT": ["LICENSE-MIT"],
    "MIT OR Apache-2.0": ["LICENSE-MIT", "LICENSE-APACHE"],
    "Apache-2.0 OR MIT": ["LICENSE-MIT", "LICENSE-APACHE"],
    "MIT/Apache-2.0": ["LICENSE-MIT", "LICENSE-APACHE"],
    "Unlicense OR MIT": ["UNLICENSE", "LICENSE-MIT"],
    "(MIT OR Apache-2.0) AND Unicode-3.0": [
        "LICENSE-MIT",
        "LICENSE-APACHE",
        "LICENSE-UNICODE",
    ],
    "BSD-2-Clause OR Apache-2.0 OR MIT": [
        "LICENSE-BSD",
        "LICENSE-APACHE",
        "LICENSE-MIT",
    ],
}


def crate_notice(crate, checksum):
    # Read only the published text files. Never unpack archives into the app.
    archives = list((CARGO_HOME / "registry/cache").glob(f"*/{crate}.crate"))
    if (
        len(archives) != 1
        or hashlib.sha256(archives[0].read_bytes()).hexdigest() != checksum
    ):
        raise SystemExit(
            f"Missing, ambiguous or modified Cargo archive for {crate}. Check kit/rust/Cargo.lock."
        )
    with tarfile.open(archives[0]) as archive:

        def read(filename):
            return archive.extractfile(f"{crate}/{filename}").read().decode()

        license_id = tomllib.loads(read("Cargo.toml"))["package"].get("license")
        prefixes = ("LICENSE", "COPYING", "UNLICENSE", "COPYRIGHT", "NOTICE", "AUTHORS")
        paths = (Path(item.name) for item in archive if item.isfile())
        files = sorted(
            path.name
            for path in paths
            if path.parent == Path(crate) and path.name.upper().startswith(prefixes)
        )
        if license_id not in TERMS or not set(TERMS[license_id]).issubset(files):
            raise SystemExit(
                f"Review {crate} license ({license_id}) and notices in mac/licenses.py."
            )
        # Some files credit additional authors, e.g. serde_json's lexical module.
        credits = {
            line.removeprefix("// ").split(" See the COPYRIGHT")[0]
            for item in archive
            if item.isfile()
            and item.name.startswith(f"{crate}/src/")
            and item.name.endswith(".rs")
            for line in archive.extractfile(item).read().decode().splitlines()
            if line.lower().startswith("// copyright ")
        }
        header = "\n".join([f"## {crate} ({license_id})", *sorted(credits)])
        return (
            header
            + "\n"
            + "".join(f"\n{filename}\n\n{read(filename)}\n" for filename in files)
        )


def bundle_rust(destination):
    sysroot = subprocess.check_output(
        ["rustc", "--print", "sysroot"], text=True
    ).strip()
    copyright_file = Path(sysroot) / "share/doc/rust/COPYRIGHT-library.html"
    if not copyright_file.is_file():
        raise SystemExit(
            "Missing Rust standard library notices. Install rust-docs for the active toolchain."
        )
    tree = subprocess.check_output(
        [
            "cargo",
            "tree",
            "--manifest-path",
            "kit/rust/Cargo.toml",
            "--frozen",
            "--edges",
            "normal,build",
            "--prefix",
            "none",
            "--charset",
            "ascii",
        ],
        env={**os.environ, "CARGO_HOME": str(CARGO_HOME)},
        text=True,
    )
    lock = tomllib.loads(Path("kit/rust/Cargo.lock").read_text())
    checksums = {
        f"{p['name']}-{p['version']}": p["checksum"]
        for p in lock["package"]
        if p.get("source") == "registry+https://github.com/rust-lang/crates.io-index"
    }
    root, *dependencies = tree.splitlines()
    if not root.startswith("afterkey-kasper ") or not dependencies:
        raise SystemExit("Unexpected Rust dependency graph. Review mac/licenses.py.")
    crates = set()
    for line in dependencies:
        name, version, *_ = line.split()
        crate = f"{name}-{version.removeprefix('v')}"
        if crate not in checksums:
            raise SystemExit(f"Review non-registry Rust dependency {crate}.")
        crates.add(crate)
    notices = [crate_notice(crate, checksums[crate]) for crate in sorted(crates)]
    destination.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(copyright_file, destination / copyright_file.name)
    rustc = subprocess.check_output(["rustc", "--version"], text=True)
    (destination / "Crates.txt").write_text(rustc + "\n" + "\n".join(notices))
