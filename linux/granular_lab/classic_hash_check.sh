#!/usr/bin/env bash
# Proves the CLASSIC granular engine is bit-identical to what it was before the QUANTA voice: renders a spread of classic patches
# (texture clouds with feedback / scatter / gate, melodic notes with stealing) through the shipped Grainer with (a) the current core
# and (b) a scratch copy of the core in which every QUANTA hook in Granular.swift and VoicePool.swift is removed, and compares a
# hash of the output bits.
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"; BUILD="$HERE/../build"
SCR="$BUILD/gran_classic_check"; rm -rf "$SCR"; mkdir -p "$SCR"
cp -r "$HERE/../../Packages/PolyharmoniconCore" "$SCR/PolyharmoniconCore"
rm -rf "$SCR/PolyharmoniconCore/.build"
python3 - "$SCR/PolyharmoniconCore/Sources/PolyharmoniconCore" <<'PY'
import sys
d = sys.argv[1]
def cut(s, a, b, label):
    i = s.index(a, 0); j = s.index(b, i) + len(b)
    return s[:i] + s[j:]
p = d + "/Granular.swift"; s = open(p).read()
for needle in ["        if quantaMode { quanta.noteOn(ratio: ratio, level: level, gateId: gateId); return }\n",
               "        quanta.noteOff(gateId: gateId)\n"]:
    if needle not in s: raise SystemExit("hook not found: " + needle)
    s = s.replace(needle, "")
a = s.index("        let wantQuanta = cfg.voiceModel == 1 && cfg.synthMode"); b = s.index("        let bufN = buffer.count", a)
s = s[:a] + s[b:]
open(p, "w").write(s)
PY
mkdir -p "$SCR/lab"; cp -r Sources Package.swift "$SCR/lab/"
sed -i 's#\.\./\.\./Packages/PolyharmoniconCore#../PolyharmoniconCore#' "$SCR/lab/Package.swift"
echo "building current ..."; swift build -c release --build-system native --package-path "$HERE" --scratch-path "$BUILD/granular_lab" 2>&1 | grep -E "error|Build" | tail -2
echo "building reference (hooks removed) ..."; swift build -c release --build-system native --package-path "$SCR/lab" --scratch-path "$SCR/build" 2>&1 | grep -E "error|Build" | tail -2
A=$("$BUILD/granular_lab/release/granular-lab" classichash); B=$("$SCR/build/release/granular-lab" classichash)
echo "current:   $A"; echo "reference: $B"
[ "$A" = "$B" ] && echo "CLASSIC BIT-IDENTICAL" || { echo "MISMATCH"; exit 1; }
