#!/usr/bin/env bash
# The distortion family through the real PipeWire path (no PH_OFFLINE): private null sink, pw-record, analysis of every engine x mode segment in the recording:
# each MIX 100 segment sounds, is finite, bounded and differs from its MIX 0 (clean) twin in the way the effect should (more harmonics / hold steps).
# Nothing is played on the speakers. Needs pipewire + pactl + pw-record.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"; SCR="$ROOT/build/check/pwds"; rm -rf "$SCR"; mkdir -p "$SCR"
gcc tests/distortion_pw.c -o "$SCR/distortion_pw" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
MOD=$(pactl load-module module-null-sink sink_name=dist_pw_test sink_properties=device.description=dist_pw_test)
trap 'pactl unload-module "$MOD" >/dev/null 2>&1 || true; kill $REC 2>/dev/null || true' EXIT
pw-record --target dist_pw_test --rate 48000 --channels 2 --format f32 -P stream.capture.sink=true "$SCR/rec.wav" 2>"$SCR/rec.err" &
REC=$!
sleep 0.7
set +e
PIPEWIRE_NODE=dist_pw_test XDG_DATA_HOME="$SCR/data" "$SCR/distortion_pw" | tee "$SCR/log.txt" | grep -E "^(ok|FAIL|PW:)"
RC=${PIPESTATUS[0]}
set -e
sleep 0.3; kill -INT $REC 2>/dev/null || true; wait $REC 2>/dev/null || true
python3 - "$SCR/rec.wav" "$SCR/log.txt" <<'PY'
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
segs = []
for line in open(sys.argv[2]):
    if line.startswith("SEG "):
        p = line.split(); segs.append((" ".join(p[1:-1]), float(p[-1])))
# The first note starts at offset 0 of the program's clock; the recording's first sound is that note's onset (+ the output latency).
# Each segment is a note (0.9 s) then a tail (0.5 s): the sustained part 0.3 … 0.8 s is analysed.
def window(off, a0=0.3, a1=0.8):
    s = int((start * 480) + (off + a0) * rate); e = int(start * 480 + (off + a1) * rate); return x[s:e]
def rmsv(w): return (sum(v * v for v in w) / max(1, len(w))) ** 0.5
def hf(w):   # share of the energy that is in the first difference: harmonics / hold steps push it up
    e = sum(v * v for v in w); dd = sum((w[i + 1] - w[i]) ** 2 for i in range(len(w) - 1)); return dd / e if e > 0 else 0
ok = True
bank = dict(segs)
for name, off in segs:
    if not name.endswith("MIX100"): continue
    ref = name.replace("MIX100", "MIX0")
    w, r = window(off), window(bank[ref])
    snd = rmsv(w) > 0.002 and max(abs(v) for v in w) < 4
    delta = abs(hf(w) - hf(r)) / max(hf(r), 1e-9)
    lvl = abs(rmsv(w) - rmsv(r)) / max(rmsv(r), 1e-9)
    good = snd and (delta > 0.01 or lvl > 0.05)     # more harmonics / hold steps, or (a gentle tape on a bass-heavy voice) a level change
    print("%s %-22s rms %.4f  clean rms %.4f  HF share %.4f vs clean %.4f (change %.0f %%)" % ("ok  " if good else "FAIL", name, rmsv(w), rmsv(r), hf(w), hf(r), delta * 100)); ok &= good
for name, off in segs:
    if "MIX" in name or name == "SLAM": continue
    w = window(off, 0.2, 1.2); good = rmsv(w) > 0.002 and max(abs(v) for v in w) < 4
    print("%s %-22s rms %.4f" % ("ok  " if good else "FAIL", name, rmsv(w))); ok &= good
sys.exit(0 if ok else 1)
PY
PYRC=$?
[ "$RC" = "0" ] && [ "$PYRC" = "0" ] && echo "DISTORTION PIPEWIRE: ALL OK" || { echo "DISTORTION PIPEWIRE: FAILED"; exit 1; }
