# WAVE engine FLOW voice — research, model and measurements

This document covers the rebuild of Polyharmonicon's wavetable (WAVE) voice. The goal was not "a modern wavetable synth". The goal was to
understand what makes *movement through a table* beautiful, find out what the existing engine really did, and fix what was in the way of
that movement — without turning Polyharmonicon into Serum, and without sanding off the digital edge that makes wavetables exciting.

The new voice is called **FLOW**. The voice every project was made with until now is kept, bit for bit, as **CLASSIC**
(`WavetableData` in `Wavetable.swift` + `SubState.renderCustomOscSample` in `Voices.swift`). Both live in the same engine;
WAVE ▸ FILT ▸ VOICE (slot 8) picks one per track.

Every claim is tagged, as in the other research documents:

- **[DOC]**: documented behaviour (manuals, papers, manufacturer and reference material, reading of our own code).
- **[MEASURED]**: measured in this work, on our own code, in `linux/wave_lab` (numbers in `wave_lab/results/*.txt`, plots in `results/plots/`).
- **[DSP]**: a derived property or a numerical technique.
- **[DESIGN]**: a product or taste decision, including numbers picked inside a plausible range.
- **[FOLKLORE]**: repeated on forums / in reviews, not verified here. Never used as the basis of a decision.

I could not listen. Everything perceptual below is a hypothesis stated as a design decision; the renders in
`~/Music/Polyharmonicon Wavetable listening tests/` exist so Christopher's ears can overrule it.

Code: `Packages/PolyharmoniconCore/Sources/PolyharmoniconCore/` — `WaveBank.swift` (tables), `WaveVoice.swift` (oscillator / scan), `WaveTables.swift`
(12 new tables), hooks in `Voices.swift`, `VoicePool.swift`, `SynthEngineBase.swift`, `Wavetable.swift`; panel/state in `AppState.swift`; desktop card
`linux/ui/EngineSub.qml`. Lab: `linux/wave_lab/`. Tests: `WaveVoiceTests.swift`, `linux/tests/wave.c`, `wave_lab/classic_hash_check.sh`.

---

## 1. Summary of what was found and done

1. The classic voice was already good engineering: band-limited by construction (alias ≈ −63…−80 dB on normal tables), immutable tables read lock-free,
   exact phase accumulator, a proper ladder filter. [DOC][MEASURED] None of that was replaced.
2. What kept it from being a *movement* instrument [DOC: read in code, confirmed by measurement]:
   - **The table position was a number frozen at note-on.** Knob, strip and LFO moves on SCAN were only picked up by the next note.
     The only in-note motion was MOTION, a triangle of 0.05–8 Hz.
   - **Frames were peak-normalised**, so a scan changed loudness by up to 8.7 dB within a table (PWM) and 14 dB across a scan at 1.76 kHz (SYNC). [MEASURED]
   - **Hard octave-band mips** stepped brightness at every boundary (up to 5.4 dB of centroid at 1.6 kHz on a bright table) and notes above 6.4 kHz were pure sines. [MEASURED]
   - Every note started at a **random phase** with a **±2 ¢ drift walk**, chain B sat a fixed **+17 ¢** above A, and frames were crossfaded linearly whatever their
     phase relationship: frames that differ only by a time shift lost up to 2.7 dB at the midpoint (−240 dB for inverted frames). [MEASURED]
   - Velocity changed only loudness and filter sweep depth.
3. FLOW keeps the tables, the filter, the amp path and every panel control and adds **position as a signal**, a **scan contour**, **velocity as gesture**, a
   **CHARACTER** control (liquid ↔ stepped), **audio-rate MOTION**, **loudness-matched and phase-aligned frames**, a **smooth mip crossfade**, and **twelve
   new tables**. Same CPU class (+8 %, §17).
4. Decisions that went against the fashionable option: linear frame blending stays the default (the "spectral" morphs measured more even but erase sparse
   partials, §7); cubic readout only where it matters (low notes); no vintage bit-crush/sample-rate/DAC imitation (§9); no new filter (§13).
5. CLASSIC is bit-identical: the same output bits from a core with every FLOW hook removed (hash `d54ca12b79318011` over 45 renders,
   `wave_lab/classic_hash_check.sh`; `WaveVoiceTests.testClassicVoiceIsUntouchedByTheNewVoice`). [MEASURED]

---

## 2. Sources

What I actually read, and how much of it. I had web search and page fetch, not the manuals or the source of any instrument.

1. **Wikipedia, "PPG Wave"** (fetched). Wavetable format: 30 wavetables × 64 waves in the Wavecomputer 360; Wave 2 (1981–82) 8-bit, one oscillator per
   voice; Wave 2.2 (1982–84) 8-bit, two oscillators per voice; Wave 2.3 (1984–87) 12-bit only for samples from the Waveterm, otherwise 8-bit. A digital sound
   engine with **analog VCAs and 24 dB/oct VCFs** (CEM 3320 in the Wave 2, SSM 2044 in 2.2/2.3), 8 voices, Motorola 6809 control CPU. Palm's idea: "single cycle
   waveforms of differing harmonic spectra stored in adjacent memory slots", with **interpolation used to avoid noticeable jumps** between adjacent waves while scanning.
   The Waldorf successors "are not exactly like the wave-scanning and interpolation that occurs from adjacent waves" of the PPG. [DOC, secondary]
2. **Search-result text (Wikipedia / Perfect Circuit / Vintage Synth / synthanatomy, read as snippets)**: a PPG wavecycle is 64 samples of the first half of the cycle with the
   second half the same mirrored in time and amplitude (an antisymmetric 128-sample cycle), 8-bit; 32 wavetables of 64 waves, ~2000 different waves; the Waldorf Microwave II / XT
   quoted as 16-bit, band-limited, 64-entry wavetables, and (forum-level) without linear interpolation between waves — the MW II / XT "interpolate" by filling empty slots with
   intermediate waves. [DOC, secondary; the Microwave details are FOLKLORE-grade]
