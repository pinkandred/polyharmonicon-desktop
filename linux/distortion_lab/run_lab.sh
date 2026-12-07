#!/usr/bin/env bash
# Rebuilds the distortion lab and regenerates every measurement in results/ (text; CPU numbers are for the machine it runs on).
set -euo pipefail
cd "$(dirname "$0")"
BUILD="../build/distortion_lab"
swift build -c release --build-system native --scratch-path "$BUILD" 2>&1 | grep -E "error|Build" | tail -1
gcc -shared -fPIC malloc_count.c -o ../build/libmalloc_count.so
LAB="$BUILD/release/distortion-lab"
mkdir -p results
for c in audit alias tape dist fuzz os gain family cpu crush tapesr1; do echo "== $c"; "$LAB" $c results > /dev/null; done
LD_PRELOAD="$PWD/../build/libmalloc_count.so" "$LAB" noalloc results > /dev/null
./legacy_check.sh > results/legacy_vs_head.txt 2>&1 || true
