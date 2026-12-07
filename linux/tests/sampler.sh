#!/usr/bin/env bash
# SMPL v2 through the real instrument, three processes: A builds and saves, B is a fresh process that reloads, C loads a project stripped of every SMPL v2 key.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"; SCR="$ROOT/build/check/smpl"; rm -rf "$SCR"; mkdir -p "$SCR"
gcc tests/sampler.c -o "$SCR/sampler" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
export XDG_DATA_HOME="$SCR/data"; mkdir -p "$XDG_DATA_HOME"
"$SCR/sampler" A | grep -E "^(ok|FAIL|SAMPLER)"
"$SCR/sampler" B | grep -E "^(ok|FAIL|SAMPLER)"
python3 - <<'PY'
import os, re, json
p = os.environ['XDG_DATA_HOME'] + '/polyharmonicon/Projects/project_3.json'
d = json.load(open(p))
for k in ('trackZones', 'samplerVelFade', 'samplerLegacy'): d.pop(k, None)
for s in d.get('sampleLibrary', []):
    for k in ('fileRelativePathR', 'loopMode', 'loopStart', 'loopEnd', 'crossfade', 'reverse', 'attackMs', 'releaseMs', 'oneShot', 'tuneCents', 'origin', 'createdAt', 'rootDetected'): s.pop(k, None)
json.dump(d, open(p, 'w'))
print("stripped", len(d.get('sampleLibrary', [])), "samples of every SMPL v2 key")
PY
"$SCR/sampler" C | grep -E "^(ok|FAIL|SAMPLER)"
# a sample file that has gone missing: the project still loads, the sample shows MISSING, nothing crashes
rm -f "$XDG_DATA_HOME"/polyharmonicon/Samples/*.wav
"$SCR/sampler" M | grep -E "^(ok|FAIL|SAMPLER)"
# slam every sampler control while notes ring (separate data dir: it must not disturb the project phases)
mkdir -p "$SCR/slam"; XDG_DATA_HOME="$SCR/slam" "$SCR/sampler" S | grep -E "^(ok|FAIL|SAMPLER)"
echo "SAMPLER E2E: ALL OK"
