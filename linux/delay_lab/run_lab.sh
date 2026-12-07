#!/usr/bin/env bash
# Rebuilds the delay lab and regenerates every measurement in results/ (text; CPU numbers are for the machine it runs on).
set -euo pipefail
cd "$(dirname "$0")"
BUILD="../build/delay_lab"
swift build -c release --build-system native --scratch-path "$BUILD" 2>&1 | grep -E "error|Build" | tail -1
gcc -shared -fPIC malloc_count.c -o ../build/libmalloc_count.so
LAB="$BUILD/release/delay-lab"
mkdir -p results
for c in audit tape multitap slap reverse shifters chords purity pitch gran granlevel stab sr extras bench; do echo "== $c"; "$LAB" $c results > /dev/null; done
"$LAB" classichash results > results/classichash.txt
LD_PRELOAD="$PWD/../build/libmalloc_count.so" "$LAB" noalloc results > /dev/null
./classic_hash_check.sh > results/classic_vs_head.txt 2>&1 || true
