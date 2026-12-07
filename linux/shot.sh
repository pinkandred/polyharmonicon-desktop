#!/usr/bin/env bash
# Offscreen screenshot of the desktop UI: ./shot.sh out.png [WxH] ["script;steps"]  (steps run before the shot)
cd "$(dirname "$0")"
OUT="${1:-/tmp/ph.png}"; SIZE="${2:-1672x941}"; STEPS="${3:-}"
D=$(mktemp -d)
QT_FORCE_STDERR_LOGGING=1 XDG_DATA_HOME="$D" PH_OFFLINE=1 QT_QPA_PLATFORM=offscreen POLYHARMONICON_SIZE="$SIZE" \
  POLYHARMONICON_SCRIPT="wait=500${STEPS:+;$STEPS};wait=400;shot=$OUT;quit" timeout 60 ./build/polyharmonicon 2>&1 | grep -v "^$" | head -30
rm -rf "$D"
