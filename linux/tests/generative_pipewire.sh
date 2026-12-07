#!/usr/bin/env bash
# GENERATIVE SEQUENCING through the real PipeWire path: private null sink, pw-record, pitches measured from the recording.
# The PITCH loop (4 notes against a 3-note pitch cycle) must come out of the speakers as C D E C D E C D, the unlooped phrase as C D E F C D E F,
# and a GENERATED melody must be audible. Nothing is played on the speakers. Needs pipewire + pactl + pw-record.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"; SCR="$ROOT/build/check/pwgen"; rm -rf "$SCR"; mkdir -p "$SCR"
gcc tests/generative.c -o "$SCR/generative" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
MOD=$(pactl load-module module-null-sink sink_name=generative_pw_test sink_properties=device.description=generative_pw_test)
trap 'pactl unload-module "$MOD" >/dev/null 2>&1 || true; kill $REC 2>/dev/null || true' EXIT
pw-record --target generative_pw_test --rate 48000 --channels 2 --format f32 -P stream.capture.sink=true "$SCR/rec.wav" 2>"$SCR/rec.err" &
REC=$!
sleep 0.7
set +e
PH_OFFLINE_OFF=1 PIPEWIRE_NODE=generative_pw_test XDG_DATA_HOME="$SCR/data" "$SCR/generative" | tee "$SCR/log.txt" | grep -E "^(ok|FAIL|MARK|GENERATIVE)"
RC=${PIPESTATUS[0]}
set -e
sleep 0.3; kill -INT $REC 2>/dev/null || true; wait $REC 2>/dev/null || true
python3 - "$SCR/rec.wav" "$SCR/log.txt" <<'PY'
import sys, struct, array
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
marks = []
for line in open(sys.argv[2]):
    if line.startswith("MARK "):
        head, tail = line[5:].split("|", 1); p = tail.split(); marks.append((head.strip(), " ".join(p[:-1]), float(p[-1])))
if not marks or not x: print("FAIL no marks or no recording"); sys.exit(1)
env = [(sum(v * v for v in x[i:i + 480]) / 480) ** 0.5 for i in range(0, n - 480, 480)]
first = next((i for i, e in enumerate(env) if e > 0.0005), None)
if first is None: print("FAIL no sound in the recording"); sys.exit(1)
t0 = marks[0][2]; rec0 = first * 480
HZ = {"C": 130.81, "D": 146.83, "E": 164.81, "F": 174.61}
def hz_at(s):                                      # autocorrelation over 8192 samples starting at s
    m = 8192; best = -1; bl = 0
    for lag in range(40, 700):
        c = sum(x[s + i] * x[s + i + lag] for i in range(0, m, 2)); e = sum(x[s + i + lag] ** 2 for i in range(0, m, 2))
        v = c / (e ** 0.5 + 1e-9)
        if v > best: best, bl = v, lag
    for lag in range(40, bl):
        c = sum(x[s + i] * x[s + i + lag] for i in range(0, m, 2)); e = sum(x[s + i + lag] ** 2 for i in range(0, m, 2))
        if c > 0 and c / (e ** 0.5 + 1e-9) > 0.92 * best: bl = lag; break
    return rate / bl if bl else 0.0
ok = True
for name, expect, t in marks:
    if name == "END": continue
    start = int(rec0 + (t - t0) * rate) - 2400
    lo = max(0, start); hi = min(n - 40000, start + 36000)
    on = next((i for i in range(lo, hi) if abs(x[i]) > 0.02), None)
    if name.startswith("pitch loop"):
        want = [HZ[c] for c in expect.split()]
        if on is None: print("FAIL %s (no onset)" % name); ok = False; continue
        got = [hz_at(on + k * 24000 + 6000) for k in range(len(want))]
        good = all(g > 0 and abs(g / w - 1) < 0.05 for g, w in zip(got, want))
        print("%s %s  (%s Hz)" % ("ok  " if good else "FAIL", name, " ".join("%.0f" % g for g in got))); ok &= good
    elif name.startswith("generated melody"):
        s0 = start + 2400; wins = 0
        for w in range(s0, min(n - 6000, s0 + 3 * rate), 6000):
            if max(abs(v) for v in x[w:w + 6000]) > 0.02: wins += 1
        good = wins >= 8
        print("%s %s  (%d of 24 125 ms windows sound)" % ("ok  " if good else "FAIL", name, wins)); ok &= good
sys.exit(0 if ok else 1)
PY
PYRC=$?
[ "$RC" = "0" ] && [ "$PYRC" = "0" ] && echo "GENERATIVE PIPEWIRE: ALL OK" || { echo "GENERATIVE PIPEWIRE: FAILED"; exit 1; }
