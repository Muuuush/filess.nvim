#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

nvim --headless --clean -u NONE \
  --cmd "set rtp+=$ROOT" \
  -c "luafile $ROOT/tests/run.lua"
