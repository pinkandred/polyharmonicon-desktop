#!/usr/bin/env bash
# Renders every WAVE listening example on both voices from the real instrument (fresh instrument per take, 6 in parallel,
# real-time paced), then loudness-matches them into the listening-test folder, then the offline scan-approach renders.
#   ./render_listening.sh [outdir]      (default: ~/Music/Polyharmonicon Wavetable listening tests)
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"; BUILD="$HERE/../build"
OUT="${1:-$HOME/Music/Polyharmonicon Wavetable listening tests}"
SCR="$BUILD/wave_listening"; RAW="$SCR/raw"
rm -rf "$SCR"; mkdir -p "$RAW"
gcc -O2 render_listening.c -o "$BUILD/render_wave_listening" -L"$BUILD" -lpolyharmonicon_bridge -Wl,-rpath,"$BUILD" -lm
n=0
take() {   # number example voice
    local num=$1 ex=$2 v=$3 label
    case $v in old) label="A old CLASSIC";; new) label="B new FLOW";; esac
    ( XDG_DATA_HOME="$SCR/data-$ex-$v" "$BUILD/render_wave_listening" "$ex" "$v" "$RAW/$num $ex - $label.wav" ) &
    n=$((n + 1)); if (( n % 6 == 0 )); then wait; fi
}
i=1
for ex in fresh-track static-warm static-bright slow-liquid-scan motion-liquid stepped-digital glass hollow-woody vocal-formant \
          evolving-pad moving-bass metallic-scan delicate-high aggressive-high velocity-ladder fast-position-mod strange-inharmonic \
          eerie-drone sequence full-context; do
    num=$(printf "%02d" $i)
    take "$num" "$ex" old; take "$num" "$ex" new
    i=$((i + 1))
done
wait
swift build -c release --build-system native --package-path "$HERE" --scratch-path "$BUILD/wave_lab" 2>&1 | grep -E "error|Build" | tail -1
"$BUILD/wave_lab/release/wave-lab" listen "$RAW" "$OUT"
cp "$RAW/loudness.txt" "$OUT/loudness.txt"
mkdir -p "$OUT/scan approaches"
"$BUILD/wave_lab/release/wave-lab" scanrender "$OUT/scan approaches"
cp "$HERE/LISTENING_README.txt" "$OUT/README.txt" 2>/dev/null || true
echo "listening tests: $OUT"
