#!/usr/bin/env bash
# Renders the distortion listening set: dry stems from the real instrument (ANALOG / PRISM / FLOW / QUANTA / SMPL / the demo song, no FX), then every example
# through the shipping distortion family (and, where a folder's title says so, the shipping delays, reverbs and SR-1), loudness-matched per folder.
#   ./render_listening.sh [outdir] [folder-name-filter]   (default ~/Music/Polyharmonicon Distortion listening tests)
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"; BUILD="$HERE/../build"; OUT="${1:-$HOME/Music/Polyharmonicon Distortion listening tests}"
SCR="$BUILD/distortion_listening"; mkdir -p "$SCR/stems"
swift build -c release --build-system native --scratch-path "$BUILD/distortion_lab" 2>&1 | grep -E "error|Build" | tail -1
gcc render_stems.c -o "$BUILD/render_stems_d" -L"$BUILD" -lpolyharmonicon_bridge -Wl,-rpath,"$BUILD" -lm
python3 - "$SCR/src.wav" <<'PY'
import wave, struct, math, sys
w = wave.open(sys.argv[1], 'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(48000)
w.writeframes(b''.join(struct.pack('<h', int(14000 * sum(0.3 * math.sin(2 * math.pi * 220 * h * i / 48000) / h for h in range(1, 12)) * (1 + 0.3 * math.sin(2 * math.pi * 0.7 * i / 48000)))) for i in range(96000))); w.close()
PY
for e in sub fm wave gran smpl song; do
  [ -s "$SCR/stems/stem_$e.wav" ] && continue                          # stems are deterministic enough; delete the folder to re-render them
  rm -rf "$SCR/d_$e"; mkdir "$SCR/d_$e"; XDG_DATA_HOME="$SCR/d_$e" "$BUILD/render_stems_d" $e "$SCR/stems/stem_$e.wav" "$SCR/src.wav"
done
mkdir -p "$OUT"
"$BUILD/distortion_lab/release/distortion-lab" listen "$OUT" "$SCR/stems" ${2:-} | tail -3
cp LISTENING_README.txt "$OUT/README.txt"
mkdir -p "$OUT/source materials"; "$BUILD/distortion_lab/release/distortion-lab" materials "$OUT/source materials" > /dev/null; cp "$SCR"/stems/*.wav "$OUT/source materials/"
echo "listening tests: $OUT"
