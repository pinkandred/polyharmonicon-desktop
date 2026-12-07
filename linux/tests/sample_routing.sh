#!/usr/bin/env bash
# Sample routing + CLEAR through the real instrument, two processes: A exercises every engine and saves, B is a fresh process that reloads.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"; SCR="$ROOT/build/check/route"; rm -rf "$SCR"; mkdir -p "$SCR"
gcc tests/sample_routing.c -o "$SCR/route" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
export XDG_DATA_HOME="$SCR/data"; mkdir -p "$XDG_DATA_HOME"
"$SCR/route" A | grep -E "^(ok|FAIL|SAMPLE)"
"$SCR/route" B | grep -E "^(ok|FAIL|SAMPLE)"
echo "SAMPLE ROUTING E2E: ALL OK"
