#!/usr/bin/env bash
# Renders every FM listening example on both voices from the real instrument (fresh instrument per take, 6 in parallel,
# real-time paced), then loudness-matches them into the listening-test folder.
#   ./render_listening.sh [outdir]      (default: ~/Music/Polyharmonicon FM listening tests)
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"; BUILD="$HERE/../build"
OUT="${1:-$HOME/Music/Polyharmonicon FM listening tests}"
SCR="$BUILD/fm_listening"; RAW="$SCR/raw"
rm -rf "$SCR"; mkdir -p "$RAW"
gcc -O2 render_listening.c -o "$BUILD/render_fm_listening" -L"$BUILD" -lpolyharmonicon_bridge -Wl,-rpath,"$BUILD" -lm
n=0
take() {   # number example voice
    local num=$1 ex=$2 v=$3 label
    case $v in old) label="A old CLASSIC";; new) label="B new PRISM";; esac
    ( XDG_DATA_HOME="$SCR/data-$ex-$v" "$BUILD/render_fm_listening" "$ex" "$v" "$RAW/$num $ex - $label.wav" ) &
    n=$((n + 1)); if (( n % 6 == 0 )); then wait; fi
}
i=1
for ex in fresh-track electric-piano bell glass mallet woody-percussion fm-bass bright-bass digital-brass crystalline-pad \
          evolving-pad metallic-percussion aggressive-feedback inharmonic-texture delicate-high velocity-ladder \
          feedback-sweep tone-sweep sequence; do
    num=$(printf "%02d" $i)
    take "$num" "$ex" old; take "$num" "$ex" new
    i=$((i + 1))
done
wait
"$BUILD/fm_lab/release/fm-lab" listen "$RAW" "$OUT"
cp "$RAW/loudness.txt" "$OUT/loudness.txt"
cp "$HERE/LISTENING_README.txt" "$OUT/README.txt" 2>/dev/null || true
echo "listening tests: $OUT"
