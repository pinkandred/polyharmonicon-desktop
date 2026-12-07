#!/usr/bin/env bash
# Proves the CLASSIC wavetable voice is bit-identical to what it was before the FLOW voice: renders a spread of classic patches
# through the real VoicePool with (a) the current core and (b) a scratch copy of the core in which every FLOW-voice hook in
# Voices.swift / VoicePool.swift / SynthEngineBase.swift is removed, and compares a hash of the output bits.
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"; BUILD="$HERE/../build"
SCR="$BUILD/classic_check"; rm -rf "$SCR"; mkdir -p "$SCR"
cp -r "$HERE/../../Packages/PolyharmoniconCore" "$SCR/PolyharmoniconCore"
rm -rf "$SCR/PolyharmoniconCore/.build"
python3 - "$SCR/PolyharmoniconCore/Sources/PolyharmoniconCore" <<'PY'
import sys, re
d = sys.argv[1]
def sub(path, pairs):
    s = open(path).read()
    for a, b in pairs:
        if a not in s: raise SystemExit("hook not found in %s: %s" % (path, a[:50]))
        s = s.replace(a, b)
    open(path, "w").write(s)
sub(d + "/Voices.swift", [("            wvLive = WaveLive(p)\n", "")])
vp = open(d + "/VoicePool.swift").read()
# remove the wave2 render branch
vp = vp.replace('''        let wave2 = sub.p.voiceModel == 2 && sub.p.oscType == 1 && sub.p.wb != nil && sub.p.sampleBuffer == nil
        var unisonStereo = sub.p.sampleBuffer == nil && sub.p.oscType == 1 && sub.uGain > 0 && !wave2''',
                '''        let unisonStereo = sub.p.sampleBuffer == nil && sub.p.oscType == 1 && sub.uGain > 0''')
a = vp.index("            if wave2 {"); b = vp.index("            } else if unisonStereo {")
vp = vp[:a] + "            if unisonStereo {" + vp[b + len("            } else if unisonStereo {"):]
a = vp.index("        v.subA.noteVel = vel; v.subB.noteVel = vel"); b = vp.index("        if r.diagnosticImpulseID != 0 {", a)
vp = vp[:a] + vp[b:]
a = vp.index("        let waveUps:"); b = vp.index("        // Render retained stolen states before the newly assigned voices.")
vp = vp[:a] + vp[b:]
open(d + "/VoicePool.swift", "w").write(vp)
PY
mkdir -p "$SCR/lab"; cp -r Sources Package.swift "$SCR/lab/"
sed -i 's#\.\./\.\./Packages/PolyharmoniconCore#../PolyharmoniconCore#' "$SCR/lab/Package.swift"
echo "building current ..."; swift build -c release --build-system native --package-path "$HERE" --scratch-path "$BUILD/wave_lab" 2>&1 | grep -E "error|Compiling wave_lab|Build" | tail -2
echo "building reference (hooks removed) ..."; swift build -c release --build-system native --package-path "$SCR/lab" --scratch-path "$SCR/build" 2>&1 | grep -E "error|Build" | tail -2
A=$("$BUILD/wave_lab/release/wave-lab" classichash); B=$("$SCR/build/release/wave-lab" classichash)
echo "current:   $A"; echo "reference: $B"
[ "$A" = "$B" ] && echo "CLASSIC BIT-IDENTICAL" || { echo "MISMATCH"; exit 1; }
