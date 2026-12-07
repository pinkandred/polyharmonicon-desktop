#!/usr/bin/env bash
# Builds the Swift engine bridge (release) and the Qt front panel. Output: linux/build/polyharmonicon
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd)"
OUT="$ROOT/build"
mkdir -p "$OUT"

# 1. Swift bridge: PolyharmoniconCore + PipeWire shim → libpolyharmonicon_bridge.so
# --build-system native: works around the Arch swift-bin package missing /usr/bin/swift-autolink-extract.
swift build -c release --build-system native --package-path "$ROOT/../Packages/PolyharmoniconLinux" --scratch-path "$OUT/swift"
BRIDGE_DIR="$OUT/swift/x86_64-unknown-linux-gnu/release"
cp -f "$BRIDGE_DIR/libpolyharmonicon_bridge.so" "$OUT/"

# 2. Qt/QML front panel
python3 "$ROOT/gen_qrc.py"
cd "$OUT"
BRIDGE_DIR="$OUT" qmake6 "$ROOT/polyharmonicon.pro" -o Makefile
make -j"$(nproc)"
echo "built: $OUT/polyharmonicon"
