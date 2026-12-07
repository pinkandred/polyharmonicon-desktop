#!/usr/bin/env bash
# Renders every listening example on both voices from the real instrument (fresh instrument per take, 6 in
# parallel, real-time paced), then loudness-matches them into the listening-test folder.
#   ./render_listening.sh [outdir]      (default: ~/Music/Polyharmonicon Subtractive listening tests)
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"; BUILD="$HERE/../build"
OUT="${1:-$HOME/Music/Polyharmonicon Subtractive listening tests}"
SCR="$BUILD/listening"; RAW="$SCR/raw"
rm -rf "$SCR"; mkdir -p "$RAW"
gcc -O2 render_listening.c -o "$BUILD/render_listening" -L"$BUILD" -lpolyharmonicon_bridge -Wl,-rpath,"$BUILD" -lm
jobs=()
n=0
take() {   # example-number name voice
    local num=$1 ex=$2 v=$3 label
    case $v in old) label="A old CLASSIC";; new) label="B new ANALOG";; new+tape) label="C new ANALOG + SR-1 tape";; esac
    ( XDG_DATA_HOME="$SCR/data-$ex-$v" "$BUILD/render_listening" "$ex" "$v" "$RAW/$num $ex - $label.wav" ) &
    n=$((n + 1)); if (( n % 6 == 0 )); then wait; fi
}
i=1
for ex in default held-note single-osc-bass three-osc-bass detuned-stack resonant-bass warm-lead bright-lead pluck \
          chords filter-sweep high-resonance self-oscillation driven clean sequence; do
    num=$(printf "%02d" $i)
    take "$num" "$ex" old; take "$num" "$ex" new
    i=$((i + 1))
done
take 17 drive-sweep new
take 18 sequence new+tape
wait
"$BUILD/synth_lab/release/synth-lab" listen "$RAW" "$OUT"
cp "$RAW/loudness.txt" "$OUT/loudness.txt"
cp "$HERE/LISTENING_README.txt" "$OUT/README.txt"
"$BUILD/synth_lab/release/synth-lab" scan "$OUT" >/dev/null
echo "listening tests: $OUT"
