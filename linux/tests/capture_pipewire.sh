#!/usr/bin/env bash
# WEB/APP + SYSTEM capture through real PipeWire. Private null sinks only: nothing is played on the speakers.
# phx_src: where the test "web app" plays (pw-play) · phx_out: where the instrument plays · the instrument captures phx_src's players.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"; SCR="$ROOT/build/check/cap"; rm -rf "$SCR"; mkdir -p "$SCR"
gcc tests/fake_synth.c -o "$SCR/fake_synth" -lasound -lm
gcc tests/capture_pw.c -o "$SCR/capture_pw" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
python3 - "$SCR/tone.wav" <<'PY'
import wave, struct, math, sys
w = wave.open(sys.argv[1], 'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000)
for i in range(48000 * 150):
    t = i / 48000.0
    # a plucked, harmonic-rich 440 Hz tone that re-strikes every 1.5 s (so a take made at any moment has an attack and a pitch)
    ph = t % 1.5
    s = sum(math.sin(2 * math.pi * 440 * k * t) * math.exp(-ph / (0.5 / k)) / k for k in range(1, 7)) * 1.2
    a = 0.0 if i < 4800 else 1.0                                               # 100 ms of silence first: the take must trim it
    w.writeframes(struct.pack('<hh', int(0.3 * 32767 * s * a), int(0.15 * 32767 * s * a)))
w.close()
PY
M1=$(pactl load-module module-null-sink sink_name=phx_capsink sink_properties=device.description=PHX_CAPSINK)
M2=$(pactl load-module module-null-sink sink_name=phx_out sink_properties=device.description=PHX_OUT)
PLAYER=0
cleanup() { [ "$PLAYER" != 0 ] && kill $PLAYER 2>/dev/null || true; pactl unload-module "$M1" >/dev/null 2>&1 || true; pactl unload-module "$M2" >/dev/null 2>&1 || true; }
trap cleanup EXIT
play() { pw-play --target phx_capsink -P media.name=PHX-APP,application.name=PHX-APP "$SCR/tone.wav" & PLAYER=$!; sleep 0.8; }
run() { PIPEWIRE_NODE=phx_out XDG_DATA_HOME="$SCR/data$1" "$SCR/capture_pw" "$1" | grep -E "^(ok|FAIL|CAPTURE|READY)" | tee -a "$SCR/all.txt"; }
mkdir -p "$SCR/dataapp" "$SCR/dataauto" "$SCR/datasystem" "$SCR/datalost" "$SCR/datareconnect" "$SCR/dataself"
play; run app; run system
kill $PLAYER; wait $PLAYER 2>/dev/null || true; PLAYER=0; sleep 0.3
# source disappearance: kill the player while the instrument is recording it
play
( PIPEWIRE_NODE=phx_out XDG_DATA_HOME="$SCR/datalost" "$SCR/capture_pw" lost | grep --line-buffered -E "^(ok|FAIL|CAPTURE|READY)" > "$SCR/lost.txt" ) &
LP=$!
for i in $(seq 1 100); do grep -q READY "$SCR/lost.txt" 2>/dev/null && break; sleep 0.2; done
kill $PLAYER; wait $PLAYER 2>/dev/null || true; PLAYER=0
wait $LP || true; grep -v READY "$SCR/lost.txt" | tee -a "$SCR/all.txt"
# reconnect: a fresh player (new node, new serial) after the old one is gone
play; run reconnect
# AUTO SAMPLE: MIDI out → a stand-in software instrument (ALSA seq client) → pw-play → PipeWire → capture → zones
( "$SCR/fake_synth" | pw-play --target phx_capsink -P media.name=PHX-SYNTH,application.name=PHX-SYNTH --raw --format s16 --rate 48000 --channels 2 - ) & SYNTH=$!
sleep 1.2; mkdir -p "$SCR/dataauto"; run auto
pkill -x fake_synth || true; kill $SYNTH 2>/dev/null || true; sleep 0.4
# the instrument's render cost while it captures a running application AND plays (CAPTURE_BENCH adds one scenario to the sampler bench)
play
gcc tests/sampler_bench.c -o "$SCR/sampler_bench" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
mkdir -p "$SCR/databench"
CAPTURE_BENCH=1 XDG_DATA_HOME="$SCR/databench" "$SCR/sampler_bench" | grep -E "WEB/APP capture|OVER LIMIT|ALL OK" | tee -a "$SCR/all.txt"
kill $PLAYER; wait $PLAYER 2>/dev/null || true; PLAYER=0
# self-feedback guard: the instrument plays into phx_out; SYSTEM capture of phx_out must warn
run self
if grep -q "^FAIL" "$SCR/all.txt"; then echo "CAPTURE PIPEWIRE: FAILED"; exit 1; fi
python3 - "$SCR" <<'PY'
# keep the captured clip (L + R library files of the APP take) for the listening tests
import sys, glob, os, wave, struct, array
scr = sys.argv[1]
files = sorted(glob.glob(scr + '/dataapp/polyharmonicon/Samples/*.wav'), key=os.path.getmtime)
def rd(p):
    d = open(p, 'rb').read(); i = d.find(b'data'); a = array.array('f'); a.frombytes(d[i + 8:i + 8 + (len(d) - i - 8) // 4 * 4]); return a
if len(files) >= 2:
    l, r = rd(files[0]), rd(files[1]); n = min(len(l), len(r))
    w = wave.open(scr + '/captured.wav', 'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000)
    for i in range(n): w.writeframes(struct.pack('<hh', int(max(-1, min(1, l[i])) * 32000), int(max(-1, min(1, r[i])) * 32000)))
    w.close()
PY
echo "CAPTURE PIPEWIRE: ALL OK"