3. **R. Bristow-Johnson, "Wavetable Synthesis 101, a Fundamental Perspective" (AES 99, 1995)**, **Horner, Beauchamp, Haken, "Methods for Multiple Wavetable Synthesis of Musical
   Instrument Tones" (JAES 41(5), 1993)**, **Brandt, "Hard Sync Without Aliasing" (ICMC 2001)**, **Välimäki/Huovilainen/Kleimola/Pekonen, band-limited oscillator papers
   (2005–2012)**. Known to me from the literature; **not re-read in this session** — used for the standard facts only: mip-mapped tables by harmonic count, windowed/FFT band-limiting,
   spectral-matching wavetable construction, BLEP-family alias control. [DOC, from memory — treat as background]
4. **Our own earlier passes**: `SUBTRACTIVE_DSP_RESEARCH.md` (the octave-boundary brightness step seen in the old SUB bank is what §10 makes sure not to reproduce), `FM_DSP_RESEARCH.md`
   (velocity as gesture, leak-free measurement habit), `TAPE_DSP_RESEARCH.md` (the method).
5. **Serum, Vital, Waldorf Wave, Falcon, Pigments, Hydrasynth** — used as *knowledge of what exists* (continuous position, spectral morph modes, phase controls). I did not test them and
   nothing below claims how any of them is implemented.

Not consulted: the PPG or Waldorf service manuals, Palm's own writings, oscilloscope/DAC captures of any hardware, any closed-source DSP. Everything in §8 about what
the historical machines "did" to a signal is therefore either secondary or reasoned, and is tagged that way.

---

## 3. What the existing (CLASSIC) engine actually does — audit [DOC: code] [MEASURED]

| item | what it is |
|---|---|
| representation | `Wavetable`: frames of 2048 samples, **2…4 frames per table** (locked for drawn tables; the 16 curated ones use 2–4) |
| content | 16 curated tables (additive, sine-series phase, each frame **peak-normalised**, DC removed), plus user-drawn tables (ids ≥ 100, pencil → 2048 points → FFT band-limit at 220 harmonics). No file loading |
| table build | FFT → truncate → IFFT, off the render thread; `WavetableData` is immutable |
| bank | **8 octave bands**, cutoff harmonics [220, 110, 55, 27, 13, 6, 3, 1], chosen by thresholds at 100/200/400/800/1600/3200/6400 Hz **with no crossfade** |
| phase accumulator | Double, exact; **random start phase per note**, unison side phases random |
| in-frame interpolation | linear |
| between frames | linear crossfade of the waveforms; scan → `s·(n−1)` |
| scan source | `applyWavetable` resolves the knob (+ LFO via `moddedParam`) **once, at note-on**; only MOTION moves in flight (triangle from 0, 0.05–8 Hz, clamped at the ends) |
| two chains | OSC 1 / OSC 2 with their own tables/scans/filters, blended by MORPH; **chain B ×1.01 (+17 ¢)** |
| UNISON | two side voices ±4…30 ¢, scan ±0.08·u, random phases, stereo side bus through a one-pole tracking the ladder |
| drift | ±2.2 ¢ wander over 0.4–2 s plus ±0.8 ¢ fixed per chain (applies to tables too) |
| filter | the voiced inline ladder (faithful sp_moogladder, 2× internal), preceded by a `softSat(1.25)` and followed by a `softSat(1.1)` VCA, gain ×1.5 |
| velocity | → VCA amount (VEL>AMP), → filter-env depth (VEL>FLT). Nothing touches the table |
| envelopes | analytic exp(−4x) decay / exp(−5x) release, guarded against release-before-attack |
| voice stealing | 16 voices, a 64-frame (1.3 ms) linear steal tail, NaN sanitised downstream |
| sample rate | tables are in harmonics, selection in Hz: sample-rate independent (alias-free at 44.1/48/96 kHz) |
| persistence | curated tables rebuilt from code; drawn tables JSON in user defaults + embedded in projects |
| realtime | no allocation/locks on the render thread; table data built on the main thread |

Measured on the classic engine:

- **Factory audit** (`results/tables.txt`). Frame RMS ranges 0.15 (BUZZY, crest 16 dB) to 0.85 (HOLLOW SQUARE 1); RMS spread *within* a table up to **8.7 dB** (PWM), 5.9 (HOLLOW SQUARE), 5.2 (GROWL, SYNC).
  K-weighted loudness across a scan (`tables.txt`, 110/440/1760 Hz): PWM −7.6 / −6.6 / −8.1 dB, SYNC −2.7 / −2.0 / **−14.0 dB**, GROWL down to −10.6 dB. A linear blend between peak-normalised frames
  dips mid-gap by up to −7.0 dB RMS (SYNC, PWM). DC ≈ 1e-8. Seam (first vs last sample) ≤ 0.11.
- **BUZZY (table 7) was a different table on every launch** (`Float.random` at build time): two builds differ. [MEASURED] Now seeded (§11).
- **Brightness vs pitch** (`results/mip.txt`, `plots/brightness_vs_pitch_*.svg`): with a flat-spectrum 64-harmonic table the centroid jumps **5.4 dB at 1627 Hz** (13 → 6 harmonics at the 1600 Hz boundary);
  with a saw the largest step is 1.7 dB at 3.3 kHz. Above 6.4 kHz every note is a sine (1 harmonic).
- **Alias** (inharmonic energy): −63 dB (flat 64) … −80 dB (saw 64); −42 dB for an unrealistically bright 400-harmonic flat table at low notes (linear readout of a 2048-point cycle; §10).
- **Tuning**: drift makes the pitch wander ±2 ¢ (measured +1.0 ¢ on A4 in a 1 s window). CPU: 16 voices, both chains, unison 25 %: 13.5 % of a 256-frame block (§17).

