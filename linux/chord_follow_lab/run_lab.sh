#!/usr/bin/env bash
# Reproduces every number in linux/CHORD_FOLLOW_RESEARCH.md. Debug build (the lab uses @testable import of the real AppState).
set -euo pipefail
cd "$(dirname "$0")"
export XDG_DATA_HOME="$PWD/.build/xdg"
mkdir -p results corpus/data
# 1. corpus (Rock Corpus v2.1 expanded analyses; CC BY 4.0; see CORPUS in the research doc)
if [ ! -f corpus/rock_corpus_stats.json ]; then
  ./corpus/fetch_rock_corpus.sh
fi
swift build --build-system native 2>&1 | grep -E "error|Compiling chord_follow|Build complete" || true
BIN=.build/debug/chord-follow-lab
$BIN audit-current > results/current_audit.txt
$BIN compare       > results/compare_chords.txt
$BIN sweep         > results/proposed_sweep.txt
$BIN walk          > results/walks.txt
$BIN voice         > results/voice_leading.txt
$BIN variations    > results/variation_probe.txt
$BIN follow        > results/follow_lab.txt
$BIN quirks        > results/follow_quirks.txt
$BIN bench         > results/bench_debug.txt
# listening renders (FLAC + MIDI) go outside the repo
$BIN render results/_listening
DEST="$HOME/Music/Polyharmonicon Chord+Follow listening tests"; mkdir -p "$DEST"
for f in results/_listening/*.wav; do ffmpeg -loglevel error -y -i "$f" -ac 1 -c:a flac "$DEST/$(basename "${f%.wav}").flac"; done
cp results/_listening/*.mid "$DEST"/; sed 's/\.wav/.flac/g' results/_listening/LISTENING_README.txt > "$DEST/LISTENING_README.txt"
rm -rf results/_listening
echo "done: results/*.txt, listening files in $DEST"
