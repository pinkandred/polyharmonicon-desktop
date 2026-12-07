#!/usr/bin/env bash
# Verifies everything that can be verified without a display: shared-core unit tests (Swift),
# then the real instrument rendering audio headlessly through the C ABI.
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd)"
SCRATCH="$ROOT/build/check"
mkdir -p "$SCRATCH"

echo "== PolyharmoniconCore unit tests =="
swift test --build-system native --package-path "$ROOT/../Packages/PolyharmoniconCore" --scratch-path "$SCRATCH/core" 2>&1 \
    | grep -E "Executed|error|failed" | tail -3

echo "== AppState-level tests: CHORD + FOLLOW, GENERATIVE SEQUENCING (Zero Rule, DICE, legacy era, DRIFT, KEEP / RETURN / UNDO, TRANSFORM, GENERATE, DERIVE, dimension loops, RELATE, persistence), the derived-voice OCTAVE (-3 … +3, follows the source, survives save / load) and SIXTEEN TRACKS (track pages, old eight-track projects, derivation / CHORD + FOLLOW / mute / solo / engine routing on tracks 9–16) =="
swift test --build-system native --package-path "$ROOT/../Packages/PolyharmoniconLinux" --scratch-path "$SCRATCH/linuxpkg" 2>&1 \
    | grep -E "error:|Executed .* tests" | tail -4

echo "== Build bridge + panel =="
./build.sh >/dev/null

echo "== Headless instrument smoke test =="
gcc tests/smoke.c -o "$SCRATCH/smoke" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
XDG_DATA_HOME="$SCRATCH/data" "$SCRATCH/smoke"

echo "== Pad gestures on melodic / drum / chord tracks =="
gcc tests/pads.c -o "$SCRATCH/pads" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
XDG_DATA_HOME="$SCRATCH/data" "$SCRATCH/pads"

echo "== Panel interactions (synthetic mouse + keyboard on the real QML) =="
python3 tests/ui_interactions.py | grep -E "FAIL|ALL OK|FAILED"

echo "== Desktop faceplate: real interactions on the real QML (mouse-driven; modes, roll, drums, chords, mix, FX, engines, tape, resize, legacy projects, TRACK PAGE 1 / 2, the 16 / 32 / 64-step view + panning + CHASE, the derived-voice OCTAVE, old eight-track projects) =="
python3 tests/ui_desktop.py | grep -E "FAIL|ALL OK|FAILED|skip"

echo "== CHORD + FOLLOW heard through the real instrument (FOLLOW off / SNAP / LINE / TRANSPOSE, muted / cleared / stopped chord sources) =="
gcc tests/chordfollow.c -o "$SCRATCH/chordfollow" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/cfdata"; mkdir -p "$SCRATCH/cfdata"; XDG_DATA_HOME="$SCRATCH/cfdata" "$SCRATCH/chordfollow" | grep -E "FAIL|ok  |ALL OK|FAILED"

echo "== GENERATIVE SEQUENCING heard through the real instrument (PITCH loop phasing, DRIFT non-destructive and visible, KEEP / UNDO, TRANSFORM, GENERATE, DERIVE, save / load) =="
gcc tests/generative.c -o "$SCRATCH/generative" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/gendata"; mkdir -p "$SCRATCH/gendata"; XDG_DATA_HOME="$SCRATCH/gendata" "$SCRATCH/generative" | grep -E "FAIL|ALL OK|FAILED"

echo "== SIXTEEN TRACKS heard through the real instrument (PAGE 1 / PAGE 2 selectors, every page-2 track plays its own pitch on its own meter, mute / solo / fader, CHORD + FOLLOW with tracks 12 and 15, save / load) =="
gcc tests/sixteen.c -o "$SCRATCH/sixteen" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/sixdata"; mkdir -p "$SCRATCH/sixdata"; XDG_DATA_HOME="$SCRATCH/sixdata" "$SCRATCH/sixteen" | grep -E "FAIL|ALL OK|FAILED"

echo "== Desktop actions, heard (pitch, micro-timing, 16 drum voices, strum) =="
gcc tests/desk.c -o "$SCRATCH/desk" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/deskdata"; XDG_DATA_HOME="$SCRATCH/deskdata" "$SCRATCH/desk" | grep -E "FAIL|PASS"