**What is already excellent and kept**: the table representation and the drawing pipeline; the exact Double phase; build-off-thread/immutable-on-thread discipline; aliasing that is already
modest; the ladder and VCA plumbing and their gain staging; UNISON's stereo routing through the side bus; the MORPH between two tables; sample-rate independence; persistence.

**Musical limitations** (each has a measurement above): position frozen per note; loudness that wanders along a scan; brightness steps with pitch; no timbral gesture from velocity; a fixed +17 ¢ on chain B
that makes MORPH a detuned chorus rather than a blend; random start phase (every attack different); no audio-rate scanning; frames that cancel when their phases differ.

---

## 4. Wavetable synthesis historically — what it meant [DOC, secondary] [FOLKLORE] [DESIGN]

- **Palm / PPG Wavecomputer / Wave 2, 2.2, 2.3** [DOC, secondary]: small 8-bit cycles (antisymmetric, 64 stored samples), 64 waves per table ordered in **spectral progression**, scanned by a position
  value and **interpolated between adjacent waves** to hide the jumps; digital oscillators into analog (CEM 3320 → SSM 2044) filters and VCAs; 8 voices. So the wave *scan* is the instrument;
  the analog back end is what makes a bright digital source musical.
- **Waldorf Microwave / MW II / XT, Wave** [DOC, secondary / FOLKLORE]: 16-bit, band-limited waves in the later models; the interpolation story differs from the PPG's (quoted as no continuous linear
  interpolation in the MW II/XT, empty slots filled with intermediate waves instead). **I treat the Microwave's interpolation details as unverified.**
- **What that teaches** [DESIGN]: (a) the table is ordered — frame index means something (dull → bright, vowel → vowel, simple → complex); (b) between frames, *something* smooths the jump, and what
  is chosen is part of the instrument's voice; (c) the filter and VCA are not decoration: a hard-edged oscillator feeds a smoothing back end.
- **Artefacts of early hardware — what the record supports**: 8-bit resolution, small tables, and limited band-limiting produce quantisation noise, aliasing on high notes and audible "steps" when
  scanning without interpolation. That these are *the* charm is **FOLKLORE** — people say it; nobody measured it in a way I could check here. §9 says what I did about each.

---

## 5. What makes wavetable synthesis special [DESIGN, reasoned; to be confirmed by ears]

A wavetable voice is not "an oscillator with lots of waveforms". It is **a timbre you can move through on a leash**. What decides whether that movement is alive:

1. **Is the position a signal?** A number frozen at note-on gives a static oscillator that you re-pick each note. A position that follows hand, envelope, velocity and LFO during the note is an
   instrument. (This is the biggest single change, §12.)
2. **Does the loudness hold?** A scan whose level swells and collapses reads as a volume LFO stuck on the timbre. (Classic: up to 8.7 dB within a table.)
3. **Are the harmonics' arrivals even?** Partials appearing/disappearing one at a time read as a timbre *moving*; all at once or only at the end of the gap read as a *crossfade between snapshots*.
4. **Does the movement change character with speed?** Slow scans should be liquid; fast scans and audio-rate scans become new spectra (sidebands) — a different instrument, not the same one faster.
5. **Does the source have a shape worth moving through?** Tables whose frames are ordered and designed beat more tables. (§11)
6. **Can it be hard?** Stepped switching that never clicks is a colour of its own; a wavetable that can only be smooth is half an instrument.

---

## 6. Table construction and the factory audit [MEASURED] [DESIGN]

- Additive frames with sine-series phase are **phase-aligned by construction**: neighbouring frames differ only by harmonic amplitudes, so a linear waveform blend *is* a per-harmonic amplitude blend. The
  16 curated tables are all of this kind. Drawn tables have arbitrary phase and are where phase matters (§8).
- Normalisation: peak-normalised frames hide wildly different loudness (above). FLOW matches **K-weighted loudness of a harmonic series at 330 Hz** (falls back to RMS with `loudnessRefHz = 0`) and
  stores a per-gap **level-flattening curve** (32 points) so a blend between unlike frames keeps its level. Measured swing along a whole scan over all 28 tables
  (`results/scan.txt`, LOUDNESS OVER A SCAN): classic 3.4 / 3.0 / 5.2 dB mean at 110 / 440 / 1760 Hz (worst 7.6 / 6.6 / 18.5) → FLOW with K@330 **0.75 / 0.27 / 3.0** (worst 2.0 / 0.7 / 19.2).
  RMS alone gives 1.06 / 1.42 / 2.2; K-weighting at 330 Hz is the best compromise for bass-to-mid (a brighter frame no longer also sounds louder). The 1760 Hz worst case (~19 dB) is physics, not
  normalisation: a frame made of partials above 9×1.76 kHz has nothing left after band-limiting. Noted as a limitation (§19).
- **Do the current factory tables limit the engine?** Partly. Their *frame order* is arbitrary (Bright Saw goes saw → rolloff saw → short saw; Pluck and Glass go bright → dull), so "scan up" means different
  things per table and SCAN ENV / VEL>SCAN (which push toward the end) cannot be consistent. Their content is fine and **no existing table was changed** — drawn or factory. Better interpolation cannot fix
  that, and better tables cannot fix frozen position; both were needed.
- **Endpoint behaviour**: seams are small (≤ 0.11) because the tables are additive and band-limited; the scan position is folded (triangle reflection) at the ends for MOTION instead of sticking.
- **Frame length**: 2048 is kept (11-bit phase resolution is plenty; §10). **Frame count**: 2–4 for drawn tables (locked); the 12 new curated tables use **4–5 frames** (bank supports any count).

---

## 7. Morphing / frame interpolation — experiments [MEASURED] (`results/scan.txt`, `scan.csv`, plots `scan_loudness_*`, `scan_centroid_*`)

All candidates are asked for the single cycle at 241 scan positions; the harmonic content at 220 Hz is summarised. Means over the 16 factory tables (the 12 synthetic test tables of the brief are in the file).

