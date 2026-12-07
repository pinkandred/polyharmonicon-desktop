#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"; SCR="$ROOT/build/check/auto"; rm -rf "$SCR"; mkdir -p "$SCR/data"
gcc tests/autosample.c -o "$SCR/autosample" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
XDG_DATA_HOME="$SCR/data" "$SCR/autosample" | grep -E "^(ok|FAIL|AUTOSAMPLE)"
