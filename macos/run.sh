#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
[ -x build/PolyharmoniconDesktop.app/Contents/MacOS/PolyharmoniconDesktop ] || ./build.sh
exec ./build/PolyharmoniconDesktop.app/Contents/MacOS/PolyharmoniconDesktop "$@"
