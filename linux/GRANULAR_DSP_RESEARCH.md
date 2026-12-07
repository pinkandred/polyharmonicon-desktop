# GRAN — granular DSP research, measurements and design (QUANTA voice)

Written 2026-09-30 for the Polyharmonicon GRAN engine. Read this before changing anything in
`GranularQuanta.swift`, `GranularSource.swift` or the GRAN part of `Granular.swift`. It documents what the old engine
(CLASSIC) really did, what was learned, what QUANTA is, why it behaves as it does, and which decisions are still waiting for ears.

Labels used throughout (the same convention as the SUB / FM / WAVE research):

| label | meaning |
|---|---|
| **DOCUMENTED** | a mechanism or fact stated by a primary / technical source (the source is named; see §2 for how well each was verified) |
| **MEASURED** | a number from our own experiments (`linux/granular_lab`, or the shipped tests); the experiment is named |
| **APPROXIMATION** | a DSP stand-in for something exact (and what it costs) |
| **DESIGN CHOICE** | what Polyharmonicon does, and why |
| **FOLKLORE** | a claim that circulates, is weakly supported or untested here |

Everything MEASURED can be regenerated: `granular_lab/run_lab.sh` (all measurement files in `granular_lab/results/`),
`linux/check.sh` (all automated checks), `granular_lab/render_listening.sh` (listening material).
Raw measurement listings quoted below live in `results/classic_audit.txt`, `q_expA.txt`, `q_expB.txt`, `q_expC.txt`, `q_expD.txt`.

---

## 0. One-paragraph summary

The old GRAN engine is a sampler that plays a sample through a cloud of grains whose clock free-runs at a density that has no relation
to the note. That makes it a fine *texture* machine, but a poor *instrument*: the note's pitch is only the sample's resampling ratio,
the grain clock is a second, unrelated pitch whose comb filter can cancel the note entirely (measured: the level of a held 440 Hz note
swings by 204 dB as DENS is turned), notes start up to 79 ms late, chords thin each other, upward transposition aliases at 0 dB, and grains that
reach the end of the sample are cut mid-window. QUANTA keeps the cloud but makes the grain a *musical* object: **the grain clock is the
pitch** (locked to the key at the top of the DENS knob), **the material is the timbre** (read at its own speed, so formants stay put), and
**time is a third, independent hand** (where the note starts, how fast it moves on, how blurred it is). One knob (DENS) travels continuously
from separate grains through rhythm and texture into a tuned tone; CHAOS travels from an exact periodic grain train to an asynchronous
cloud. Notes restart the clock, hold their own level in a chord, never click when stolen, and play the trimmed region of the sample
through an anti-aliased mip pyramid. CLASSIC is untouched (bit-identical, proven) and old projects load it.

---

## 1. Audit of the existing engine (CLASSIC) — what it does, measured

### 1.1 The signal path, traced from the code (`Granular.swift`, `VoicePool.swift`, `AppState.swift`)

* **Acquisition.** `AppState.pushGranularBuffer` sends `Sample.buffer` — the **whole, untrimmed** buffer — plus the sample-rate ratio.
  The SAMPLE page's START / END trim and GAIN had **no effect on GRAN** (only the AudioKit/portable sampler honoured them). A LIVE source is a
  6 s ring of another track's post-FX output (`writeLive`, one block behind); FREEZE stops the writes; CAPTURE copies the ring into the library.
* **Spawning.** One global clock per track: `spawnCounter -= 1` per sample, a grain spawns at `<= 0`, then `spawnCounter = interval × (1 + jitter·u)`.
  Integer-sample granularity; the fractional remainder is discarded. The clock only advances while some voice is audible (the loop returns early
  when idle) and is **not reset by a note-on**. Each spawned grain is handed to the next audible voice round-robin (`pickVoice`).
* **Position.** `startPos = (playhead + spray·u) × bufferLength`, wrapped. The playhead is per voice, adopted from the touch-strip `scrub` at the
  first block of the note, then moves at `RATE` (default: frozen). Spray is a fraction of the *whole buffer* (so the same knob means 50 ms on a 1 s
  sample and 5 s on a 10 s one). A grain whose read position leaves the buffer is **deleted on the spot** (`pos >= n` → swap-remove).
* **Duration / density / overlap.** Duration 5–500 ms, density 10–1000 Hz, expected overlap clamped to 0.9 × 256 grains. Loudness normalisation
  `1/√(expected overlap)`, independent of window shape, jitter or coherence.
* **Pitch.** `step = srRatio × noteRatio × detune × direction`; detune from FREE ± semitones or the quantised SCATTER tables (±OCT, OCT+5, ±2OCT, KEY).
  4-point Hermite read of the **raw** sample at any speed. No band-limiting.
* **Window.** A 1024-entry Hann table read with `Int(phase × 1023)` (nearest entry, no interpolation), morphed toward an exponential swell or
  percussive shape (`WINDOW` knob).