echo "== Render-thread headroom =="
gcc tests/bench.c -o "$SCRATCH/bench" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build"
XDG_DATA_HOME="$SCRATCH/data" "$SCRATCH/bench"

echo "== Tape machine (saturation, meters, RECORD to WAV) =="
gcc tests/tape.c -o "$SCRATCH/tape" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/tapedata"; XDG_DATA_HOME="$SCRATCH/tapedata" "$SCRATCH/tape"

echo "== FM engine (PRISM / CLASSIC voices, VOICE switch, engine switching, save/load, pre-PRISM project) =="
gcc tests/fm.c -o "$SCRATCH/fm" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/fmdata"; XDG_DATA_HOME="$SCRATCH/fmdata" "$SCRATCH/fm" | grep -E "FAIL|ALL OK|FAILED"

echo "== WAVE engine (FLOW / CLASSIC voices, live SCAN on held notes, VOICE switch, engine switching, save/load, pre-FLOW project) =="
gcc tests/wave.c -o "$SCRATCH/wave" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/wavedata"; XDG_DATA_HOME="$SCRATCH/wavedata" "$SCRATCH/wave" | grep -E "FAIL|ALL OK|FAILED"

echo "== WAVE classic voice bit-identical (real VoicePool, hooks removed in a scratch core) =="
./wave_lab/classic_hash_check.sh 2>&1 | grep -E "BIT-IDENTICAL|MISMATCH|error"

echo "== GRAN engine (QUANTA / CLASSIC voices, locked clock follows the key, SHIFT, SAMPLE trim, VOICE switch, save/load, pre-QUANTA project) =="
gcc tests/gran.c -o "$SCRATCH/gran" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/grandata"; mkdir -p "$SCRATCH/grandata"; XDG_DATA_HOME="$SCRATCH/grandata" "$SCRATCH/gran" | grep -E "FAIL|ALL OK|FAILED"

echo "== GRAN render cost through the real instrument (256-frame blocks, sequencer paced in real time) =="
gcc tests/gran_bench.c -o "$SCRATCH/gran_bench" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/granbenchdata"; mkdir -p "$SCRATCH/granbenchdata"; XDG_DATA_HOME="$SCRATCH/granbenchdata" "$SCRATCH/gran_bench" | grep -E "OVER LIMIT|ALL OK|QUANTA: 6 notes, worst|CLASSIC: 6 notes, densest"

echo "== GRAN CLASSIC engine bit-identical (shipped Grainer, QUANTA hooks removed in a scratch core) =="
./granular_lab/classic_hash_check.sh 2>&1 | grep -E "BIT-IDENTICAL|MISMATCH|error"

echo "== REVERB family (HALL / PLATE / SPRING / SHIMMER + the v1 modes: every mode and encoder, engines beneath, SR-1, LFO map, save/load, pre-family project) =="
gcc tests/reverb.c -o "$SCRATCH/reverb" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/reverbdata"; mkdir -p "$SCRATCH/reverbdata"; XDG_DATA_HOME="$SCRATCH/reverbdata" "$SCRATCH/reverb" | grep -E "FAIL|ALL OK|FAILED"

echo "== REVERB render cost through the real instrument (256-frame blocks, paced) =="
gcc tests/reverb_bench.c -o "$SCRATCH/reverb_bench" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/rbdata"; mkdir -p "$SCRATCH/rbdata"; XDG_DATA_HOME="$SCRATCH/rbdata" "$SCRATCH/reverb_bench" | tee "$SCRATCH/reverb_bench.txt" | grep -E "OVER LIMIT|ALL OK|WORST|SHIMMER on each"

echo "== REVERB v1 engine bit-identical to git HEAD =="
./reverb_lab/classic_hash_check.sh 2>&1 | grep -E "BIT-IDENTICAL|MISMATCH|error"

if command -v pactl >/dev/null && command -v pw-record >/dev/null && pactl info >/dev/null 2>&1; then
    echo "== CHORD + FOLLOW through the real PipeWire path (private null sink, recorded and pitch-measured) =="
    ./tests/chordfollow_pipewire.sh 2>&1 | grep -E "FAIL|ALL OK|FAILED|ok  "
    echo "== GENERATIVE SEQUENCING through the real PipeWire path (private null sink: the PITCH loop and a generated melody, recorded and pitch-measured) =="
    ./tests/generative_pipewire.sh 2>&1 | grep -E "FAIL|ALL OK|FAILED|ok  .*(pitch loop|generated)"
    echo "== REVERB through the real PipeWire path (private null sink, recorded and analysed) =="
    ./tests/reverb_pipewire.sh 2>&1 | grep -E "FAIL|ALL OK|FAILED|recording|ok   "
