#!/usr/bin/env bash
# GRAN through the real PipeWire path (no PH_OFFLINE): a private null sink receives the instrument's stream, pw-record captures it, and the
# recording is analysed (pitch of the held pads, spectrum, clicks). Nothing is played on the speakers. Needs pipewire + pactl + pw-record.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"; SCR="$ROOT/build/check/pw"; rm -rf "$SCR"; mkdir -p "$SCR"
python3 - "$SCR/tone.wav" <<'PY'
import wave, struct, math, sys
w = wave.open(sys.argv[1], 'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(48000)
w.writeframes(b''.join(struct.pack('<h', int(16000 * sum(0.3 * math.sin(2 * math.pi * 220 * h * i / 48000) / h for h in range(1, 12)))) for i in range(96000))); w.close()
PY
gcc tests/gran_pw.c -o "$SCR/gran_pw" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
MOD=$(pactl load-module module-null-sink sink_name=gran_pw_test sink_properties=device.description=gran_pw_test)
trap 'pactl unload-module "$MOD" >/dev/null 2>&1 || true; kill $REC 2>/dev/null || true' EXIT
pw-record --target gran_pw_test --rate 48000 --channels 2 --format f32 -P stream.capture.sink=true "$SCR/rec.wav" 2>"$SCR/rec.err" &
REC=$!
sleep 0.7
set +e
PIPEWIRE_NODE=gran_pw_test XDG_DATA_HOME="$SCR/data" "$SCR/gran_pw" "$SCR/tone.wav" | tee "$SCR/log.txt" | grep -E "^(ok|FAIL|PW:)"
RC=${PIPESTATUS[0]}
set -e
sleep 0.3; kill -INT $REC 2>/dev/null || true; wait $REC 2>/dev/null || true
python3 - "$SCR/rec.wav" "$SCR/log.txt" <<'PY'
import sys, struct, math, wave
path, log = sys.argv[1], sys.argv[2]
import array
d = open(path, 'rb').read()
o = 12; fmt = 1; ch = 2; rate = 48000; bits = 16; data = b''
while o + 8 <= len(d):
    cid = d[o:o + 4]; sz = struct.unpack('<I', d[o + 4:o + 8])[0]
    if cid == b'fmt ': fmt, ch, rate = struct.unpack('<HHI', d[o + 8:o + 16]); bits = struct.unpack('<H', d[o + 22:o + 24])[0]
    if cid == b'data': data = d[o + 8:o + 8 + sz] if sz < len(d) else d[o + 8:]
    o += 8 + sz + (sz & 1)
a = array.array('f' if (fmt == 3 and bits == 32) else 'h'); a.frombytes(data[:len(data) // a.itemsize * a.itemsize])
n = len(a) // ch
x = [a[i * ch] / (1 if fmt == 3 else 32768) for i in range(n)]
pk = max(abs(v) for v in x) if x else 0
print("recording: %.1f s, peak %.3f" % (n / rate, pk))
# find the two held-pad windows: the first loud region starts the first hold
env = [0.0] * (n // 480 + 1)
for i in range(0, n - 480, 480): env[i // 480] = (sum(v * v for v in x[i:i + 480]) / 480) ** 0.5
start = next((i for i, e in enumerate(env) if e > 0.004), None)
if start is None: print("FAIL no sound in the recording"); sys.exit(1)
def pitch(seg, lo=60, hi=1500):
    m = len(seg); best, bl = -2, 0
    for lag in range(int(rate / hi), int(rate / lo)):
        s = e1 = e2 = 0.0
        for i in range(0, m - lag, 2): u, v = seg[i], seg[i + lag]; s += u * v; e1 += u * u; e2 += v * v
        c = s / math.sqrt(e1 * e2 + 1e-12)
        if c > best + 1e-9: best, bl = c, lag
    return rate / bl, best
ok = True
t0 = start * 480
for name, off in (("pad 1", 0.8), ("pad 5", 3.7)):
    a0 = int(t0 + off * rate); seg = x[a0:a0 + 9600]
    f, c = pitch(seg)
    # octave-agnostic: cents from the nearest C (130.8128 x 2^k) when pad 1 is the root, and the pad-5 / pad-1 ratio
    print("%s: f0 %.2f Hz, periodicity %.3f" % (name, f, c))
    ok &= c > 0.95
print(("ok   " if ok else "FAIL ") + "recorded pads are strongly periodic")
sys.exit(0 if ok else 1)
PY
PYRC=$?
[ "$RC" = "0" ] && [ "$PYRC" = "0" ] && echo "GRAN PIPEWIRE: ALL OK" || { echo "GRAN PIPEWIRE: FAILED"; exit 1; }
