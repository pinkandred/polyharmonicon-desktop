# Polyharmonicon — Linux desktop

The iPad instrument running natively on Linux (built and verified on Omarchy / Arch, Wayland).

    ./run.sh          # builds on first run, then launches
    ./install.sh      # per-user install: ~/.local/bin/polyharmonicon + desktop entry
    ./install-desktop-entry.sh # register this checkout in the desktop launcher
    ./check.sh        # unit tests + headless instrument tests (no display or audio device needed)

Needs: `swift` 6.x, `qt6-base`, `qt6-declarative`, `pipewire`, `alsa-lib`. Uses
`--build-system native` because the Arch `swift-bin` package does not link
`swift-autolink-extract` into `/usr/bin`.

## How it is put together

    Qt/QML faceplate (linux/*.qml)              draws a JSON snapshot, sends named gestures
        │  C ABI  (polyharmonicon_bridge.h)
    PolyharmoniconInstrument (Packages/PolyharmoniconLinux)
        │   AppState.swift, PanelActions.swift, ProjectPersistence.swift, Sampler.swift, AppState+Drawing.swift
        │   ← the very same files the iPad app builds (symlinks), plus small Linux shims
        │   PanelModel/Bridge (snapshot + actions), PipeWire out/in, ALSA-sequencer MIDI, WAV I/O
    PolyharmoniconCore (Packages/PolyharmoniconCore)   shared by iOS and Linux
        VoicePool (sub / wavetable / FM / granular / sampler-voices / drums / FX chain / master bus),
        sample-accurate scheduler, Theory, DrumSynth, M2DX FM, FX (reverb/delay/distortion family/dynamics)…

The sequencer, generative engine, chords, arp, patterns, MIDI sync, persistence… all live in
`AppState.swift` and are not reimplemented: Linux compiles that file. Where the iPad UI had
gesture logic inside SwiftUI views (encoders, touch strip, pads, utility keys, track rail), it now
lives in `PanelActions.swift` and both front ends call it.

## Desktop faceplate (default UI)

`./run.sh` opens the desktop Polyharmonicon: a permanent shell (transport, PATTERNS, TRACKS, OCTAVE, STRUM, SR-1 tape
machine, mode keys) around a centre that morphs with the mode and the selected track type. `POLYHARMONICON_UI=classic`
launches the original iPad-shaped panel (kept because its tests guard the engine wiring).

- **PLAY / SEQ** (one surface; PLAY grows into SEQ): melodic = 8×16 roll + 4×8 scale pads; drum = 16 voices × 16 steps +
  16 pads named after what is loaded; chord = chord roll with real names (Cm7, Abmaj7…) + 4×8 chord pads; texture = XY + scenes.
  SEQ roll: click = note, drag = move (magnetic), edge = length, **Ctrl/Alt-drag = micro-timing** (0.1 % of a step units),
  **Shift+click = pitch picker** (auditions as you move; scale tones, or all with CHROMATIC), right/double-click = delete,
  Delete/←/→ (Alt = finest nudge) act on the selection.
- **ENGINE**: engine tabs (SUB · WAVE · SMPL · GRAN · FM · MIDI) reorganise the workspace around that synthesis method
  (granular: waveform, grain cloud, playback, shape, source, envelope). **MOD**: nine physical modulation positions for the supported synthesis and FX LFO sources, including RANDOM waveforms and parameter mapping; ARP and the sound library are in its secondary panel.
- **FX**: six insert processors per track in a 3 × 2 rack, with per-effect graphics (reverb / delay / saturation / compressor / bit-crusher) and a detail panel for extended controls. General modulation lives in MOD.
- **MIX**: eight channels + master with real meters. **SCALE**: key wheel, scale shapes, keyboard, chord ladder. **PTRN**: whole
  pattern, operations, pattern chain.
- **SR-1 tape machine**: TAPE = the output recorded through a model of a pristine 1970s 2-inch studio machine
  (`PolyharmoniconCore/SR1Tape.swift`; research, model and measurements in `TAPE_DSP_RESEARCH.md`). DRIVE is the record
  level (playback trimmed to match, so it changes character, not loudness); 15 / 30 IPS changes EQ standard, head bump,
  treble extension, hiss, flutter and saturation behaviour, and is remembered in `~/.local/share/polyharmonicon/tape.json`.
  The master fader feeds the tape, as on a console. TAPE OFF is a bit-exact bypass. `tape_lab/` holds the offline
  measurement / benchmark / listening-render tool:
  `cd tape_lab && swift build -c release --build-system native --scratch-path ../build/tape_lab`, then
  `../build/tape_lab/release/tape-lab measure results | bench | render <dry.wav> <outdir>` and `python3 plot.py`.
  RECORD writes the resulting stereo output to `~/.local/share/polyharmonicon/tape/*.wav` (float32). Both live at the end of the
  render callback (`TapeMachine.swift`), RT-safe (ring buffer + writer thread). Not a DAW: no playback, takes or editing.
- **SUB engine ANALOG voice**: a Moog-informed subtractive voice (VCO pairs, nonlinear ladder, RC contours, analog
  drift) — research, model and measurements in `SUBTRACTIVE_DSP_RESEARCH.md`. SOUND ▸ FILT knobs 5/6/8 = DRIVE / DETUNE /
  VOICE (ANALOG · CLASSIC); older projects load CLASSIC and sound unchanged. `synth_lab/` holds the measurement,
  benchmark and listening-render tools (`./render_listening.sh` → `~/Music/Polyharmonicon Subtractive listening tests`).
- **FM engine PRISM voice**: a rebuilt voice for the 4-operator FM engine (punch, velocity that opens the spectrum, real modulator
  release, per-note bandwidth management + 2× oversampling, feedback sine → saw → chaos) — research, model and measurements in
  `FM_DSP_RESEARCH.md`. FM ▸ FILT slot 4 = VOICE (PRISM · CLASSIC), MOD slots 7/8 = STRIKE / TOUCH; older projects load CLASSIC and sound
  unchanged. `fm_lab/` holds the measurement, Bessel-theory, benchmark and listening-render tools (`./render_listening.sh` →
  `~/Music/Polyharmonicon FM listening tests`; `swift build -c release --build-system native --scratch-path ../build/fm_lab`, then
  `../build/fm_lab/release/fm-lab math|env|alias|voice|bench|tune|classichash results`, `python3 plot.py`).
- **WAVE engine FLOW voice**: a new wavetable voice where the table position is a live signal (knob / strip / LFO moves are heard on held notes),
  a note can travel the table on its own (SCAN ENV on the filter-envelope clock), velocity shapes the trip (VEL>SCAN), frames blend liquid or step
  cycle-synchronously (CHARACTER), MOTION reaches audio rate, tables are loudness-matched and phase-aligned with a smooth mip crossfade, and the oscillator
  starts every note at phase 0, exactly in tune. Twelve new tables (ids 17-28). Research and measurements: `WAVETABLE_DSP_RESEARCH.md`.
  WAVE ▸ FILT slots 5-8 = SCAN ENV / VEL>SCAN / CHARACT / VOICE (FLOW · CLASSIC); older projects load CLASSIC (bit-identical, `wave_lab/classic_hash_check.sh`).
  `wave_lab/` holds the measurement, benchmark and listening-render tools (`./render_listening.sh` → `~/Music/Polyharmonicon Wavetable listening tests`;
  `swift build -c release --build-system native --scratch-path ../build/wave_lab`, then
  `../build/wave_lab/release/wave-lab tables|mip|interp|scan|voice|mod|velocity|robust|bench|classichash results`, `python3 plot.py`).
- **GRAN engine QUANTA voice**: a second voice for the melodic granular engine. The grain clock is locked to the key (so every sample is in tune), the material
  is read at its own speed (so formants stay put; SHIFT moves them), time is a separate hand (POS · TIME · SPRAY, velocity can move the start), DENS travels from sparse
  grains through rhythm and texture into the locked tone, CHAOS from an exact grain train to an asynchronous cloud; notes restart the clock, chords keep their level, steals fade,
  the SAMPLE trim and gain finally apply, upward transposition goes through an anti-aliasing mip pyramid. Research and measurements: `GRANULAR_DSP_RESEARCH.md`.
  GRAN ▸ TEXTURE = POS TIME SPRAY DENS GRAIN SHIFT CHAOS SCATTER, SHAPE = LEVEL WIDTH WINDOW FILTER VEL>POS TOUCH DIR VOICE (QUANTA · CLASSIC); older projects load CLASSIC
  (bit-identical, `granular_lab/classic_hash_check.sh`); texture tracks are untouched. `granular_lab/` holds the measurement, benchmark and listening-render tools
  (`./run_lab.sh` regenerates `results/`; `./render_listening.sh` → `~/Music/Polyharmonicon Granular listening tests`;
  `../build/granular_lab/release/granular-lab audit|expA|expB|expC|expD|width|classichash results`). `tests/gran.c`, `tests/gran_bench.c` and `tests/gran_pipewire.sh`
  (the real PipeWire path into a private null sink, recorded and analysed) are in `./check.sh`.
- 16 drum lanes: sequencer arrays now have 16 rows per track (`AppState.laneRows`); drum row = voice. Nudge is stored in
  0.1 %-of-a-step units (`AppState.nudgeUnit`). Older saves load unchanged (migrated on load).

Tests: `./check.sh` (adds `tests/ui_desktop.py` — real mouse/keyboard gestures on the QML, `tests/desk.c` — pitch, micro-timing,
16 drum voices and strum heard, `tests/tape.c`). Screenshots: `./shot.sh out.png [WxH] "script;steps"`.


### Sampler (SMPL): import, capture, multi-sample, AUTO SAMPLE

ENGINE ▸ **SMPL** opens one sampler with five tabs that are the encoder banks: **SAMPLE** (waveform, START/END, ROOT, GAIN, loop mode, loop points, cross-fade), **VOICE** (attack, release, tune, reverse, one-shot, velocity fade, `READ: SINC | LEGACY`), **MULTI** (zone map: keys × velocity; ADD ZONE, REMOVE, AUTO MAP; nearest root wins, the lower one on a tie), **CAPTURE** and **AUTO**.

- **CAPTURE** — `INPUT` (a capture device), `WEB/APP` (one application's audio, e.g. a browser tab: listed by name once it plays), `SYSTEM` (what a device plays), `RESAMPLE` (Polyharmonicon's own master or one track, post-FX). Pick a source, **ARM** (the lamp shows LIVE / SILENCE / SOURCE LOST), **REC** … **REC**. The take keeps 0.3 s before the press, is auto-trimmed (silence, non-destructively: START/END), normalised (GAIN) and its root detected when the pitch is clear; options TRIM / NORM / ROOT / → ZONE. If the source disappears the stream does not move to another source; the take so far is kept. This hears audio the system already plays through PipeWire — it downloads and decrypts nothing. SYSTEM warns when Polyharmonicon is itself playing into that device.
- **AUTO SAMPLE** — LOW / HIGH note, STEP, LENGTH, TAIL, VELOCITY LAYERS and a TRIGGER: another Polyharmonicon track (exact, sample-accurate, taken post-FX) or MIDI OUT (an external synth or a software instrument; arm its audio on CAPTURE first). START plays every note, records it, trims it and builds mapped zones; CANCEL leaves everything as it was, KEEP SO FAR saves what exists, UNDO restores the previous mapping (the samples stay in the library).
- Everything is stored in the project and the data directory (`~/.local/share/polyharmonicon/Samples/`); sample files are never deleted (unreferenced ones are parked in `Samples/Unreferenced/`). Projects from before this version load unchanged (a single sample across the keyboard).
- **CLEAR** (`✕ CLEAR` beside LOAD / REC / AUD) stops the track using its sample — on a MULTI map only the selected zone — and never deletes the WAV or the library entry. The engine tab decides what plays: a sample that stays assigned under SUB / WAVE / FM / GRAN / MIDI is silent there and plays again the moment SMPL is selected; leaving SMPL releases whatever the track was sounding.
- Reading: pitched playback is band-limited (windowed sinc, the cutoff follows the transposition, octave mip levels for samples): no aliasing, no darkening. Numbers: `SAMPLER_DSP_RESEARCH.md`; lab `sampler_lab/`; listening tests in `~/Music/Polyharmonicon Sampler listening tests/`.
- **DISTORTION family**: FX ▸ DISTORTION ▸ **TAPE SAT** (the recording medium overdriven: treble saturates first; no machine noise, wow or hiss — that is SR-1), **DISTORTION** (tight high-pass → clipper → dry low band back; chords and bass stay articulate), **FUZZ** (asymmetric stages; BIAS, STARVE = dying battery, OCT) and **BIT CRUSH** (sample rate and bit depth as two independent mechanisms, dither, anti-alias FILTER). Up to 9 parameters in two banks of six (re-select the slot page to flip). The first processors stay as SOFT CLIP v1 / TAPE SAT v1 / WAVESHAPER v1 / FUZZ v1 and BIT CRUSHER v1 (old projects unchanged, byte-identical code). DRIVE changes density, not loudness. Numbers, sources read and rejected approaches: `DISTORTION_DSP_RESEARCH.md`; lab `distortion_lab/`; listening tests in `~/Music/Polyharmonicon Distortion listening tests/`. Tests: `tests/distortion.c`, `distortion_bench.c`, `distortion_pipewire.sh`, `distortion_lab/legacy_check.sh`.
- **MIX means wet**: every reverb and delay MIX 100 is wet only and MIX 0 dry only (a stereo "side" signal used to bypass the effect; fixed).
- Tests: `tests/sampler.sh` (import → pitch → loops → zones → save → restart → old/missing projects), `tests/autosample.sh`, `tests/fx_mix.c`, `tests/capture_pipewire.sh` (private null sinks, `pw-play` as the "web app", an ALSA-sequencer stand-in synth; capture, loss, reconnect, AUTO SAMPLE over MIDI), `tests/sampler_bench.c`; all run from `check.sh`.

## Using it (classic panel)

- **Changing a track's type / synth engine:** press the **ENGINE** key (mode bar, bottom), then drag
  encoder 1 (TYPE: melodic/chord/drum/texture) or encoder 2 (ENGINE: SUB, WAVE, SMPL, GRAN, LFM, MIDI).
  The screen lists the choices and you can also click them. Other pages: MOD, FX, MIX, SCALE, PTRN.

- Mouse: drag encoders vertically (double-click = default, wheel = fine), click pads/steps/keys.
  Hold a mode key for the page map. Touch strip: drag.
- Keyboard: `Shift` = SHIFT, `Space` = play/stop, `F1`–`F8` tracks, and the pads are
  `1–8` / `Q–I` / `A–K` / `Z–,` (top row to bottom row).
- MIDI: appears in `aconnect -l` as "Polyharmonicon". Every readable port is subscribed
  automatically (notes, clock, start/stop); MIDI OUT engines send to any writable port.
- Audio: a PipeWire stream "polyharmonicon". Live sampling records from the default input;
  if your session has no default source set `POLYHARMONICON_INPUT=<node name>` (see `pw-cli ls Node`).
- Files: projects and samples live in `~/.local/share/polyharmonicon` (`$XDG_DATA_HOME`);
  bounces are written there as 24-bit WAV.

Debug hooks: `PH_OFFLINE=1` (no audio device; host pulls audio), `POLYHARMONICON_PLAY=1`,
`POLYHARMONICON_SCREENSHOT=file.png`, and `POLYHARMONICON_SCRIPT="action[args];wait=ms;shot=file;quit" (also press=@item:fx,fy[:shift+ctrl+alt], rclick=, key=alt+Left, ui=SEQ, dump=)`.

## Known gaps vs. the iPad app
- No multi-touch (one pointer at a time); pad gestures are otherwise identical.
- The wavetable library sheet and the draw canvas are not ported (tables can still be chosen on the encoders).
- Display details still to draw: granular/live waveforms, FX parameter graphs, ENGINE/SCALE side panels
  (their values are on the encoder read-outs).
- No AUv3 / plugin hosting (also deferred on iOS).
