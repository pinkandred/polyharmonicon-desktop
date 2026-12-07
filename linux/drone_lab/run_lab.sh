#!/bin/bash
# DRONE lab: build the self-contained core with gcc, run the tests, the bench, the allocation check and
# render the listening WAVs. Usage: ./run_lab.sh [listening-folder]
set -e
cd "$(dirname "$0")"
CORE=../../Packages/PolyharmoniconCore/Sources/PHDrone
OUT=${TMPDIR:-/tmp}/drone_lab; mkdir -p "$OUT"
gcc -std=c99 -O2 -D_GNU_SOURCE -Wall -Wextra -Wno-unused-parameter -I"$CORE/include" "$CORE/drone.c" drone_lab.c -o "$OUT/drone-lab" -lm
gcc -shared -fPIC ../distortion_lab/malloc_count.c -o "$OUT/libmalloc_count.so"
"$OUT/drone-lab" test
echo "== bench =="; "$OUT/drone-lab" bench
echo "== noalloc =="; LD_PRELOAD="$OUT/libmalloc_count.so" "$OUT/drone-lab" noalloc
DIR=${1:-"$HOME/Music/Polyharmonicon Drone listening tests"}
mkdir -p "$DIR"; echo "== listening renders → $DIR =="; "$OUT/drone-lab" listen "$DIR"
