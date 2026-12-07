#!/usr/bin/env bash
# Install a per-user launcher that runs this checkout through its normal run.sh path.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
APPLICATIONS_DIR="$DATA_HOME/applications"
ICON_DIR="$DATA_HOME/icons/hicolor/scalable/apps"
DESKTOP_FILE="$APPLICATIONS_DIR/polyharmonicon.desktop"
ICON_FILE="$ICON_DIR/polyharmonicon.svg"

install -d "$APPLICATIONS_DIR" "$ICON_DIR"
install -m 644 "$SCRIPT_DIR/polyharmonicon-icon.svg" "$ICON_FILE"

# Escape a path for the quoted Exec argument syntax used by desktop entries.
EXEC_PATH="$(python3 -c 'import sys; print(sys.argv[1].replace("\\", "\\\\").replace("\"", "\\\""))' "$SCRIPT_DIR/run.sh")"
cat > "$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Name=Polyharmonicon
Comment=Polyharmonicon music workstation
Exec="$EXEC_PATH"
Icon=polyharmonicon
Terminal=false
Categories=AudioVideo;Audio;Midi;Music;
StartupWMClass=polyharmonicon
EOF
chmod 644 "$DESKTOP_FILE"

if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$APPLICATIONS_DIR"
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1 && [[ -f "$DATA_HOME/icons/hicolor/index.theme" ]]; then
  gtk-update-icon-cache -f -t "$DATA_HOME/icons/hicolor" >/dev/null
fi

printf 'Installed %s\nIcon: %s\n' "$DESKTOP_FILE" "$ICON_FILE"
