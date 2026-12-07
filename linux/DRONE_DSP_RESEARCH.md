# DRONE engine — design, numbers, credits (2026-12-02)

DRONE is `trackEngine 6`, available on every melodic and chord track. Its sound core is one self-contained C99 file with no
app, UI or platform dependency (`Packages/PolyharmoniconCore/Sources/PHDrone/drone.c`, contract in `include/ph_drone.h`, libm only),
so it can later be wrapped as a standalone plugin that takes its chords from MIDI. All code is ours. Plan: `/mnt/project-files/polyharmonicon/drone-engine-plan.md`.

## What makes it ours

1. **Chord-born voices.** Five voices sit on the tones of the chord the instrument is sounding (FOLLOW = the newest chord source:
   a chord track or a live pad, in its own voicing; KEYS = the track's own notes). The chord's distinct pitch classes are stacked
   in close position above its lowest note (fewer than five: they repeat an octave up; more: the five lowest intervals), then
   SPREAD widens the intervals from 1× to 3× (rounded to whole octaves, so the pitch classes never change).
2. **Voice-leading glide.** On a chord change each voice moves to the nearest new tone (greedy assignment, a jump of an octave costs 3
   semitones extra), so shared tones hold still and only moving tones glide. Glide is a smoothstep in pitch (MIDI space),
   time 0.02·400^GLIDE s (0.02 … 8 s, default 0.4 s); GLIDE 0 = OFF (instant change, lab-checked: every voice on the new chord 2 ms later).
3. **The climb is an endless rise.** A climb row up (AppState `chordAnchorRow` grows) sends `climb = +1` with the next chord; down
   sends −1. The core plays a Shepard–Risset layer: sines on the chord's pitch classes (up to 6) across 8 octaves under a
   raised-cosine log-frequency envelope, moving 0.45 octave/s, under a sin² fade over max(2.5 s, 1.25 × glide) (≤ 10 s).
   Gain 0.32·RISE² normalised per pitch-class count (`riseNorm`) so one tone and six read about equally loud.
   Measured: RISE 85 adds +2.4 dB while running; starts and ends without a click.
4. **Pure, then beating in time.** At DETUNE 0 (PURE) every voice is tuned 5-limit just against the chord root
   (third 5/4 = −13.7 ¢, fifth 3/2 = +2.0 ¢, minor third 6/5 = +15.6 ¢, …); the root stays equal-tempered so the drone
   agrees with the other tracks on the root. Each voice is two PolyBLEP saws; DETUNE splits each pair by a beat frequency locked
   to the tempo: bpm/60 × {¼, ½, 1, 2, 4} (1/BAR, 1/2 BAR, 1/BEAT, 2/BEAT, 4/BEAT). DRIFT walks the pair together, so the beat
   rate never drifts. Measured: within 0.05 ¢ of the just ratios at PURE; ~7 beat dips in 3.5 s at 120 BPM on 1/BEAT.
   Beats are rate-locked, not phase-aligned to the downbeat.

## Signal path (2× oversampled up to the decimator)

voices (5 × 2 saws, PolyBLEP) → equal-power pans orbiting once per 4 bars (SWIRL depth)
+ 5 sympathetic Karplus–Strong strings tuned to the voices, excited by the voices and by AIR; loop gain from a T60 of
  2 + 4·STRINGS s (`fb = 0.001^(1/(T60·f))`), one-pole damping, a DC blocker, and an asymmetric jawari limiter in the loop (BUZZ)
+ AIR: gusty band-passed noise (AIR RATE 0.05·60^x Hz gust speed), mostly into the strings, a little straight out
→ DRIVE (gain 1 + 7·DRIVE², soft saturation, divided by √gain) → 12 dB TPT state-variable filter, L and R, saturating integrators (2·sat(x/2), sat = a bounded rational tanh), LP or BP;
  CUT 40·2^(9x) Hz, RESO to near self-oscillation
→ 31-tap Blackman half-band decimator
+ the rise layer (host rate)
× ATTACK/RELEASE envelope (0.005·4000^x s / 0.05·600^x s) × LEVEL (2x, 0 dB at 50) → C¹ soft ceiling at ±2 → ADDED into the
  track's mid / side buses (mid = (L+R)/2, side = (L−R)/2), then the track's own FX chain like every engine.
A released drone parks below −90 dB and costs nothing until the next chord.

## Real-time contract

All memory in `ph_drone_create` (strings 5 × 8192 floats, ~160 KB per track; 16 tracks ≈ 2.6 MB). `ph_drone_render` allocates
nothing and takes no lock. Swift side: `DroneTrack` (KEYS held notes, reserved capacity), `VoicePool` copies the per-track
`DroneConfig` element-wise under `tryWithLock`, drains its own untimed event queue in place, and fires timed events (KEYS notes,
sequenced FOLLOW chords) on the sample clock between segments. Gate releases are drained after the drone queue.
Measured (`linux/drone_lab`, LD_PRELOAD malloc counter): 0 allocations in 4000 render blocks with chords, climbs, releases and every
knob moving. Cost: 1.15 % of one core per track at defaults, 1.31 % with strings + buzz + air at max or the rise running (77–87× real time).

## Tests

`linux/drone_lab` (`./run_lab.sh`; `check.sh` runs test + bench + noalloc): silence before a chord, JI accuracy, root in ET,
voice-leading C → Am (shared tones still, the moving tone glides and lands), beat rates, rise start / level / end, strings level,
release to exact silence, a new chord after silence, NaN / Inf / absurd notes, 160 knob corners + random patches (peak ≤ 2).
Swift: core `DroneTests` (through the real VoicePool: per-track routing, FOLLOW / KEYS, gate release, scheduled chord on its
sample, corners), AppState `DroneEngineTests` (engine list, pages and readouts, FOLLOW / OCTAVE / KEYS, sequenced chord track +
climb on the sample clock, STOP, retyping, save / load, old projects, corrupt values). **The Swift tests were written without a
Swift toolchain (the download is blocked in the build container): compile and run them first.**

## LEAD layer (2026-12-02, his "Build it with SNARL")

In FOLLOW the drone holds the chord and the track's OWN notes play a lead on top: one track, both jobs. In KEYS the track's notes
ARE the chord and the lead is silent (simplest rule: one meaning per mode). OCTAVE moves the drone, not the lead.

- **Notes.** `playPitched` (engine 6, FOLLOW) → `droneLeadMidi` → `SchedEvent.droneLead` on the sample clock. A note outside the
  sounding chord's scale (the newest chord source's root + scale, so a climb carries the tune with it) moves to the nearest scale
  step; when both neighbours fit, the way the line is travelling decides, else down. No chord = played as written. `DroneTrack`
  keeps a last-note-priority stack (8, reserved) and only sends the C core a note when the wanted note changes; gate releases pop
  it, gateless notes let go after 0.3 s. Monophonic and legato: a new note while one is held glides, no retrigger.
