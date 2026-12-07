#!/usr/bin/env bash
# Per-user install: ~/.local/lib/polyharmonicon (binary + engine library), a launcher in ~/.local/bin
# and a desktop entry. Nothing outside $HOME is touched.
set -euo pipefail
cd "$(dirname "$0")"
PREFIX="${PREFIX:-$HOME/.local}"
./build.sh
install -d "$PREFIX/lib/polyharmonicon" "$PREFIX/bin" "$PREFIX/share/applications"
install -m755 build/polyharmonicon "$PREFIX/lib/polyharmonicon/polyharmonicon"
install -m755 build/libpolyharmonicon_bridge.so "$PREFIX/lib/polyharmonicon/"
cat > "$PREFIX/bin/polyharmonicon" <<LAUNCH
#!/usr/bin/env bash
export LD_LIBRARY_PATH="$PREFIX/lib/polyharmonicon\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
exec "$PREFIX/lib/polyharmonicon/polyharmonicon" "\$@"
LAUNCH
chmod +x "$PREFIX/bin/polyharmonicon"
sed "s|@PREFIX@|$PREFIX|" polyharmonicon.desktop > "$PREFIX/share/applications/polyharmonicon.desktop"
echo "installed: $PREFIX/bin/polyharmonicon"