* **Stereo.** Per grain equal-power pan scatter (`WIDTH`), applied through the mid/side convention `L = mid + side`, `R = mid − side`
  (the mid goes through the track's mono insert FX, the side stays dry).
* **Filter.** Per-grain one-pole low-pass, centre swept down by `FILTER`, ±1 octave scatter per grain.
* **Amplitude / voices.** 6 `GVoice` slots, each with the sub-voice ADSR contract (release guard, min-hold). Velocity = `level`, i.e. **only volume**.
  A full pool steals the deepest-released / oldest voice and **culls its grains instantly**.
* **Feedback.** `FDBK` = probability a grain reads a 1.5 s ring of the track's own past output ("tape rot").
* **Real-time behaviour.** Allocation-free render path (rings are prepared on the control thread and adopted at block boundaries); one benign
  documented race on the UI-facing ring snapshot. 256-grain pool; cost grows with *live grains*, not with voice count.

### 1.2 What was measured (`granular_lab audit` → `results/classic_audit.txt`)

| # | test | MEASURED |
|---|---|---|
| 1 | spawn-clock accuracy, DENS 20…1000 Hz | interval rounded to whole samples: rate error up to **−0.83 % = −14.4 cents** (e.g. 440 Hz → 110 instead of 109.09 samples) |
| 2 | note-on → first sound (10 ms grains) | the clock free-runs: mean 40.6 ms / **max 78.7 ms at 10 grains/s**, 22.7 ms at 30/s, ≤ 1 ms from 100/s up |
| 3 | held 440 Hz sine, playhead frozen, DENS 150…260 Hz, 50 ms grains, jitter 0 | amplitude of the note's own line ranges from −4.8 dB to **−209 dB: a 204 dB swing**. A frozen playhead makes every grain identical, so the output is exactly periodic at the *grain rate* and has **no energy anywhere that is not a multiple of it**: the density, not the key, decides which pitches exist |
| 4 | root note alone vs inside a 3-note chord (shared clock, round-robin) | −3.4 dB for the root; each added note takes grains from the others |
| 5 | aliasing, sine near the top of the band transposed past Nyquist (ratios 1.5…5) | **alias at −1.3 … +1.0 dB re the source** — fully folded, not suppressed |
| 6 | playhead at 97 % of a 1 s sample, grains running off the end | 55 discontinuities, largest step 1.47 × signal RMS (a smooth window gives < 0.05) |
| 7 | 8 notes into 6 voices | the steal makes a 0.161 step (DC source) where the settled signal has none; with a sine source 0.0032 vs 0.0003 typical (10×) |
| 8 | level vs DENS × GRAIN, noise source (jitter 1) | well normalised: −5.0 ± 0.5 dB whenever the overlap is ≥ 3 |
| 8 | the same with a sine source, jitter 0 | −1 dB … **−150 dB** depending on DENS×GRAIN — the normalisation assumes incoherent grains and a pitched, repeating source breaks it |
| 9 | cost (Grainer only, 256 frames) | 1 note default 110 µs (2.1 % of the 5.33 ms budget at p99); pool full (1 kHz × 500 ms) 1.06 ms (19.9 %) |

### 1.3 What the old engine does well (kept)

* The *texture* use is good: a smooth normalisation for incoherent clouds (row 8), a useful window family (swell…Hann…percussive), cheap
  per-grain pan scatter, a quantised-interval shimmer that stays in the song's scale (KEY), the live ring + FREEZE + CAPTURE workflow, and a cost that
  scales with live grains rather than with voices (6 notes cost the same as 1 at the same density).
* Texture tracks (`trackTypes == "texture"`: latched clouds, XY pad, scenes, automation lane) are a different instrument on the same `Grainer`.
  **They are deliberately not touched** by this pass; QUANTA is the melodic GRAN engine's second voice only.

### 1.4 Controls that mislead or do little (melodic GRAN, CLASSIC)

* SAMPLE ▸ START / END / GAIN: no effect (see 1.1). QUANTA honours trim and gain.
* PITCH (FREE) and SCATTER: with a frozen playhead and the coherence problem above, the detune mostly moves energy between comb lines.
* RATE (default frozen) + a fixed scrub means every note of every pitch reads the same slice: playing a melody gives one timbre at several transpositions.
* DENS and GRAIN set two *unrelated* quantities (a hidden pitch and a smear length). There is no way to ask for "the note in tune".
* Velocity only changes level. JITTER and WIDTH are fine.
* FDBK (tape rot) is a texture-sound-design feature; it is not carried into QUANTA (still available via VOICE = CLASSIC).

---

## 2. Research — sources and how much to trust each

Honest provenance: this session fetched or searched the items marked ✔. The others are cited from memory of the literature and are marked
`[memory]`; treat their detail as unverified until re-read.

* ✔ **Barry Truax, "Granular Synthesis" page (sfu.ca/~truax/gran.html)** — DOCUMENTED: grains < 50 ms, typically 10–30 ms; densities of
  several hundred to several thousand per second in his systems; "a short linear attack and decay prevent clicks"; changing the slope of the grain
  envelope changes the spectrum, "sharper attacks producing broader bandwidths"; contrasts synchronous (quasi-regular, pitch-related) with asynchronous
  (stochastic) distribution.
* ✔ **Mutable Instruments Clouds (open-source firmware, `clouds/dsp/granular_processor.cc`, `granular_sample_player.h`)** — DOCUMENTED:
  density is a meta-parameter that switches between deterministic seeding (density < 0.5, a clock) and probabilistic seeding (> 0.5), with a dead band around
  the centre; overlap is the cube of a parameter times the maximum number of grains (`kMaxNumGrains = 64`); gain is normalised by
  `1/√(active grains − 1)` when more than two grains are active; pan is randomised around a `stereo_spread` parameter; window shape is one parameter
  (`texture`) with a diffusion stage beyond 0.75. → Confirms two ideas we use: density as one meta-control that crosses from regular to random, and
  the inverse-square-root overlap normalisation as the industry default (we then *measure* where it fails, §4.8).
* ✔ (bibliographic only) **Curtis Roads, "Automated Granular Synthesis of Sound", Computer Music Journal 2(2), 1978; Barry Truax, "Real-time
  granular synthesis with a digital signal processing computer", CMJ 12(2), 1988; Rodet's FOF / CHANT (IRCAM, 1984) and pitch-synchronous
  granular synthesis (De Poli & Piccialli, 1991); Keller & Truax, "Ecologically-based granular synthesis" (1998); Ross Bencina, "Implementing
  Real-Time Granular Synthesis" (Audio Anecdotes III).** The searches confirmed titles, venues, years and the one-line scope of each (Bencina: tapped
  delay line / stored sample / synthetic grain granulators in synchronous and asynchronous forms, thousands of grains per second at 10–70 ms typical
  length). The PDFs themselves could not be opened here (the Bencina host refused the connection; the Keller & Truax PDF was binary-compressed).
* `[memory]` Roads, *Microsound* (2001): the time scales of sound (sample / micro / sound object / meso / macro), the grain as the micro-scale object,
  the grain-envelope trade-off between time and frequency resolution, the idea of pitch-synchronous and quasi-synchronous grain streams; Gabor's
  acoustical quanta (1947) and Xenakis, *Formalized Music* (1971) as the conceptual origin.
* `[memory]` FOF / VOSIM: a periodic stream of short windowed wavelets whose repetition rate is the fundamental and whose wavelet content sets the
  formants — the exact mechanism QUANTA's locked mode uses with a *sampled* wavelet.
* `[memory]` Moulines & Charpentier, TD-PSOLA (1990): pitch changed by re-spacing windows extracted at pitch marks, duration changed by repeating
  or dropping them. The placement rule that makes PSOLA work (grains start at pitch-synchronous positions) is the one QUANTA found it needed (§4.5).
* `[memory]` Instruments studied for *why* they feel musical, not copied: Tasty Chips GR-1 (position + spray + a stack of per-grain randomisations, a
  dedicated synchronous/asynchronous character), Ableton Granulator II (a "Frequency" control that locks the grain rate to a pitch for tonal use,
  flat-top vs Hann windows, "Spray" / "Shuffle"), Ableton Granulator III / Output Portal / NI Form / Arturia Pigments' granular engine (position-led
  playing, "freeze" as a first-class gesture), and Clouds (above). The common lesson: instruments that are *playable* give one control for how the grain
  stream relates to pitch and one for where in the material you are, and keep per-grain randomness behind a few macros.