- **Voice.** Two oscillators A and B on the same note, independent analog drift (same depth as the drone voices), rendered at 4×
  with its own 31-tap half-band down to the drone's 2× (then the drone's own decimator). WAVE morphs sine → falling saw (in phase
  with the sine, so the fundamental never cancels) → square (PolyBLEP; level ×(1 − 0.28x) so the square is not louder).
  A sits under B (0.6) and starts a quarter cycle apart on a fresh note (no random cancellation). GLIDE = one-pole in pitch,
  0 (off below 0.5 %) or 0.01·200^x s. Envelope 6 ms attack, 150 ms release. Tuned 5-limit just against the held chord's root
  while a chord holds (re-tunes when the chord changes under a held note), equal-tempered otherwise.
- **SNARL** (one knob, clean at 0). A third phase S = A hard-synced to B at ratio 1 + 3·SNARL^1.3 (capped so S moves ≤ 0.1
  cycle per 4× sample), windowed by sin²(π·phase B) so each reset is C¹-smooth (this is what keeps it alias-safe); B is FM'd by A
  with index 0.8·SNARL·√min(1, 1200/f) (less on high notes), B's increment never below 0.2 of its own. Mix
  0.62·(B + 0.6·(1 − SNARL)·A + SNARL·1.6·S), then an 8 Hz DC blocker (windowed sync under FM has DC).
