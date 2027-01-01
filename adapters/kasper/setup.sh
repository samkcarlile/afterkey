#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export UV_CACHE_DIR="${UV_CACHE_DIR:-$PWD/../../.uv-cache}"
export CARGO_HOME="$PWD/.cache/cargo"
export UV_HTTP_TIMEOUT=600
revision=c0c014d4bdaf9e30be8c53671386aefab2c9cb92
sha=468440f73177ef643b9bce3a7626e564854de776caf06bd1e33c89333ef7c7a0
repo=https://github.com/kasper0406/audio-to-midi
if [[ ! -d upstream/.git ]]; then
    git init -q upstream
    git -C upstream fetch --depth=1 "$repo" "$revision"
    git -C upstream checkout --detach FETCH_HEAD
fi
if [[ $(git -C upstream rev-parse HEAD) != "$revision" ]] || ! git -C upstream diff --quiet HEAD; then
    echo "Expected a clean upstream checkout of $revision" >&2
    exit 1
fi
mkdir -p weights
if [[ ! -f weights/model.tgz ]]; then
    curl -fsSL --retry 3 "$repo/releases/download/v0.7.0/Audio2Midi_JaxCheckpoint_v0.7.0_Ensemble.tgz" -o weights/download.part
    mv weights/download.part weights/model.tgz
fi
echo "$sha  weights/model.tgz" | shasum -a 256 -c -
tar -xzf weights/model.tgz -C weights
[[ -x .venv/bin/python ]] || uv venv --python 3.12
uv pip install --python .venv/bin/python -r requirements.txt ./upstream/rust-plugins
.venv/bin/python -c 'import worker, infer; print("Kasper imports OK")'
