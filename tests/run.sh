#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

FILESS_TEST_FILE="$ROOT/tests/run.lua" nvim --headless --clean -u NONE \
  --cmd "set rtp+=$ROOT" \
  -c "lua local ok, err = pcall(dofile, vim.env.FILESS_TEST_FILE); if not ok then print('SCRIPT ERROR: ' .. tostring(err)); vim.cmd('cq') end"
