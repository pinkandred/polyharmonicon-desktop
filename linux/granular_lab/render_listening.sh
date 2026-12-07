#!/usr/bin/env bash
# Renders every GRAN listening example from the real instrument (fresh instrument per take, 6 in parallel, real-time paced), then
# loudness-matches them into the listening-test folder.
#   ./render_listening.sh [outdir]      (default: ~/Music/Polyharmonicon Granular listening tests)
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"; BUILD="$HERE/../build"
OUT="${1:-$HOME/Music/Polyharmonicon Granular listening tests}"
SCR="$BUILD/gran_listening"; RAW="$SCR/raw"; MAT="$SCR/materials"
rm -rf "$SCR"; mkdir -p "$RAW" "$MAT"
swift build -c release --build-system native --package-path "$HERE" --scratch-path "$BUILD/granular_lab" 2>&1 | grep -E "error|Build" | tail -1
"$BUILD/granular_lab/release/granular-lab" materials "$MAT" >/dev/null
gcc -O2 render_listening.c -o "$BUILD/render_gran_listening" -L"$BUILD" -lpolyharmonicon_bridge -Wl,-rpath,"$BUILD" -lm
n=0
take() {   # number example voice
    local num=$1 ex=$2 v=$3 label
    case $v in old) label="A old CLASSIC";; new) label="B new QUANTA";; new2) label="C new QUANTA (TOUCH and VEL>POS off)";; esac
    ( XDG_DATA_HOME="$SCR/data-$ex-$v" "$BUILD/render_gran_listening" "$ex" "$v" "$MAT" "$RAW/$num $ex - $label.wav" ) &
    n=$((n + 1)); if (( n % 6 == 0 )); then wait; fi
}
i=1
for ex in fresh-track sustained-tone vocal-formant drums-transients bass complex-source frozen-texture sparse-grains dense-grains pitched-playing extreme-transposition; do
    num=$(printf "%02d" $i); take "$num" "$ex" old; take "$num" "$ex" new; i=$((i + 1))
done
num=$(printf "%02d" $i); take "$num" velocity old; take "$num" velocity new; take "$num" velocity new2; i=$((i + 1))
for ex in density-travel chaos-travel shift-formant time-travel position-scrub stereo-width slow-transformation microscopic-rhythm; do
    num=$(printf "%02d" $i); take "$num" "$ex" new; i=$((i + 1))
done
for ex in window-shapes reverse-grains extreme-settings through-sr1; do
    num=$(printf "%02d" $i); take "$num" "$ex" old; take "$num" "$ex" new; i=$((i + 1))
done
wait
mkdir -p "$OUT"; rm -f "$OUT"/*.wav      # only files this script wrote (a previous run)
"$BUILD/granular_lab/release/granular-lab" listen "$RAW" "$OUT"
cp "$RAW/loudness.txt" "$OUT/loudness.txt"
cp "$HERE/LISTENING_README.txt" "$OUT/README.txt" 2>/dev/null || true
mkdir -p "$OUT/source materials"; cp "$MAT"/*.wav "$MAT/materials.txt" "$OUT/source materials/"
echo "listening tests: $OUT"
