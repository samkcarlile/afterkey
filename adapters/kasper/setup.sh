#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export UV_CACHE_DIR="${UV_CACHE_DIR:-$PWD/../../.uv-cache}"
export CARGO_HOME="$PWD/.cache/cargo"
export UV_HTTP_TIMEOUT=600
[[ -x .venv/bin/python ]] || uv venv --python 3.12
asset() {
    .venv/bin/python -c 'import json, sys; print(json.load(open("assets.json"))[sys.argv[1]])' "$1"
}
revision=$(asset commit)
sha=$(asset archive)
version=$(asset version)
repo=https://github.com/kasper0406/audio-to-midi
if [[ ! -d upstream/.git ]]; then
    git init -q upstream
    git -C upstream fetch --depth=1 "$repo" "$revision"
    git -C upstream checkout --detach FETCH_HEAD
fi
head=$(git -C upstream rev-parse HEAD)
changes=$(git -C upstream --no-optional-locks status --porcelain -uall)
if [[ "$head" != "$revision" || -n "$changes" ]]; then
    echo "Expected a clean upstream checkout of $revision" >&2
    exit 1
fi
mkdir -p weights
if [[ ! -f weights/model.tgz ]]; then
    curl -fsSL --retry 3 "$repo/releases/download/$version/Audio2Midi_JaxCheckpoint_${version}_Ensemble.tgz" -o weights/download.part
    mv weights/download.part weights/model.tgz
fi
echo "$sha  weights/model.tgz" | shasum -a 256 -c -
tar -xzf weights/model.tgz -C weights
uv pip install --python .venv/bin/python -r requirements.txt ./upstream/rust-plugins
.venv/bin/python -c 'import worker, infer; print("Kasper imports OK")'