### FOLKLORE (not reproduced)

* "Granular = dreamy clouds." The mechanism is a windowed-segment overlap-add; with a locked clock it is a FOF-like tone (MEASURED §4.2:
  autocorrelation 1.00 at the key), with a sparse clock it is rhythm, with a frozen playhead it is a wavetable. The cloud is one corner.
* "Hann is the right grain window." MEASURED §4.4: it is a good default (best leakage-per-smoothness trade among the cheap ones) but asymmetric
  windows are the only ones that keep a drum's attack (kick peak 1.4–1.65× vs Hann), at the price of 15–30 dB more harmonic leakage.
* "Shorter grains = brighter." MEASURED §4.3: it depends on the material (centroid goes up, down or is flat as the grain gets shorter, by material).
* "More grains = louder / fuller." MEASURED §4.8: with identical grains the sum is a comb filter and can be silent (CLASSIC row 3).

---

## 3. What GRAN is for (the identity)

ANALOG owns physical interaction and nonlinear weight; PRISM owns precise digital harmonic construction; FLOW owns continuous timbral
motion through *synthetic* tables. GRAN owns **found sound made playable**: the material is a recording, not a recipe, and the instrument's job is
to let a musician put their hands on three things that a sampler fuses together:

1. **Pitch** — the keyboard. In QUANTA the grain clock *is* the pitch, so every material is in tune, even noise or a drum loop.
2. **Timbre** — the material, read at its own speed, so a voice stays the same vowel on every key (formants preserved). SHIFT moves the formants on purpose.
3. **Time** — where in the material the note starts (POS), how fast it moves on (TIME: reverse … frozen … natural … fast), and how blurred that position is (SPRAY).
   Velocity can move the start (VEL>POS) so hitting harder is a different place in the material, not just louder. A *frozen* moment becomes a held,
   playable tone; a *moving* one becomes a time-stretched, pitched performance of the sample.

And one axis that makes it granular rather than a fancy sampler: **order ↔ scatter**. DENS crosses from separate grains (rhythm) through texture
into the locked tone; CHAOS then loosens a locked tone into an asynchronous cloud. "Controlled instability" is a knob, not a mode.

This follows Polyharmonicon's philosophy: the musician supplies gesture and taste; the system removes the tedious part (tuning a grain clock, keeping
grains in phase, loudness-matching a texture to a tone).

---

## 4. The DSP decisions, with the experiments behind them

Test rig: `granular_lab` drives the real `Grainer` exactly as `VoicePool` does (segments cut at note events, mid/side buses). All numbers are
48 kHz / 256-frame blocks unless stated. Source materials are synthetic and reproducible (`Materials.swift`): *pad* (3-voice saw pad, A3, vibrato),
*vowel* (glottal source + gliding formants, E3), *drums* (kick/snare/hats), *noisy* (inharmonic bell partials + swept noise), *bass* (plucked A1),
*full* (all of them), plus sine / white noise / DC / silence for the stress tests.

### 4.1 Grain scheduling: synchronous vs asynchronous, clock accuracy, onset

