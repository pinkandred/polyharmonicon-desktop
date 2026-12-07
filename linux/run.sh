#!/usr/bin/env bash
cd "$(dirname "$0")"
[ -x build/polyharmonicon ] || ./build.sh
exec ./build/polyharmonicon "$@"