| candidate | K-weighted swing (dB) | centroid kink (oct) | backward centroid motion | spectral-speed unevenness (CV) | peak |
|---|---|---|---|---|---|
| OLD linear (peak-normalised frames) | 2.62 | 0.006 | 0.39 | 1.23 | 1.00 |
| NEW linear + flat loudness + align (**chosen**) | **0.29** | 0.006 | 0.39 | 1.02 | 0.69 |
| NEW + "sharp" 0.3 (steeper mid-gap) | 0.92 | 0.022 | 0.39 | 2.22 | 0.72 |
| power-morph (amplitude² per harmonic, dense 8) | 0.27 | 0.005 | 0.32 | 1.87 | 0.69 |
| log-magnitude spectral morph | 1.01 | 0.019 | 0.73 | **0.38** | 0.88 |

Reading it [DSP/DESIGN]:

- **Linear blending of phase-aligned frames is exactly per-harmonic amplitude blending.** Its weakness is that a partial appearing from nothing spends its audible change in the first part of the gap (high spectral-speed
  unevenness).
- **Log-magnitude (dB-domain) morphing has by far the most even spectral speed (CV 0.38)** — that is what "liquid" looks like on a graph. **But** a partial present in one frame and absent in the other is at the geometric mean at the
  midpoint: with a 60 dB floor it is 30 dB down at t = ½, so sparse/comb-like tables (GLASS HARP, BELL STRIKE, DIGITAL COMB — the tables that make wavetables interesting) develop a **hole in the middle**; the centroid also wanders more
  (backward motion 0.73 vs 0.39). Rendered for the ears in `scan approaches/ D`; **rejected as the default**.
- **Power-morph** keeps every partial audible (no hole), equalises level, but its spectral speed is *less* even than linear (CV 1.87) and it needs dense pre-expanded frames (4.1 MB per 4-frame table vs 0.3 MB). Rejected.
- **Easing the position** ("sharp" < 1) makes the movement linger on frames and rush between them: measured CV doubles. That is a *character* choice, not a smoothing one — it is what the top of CHARACTER does (with cycle-synchronous latching, §12).
- **Discrete switching** without care clicks: a mid-cycle switch between two frames steps up to **4.9×** the steepest slope of either frame; latching the position at the start of a cycle (frames of sine-series tables are all 0 there)
  makes it ≤ 1.3× (= the frame's own slope). [MEASURED, `mod.txt` §2]
- **Decision [DESIGN]**: default **linear, phase-aligned, loudness-matched** (partials fade in and out independently and level holds); **CHARACTER** turns the same machinery toward stepped. Power-morph and log-magnitude remain
  available as offline research renders, not as panel options ("keep the controls musical").
- Higher-order time-domain interpolation *between frames* was not built: with 2–5 frames per table a cubic degenerates into ease-in/out (the "sharp" experiment) or overshoot, and the brief's own warning applies — smoothest is not best.

---

## 8. Phase [MEASURED] (`scan.txt`, PHASE)

Two saw frames with **identical magnitude spectra** and different phase, blended 50 %:

| relation | OLD / plain blend | + H1 alignment | + alignment + level flattening (chosen) | log-magnitude |
|---|---|---|---|---|
| pure time shift | −2.70 dB | **0.00** | 0.00 | 0.00 |
| random phases | −1.84 dB | −1.33 | **0.00** | 0.00 |
| inverted | **−240 dB (silence)** | −1.21 | −0.00 | −0.00 |

- Aligning each frame's **fundamental** to the sine-series reference phase (−π/2) is **a pure time shift of that frame**: it changes no frame's waveform, only when the cycle starts, and it cannot change how a
  frame sounds on its own. The 16 curated tables (sine-series phase) are **unchanged** by it (the `+align` row of the scan table equals OLD); it matters for drawn tables, where frames drawn a little
  off-centre otherwise cancel while scanning. [DSP]
- It is skipped when the fundamental is weak (< 5 % of the strongest harmonic) — then there is no phase to trust.
- What it cannot fix is content that genuinely has no common phase (ALIEN BLOOM uses random phases on purpose); the **level flattening** then restores the level the cancellation took (capped at +8 dB so an
  antiphase pair never becomes a spike). Peak of the blend is lower (0.55–0.76) than either frame, which is headroom, not a defect.
- **Minimum-phase reconstruction was not used**: it changes every frame's waveform (and its crest factor), which is exactly the "destroying character" the brief warns about, for no measured gain on these tables.

---

## 9. Historical digital character — what was and wasn't reproduced [DESIGN]

For each imperfection the four questions (documented? modellable? perceptually important? does it make the instrument better?):

| imperfection | documented? | modellable? | important? | better? | decision |
|---|---|---|---|---|---|
| 8-bit quantisation / small tables | yes (secondary) | trivially | only as noise/roughness | no: adds noise under every note | **left out** |
| sample-rate reduction / clock aliasing of high notes | partly | yes | yes, on hardware | unclear; our oscillator already leaves aliasing ≈ −65 dB | **left out** (the brief: no blind crushers) |
| hard stepping between waves | yes: the reason interpolation exists | yes | **yes** — it is a timbre | yes, *if it does not click* | **kept as CHARACTER**, cycle-synchronous (no click) |
| analog filter smoothing a digital source | yes | the ladder already exists | **yes** | yes | **kept** (existing ladder, §13) |
| random noise / wobble | no | — | — | no | **left out**; no drift in FLOW either |

[DESIGN] One thing in the list is perceptually real and musically useful: *the abruptness*. FLOW offers it on a knob and keeps it click-free. The rest of "vintage digital" would be decoration.

---

## 10. Band-limiting and aliasing [MEASURED] [DSP] (`results/mip.txt`, `interp.txt`, plots `brightness_vs_pitch_*`, `alias_vs_pitch_*`)

**Design** [DSP]: levels at `levelsPerOctave` = **4**; level *i* keeps the harmonics whose frequency stays ≤ 20 kHz for any note up to its anchor `a_i`; the level's table is built from each frame's FFT
(truncate → IFFT), so bright frames lose partials *by rank* and keep their own spectrum below the cut. A note in the interval (a_{j-1}, a_j] is a **linear crossfade between level j and j+1 over the top half of the interval** (`zone` 0.5); both levels are
alias-safe there. So a partial fades out over roughly a quarter octave of pitch instead of disappearing at an octave line. Levels that are identical for a table's actual harmonic extent share storage (5.4 MB for all 16 tables,
3.9 ms build each, main thread).