fi

echo "== DELAY family (TAPE ECHO / MULTI-TAP / SLAPBACK / REVERSE / PITCH SHIFT / GRANULAR + the first-engine modes: every mode and encoder in both banks, bank flip, engines beneath, SR-1, reverb chains, LFO map, save/load, pre-family project) =="
gcc tests/delay.c -o "$SCRATCH/delay" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/delaydata"; mkdir -p "$SCRATCH/delaydata"; XDG_DATA_HOME="$SCRATCH/delaydata" "$SCRATCH/delay" | grep -E "FAIL|ALL OK|FAILED"

echo "== DELAY render cost through the real instrument (256-frame blocks, paced) =="
gcc tests/delay_bench.c -o "$SCRATCH/delay_bench" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/dbdata"; mkdir -p "$SCRATCH/dbdata"; XDG_DATA_HOME="$SCRATCH/dbdata" "$SCRATCH/delay_bench" | tee "$SCRATCH/delay_bench.txt" | grep -E "OVER LIMIT|ALL OK|WORST|ABUSE|GRANULAR maximum|GRANULAR reverse"

echo "== DELAY first engine bit-identical to git HEAD =="
./delay_lab/classic_hash_check.sh 2>&1 | grep -E "BIT-IDENTICAL|MISMATCH|error"

if command -v pactl >/dev/null && command -v pw-record >/dev/null && pactl info >/dev/null 2>&1; then
    echo "== DELAY through the real PipeWire path (private null sink, recorded and analysed) =="
    ./tests/delay_pipewire.sh 2>&1 | grep -E "FAIL|ALL OK|FAILED|recording|ok   "
fi

if command -v pactl >/dev/null && command -v pw-record >/dev/null && pactl info >/dev/null 2>&1; then
    echo "== GRAN through the real PipeWire path (private null sink, recorded and analysed) =="
    ./tests/gran_pipewire.sh 2>&1 | grep -E "FAIL|ALL OK|FAILED|recording|pad "
else
    echo "== GRAN PipeWire check skipped (needs a running PipeWire + pactl + pw-record) =="
fi

echo "== DISTORTION family (TAPE SAT / DISTORTION / FUZZ / BIT CRUSH + the four v1 modes: every mode and encoder in both banks, bank flip, engines beneath, SR-1, delay / reverb chains, LFO map, save/load, pre-family project) =="
gcc tests/distortion.c -o "$SCRATCH/distortion" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/distdata"; mkdir -p "$SCRATCH/distdata"; XDG_DATA_HOME="$SCRATCH/distdata" "$SCRATCH/distortion" | grep -E "FAIL|ALL OK|FAILED"

echo "== DISTORTION render cost through the real instrument (256-frame blocks, paced) =="
gcc tests/distortion_bench.c -o "$SCRATCH/distortion_bench" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/dsbdata"; mkdir -p "$SCRATCH/dsbdata"; XDG_DATA_HOME="$SCRATCH/dsbdata" "$SCRATCH/distortion_bench" | tee "$SCRATCH/distortion_bench.txt" | grep -E "OVER LIMIT|ALL OK|ABUSE|all four modes mixed|REVERB → DELAY"

echo "== DISTORTION v1 processors (soft / tapesat / waveshaper / fuzz / bit crusher) byte-identical to git HEAD =="
./distortion_lab/legacy_check.sh 2>&1 | grep -E "IDENTICAL|DIFFERS|CHANGED|MISMATCH|failed|OK"

echo "== DISTORTION engines allocate nothing inside process() (LD_PRELOAD malloc counter, every control moving, hostile input) =="
gcc -shared -fPIC distortion_lab/malloc_count.c -o "$SCRATCH/libmalloc_count.so"
swift build -c release --build-system native --package-path distortion_lab --scratch-path "$ROOT/build/distortion_lab" 2>&1 | grep -E "error" || true
(cd distortion_lab && LD_PRELOAD="$SCRATCH/libmalloc_count.so" "$ROOT/build/distortion_lab/release/distortion-lab" noalloc "$SCRATCH" | grep -E "NOALLOC|FAILED")

