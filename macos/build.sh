#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
MAC_DIR="$(pwd)"
REPO_DIR="$(cd .. && pwd)"
OUT="$MAC_DIR/build"
QMAKE="${QMAKE:-qmake6}"
mkdir -p "$OUT"

swift build -c release --package-path "$REPO_DIR/Packages/PolyharmoniconLinux" --scratch-path "$OUT/swift"
BRIDGE_DIR="$(swift build -c release --package-path "$REPO_DIR/Packages/PolyharmoniconLinux" --scratch-path "$OUT/swift" --show-bin-path)"
python3 "$REPO_DIR/linux/gen_qrc.py"
python3 "$MAC_DIR/gen_qrc.py"
cd "$OUT"
BRIDGE_DIR="$BRIDGE_DIR" "$QMAKE" "$MAC_DIR/polyharmonicon.pro" -o Makefile
make -j"$(sysctl -n hw.logicalcpu)"

APP="$OUT/PolyharmoniconDesktop.app"
mkdir -p "$APP/Contents/Frameworks" "$APP/Contents/Resources/fonts"
cp "$BRIDGE_DIR/libpolyharmonicon_bridge.dylib" "$APP/Contents/Frameworks/"
cp "$MAC_DIR/fonts/"* "$APP/Contents/Resources/fonts/"
# Copy Qt libraries and QML imports into the development bundle so Finder can launch it.
QT_BINS="$("$QMAKE" -query QT_INSTALL_BINS)"
"$QT_BINS/macdeployqt" "$APP" -qmldir="$REPO_DIR/linux/ui" -libpath="$("$QMAKE" -query QT_INSTALL_LIBS)" -always-overwrite 2>&1 | tee "$OUT/qt-deploy.log"
# macdeployqt can print deployment errors while returning success.
if grep -q '^ERROR:' "$OUT/qt-deploy.log"; then
    echo "Qt deployment failed; see $OUT/qt-deploy.log" >&2
    exit 1
fi
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built: $APP"