| candidate | max |centroid error| ≤ 6 kHz, flat-64 | largest step between semitones | worst alias |
|---|---|---|---|
| OLD octave bands | 5.38 dB | 5.38 dB (@1627 Hz) | −63.5 dB |
| NEW 1/oct, zone 0 (same structure as OLD) | 6.02 | 5.50 | −63.9 |
| NEW 2/oct, zone 0.5 | 4.34 | 1.84 | −64.0 |
| **NEW 4/oct, zone 0.5 (chosen)** | **2.13** | **2.04** | −63.5 |
| saw-64: OLD vs NEW 4/oct | 1.72 vs **0.90** | 1.72 vs **0.84** | −80.6 both |

The remaining ~2 dB "step" sits above 5 kHz where even an ideal 20 kHz truncation loses a whole harmonic per semitone. Mean error (brightness lost to the fade): −0.78 dB (flat-64) vs −1.40 (old).

**In-frame interpolation** (2048-point cycle): linear image/alias floor is −68 dB on a 220-harmonic saw at 27.5–55 Hz, −80 dB at 220 Hz, −87 dB and better above. **4-point cubic readout** gives −83 / −81 dB at 27.5 / 55 Hz.
For an extreme 400-harmonic flat table the worst alias is −34.8 dB linear vs −42.6 dB cubic. **Cubic is used below 240 Hz only** (where it matters), linear above, at no measurable cost (§17). [DESIGN]

**Through the whole voice, top register** (`voice.txt` §4; filter open; alias re total / energy >6 kHz):
classic vs FLOW — Bright Saw MIDI 96: −45.1 / −16.5 dB vs −46.9 / −15.8 dB; Bell Strike MIDI 84: −51.9 vs **−73.4 dB** (brightness share −11.2 vs −10.3); Alien Bloom MIDI 108: −36.4 vs **−73.6 dB**.
FLOW keeps the high-register brightness share and is no worse on aliasing — part of the classic figure is its ±2 ¢ drift smearing high partials in the measurement.

**Scan / modulation aliasing** (`mod.txt` §3): slow and mid-rate MOTION leaves only modulation sidebands (inharmonic energy −30…−33 dB at 8–150 Hz — that *is* the sound). Note-tracked ratios ×1/×2/×3/×6/×8 at 220 Hz leave **−71 / −64 / −62 / −58 / −57 dB** of
non-harmonic energy. At 1760 Hz ×8 (a 14 kHz scan) the sidebands would fold back, so **the MOTION depth fades out as its rate goes from 6 kHz to 12 kHz**: that case measures **−88.8 dB** (was −41.6 dB before the fade); a free 3 kHz rate on a 1.76 kHz note stays at −35 dB (genuinely inharmonic
modulation product, not alias). Motion runs per sample; a 16-sample control clock would itself alias at audio rate (measured before the change: −33 dB at ×8).

**Sample rate**: tuning error ≤ 0.001 ¢ at 44.1 / 48 / 96 kHz on notes 24 Hz … 3.5 kHz+ (`voice.txt` §2, unit test `testTuningIsExactAtEverySampleRate` ≤ 0.05 ¢). [MEASURED]

---

## 11. The new tables — WAVE FACTORY SET (ids 17–28) [DESIGN]

Twelve tables, designed as *journeys* (frame order is brightness- or character-ordered, so "scan up" always means "more"). Built in `WaveTables.swift`, additive, deterministic, **no existing table replaced**:

| id | name | frames | what it is |
|---|---|---|---|
| 17 | Silk | 5 | sine → soft triangle → warm → saw-ish → singing: five static waves each worth holding |
| 18 | Glass Harp | 5 | sparse partials that climb and thin: struck crystal → its overtones drifting up |
| 19 | Liquid Vowel | 5 | glottal spectrum through moving formants u-o-a-e-i (formants at fixed harmonic numbers: the vowel rides the pitch) |
| 20 | Hollow Reed | 5 | sine → clarinet (odd) → wide clarinet → oboe bump → nasal |
| 21 | Choir Stack | 5 | octave-and-fifth stacks filling in from three partials to a full harmonic chord |
| 22 | Brass Swell | 5 | one spectrum with a brightness dial: exp(−k/c), c = 1.2 … 16 |
| 23 | Bell Strike | 5 | bell-like partial sets; the later frames are the inharmonic-sounding high ones |
| 24 | Digital Comb | 5 | harmonics kept at multiples of n = 6, 4, 3, 2, 1 (sparse → full saw): the hard PPG-style digital scan |
| 25 | Alien Bloom | 5 | seeded random spectral peaks **and seeded random phases**: smooth but unrelated shapes |
| 26 | Sub Drone | 4 | low-partial stacks with authority: fundamental, then 2nd, 3rd and 5th leaning in |
| 27 | Crystal Notch | 5 | a saw with a hole that travels up the spectrum: the filter sweep inside the oscillator |
| 28 | Air Shimmer | 5 | a low fundamental with a band of high partials that rises |

