#!/usr/bin/env bash
# The sample-routing workflow through the real PipeWire path: a private null sink receives the instrument's stream, pw-record captures it, and the recording is
# analysed: the sample's tone is in the SMPL regions and ABSENT under ANALOG / FM, the held looped sample ends when the engine is switched, and the cleared
# track makes no sound. Nothing is played on the speakers.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"; SCR="$ROOT/build/check/routepw"; rm -rf "$SCR"; mkdir -p "$SCR"
python3 - "$SCR/tone.wav" <<'PY'
import wave, struct, math, sys
w = wave.open(sys.argv[1], 'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(48000)
w.writeframes(b''.join(struct.pack('<h', int(14000 * math.sin(2 * math.pi * 1000 * i / 48000))) for i in range(96000))); w.close()
PY
gcc tests/sample_routing_pw.c -o "$SCR/pw" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
MOD=$(pactl load-module module-null-sink sink_name=route_pw_test sink_properties=device.description=route_pw_test)
trap 'pactl unload-module "$MOD" >/dev/null 2>&1 || true; kill $REC 2>/dev/null || true' EXIT
pw-record --target route_pw_test --rate 48000 --channels 2 --format f32 -P stream.capture.sink=true "$SCR/rec.wav" 2>"$SCR/rec.err" &
REC=$!
sleep 0.7
set +e
PIPEWIRE_NODE=route_pw_test XDG_DATA_HOME="$SCR/data" "$SCR/pw" "$SCR/tone.wav" | tee "$SCR/log.txt" | grep -E "^(ok|FAIL|PW:)"
RC=${PIPESTATUS[0]}
set -e
sleep 0.3; kill -INT $REC 2>/dev/null || true; wait $REC 2>/dev/null || true
python3 - "$SCR/rec.wav" <<'PY'
import sys, struct, array
import numpy as np
d = open(sys.argv[1], 'rb').read()
o = 12; fmt = 1; ch = 2; rate = 48000; bits = 16; data = b''
while o + 8 <= len(d):
    cid = d[o:o + 4]; sz = struct.unpack('<I', d[o + 4:o + 8])[0]
    if cid == b'fmt ': fmt, ch, rate = struct.unpack('<HHI', d[o + 8:o + 16]); bits = struct.unpack('<H', d[o + 22:o + 24])[0]
    if cid == b'data': data = d[o + 8:o + 8 + sz] if sz < len(d) else d[o + 8:]
    o += 8 + sz + (sz & 1)
a = array.array('f' if (fmt == 3 and bits == 32) else 'h'); a.frombytes(data[:len(data) // a.itemsize * a.itemsize])
x = np.array(a, dtype=np.float64)[::ch] / (1 if fmt == 3 else 32768)
print("recording: %.1f s, peak %.3f" % (len(x) / rate, np.abs(x).max()))
blk = 480
env = np.sqrt(np.convolve(x * x, np.ones(blk) / blk, 'same'))[::blk]
live = env > 0.004
regions = []; i = 0
while i < len(live):
    if live[i]:
        j = i
        while j < len(live) and (live[j] or (j + 40 < len(live) and live[j:j + 40].any())): j += 1   # 400 ms of silence ends a region
        regions.append((i * blk, j * blk)); i = j
    else: i += 1
for k, (s, e) in enumerate(regions): print("region %d: %.2f s … %.2f s (%.2f s)" % (k + 1, s / rate, e / rate, (e - s) / rate))
ok = True
def check(name, c, extra=""):
    global ok; print(("ok   " if c else "FAIL ") + name + ("  " + extra if extra else "")); ok &= bool(c)
check("exactly six sounding regions (R1…R5 and the held loop); the CLEARED and RELOADED pads are silent", len(regions) == 6, "(%d)" % len(regions))
if len(regions) >= 6:
    def seg(k, off=0.5, ln=0.8): s = regions[k][0]; return x[int(s + off * rate): int(s + (off + ln) * rate)]
    def dom(v):
        w = np.hanning(len(v)); sp = np.abs(np.fft.rfft(v * w)); fr = np.fft.rfftfreq(len(v), 1 / rate)
        return fr[int(np.argmax(sp))], sp, fr
    def band(sp, fr, f, bw=12): m = (fr > f - bw) & (fr < f + bw); return float((sp[m] ** 2).sum() / ((sp ** 2).sum() + 1e-12))
    f1, sp1, fr1 = dom(seg(0)); f5, sp5, fr5 = dom(seg(4))
    check("R1 SMPL plays the sample's own tone (a pure sine)", band(sp1, fr1, f1) > 0.9, "(%.1f Hz, purity %.3f)" % (f1, band(sp1, fr1, f1)))
    check("R5 back on SMPL: the same sample tone again", abs(f5 - f1) < 3 and band(sp5, fr5, f5) > 0.9, "(%.1f Hz)" % f5)
    for k, name in ((1, "ANALOG"), (2, "FM")):
        _, sp, fr = dom(seg(k)); leak = band(sp, fr, f1)
        check("R%d %s: no trace of the sample's tone underneath (%.1f Hz)" % (k + 1, name, f1), leak < 0.02, "(energy fraction %.4f)" % leak)
        check("R%d %s: the synth is sounding" % (k + 1, name), np.abs(seg(k)).max() > 0.006, "(peak %.3f; the PipeWire path runs at the master level, quieter than the offline renders)" % np.abs(seg(k)).max())
    check("R4 GRAN/QUANTA sounds (its own sample-granular voice)", np.abs(seg(3)).max() > 0.006)
    held = (regions[5][1] - regions[5][0]) / rate
    check("R6 the held looped sample ended soon after the engine switch (no hanging voice)", held < 2.0, "(%.2f s; switch at +1.0 s, release 120 ms)" % held)
sys.exit(0 if ok else 1)
PY
PYRC=$?
[ "$RC" = "0" ] && [ "$PYRC" = "0" ] && echo "SAMPLE ROUTING PIPEWIRE: ALL OK" || { echo "SAMPLE ROUTING PIPEWIRE: FAILED"; exit 1; }