* DOCUMENTED (Truax, Clouds): synchronous = regular, quasi-pitched; asynchronous = stochastic; the transition is perceptually continuous.
* MEASURED (CLASSIC): see §1.2 rows 1–3: integer-sample interval, free-running clock, a comb at the grain rate.
* DESIGN CHOICE: the clock is **per voice**, reset by the note (the first grain starts on the note's first sample), accumulated in `Double`, and
  each grain's onset is **fractional**: the grain starts `age ∈ [0,1)` samples "in the past" (its read position and window phase are advanced by `age`),
  so a 183.47-sample period is really 183.47 samples. A voice's intervals are `T·(1 + J·u)`, `u ∈ [−1,1]` uniform, `J = CHAOS²`.
* MEASURED (QUANTA): free-clock interval error −0.2 … −8 samples on intervals of 850 … 30 000 samples (≤ 0.027 %, and that is the *measurement*
  bias of the envelope-threshold onset detector; the unit test pins the mean interval to 0.15 % at DENS 0.8, 48 kHz; the lab ran 44.1 / 48 / 96 kHz). Locked-clock pitch error
  ≤ 0.03 cents on a sine, ≤ 0.13 cents on the pad (TIME 0) over MIDI 28…96, and the same to 0.01 cents at 44.1 / 48 / 96 kHz engine rates
  (`q_expA.txt` A1). Onset: first sound within 0.8 … 1.25 ms of the note at every DENS (it is the window's rise time), vs up to 79 ms.
* REJECTED: keeping a global clock and a round-robin distribution (it is what thins chords and ties the attack to a free-running phase).

### 4.2 Density: from grains to rhythm to texture to tone

DENS (0…1) has three zones (`derive()` in `GranularQuanta.swift`):

* 0 … 0.80 — **free clock**, 0.4 … 104 Hz exponential, content transposed with the key (the keys make the pitch, as in a sampler).
* 0.80 … 0.92 — **crossing**: the clock is blended in log-frequency between the free rate and the key's frequency, and the content speed is blended
  between "follows the key" and "stays put" by the same smoothstep weight `wl`. Continuous, and (MEASURED, `q_expA.txt` A2) the level is continuous too
  (0.255 → 0.304 RMS), but for ~0.1 of the travel there are two pitch carriers at once (periodicity dips to 0.43 at DENS 0.85) — the fusion boundary
  every granular system has between "rhythm" and "pitch" (Truax places it near 20 Hz). It is a sound, not a bug; listen to `13 density-travel`.
* ≥ 0.92 — **KEY**: `fg = f_note`, content at its own speed ± SHIFT. MEASURED: autocorrelation 1.00, pitch error ≤ 0.13 cents on the pad.

Overlap (grains sounding at once) = duration × rate is the perceptual variable in every zone; it is clamped to 36 per voice (a free clock with long
grains is shortened rather than overflowing). The pool is 40 grains per voice × 8 voice slots.

### 4.3 Grain duration and overlap

* GRAIN (0…1) means **length in periods** when locked (1 … 12, exponential: the formant resolution of an FOF-like train) and **4 … 500 ms** when free,
  blended through the crossing. Relative length is what keeps the timbre consistent across the keyboard.
* MEASURED (`q_expA.txt` A3): for harmonic material the pitch strength is flat across GRAIN (pad 1.00 for 1…12 periods; vowel 0.74 … 0.87). Spectral
  centroid vs GRAIN is **material-dependent** (`q_expC.txt` C7: pad flat 800–1050 Hz, vowel 716–999, noisy 3015–4630, drums 2503 → 919 as grains lengthen,
  bass non-monotonic) — so no universal "shorter = brighter" (FOLKLORE above).
* TOUCH uses a shortening factor `2^(−0.9·t)` (`t` = TOUCH × (2·velocity − 1)): harder = tighter grains.

### 4.4 Window functions

* DOCUMENTED (Truax): attack/decay slope shapes bandwidth.
* MEASURED (`q_windows.csv`, `q_expB.txt` B1; locked tone from a sine grain train, 2.4 periods): harmonics created by the window, dB re the fundamental:

| window | H2 | H3 | H5 | kick peak 0–10 ms (re Hann) |
|---|---|---|---|---|
| Blackman | −51.3 | −70.4 | −92.6 | 1.06 |
| Gaussian (edge-corrected) | −41.3 | −59.9 | −75.1 | 1.07 |
| **Hann (centre of WINDOW)** | −38.4 | −60.1 | −84.5 | 1.00 |
| half-sine | −32.5 | −43.5 | −57.2 | 1.05 |
| Tukey 0.5 | −32.4 | −48.8 | −81.5 | 0.90 |
| triangle | −27.2 | −39.0 | −87.4 | 1.15 |
| skew +0.5 (peaked early) | −28.2 | −41.0 | −56.8 | 1.15 |
| skew +1.0 (percussive) | −19.2 | −29.1 | −41.0 | **1.65** |
| skew −1.0 (swell) | −8.7 | −20.7 | −40.4 | 0.01 |

  None of the windows produced a step (> 8× local second difference): all are zero at both ends. The asymmetric windows are the only ones that keep a
  drum's attack (and their leakage is the price); the swell window almost erases it.
* DESIGN CHOICE: WINDOW is a **skew family** (17 tables, peak position 0.12 … 0.88 via `hann(x^γ)`, γ = ln 0.5 / ln pk) so the knob keeps the old
  swell ↔ Hann ↔ percussive meaning; the tables are interpolated linearly (1024 + 1 points) — the old engine's nearest-entry read produced steps
  (up to ~0.3 % per sample on a 500 ms grain). Gaussian, Tukey, triangle, Blackman and half-sine are in the engine only as lab options
  (`QuantaTuning.windowOverride`). Not exposed: a second "plateau" control (REJECTED: no measured benefit over Hann + skew that justified a ninth knob).

### 4.5 Source position: pitch-synchronous placement, spray, interpolation

* **The finding that shaped the design.** With a clock locked to the key and a playhead that *moves*, a grain stream whose starts are at arbitrary
  positions simply reconstructs the source by overlap-add: at TIME +1× the output has the **source's** pitch and the key is ignored.
  MEASURED (`q_expC.txt` C10, periodicity at the key, locked A3): vowel TIME 0.5 → **0.04** without placement control, **0.79** with it; bass TIME 0.5
  0.39 → 0.99; pad 0.5 −0.52 → 1.00. The fix is the PSOLA rule (`[memory]` Moulines & Charpentier): every grain starts a whole number of the
  material's **root periods** from the region start, so every grain holds the same phase of the material's cycle ("snap"). The period is
  `sampleRate / rootHz` (the SAMPLE page's ROOT). Costs nothing (a rounding) and leaves the sound of the free clock alone: free-clock grains instead land
  on a **random phase** (`dither ± half a period`) so a frozen playhead does not become a comb filter (the CLASSIC defect, §1.2 row 3); the lock zone crossfades
  between the two by `wl` (probability).
  Limits: needs the sample's root to be right (a pitched source whose ROOT is a semitone off decoheres: periodicity falls); unpitched material
  (drums, noise) has no pitch to align and simply gets AM-tone behaviour (periodicity 0.06 … 0.55, `q_expD.txt`); a LIVE ring has no known root, so
  its pitch lock needs TIME at the centre detent (§4.14).
* **Where the grain sits.** The playhead position is the grain's *centre* (start = centre − half the travelled span); the **first grain of a note** starts *at* the
  playhead with a fast-attack window so a transient is not faded in (§4.12). Start positions are clamped so the whole grain lies inside the region: **no grain
  is ever cut off** (MEASURED: a playhead at 99.5 % of the sample gives a largest step 0.2 of the signal, test `testGrainsStayInsideTheMaterial`).
* **Spray** is a uniform offset in *source time*, 3 ms … 8 s exponential (`0.003·2700^SPRAY`, off below 2 %), capped at half the region, reflected at the
  edges (so it does not pile up at the ends). The old knob was a fraction of the buffer (the same setting meant different times on different samples).
* **Trim.** The region is the SAMPLE page's START/END (a copy with 4 guard samples each side, DC removed: a constant offset through the windows would put a tone at the grain rate).
* **Interpolation.** MEASURED (`q_expB.txt` B2, 3 kHz sine resampled): 2-point −40 … −45 dB, **4-point Hermite −63 … −71 dB**, 16-tap windowed sinc −85 … −89 dB.
  DESIGN CHOICE: Hermite. The extra 20 dB of an 8-tap kernel would cost roughly double the read cost for an error that is below the source's own noise at
  nearly all transpositions; the *aliasing* problem is solved differently (§4.7).

### 4.6 Pitch, transposition, formants

* In the lock zone the key does **not** change the content speed: content plays at `s = 2^(SHIFT/12) × (sampleRate/engineRate)`. The grain clock carries the pitch.
  MEASURED (`q_expA.txt` A4): the vowel's spectral centroid across MIDI 40…76 is 833 / 716 / 777 / 800 Hz (stable); the free-clock QUANTA read and the old engine
  give 449 → 2989 Hz and 495 → 3052 Hz (the "chipmunk" scaling of formants with the key).
* Below the lock zone the key transposes the content (`s = ratio × 2^(SHIFT/12)`): the sampler behaviour, needed because a slow clock cannot carry a pitch.
* SHIFT (±24 semitones, magnet on whole semitones) is therefore **formant shift** when locked and **tuning** when free. APPROXIMATION: a real formant
  shift also needs the grain length to scale with the shift; we keep the grain length in *periods of the key*, which is the FOF reading and sounds the same
  to within the formant resolution (to be judged by ear).
* CHAOS adds `±45·CHAOS² cents` of pitch fuzz and `±35 %·CHAOS` grain-length scatter; SCATTER (OFF/±OCT/OCT+5/±2OCT/KEY) transposes a grain with probability
  `0.9·CHAOS` — **in the lock zone that moves only the grain's formants** (the clock still carries the pitch), in the free zone it shifts the pitch. KEY uses the project scale as before.

### 4.7 Aliasing and the mip pyramid

* MEASURED (CLASSIC): −1.3 … +1.0 dB re the source (§1.2 row 5).
* DESIGN CHOICE: `GranularSource` builds, on the control thread, four copies of the region: full band and three zero-phase low-passes at `0.78 × Nyquist / 2^k`
  (4th-order Butterworth run forward and backward = 8th-order magnitude, on an even-reflected extension so the edges do not ring). A grain reads level 0 for speeds ≤ 1,
  crosses to level 1 over speeds 1 … 1.35, level 1 up to 2, and so on (octave steps, a 35 % crossfade zone each, blended per sample with the next level when needed).
  Memory ×4 of the trimmed region. MEASURED (end to end, an 18 kHz sine with SHIFT +7 st): mip off → the whole output is the folded image (21.03 kHz band holds
  −0.4 dB of the energy); mip on → output RMS 0.0000 (the content cannot survive the transposition and is removed rather than folded). Test `testUpwardTranspositionDoesNotFoldTheTopOfTheSpectrum`.
  Cost of the choice: upward transposition of bright material is *darker* than a naive resample (speed 2 plays through a 9.4 kHz low-pass).
  Downward transposition and the lock zone (speed ≈ 1) read the full-band level.
* LIVE rings are read without a pyramid (the ring changes every block): large upward SHIFT of a live source can alias. Documented, not fixed.

### 4.8 Level, density and coherence

* DOCUMENTED (Clouds): `1/√(active grains − 1)`.
* MEASURED (CLASSIC §1.2 rows 3, 8): right for incoherent noise-like grains, wrong for periodic ones (−1 … −150 dB).
* DESIGN CHOICE: gain = `1 / (0.612·√max(0.5, overlap × windowEnergy/0.375))` (0.612 = √0.375, the energy of a Hann window; the window energy comes
  from the actual table) — i.e. an energy normalisation that *measures the window* — together with the decorrelation described in §4.5 (free-clock grains land on random
  phases, so the incoherent assumption is true where it is used). Below 0.5 overlap grains are separate events and are left to get quieter (an event's loudness is its peak, not its
  average). The material is normalised once: K-weighted RMS (ITU-R BS.1770 pre-filter + RLB) of the region → target 0.176 (about −15 dBFS), gain limited to
  0.08 … 12 and so that the region peak stays ≤ 1.2, times the sample's own GAIN (0…2).
* MEASURED (`q_expA.txt` A5, dense half DENS ≥ 0.7, GRAIN 0.1…0.8, CHAOS 0…1): level spread within one material 8.8 dB (pad) / 5.4 (vowel) / 6.0 (drums) / **2.4 (noisy)**;
  material means differ by up to 10 dB (vowel/noisy +4 … +5, pad −1, drums −6 re the source's own RMS), so a tonal pad and a noisy bell do not
  land at exactly the same loudness. In the sparse half level falls with overlap by design (separate events: −2 … −26 dB). Unit test: level within 6 dB over DENS 0.7…1 × GRAIN 0.1…0.8.
  Listening-set raw loudness (BS.1770, whole instrument, default envelope): fresh track −23.1 LUFS for QUANTA (−25.1 before the +2 dB retarget of the source loudness) against −20.7 for FLOW / −21.5 for ANALOG at their defaults.
* Chords: each voice has its own clock and its own level — MEASURED: a note's line in a 3-note chord is within 1.0 dB of the same note alone (CLASSIC −3.4 dB).
* Output guard: sum clamped at ±6 and flushed below 1e-20 before the FX stage; with random extreme patches the worst peak was 5.7 (they pass through the master glue / soft clip).
  Typical default-patch peaks: 1 note 1.0 … 1.4, 3-note chord 2.1 … 3.7 (transient-rich material) — the master chain absorbs this (listening-set post-master peaks −3.5 … −24 dBFS).

### 4.9 Stereo

* MEASURED (`q_expB.txt` B3, locked A3): per-grain pan (random or golden-ratio) **breaks the pitch** — alternating pans make each channel's period twice the clock's:
  per-channel periodicity falls to 0.83 / 0.76 (pad) and 0.69 / 0.63 (vowel) at WIDTH 1. Reading the **left and right channels from different places in the material**
  keeps both channels exactly periodic (1.00 / 1.00).
* DESIGN CHOICE: WIDTH = (free zone) golden-ratio per-grain equal-power pan (evenly spread, never clumped) + (locked zone) **offset read**: L and R read 0…30 ms apart in source
  time, and R sits up to 0.15 root periods later (a ≤ 54° phase offset of the fundamental) — needed because stationary, perfectly periodic material would otherwise
  read identically at any whole number of periods (L = R: MEASURED corr +1.00 at WIDTH 1 before the phase term). The zones blend with `wl`. Chord notes are also spread: each voice gets
  a golden-ratio pan × WIDTH × 0.6.
* MEASURED result (`q_expC.txt` C8, WIDTH 0 / 0.5 / 1, corr L,R): sine +1.00 / +0.90 / +0.59; pad +1.00 / +0.43 / +0.02; vowel +1.00 / +0.03 / −0.21; per-channel periodicity unchanged;
  mono-sum loss −0.2 … −4.0 dB (vowel at WIDTH 1 is the worst: −4.0 dB).
* The existing convention is kept: mid → track insert FX, side → dry. WIDTH 0 is exactly mono.

### 4.10 Reverse grains

DIR (FWD / REV / ALT-per-grain; the old toggle semantics) is kept. A reverse grain reads backwards from `start` (placed so it still lies inside the material). Musical
justification: reversed drum/pluck grains turn a decay into a swell, and ALT (random per grain) smears the attack — useful on percussive material, almost inaudible on a held pad.
No separate experiment beyond the continuity tests (all random patches include reverse, direction mode and the REV flag). Listening: `21 reverse-grains`.

### 4.11 Phase / coherence

Covered by §4.5 (snap on/off), §4.8 (the comb), §4.9 (stereo phase). Summary MEASURED: with identical grains the output is *exactly* periodic at the clock
(autocorrelation 1.00); coherence is destroyed only by what the player asks for (CHAOS, SPRAY, a moving playhead on a source whose ROOT is wrong).
A3 (`q_expA.txt`): periodicity vs CHAOS 0 / .25 / .5 / .75 / 1 = pad 1.00 / 0.82 / 0.34 / 0.13 / 0.15; vowel 0.79 / 0.55 / 0.03 / −0.01 / −0.01; vs SPRAY the pitch
survives much longer (pad 1.00 / 0.95 / 0.61 / 0.31 / 0.35): **a pitched cloud is mostly SPRAY, a pitchless cloud is mostly CHAOS** (CHAOS' jitter is `CHAOS²`, a deliberate curve so the lower half of the knob is "alive", not "broken").

### 4.12 Transients

MEASURED (`q_expB.txt` B4, kick, locked A2, TIME 1): the peak in the first 5 ms relative to the peak in the first 40 ms is **0.50** with a Hann first grain, **0.90–1.0** with the
shipped fast-attack, at-the-playhead first grain; time to 10 % of peak 0.8 … 1.25 ms. Skewed windows keep more of an attack (§4.4); grain length shortens the smear (TOUCH). Material
with very sharp transients still sounds like "a drum sampled at the key's grain rate" — AM, not the drum (periodicity 0.06 at the root).

### 4.13 Sample rates

Everything is expressed in seconds or in samples-at-the-engine-rate; the material carries its own rate (`speed = materialRate / engineRate`). MEASURED: pitch error ≤ 0.07 cents at 44.1 / 48 / 96 kHz
with a 48 kHz sample; free-clock intervals at 44.1 / 48 / 96 kHz within 0.03 % (`q_expC.txt` C1); random patches at 22.05 … 192 kHz and block sizes 1 … 4096 stay finite and bounded (§7).

### 4.14 Modulation, audio rate and sub-audio rate

* Every knob is block-rate (UI + LFO pushes; the LFO's `moddedParam` keys are `qDens, qGrain, qSpray, qTime, qShift, qChaos, qTone, qVelPos, qTouch` + the shared `mix, width, window`). Grain parameters
  take effect on **grains created after the change** (so a knob can never click a sounding grain); only LEVEL, FILTER and the envelope act on the running voice, with linear / per-block coefficient changes.
* MEASURED (`q_expC.txt` C9): re-randomising **every** control on **every** 256-frame block gives a *smaller* largest step (0.79) than holding a 2-note chord still (2.53 — the source's own sharpest pulse): no zipper.
* Audio-rate modulation is already in the design in the one place it belongs: the locked grain clock itself runs at the key's frequency (audio rate). Audio-rate modulation of per-grain parameters (position, shift)
  was not added (REJECTED): at the grain clock it is just more scatter (SPRAY/CHAOS), below it is what the TIME/SHIFT LFOs already do, and a per-sample modulator would cost a transcendental per grain-sample for no new sound class.
* A LIVE source on a rolling ring (§4.15): TIME is relative to the ring's moving write head; at the centre detent a note **holds the moment it asked for** (lag grows with the head), so the grains are identical and the key locks
  (MEASURED C3: pitch error +0.01 cents, periodicity 1.00, rolling and frozen). At natural speed (+1×) a rolling ring is just a delay line — the source's own pitch comes through — so selecting a LIVE source
  from the SRC page now sets TIME to the centre detent when it is still at its default.

### 4.15 Voices, stealing, retrigger, release, real-time safety

* 6 playable voices + 2 fading slots (8 slots, 40 grains each: 320 `QGrain` structs, allocated in `init`). A 7th note marks the deepest-released / oldest voice *stolen*: it **fades over 6 ms in its own slot** while the new note takes a free one
  (CLASSIC cut the grains instantly). MEASURED (`q_expB.txt` B5): largest step at the two steals 0.0040 against 0.0086 typical (sine source); 9 notes into 6 voices — largest step in the whole render 0.0101; release (10 ms) 0.0515 vs 0.0619 typical (no click);
  40 retriggers 15 ms apart: finite, peak 0.51.
* Envelope: the same `vEnv` contract as before (release guard, min-hold). Gated notes release exactly where the gate lifts.
* Determinism: a note's randomness is seeded from a counter; the same patch twice is **bit-identical**, and the clock/grains are independent of the host block size (the envelope ramps are per block, so block 256 vs 64 differ by ≤ 0.07 of a 2.77 peak — documented; the unit test pins pitch only).
* Real-time: no allocation, locks, or `Array` growth in `render` (raw pointers, fixed pools); the new source object is handed over through a lock-protected pending queue drained with `tryTake`, and the replaced source is retired to a
  garbage list that the control thread empties (never freed on the render thread). A VOICE flip is announced to the grainer *before* note-ons are delivered each block, so a note pressed right after a flip reaches the right engine.
* Denormals: window tables are flushed below 1e-9, the tone filter state and the output below 1e-20 (random patches: 0 denormal samples in 1500 renders). NaN / Inf: a material is sanitised at build time; the output is checked per sample.

### 4.16 CPU

MEASURED (`q_expC.txt` C6 for the `Grainer` alone, `tests/gran_bench.c` for the shipped instrument; 256 frames @ 48 kHz, budget 5333 µs):

| case | Grainer alone, p99 | whole instrument, p99 |
|---|---|---|
| 1 voice, locked, default | 3 µs | 0.11 ms (idle instrument 0.10 ms) |
| 6-note chord, locked | 11 µs | 0.16 ms |
| 6 voices, free clock, 36 overlap (pool full, 216 grains) | 289 µs (5.4 %) | 0.42 ms (8.0 %) |
| 6 voices, worst (WIDTH + SPRAY + CHAOS + SHIFT + FILTER) | 343 µs (6.4 %) | 0.56 ms (10.6 %) |
| the same with SHIFT +24 st (mip crossfades) | — | 0.63 ms (11.8 %) |
| … + SR-1 tape on | — | 0.68 ms (12.8 %) |
| 6-note chord + the demo song on the other tracks | — | 0.38 ms (7.2 %); with tape 0.47 ms (8.9 %) |
| CLASSIC 6 notes, default | — | 0.58 ms (10.9 %) |
| CLASSIC 6 notes, densest + longest | 1.06 ms (19.9 %) | 1.91 ms (35.8 %) |

The grain loop is grain-major (one grain's state stays in registers for a whole block) with a linear-interpolated window table, a Hermite read, and a fractional onset; QUANTA's worst case costs a third of CLASSIC's.

### 4.17 Materials

`q_expD.txt` (note = the sample's own root, TIME +1×, default patch; distance = mean |dB| difference of 1/3-octave band levels, overall level removed):

| material | QUANTA periodicity at the key | spectral distance to the source | what the keys do |
|---|---|---|---|
| pad (sustained harmonic) | 1.00 | 6.7 dB (CLASSIC 9.5) | tuned exactly (0.13 cents); formants constant over ±1 octave (centroid 796 / 785 / 829 Hz) |
| vowel (formant) | 0.50 (0.88 at −1 oct, 0.75 at +1) — the vowel itself glides a-i-u | 0.3 dB | the vowel stays the vowel at every pitch (centroid 846 / 837 / 859 Hz) |
| drums (transients) | 0.06 (AM-tone: unpitched source) | 0.3 dB | a drum loop played as a pitched pulse; centroid 2.2 → 2.4 kHz over two octaves; TIME frozen on the kick = a low tone (centroid 9 Hz) |
| noisy (inharmonic) | 0.55 | 0.6 dB | noise with a periodic grain structure: pitch-like, not pitched; formants stay |
| bass | 0.98 | 0.4 dB | tuned; sub-bass content preserved (centroid 133 → 140 Hz) |
| full mix | 0.50 | 0.3 dB | everything at once at the key: a pitched, time-stretched mix |

Identity is preserved at the root (distance ≤ 0.6 dB except the evolving pad); radical transformation comes from the controls, not from the engine's own colouring.
CLASSIC and QUANTA are indistinguishable by this metric at natural speed *at the root* — the difference is what happens when you leave the root.

### 4.18 Live input

The 6 s ring and its FREEZE / CAPTURE workflow are unchanged and shared. QUANTA reads it through the same grain engine (`QuantaLive`), with the same locked clock, window, WIDTH and TIME. Two geometric rules keep a live read click-free:
a grain on a rolling ring must stay clear of the write head (`hi = U − 64 − (speed−1)·duration`) and of the oldest data that is about to be overwritten (`lo = duration·(1 − speed) + 64`); if the held moment drifts out of those limits the note re-picks it from the POS knob.
Unfrozen reads are relative to the head; frozen reads treat the ring as a static region. Not done: a pitch analysis of the live material (so the "snap" of §4.5 does not apply to a LIVE source) and an anti-alias pyramid for it.

---

## 5. The control set (eight-encoder pages, desktop ENGINE workspace)

QUANTA keeps the existing pages (TEXTURE · SHAPE · SRC · ADSR · SAMPLE …) and **re-labels two of them** by voice. The ADSR, SRC (SOURCE / FREEZE / CAPTURE), SAMPLE (START / END / GAIN / ROOT), ARP and LFO pages are unchanged.

| TEXTURE page | slot | knob space → real value |
|---|---|---|
| POS | 1 | start in the trimmed region (the old touch-strip scrub, now also an encoder) |
| TIME | 2 | playhead speed −2 … +2 ×, **centre detent = frozen**, default +1× (natural speed) |
| SPRAY | 3 | playhead blur 3 ms … 8 s (OFF below 2 %) |
| DENS | 4 | 0.4 … 104 Hz free clock, → KEY (locked) above 92 % (default KEY) |
| GRAIN | 5 | 4 … 500 ms free, **1 … 12 periods** locked (default 2.1 periods) |
| SHIFT | 6 | ±24 semitones with a magnet on whole semitones: formants (locked) / tuning (free) |
| CHAOS | 7 | clock jitter + pitch fuzz + grain-length scatter, 0 = a metronome, 100 = an asynchronous cloud |
| SCATTER | 8 | OFF / ±OCT / OCT+5 / ±2OCT / KEY shimmer (probability follows CHAOS) |

| SHAPE page | slot | |
|---|---|---|
| LEVEL | 1 | the old MIX |
| WIDTH | 2 | stereo (§4.9) |
| WINDOW | 3 | skew family (swell … Hann … percussive) |
| FILTER | 4 | voice low-pass, 0 = open; also the target of TOUCH |
| VEL>POS | 5 | bipolar: hit harder → the note starts further along (or earlier) in the material, up to half the region |
| TOUCH | 6 | hit harder → shorter grains, a sharper window, a brighter filter (softer → the reverse) |
| DIR | 7 | FWD / REV / ALT |
| VOICE | 8 | QUANTA / CLASSIC (also on CLASSIC's SHAPE page, slot 8) |

**Expression (what is available).** Pad pressure / aftertouch does not exist in the current Polyharmonicon signals (no code path carries it), so nothing is mapped to it. Velocity → level (as before) **and** → start position (VEL>POS) **and** → grain length / window skew / filter (TOUCH). Note pitch is the grain clock. Gate length is the held moment's duration; STRUM and chords spread voices across the field and
the clock (each note its own clock); the touch strip still sets POS. MEASURED (`q_expC.txt` C2): VEL>POS 1 moves the first-100 ms centroid of the vowel between 821 and 1465 Hz across velocities (not monotonic: it is where the material happens to be); TOUCH 1 reshapes level and timbre (velocity 0.2 / 1.0: rms 0.053 / 0.281; centroid 775 / 703 Hz on the vowel — for this material harder is *less* bright; the brightness part of TOUCH only acts when FILTER is partly closed; judge by ear, `12 velocity`).

LFO / MAP targets are available for TIME, SPRAY, DENS, GRAIN, SHIFT, CHAOS, FILTER, VEL>POS, TOUCH, LEVEL, WIDTH, WINDOW.
Fresh tracks start at DENS KEY · GRAIN 2.1 per · TIME +1× · everything else neutral: a pitched, natural-speed, formant-preserving performance of the sample.

## 6. Compatibility

* `voiceModel 0` = CLASSIC is the old code path, **untouched**. `granular_lab/classic_hash_check.sh` renders 18 patches (texture clouds with feedback / scatter / gate, melodic stealing, KEY intervals) through the shipped `Grainer` and through a scratch core with every QUANTA hook removed: identical bits (`CLASSIC BIT-IDENTICAL`).
  `GranularQuantaTests.testClassicOutputUnaffectedByTheQuantaVoice` additionally proves the *same Grainer instance* renders CLASSIC identically after QUANTA has run on it.
* Persistence: project snapshot and track presets gained `granVoice` and the nine `q*` arrays. A project/preset without `granVoice` loads **CLASSIC** (`granVoice = s.granVoice ?? 0`); `tests/gran.c` strips the key from a saved project and checks it loads as CLASSIC and still sounds. Fresh tracks start QUANTA.
  QUANTA keeps its own parameter arrays, so flipping VOICE never overwrites the other voice's settings. Shared: POS, LEVEL (MIX), WIDTH, WINDOW, DIR, SCATTER, SOURCE/FREEZE.
* Texture tracks never use QUANTA (`granQuanta(t)` is false for them).

## 7. Validation

* `GranularQuantaTests` (21 tests, `swift test --filter GranularQuantaTests`, ~15 s): locked pitch ≤ 0.5 cents over MIDI 28…96 and periodicity > 0.97; 44.1/48/96 kHz; material independence; fractional clock (0.15 %); first sound within 5 ms at every DENS;
  formant steady across two octaves; no grain ever clicks (three notes stacked, free + locked + sparse); grains stay inside the material; level within 6 dB across DENS × GRAIN; a chord note within 1 dB of the same note alone;
  WIDTH decorrelates without breaking either channel's pitch, mono loss < 3 dB, WIDTH 0 exactly mono; no aliasing of an 18 kHz tone under +7 st; stealing and 40-note retrigger storm continuous; release click-free;
  silence / DC / 16-sample / NaN-polluted sources safe; 150 random extreme patches (block sizes 1 … 1000) finite, bounded, denormal-free; deterministic; block-chunking-independent pitch; live ring locks to the key; the source region is the trimmed region; CLASSIC unaffected.
* Lab-only larger sweeps (`q_expC.txt` C4): 1500 random patches over 14 materials × 6 sample rates (22.05 … 192 kHz) × 8 block sizes (1 … 4096) × extreme notes (ratios 0.01 … 40): 0 non-finite samples, 0 denormals, worst peak 5.69.
* Real instrument: `tests/gran.c` (headless desktop path: GRAN through ENGINE, import, QUANTA/CLASSIC, locked pitch follows the pad with periodicity 1.00, SHIFT moves timbre not pitch, every readout, trim moves the material (brightness 0.029 → 0.298), control slams on both voices, VOICE flips under held notes, save/load, a pre-QUANTA project loads CLASSIC) and
  `tests/gran_bench.c` (§4.16), both in `linux/check.sh`.
* **PipeWire**: `tests/gran_pipewire.sh` runs the instrument **without** `PH_OFFLINE`, the stream `polyharmonicon` connected to a private null sink (`PIPEWIRE_NODE`), recorded with `pw-record`; the notes are held through the pads, controls slammed while they ring, VOICE flipped, a 6-note sequenced chord played. Result: stream up, no error, the master meter moved, the main loop's worst stall 13 ms, and the **recording**: pad 1 = 130.79 Hz (C3 = 130.81), pad 5 = 195.92 Hz (G3 = 196.00), periodicity 1.000 on both.

## 8. Approaches tried and rejected (and why)

* A global grain clock with round-robin voice assignment (the CLASSIC design): thins chords, ties onset latency to a free-running phase.
* Per-grain pan scatter in the lock zone (random and golden-ratio): halves the channels' periodicity (§4.9).
* Grain starts at arbitrary positions with a moving playhead (no snap): the output is the source, not the key (§4.5).
* A mix of "follow the key" and "stay put" content speed with a *fixed* ratio: two competing pitch carriers at every setting. Replaced by a position-dependent blend that is crisp at both ends of the DENS travel.
* A single hard switch between "tone" and "cloud" modes: the density continuum makes the interesting region reachable by turning one knob; kept the crossing region audible instead of hiding it.
* A fixed grain duration in the lock zone: the timbre changes with the key (the window covers more or fewer periods); replaced by length in periods.
* Linear interpolation (−40 dB), 16-tap sinc (2× read cost): see §4.5.
* Raw Hann nearest-table windows and integer-sample spawn clocks (the old engine): §1.2.
* A second window parameter (plateau/Tukey): no measured gain over skewed Hann for the knob it would cost.
* FDBK (tape rot) in QUANTA: a texture sound-design feature that does not help an instrument be played; still reachable via VOICE = CLASSIC.
* Audio-rate modulation of per-grain parameters (§4.14).
* A K-weighted loudness target *and* a per-material loudness model of the grain sum: the material offsets (±5 dB) are left to the player's LEVEL and the DENS-travel measurements; a model that depends on the harmonic content of the source was judged not worth its complexity.

## 9. What still needs ears (decisions left open, with the knob that moves them)

1. The **defaults**: DENS KEY / GRAIN 2.1 per / TIME +1× / TOUCH 40 / VEL>POS 50 (off). Does a fresh GRAN track feel like an instrument immediately? (`01 fresh-track`.)
2. The **crossing zone** of DENS (0.80 … 0.92): two pitch carriers for a moment. Characterful or confusing? Its width is `smooth(0.80, 0.92)` in `derive()`. (`13 density-travel`.)
3. **CHAOS curve** (`CHAOS²`) and how quickly the pitch dissolves; the fuzz ± 45 cents and the 35 % length scatter. (`14 chaos-travel`.)
4. **Formants vs the grain length** when SHIFT is large: we keep length in periods of the key (FOF reading) rather than scaling it with the shift. Does a +12 shift sound like a smaller mouth or a thinner one? (`15 shift-formant`.)
5. **TOUCH**: shorter grains + sharper window + brighter filter for harder hits. For the vowel the measured centroid *falls* with velocity (§5); which part of the combination feels right? (`12 velocity`: A CLASSIC, B QUANTA, C QUANTA with TOUCH and VEL>POS off.)
6. **Stereo**: WIDTH 1 on stationary material is corr ≈ 0 with a −3…−4 dB mono sum. Wide enough, or too wide; does the 0.15-period phase offset sound like width or like phasing? (`18 stereo-width`.)
7. **Level**: QUANTA's material loudness offsets (§4.8) and the output peak with chords (up to 3.7 into the master). Is the voice too hot or too quiet beside ANALOG/FLOW/PRISM?
8. **The darker upward transposition** (the mip low-passes at 9.4 kHz for speed 2). Preferable to aliasing; but is it too dull? (`11 extreme-transposition`.)
9. **Snap** needs the sample's ROOT right: a pitched sample whose ROOT is a semitone off will not lock as cleanly. Should the engine estimate the root itself?
10. **LIVE** locked tones need TIME at the detent; at natural speed the live ring just plays through. Fine, or should live have its own default?
11. The **fixed 6-voice polyphony** and the 6 ms steal fade.
12. Whether **SCATTER** belongs on the main page in QUANTA (it only matters when CHAOS > 0).

## 10. Files

* Engine: `Packages/PolyharmoniconCore/Sources/PolyharmoniconCore/GranularQuanta.swift` (`QuantaEngine`), `GranularSource.swift`, hooks in `Granular.swift` (`GranularConfig` fields, `voiceModel` dispatch, `announceModel`, `installSource`) and `VoicePool.swift` / `SynthEngineBase.swift` (`setGranularSource`, source retirement, voice announcement).
* App: `AppState.swift` (QUANTA state, knob pages, `pushGranular`, `pushQuantaSource`, persistence); `DeskModel.swift` (`granVoice`); `linux/ui/EngineGran.qml` (QUANTA layout).
* Lab: `linux/granular_lab` (`Materials.swift`, `Rig.swift`, `QRig.swift`, `ClassicAudit.swift`, `ExpA…D.swift`, `ClassicHash.swift`, `render_listening.c/.sh`, `run_lab.sh`, `plot.py`, `results/`).
* Tests: `GranularQuantaTests.swift`, `linux/tests/gran.c`, `gran_bench.c`, `gran_pw.c`, `gran_pipewire.sh`; `linux/check.sh` runs them.
* Listening: `~/Music/Polyharmonicon Granular listening tests/` (`README.txt`).