Measured (`tables.txt`): the spectral centroid rises at every frame step in 9 of the 12 tables (Silk, Glass Harp, Hollow Reed, Choir Stack, Brass Swell, Bell Strike, Digital Comb, Sub Drone, Air Shimmer); ALIEN BLOOM rises at 3 of 4 steps, LIQUID VOWEL moves both ways by design (a vowel is not brighter than another), CRYSTAL NOTCH is a travelling hole, so its centroid stays roughly flat. K-weighted
loudness swing along a scan at 220 Hz, classic → FLOW: Silk 5.1 → 0.8, Brass Swell 6.5 → 2.3, Hollow Reed 6.7 → 3.8, Digital Comb 3.4 → 0.5, Sub Drone 3.8 → 0.4 dB (Glass Harp and Bell Strike stay at 3.4–3.6 dB: sparse high partials are
perceptually louder per unit of RMS; left as is). Plots: `results/plots/wave_17…28_*.svg` (scan × harmonic level). **Also**: BUZZY (id 7) now uses a seeded generator — the same kind of draw as before, now the same every launch. Older installs pick the new
ids up through `seedWavetableLibraryIfNeeded` without touching drawn tables.

---

## 12. Table-position modulation, contour, velocity [DSP] [DESIGN] (`mod.txt`, `velocity.txt`)

**Position is one signal per chain** (`WaveVoice.render`):

```
scan(t) = fold( smoothed panel position  +  velocity shift  +  SCAN ENV · exp(−4·t/decay) · velocity depth )  +  MOTION · triangle(phase)   [folded at the ends]
```
- **Panel position (live).** Knob, touch strip and LFO-on-SCAN moves are pushed to sounding notes (`VoicePool.setTrackWave`, drained once per render block); AppState adds a 60 Hz timer that re-resolves any LFO that targets a WAVE parameter.
  The voice smooths the incoming value with a one-pole (τ) evaluated each 16 samples and ramped linearly inside the segment. **Measured** (`mod.txt` §1; probe table, scan read back from the output; 60 Hz pushes of an LFO):
  τ = 0 → a visible staircase (0.70 of a step); τ = 4 ms 0.11; **τ = 8 ms (chosen) 0.05**; τ = 12 ms 0.03. LFO depth kept at 2 / 8 / 20 Hz: 8 ms → −0.2 / −1.0 / −4.8 dB; 12 ms → −0.3 / −1.6 / −6.9; 20 ms → −0.5 / −3.3 / −10.4; 40 ms → −1.4 / −7.2 / −15.9. "Too much smoothing is sluggish, too little zippers": 8 ms is inaudible as zipper and costs 1 dB at 8 Hz. Plots: `smoothing_gain.svg`, `smoothing_stair.svg`.
- **SCAN ENV** (FILT slot 5, bipolar, 50 % = off): the note starts `depth` away from the panel position and settles to it on the **filter-envelope clock** (F.DEC, or the AMP decay when F.DEC = "=AMP"). It reuses the existing envelope
  and modulation surface instead of a new modulation matrix. The LFO/MAP system can target it (`sound-t-wt-scanenv`).
- **VEL>SCAN** (slot 6, 0…100 %, default 40): harder notes **start further along and sweep further**: shift = 0.6·(v − ½)·amount, contour depth ×(1 + (v − ½)·amount). Measured (`velocity.txt`; centroid of the first 300 ms, VEL>AMP 0 so level is constant): Sync table, velocity 0.15 → 1.0,
  VEL>SCAN 100 %: **242 → 1222 Hz**; with SCAN ENV +60 %: 667 → 1988 Hz (>2 kHz share −21.8 → −2.2 dB). Classic: 583 Hz at every velocity. The mapping is per table: on tables ordered dull → bright (the new set) it means "harder = brighter".
- **MOTION** (WT slot 7/8): per-sample triangle from the base position, **folded** at 0/1 instead of clamped; M RATE keeps 0.05–8 Hz over the lower three quarters of the knob, and the **top quarter = audio-rate scanning at ×0.5 … ×8 of the note's pitch** (pitch-tracked, so the sidebands stay harmonic;
  ratios in `WaveVoice.trackRatios`). A VOICE switch converts M RATE so the speed stays the same.
- **LFO / MAP / STRUM**: existing behaviours (LFO via `moddedParam`, MAP arming) are unchanged and now apply live; the strip SCAN and MORPH work as before. Sequencer modulation needs nothing new: SCAN ENV is per note and the panel position is live.
- **Audio-rate position modulation is treated as a feature, not an accident** (§10): below the fade-out it gives clean harmonic sidebands at ratios of the pitch.
- **CHARACTER** (slot 7): 0–4 % = pure liquid. Above that the position used by the oscillator is pulled toward the value **latched at the start of each cycle** (`smoothstep((c−0.04)/0.5)`) and the mid-gap blend is steepened (`sharp` 1 → 0.02). At 100 % frames switch, at cycle boundaries, never mid-cycle. Hard jump of the position at an
  arbitrary moment through the voice: largest step **1.2–1.3×** the frame's own steepest slope at every CHARACTER setting (no click) vs **4.9×** for a naive mid-cycle switch. [MEASURED]

---

## 13. Oscillators, detuning, the filter and the output path [DESIGN]

- **Phase**: the centre oscillator of each chain starts at **phase 0** on every note — a zero crossing for all sine-series tables, so every attack is the same and starts without a step. (Classic: random.) UNISON side voices keep random phases so a unison attack does not comb.
- **No drift, exact tuning** (≤ 0.001 ¢). A digital instrument that should sound "unmistakably digital" does not need analog slop; movement comes from position and UNISON.
- **Chain B is no longer +17 ¢**: with two different tables on OSC 1 / 2, MORPH is a genuine blend; detune/width is UNISON's job (4–30 ¢ per side, scan offset ±0.08·u, unchanged). [DESIGN, flagged as an ears question]
- **Filter**: the existing ladder is kept **unchanged**. The oscillator is now fed **without the input `softSat(1.25)`** (clean source straight into the filter); the VCA `softSat(1.1)` and ×1.5 stay (they only act when a voice runs hot). No SUB-ANALOG ladder was given to WAVE and no new filter built: the brief's rule — the source must sound excellent *before* filtering — is
  exactly why the oscillator was the target. The historical lesson (bright digital oscillator into an analog-style filter) is what the existing ladder already does. **Open question**: a fresh WAVE track still carries the classic default filter sweep (ENV 17 % = −3.3 octaves), which dulls a sustained FLOW note; see §20.