echo "== DRONE core (C, self-contained): just intonation, voice-leading glide, tempo-locked beats, endless rise, strings, release to silence, every knob corner; cost; zero allocation =="
DRONE_CORE="$ROOT/../Packages/PolyharmoniconCore/Sources/PHDrone"
gcc -std=c99 -O2 -D_GNU_SOURCE -Wall -Wextra -Wno-unused-parameter -I"$DRONE_CORE/include" "$DRONE_CORE/drone.c" drone_lab/drone_lab.c -o "$SCRATCH/drone-lab" -lm
"$SCRATCH/drone-lab" test | grep -E "FAIL|ALL OK"
"$SCRATCH/drone-lab" bench | grep -E "core per track"
LD_PRELOAD="$SCRATCH/libmalloc_count.so" "$SCRATCH/drone-lab" noalloc | grep -E "NOALLOC|FAIL"

if command -v pactl >/dev/null && command -v pw-record >/dev/null && pactl info >/dev/null 2>&1; then
    echo "== DISTORTION through the real PipeWire path (private null sink, recorded and analysed) =="
    ./tests/distortion_pipewire.sh 2>&1 | grep -E "FAIL|ALL OK|FAILED|recording"
fi

echo "== TRUE 100 % WET: every reverb and delay mode through the real instrument (MIX 100 = wet only, MIX 0 = dry only, MIX 50 = both) =="
gcc tests/fx_mix.c -o "$SCRATCH/fx_mix" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/fxmixdata"; mkdir -p "$SCRATCH/fxmixdata"; XDG_DATA_HOME="$SCRATCH/fxmixdata" "$SCRATCH/fx_mix" | grep -E "FAIL|ALL OK|FAILED"

echo "== SMPL v2 end to end (import, exact pitch, no aliasing, stereo, loops, zones, velocity layers, save → NEW process reload, pre-v2 project, missing files) =="
./tests/sampler.sh 2>&1 | grep -E "FAIL|ALL OK|FAILED|stripped"

echo "== Sample routing + CLEAR (every engine under an assigned sample: pads, sequencer, ARP, STRUM, voice release on engine switch; CLEAR keeps the WAV; save + fresh-process reload) =="
./tests/sample_routing.sh 2>&1 | grep -E "FAIL|ALL OK|FAILED"

echo "== AUTO SAMPLE end to end (internal source: plan, cancel, keep, undo, zones, pitch, dynamics) =="
./tests/autosample.sh 2>&1 | grep -E "FAIL|ALL OK|FAILED"

echo "== SMPL render cost through the real instrument (256-frame blocks, paced) =="
gcc tests/sampler_bench.c -o "$SCRATCH/sampler_bench" -Lbuild -lpolyharmonicon_bridge -Wl,-rpath,"$ROOT/build" -lm
rm -rf "$SCRATCH/sbdata"; mkdir -p "$SCRATCH/sbdata"; XDG_DATA_HOME="$SCRATCH/sbdata" "$SCRATCH/sampler_bench" | tee "$SCRATCH/sampler_bench.txt" | grep -E "OVER LIMIT|ALL OK|32 voices|4 sampler|AUTO SAMPLE"

if command -v pactl >/dev/null && command -v pw-play >/dev/null && command -v pw-dump >/dev/null && pactl info >/dev/null 2>&1; then
    echo "== WEB/APP + SYSTEM capture and AUTO SAMPLE through real PipeWire (private null sinks; source loss, reconnect, self-feedback guard) =="
    ./tests/capture_pipewire.sh 2>&1 | grep -E "FAIL|ALL OK|FAILED|CAPTURE"
    echo "== Sample routing + CLEAR through real PipeWire (the bug workflow, recorded and analysed: the sample's tone is in SMPL, absent under ANALOG / FM, released on a switch, silent once CLEARED) =="
    ./tests/sample_routing_pipewire.sh 2>&1 | grep -E "FAIL|ALL OK|FAILED|recording|region"
else
    echo "== PipeWire capture check skipped (needs a running PipeWire + pactl + pw-play + pw-dump) =="
fi
