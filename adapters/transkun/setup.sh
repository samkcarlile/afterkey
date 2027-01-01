#!/bin/sh
set -eu
cd "$(dirname "$0")"
export UV_CACHE_DIR="${UV_CACHE_DIR:-$PWD/.uv-cache}"
uv sync --frozen --python 3.12
.venv/bin/python install.py