- **Gain staging**: frames are loudness-matched, then `WaveVoice.outGain` = 1.3 brings the default patch level to the classic voice's (mean +0.22 dB over 16 tables × 4 notes, σ 1.8 dB — classic's own table-to-table loudness varies more than that).
- **Stereo, stealing, sample rate**: unchanged plumbing; steal tails carry the FLOW state (live updates reach them too); everything is in Hz so 44.1/48/96 kHz behave identically.

---

## 14. Modern techniques considered [DSP]

| technique | verdict |
|---|---|
| mip-mapped tables by harmonic count (the standard) | used, with a **crossfade zone** and a finer grid so brightness is continuous |
| FFT-domain band-limiting per level | used (built off the render thread) |
| oversampling (2×/4×) | **not needed** for table readout (alias ≤ −63 dB measured, −88 dB at audio-rate after the depth fade); the ladder keeps its own 2× |
| PolyBLEP/BLAMP on the table output | not applicable to a bandlimited table; used in ANALOG SUB only |
| cubic readout | used **below 240 Hz** only |
| spectral/"morph" interpolation, log-magnitude or power | measured, rejected as default (§7) |
| time-domain higher-order interpolation between frames | not built (2–5 frames per table) |
| continuous position as a signal, audio-rate scanning | the core of FLOW (§12) |
| per-note unison stack of many voices | not built; UNISON stays the two-sided spread |

---

## 15. Final architecture

```
note-on ─ assign(): phase 0, velocity → noteVel, unison side phases random (WaveChain)
every render block: live panel values (scan, unison, motion, contour, character) drained from the main thread into the voice (no locks: tryTake)
per 16-sample segment:  smooth live values (τ 8 ms scan, 30 ms others) → target = base + velocity shift + SCAN ENV·contour  → fold
                        band select once (4 levels/oct, crossfade zone)  → latched-scan / sharpness from CHARACTER
per sample:             MOTION triangle (per sample, ratio of pitch or Hz) → fold → resolve frames + level-flatten gain
                        read = cubic (<240 Hz) or linear, two frames × two levels (skipped when weight 0)  → centre + 2 unison sides → ×1.3
        ─→ existing ladder → VCA (softSat 1.1) → track bus (+ unison side bus)
```
- **Compatibility [DESIGN]**: `SubOscParams.voiceModel` 2 = FLOW (new), 0 = CLASSIC. `wtVoice` per track; **a save without the key loads CLASSIC**, fresh tracks start FLOW; presets likewise. Verified: hash-identical classic render vs a core with the hooks removed;
  `tests/wave.c` removes the key from a saved project and checks it loads as CLASSIC and sounds.
- **Controls** (existing panel, nothing redesigned): WAVE ▸ FILT slots 5–8 = **SCAN ENV / VEL>SCAN / CHARACT / VOICE (FLOW · CLASSIC)** (the desktop card gained a second knob row); M RATE's top quarter = pitch ratios; nothing else exposed (no mip level, FFT size, interpolation order or oversampling factor).
- **Real-time**: no allocation, locks or syscalls in `WaveVoice.render` (raw pointers into an immutable bank; state in value types); NaN/Inf guard per block (`WaveChain` reset); banks are built on the main thread on first use (≈ 4 ms per factory table, ≈ 25 ms for a 220-harmonic drawn table) — no table preparation on the render thread.
- **Identity [DESIGN]**: *FLOW* — timbre you move through, liquid or stepped; crystalline, glassy, hollow, vocal, metallic and alien tables that keep their identity as pitch rises; clean, exactly tuned and digital; bass that opens and settles on its own clock. It is not SUB ANALOG's warmth and not PRISM's strike-and-bloom: the thing that moves is *position*.

---

## 16. Rejected approaches (and why)

- **Log-magnitude or power "spectral" morph as default** — hole in the middle / uneven speed (§7).
- **Minimum-phase or forced phase reconstruction** — alters each frame's waveform (§8).
- **Vintage DAC / bit / rate crushing** — undocumented, noisy, not better (§9).
- **New filter or the ANALOG ladder for WAVE** — the source was the problem (§13).
- **A modulation matrix inside WAVE** — SCAN ENV/VEL>SCAN use the existing filter-envelope clock, the LFO/MAP system and velocity; no new matrix.
- **More than two new frames-per-gap, dense frame expansion at runtime** — memory and no measured benefit.
- **Oversampling the readout** — alias already ≤ −63 dB; costs CPU for nothing audible.
- **Hard transitions at arbitrary moments** — replaced by cycle-synchronous stepping.

---

## 17. CPU [MEASURED] (`results/bench.txt`; 256-frame blocks, 48 kHz, budget 5.333 ms, this machine, one core)

| patch (16 voices held, both chains) | CLASSIC avg (% budget) | FLOW avg (% budget) | FLOW worst block |
|---|---|---|---|
| static table, no unison | 538 µs (10.1 %) | 549 µs (10.3 %) | 0.85 ms (15.9 %) |
| static table, UNISON 25 % | 723 µs (13.5 %) | 735 µs (13.8 %) | 0.86 ms (16.0 %) |
| static table, UNISON 100 % | 721 µs (13.5 %) | 742 µs (13.9 %) | 1.02 ms (19.1 %) |
| Sync, slow scan, UNISON 25 % | 743 µs (13.9 %) | 798 µs (15.0 %) | 1.32 ms (24.8 %) |
| Sync, fast scan (6 Hz), UNISON 100 % (heaviest) | 749 µs (14.0 %) | 795 µs (14.9 %) | 1.01 ms (18.9 %) |
| high notes (MIDI 96–126) | 772 µs (14.5 %) | 743 µs (13.9 %) | 1.09 ms (20.4 %) |
| audio-rate MOTION ×3 + UNISON 100 % | — | 798 µs (15.0 %) | 0.98 ms (18.3 %) |
| STEPPED + contour + velocity + UNISON 50 % | — | 796 µs (14.9 %) | 0.90 ms (16.8 %) |
| live scan pushes at 60 Hz (LFO on SCAN) | — | 802 µs (15.0 %) | 1.12 ms (20.9 %) |