- **Where it goes.** Into the drone's DRIVE → rough 12 dB filter, panned by SWIRL (0.5 + 0.38·SWIRL·sin(orbit + 0.5)), and it
  excites the sympathetic strings a little (0.04). Gain 0.775·LEAD^1.35: LEAD 60 (default) ≈ 3 dB under the drone, 100 ≈ 2–3 dB over.
  Parking waits for the lead to be silent too.
- **Numbers (lab, gcc).** A4 = 440.0 Hz; sine at SNARL 0 clean to −88 dB; JI third −13.69 ¢, re-tunes to the new chord's fifth
  +1.95 ¢; glide half-way and lands; SNARL 0 → 100 moves the spectral centroid 262 → 835 Hz; inharmonic (alias) energy 20 Hz–18 kHz:
  SNARL 0 ≤ −70.9 dB (−78 typical), SNARL 100 ≤ −60.4 dB (worst case: square at C7). Cost: 1.51 % of one core per track with the
  lead at SNARL 100 (vs 1.15 % drone alone). NOALLOC 0 with lead notes in the stream. 96 lead corners + NaN notes stable.
- Swift: core `DroneTests` (lead in FOLLOW, not in KEYS, gate release, gateless release, LEAD 0, SNARL corners), AppState
  `DroneEngineTests` (FOLLOW notes → lead events only, snapped to D major over a C-major project, KEYS plays no lead, readouts,
  saves from before the lead load its defaults). Not compiled here (no toolchain).
- Rejected: separate pitches for A and B (a second "detune" knob; DRIFT already does it), a lead filter of its own (one filter: the lead
  shares the drone's), a retrigger on every note (it is a lead over a drone; legato reads as one voice singing).

## Credits (ideas, not code)

| Idea | Source | Licence | Used as |
|---|---|---|---|
| Endless rise / fall | Roger Shepard (1964), Jean-Claude Risset (late 1960s) | public knowledge | our own implementation |
| Sympathetic strings tuned to the harmony | Mutable Instruments Rings | MIT | idea only, no code copied |
| Just-intoned drone chords | La Monte Young and 1960s drone music | public knowledge | 5-limit ratios against the root |
| Jawari (tanpura bridge) buzz | Indian tanpura | public knowledge | asymmetric limiter in the string loop |
| Slow stereo swirl, shared drift | SOLARIUM-23A (MPL-2.0) | MPL-2.0 | idea only, no code read into ours |
| Noise feeding self-sustaining strings | Drosera / Audrey II (AGPL) | AGPL | idea only, no code read into ours |
| Two-oscillator lead, sync + cross-FM on one knob | classic analog monosynth practice (hard sync, cross-mod) | public knowledge | our own windowed sync and FM |

Rejected (from the plan): cross-FM between voices (fights the pure tuning), a granular freeze (GRAN does it), tape accumulation
(TAPE ECHO does it), a low-pass gate (one filter), a knob-motion recorder (belongs to the sequencer).

## Open, by ear

RISE default level; which DETUNE step is the best default (PURE now); STRINGS default (30); whether FOLLOW should also take the
track's octave from the chord track rather than OCTAVE; phase-aligning the beats to the bar. LEAD: default level (60) and WAVE (35),
whether a repeated note should re-strike (now legato), whether OCTAVE should move the lead too.
