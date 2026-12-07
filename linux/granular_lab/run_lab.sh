#!/usr/bin/env bash
# Rebuilds the granular lab and regenerates every measurement in results/ (text + CSV), then the SVG plots.
set -euo pipefail
cd "$(dirname "$0")"
BUILD="../build/granular_lab"
swift build -c release --build-system native --scratch-path "$BUILD" 2>&1 | grep -E "error|Build" | tail -1
LAB="$BUILD/release/granular-lab"
for c in audit expA expB expC width; do echo "== $c"; "$LAB" $c results > /dev/null; done
python3 plot.py
echo "results in $(pwd)/results (classic_audit.txt, q_expA.txt, q_expB.txt, q_expC.txt, *.csv, plots/)"