Empty pool 78 µs. About **+8 %** over CLASSIC in the moving cases and no more than classic when static. Worst block in any realistic case ≈ 1.3 ms = 25 % of the budget (the classic worst on this machine was 1.2 ms). The cost is dominated by the ladder, not the table reads (the
engine without a filter would be a fraction). **Measured on this machine only; the iPad is not measured.** SR-1 downstream is unchanged by this work (WAVE is upstream of the track FX/master; `tests/tape.c` and the `full-context` render exercise it). Table memory: 5.4 MB for the 16 classic tables, 8.0 MB for the 12 new ones (more frames, brighter content → more distinct mip levels; 6 ms build each), built lazily per table on first use — only tables actually assigned to a track are ever built.

---

## 18. Validation summary [MEASURED]

| check | result |
|---|---|
| CLASSIC bit-identical | hash `d54ca12b79318011` both cores (`classic_hash_check.sh`); unit hash `25365ada946a892b` |
| core unit tests | 60 pass (9 new `WaveVoiceTests`: deterministic tables, loudness match, mip continuity, tuning at 3 rates, phase-0 starts, live scan without clicking, parameter slam finite, classic untouched) |
| real instrument end-to-end (`tests/wave.c`) | FLOW default, live SCAN on a held note (brightness rises > 1.3× when SCAN moves under it), SCAN 100 % ≈ 5.7× brighter than 0 % on Brass Swell, CLASSIC switch, SCAN ENV/VEL>SCAN/CHARACTER, audio-rate M RATE, slams, engine away/back, voice flips, save/load, pre-FLOW project loads CLASSIC: ALL OK |
| silence / DC | no note → exact 0; after release 0; DC < 2e-4 |
| non-finite | 0 in: 4-table parameter slam (scan ±, motion ±2, audio-rate, contour ±2) every 5.3 ms; voice stealing (40 held notes / 1 s into 16 voices); 16 tables × 3 scans × 16 Hz…19 kHz |
| tuning | ≤ 0.001 ¢ at 44.1 / 48 / 96 kHz |
| level | FLOW vs CLASSIC at default panel: +0.22 dB mean |
| loudness along a scan | swing 0.3 dB mean (classic 2.6), K-weighted |
| brightness steps with pitch | 2.0 dB (flat-64, semitone steps) vs 5.4 (classic) |

---

## 19. Limitations and deliberately omitted

**Omitted**: a modulation matrix; FFT-morph / spectral-edit modes on the panel; wavetable import; more than 5 frames in drawn tables; per-harmonic editing; vintage DAC/bit/clock effects; pitch-dependent frame equalisation; minimum-phase tables; oversampling.

**Limitations**: bright *sparse* frames lose their partials at high pitch (frame of partials ≥ 9 × f above 20 kHz has nothing left — a 19 dB loudness drop at 1.76 kHz on Bell Strike/Alien Bloom is physics, not a bug); the level-flattening curve and loudness
match are pitch-independent (K-weighted at 330 Hz); linear frame blending has uneven spectral speed by nature (CHARACTER and the new tables' ordering are how it is shaped, not removed); the stepped latch is per cycle, so very low notes (≈ 25 Hz, 40 ms cycles) step slowly;
M RATE's knob positions change meaning on the top quarter when a track is on FLOW; the VEL>SCAN direction follows table order (existing tables are not dull → bright); **not validated on iPad/iOS** (no compiler here) — the new files are Foundation-only and use no Linux-specific API, but the on-device checks in `ON_DEVICE_CHECKLIST.md` §16 are required.

---

## 20. Listening-test methodology and questions for Christopher's ears

Rendered by the **real instrument** (Linux C bridge: sequencer, WAVE engine, filter, VCA, TAPE off except 20): one fresh instance per take, same panel settings on OLD (CLASSIC) and NEW (FLOW), real-time paced, every file loudness-matched to −20 LUFS (BS.1770), peaks ≤ −1 dBFS, raw figures in `loudness.txt`.
20 examples (`~/Music/Polyharmonicon Wavetable listening tests/README.txt` explains each) plus `scan approaches/`: the same table and note scanned five ways (old bank, FLOW liquid, power-morph, log-magnitude, FLOW stepped) offline. Objective scan of the takes: `scan.txt` (clicks, DC, band balance).

Questions the ears should answer:

1. Does scanning feel **liquid** or merely crossfaded? (04, 05, scan approaches B vs D)
2. Is there enough **digital edge**? Are transitions too smooth? (06, 14)
3. Are **deliberately stepped** transitions musical? (06, scan approaches E)
4. Do **high notes** keep their character without ugly foldback? (03, 13, 14)
5. Does **velocity** make the wavetable feel playable — a different gesture, not just louder? (11, 15)
6. Do **static positions** sound excellent without movement? (02, 03)
7. Do **moving pads** evolve naturally? Do **basses** keep authority? (10, 11, 18)
8. Does **fast modulation** produce useful new territory? (16, 17)
9. Does the engine feel different enough from SUB ANALOG and FM PRISM?
10. **Defaults:** the classic filter sweep (ENV 17 %) on a fresh WAVE track; SCAN ENV off; VEL>SCAN 40; UNISON 25; the removal of chain B's +17 ¢; FLOW's 1.3 output gain.
11. Is the new table set right (names, orders, brightness direction)? Which table deserves to be the default?
12. Most importantly: **does it make you want to keep playing?**
