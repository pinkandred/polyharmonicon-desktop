#!/usr/bin/env bash
# Renders the reverb listening set: dry stems from the real instrument (ANALOG / PRISM / FLOW / QUANTA, no reverb), then every example through the
# shipping reverb engines, loudness-matched per folder.   ./render_listening.sh [outdir]   (default ~/Music/Polyharmonicon Reverb listening tests)
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"; BUILD="$HERE/../build"; OUT="${1:-$HOME/Music/Polyharmonicon Reverb listening tests}"
SCR="$BUILD/reverb_listening"; mkdir -p "$SCR/stems"
swift build -c release --build-system native --scratch-path "$BUILD/reverb_lab" 2>&1 | grep -E "error|Build" | tail -1
gcc render_stems.c -o "$BUILD/render_stems" -L"$BUILD" -lpolyharmonicon_bridge -Wl,-rpath,"$BUILD" -lm
python3 - "$SCR/gran_src.wav" <<'PY'
import wave, struct, math, sys
w = wave.open(sys.argv[1], 'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(48000)
w.writeframes(b''.join(struct.pack('<h', int(14000 * sum(0.3 * math.sin(2 * math.pi * 220 * h * i / 48000) / h for h in range(1, 12)) * (1 + 0.3 * math.sin(2 * math.pi * 0.7 * i / 48000)))) for i in range(96000))); w.close()
PY
for e in sub fm wave gran; do rm -rf "$SCR/d_$e"; mkdir "$SCR/d_$e"; XDG_DATA_HOME="$SCR/d_$e" "$BUILD/render_stems" $e "$SCR/stems/stem_$e.wav" "$SCR/gran_src.wav"; done
mkdir -p "$OUT"
"$BUILD/reverb_lab/release/reverb-lab" listen "$OUT" "$SCR/stems"
cp LISTENING_README.txt "$OUT/README.txt"
mkdir -p "$OUT/source materials"; "$BUILD/reverb_lab/release/reverb-lab" materials "$OUT/source materials" > /dev/null; cp "$SCR"/stems/*.wav "$OUT/source materials/"
echo "listening tests: $OUT"
