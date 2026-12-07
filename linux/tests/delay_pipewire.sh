#!/usr/bin/env bash
# The delay family through the real PipeWire path (no PH_OFFLINE): private null sink, pw-record, analysis of each mode's tail in the recording.
# Nothing is played on the speakers. Needs pipewire + pactl + pw-record.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"; SCR="$ROOT/build/check/pwdl"; rm -rf "$SCR"; mkdir -p "$SCR"
gcc tests/delay_pw.c -o "$SCR/delay_pw" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
MOD=$(pactl load-module module-null-sink sink_name=delay_pw_test sink_properties=device.description=delay_pw_test)
trap 'pactl unload-module "$MOD" >/dev/null 2>&1 || true; kill $REC 2>/dev/null || true' EXIT
pw-record --target delay_pw_test --rate 48000 --channels 2 --format f32 -P stream.capture.sink=true "$SCR/rec.wav" 2>"$SCR/rec.err" &
REC=$!
sleep 0.7
set +e
PIPEWIRE_NODE=delay_pw_test XDG_DATA_HOME="$SCR/data" "$SCR/delay_pw" | tee "$SCR/log.txt" | grep -E "^(ok|FAIL|PW:)"
RC=${PIPESTATUS[0]}
set -e
sleep 0.3; kill -INT $REC 2>/dev/null || true; wait $REC 2>/dev/null || true
python3 - "$SCR/rec.wav" <<'PY'
import sys, struct, math, array
d = open(sys.argv[1], 'rb').read()
o = 12; fmt = 1; ch = 2; rate = 48000; bits = 16; data = b''
while o + 8 <= len(d):
    cid = d[o:o + 4]; sz = struct.unpack('<I', d[o + 4:o + 8])[0]
    if cid == b'fmt ': fmt, ch, rate = struct.unpack('<HHI', d[o + 8:o + 16]); bits = struct.unpack('<H', d[o + 22:o + 24])[0]
    if cid == b'data': data = d[o + 8:o + 8 + sz] if sz < len(d) else d[o + 8:]
    o += 8 + sz + (sz & 1)
a = array.array('f' if (fmt == 3 and bits == 32) else 'h'); a.frombytes(data[:len(data) // a.itemsize * a.itemsize])
n = len(a) // ch; sc = 1 if fmt == 3 else 32768
x = [a[i * ch] / sc for i in range(n)]
print("recording: %.1f s, peak %.3f, non-finite %d" % (n / rate, max(abs(v) for v in x) if x else 0, sum(1 for v in x if v != v or abs(v) > 1e6)))
env = [(sum(v * v for v in x[i:i + 480]) / 480) ** 0.5 for i in range(0, n - 480, 480)]
start = next((i for i, e in enumerate(env) if e > 0.0005), None)
if start is None: print("FAIL no sound in the recording"); sys.exit(1)
ok = True
# six 3.0 s slots from the first sound: the note (0–0.3 s), then the wet path alone; 0.45–0.8 s after the note's start must still be audible (> 0.5 % of the slot's loudest 10 ms)
for i, name in enumerate(("TAPE ECHO", "MULTI-TAP", "SLAPBACK", "REVERSE", "PITCH SHIFT", "GRANULAR")):
    s0 = start + i * 300
    note = max(env[s0:s0 + 60] or [0]); tail = sum(env[s0 + 45:s0 + 80]) / 35
    good = tail > 0.005 * note and note > 0.001
    print("%s %s: note %.4f, tail mean %.5f" % ("ok  " if good else "FAIL", name, note, tail)); ok &= good
sys.exit(0 if ok else 1)
PY
PYRC=$?
[ "$RC" = "0" ] && [ "$PYRC" = "0" ] && echo "DELAY PIPEWIRE: ALL OK" || { echo "DELAY PIPEWIRE: FAILED"; exit 1; }
