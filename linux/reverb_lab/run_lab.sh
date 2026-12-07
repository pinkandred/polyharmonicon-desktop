#!/usr/bin/env bash
# Rebuilds the reverb lab and regenerates every measurement in results/ (text + CSV + IR wavs), then spectrogram PNGs.
set -euo pipefail
cd "$(dirname "$0")"
BUILD="../build/reverb_lab"
swift build -c release --build-system native --scratch-path "$BUILD" 2>&1 | grep -E "error|Build" | tail -1
gcc -shared -fPIC malloc_count.c -o ../build/libmalloc_count.so
LAB="$BUILD/release/reverb-lab"
mkdir -p results/audio results/plots
for c in ir levels sweeps stab sr spring shimmer disp mod sources bench; do echo "== $c"; "$LAB" $c results > /dev/null; done
"$LAB" classichash results > results/classichash.txt
LD_PRELOAD="$PWD/../build/libmalloc_count.so" "$LAB" noalloc results > /dev/null
python3 spectro.py > /dev/null
python3 spectro.py --zoom=0.25 results/audio/ir_PLATE.wav results/audio/ir_HALL.wav results/audio/ir_SPRING.wav results/audio/ir_SHIMMER.wav > /dev/null
echo "results in $(pwd)/results"
