# FM engine PRISM voice — research, model and measurements

This document covers the rebuild of Polyharmonicon's FM engine voice. The goal was not "warmer FM". FM should stay
crystalline, glassy, metallic, woody, bell-like, percussive, biting, electric and able to explode harmonically; what
was missing was punch, velocity that changes the *gesture*, envelopes that move the spectrum on their own clock,
feedback that progresses, and high notes that do not fold back into fizz.

The new voice is called **PRISM**. The voice every project was made with until now is kept, bit for bit, as **CLASSIC**
(the M2DX mk2 engine, `M2DXCore.swift`). Both live in the same engine; FILT ▸ VOICE (slot 4) picks one per track.

Every claim is tagged, as in `TAPE_DSP_RESEARCH.md` and `SUBTRACTIVE_DSP_RESEARCH.md`:

- **[DOC]**: documented behaviour (papers, manuals, manufacturer material, published reverse engineering).
- **[MEASURED]**: measured in this work, on our own code, in `linux/fm_lab` (numbers in `fm_lab/results/*.txt`).
- **[DSP]**: our numerical approximation of a documented behaviour, or a derived property.
- **[DESIGN]**: a product or taste decision, including numbers picked inside a plausible range.

Code: `Packages/PolyharmoniconCore/Sources/PolyharmoniconCore/FMPrism.swift` (the voice), hooks in `M2DXCore.swift`
(`FMRuntimeConfig`, dispatch) and `VoicePool.swift` (`announceModel`), panel/state in `AppState.swift`. Lab:
`linux/fm_lab/` (measurements, plots, benchmark, listening renders). Listening tests:
`~/Music/Polyharmonicon FM listening tests/`.

---

## 1. Sources

1. **J. Chowning, "The Synthesis of Complex Audio Spectra by Means of Frequency Modulation", JAES 21(7), 1973.** The
   founding result: with sinusoidal carrier and modulator, sidebands sit at f_c ± n·f_m with amplitudes J_n(I) (Bessel
   functions of the first kind) — index I is the ratio of peak frequency deviation to modulator frequency; sidebands that
   fall below 0 Hz reflect with inverted phase; integer ratios give harmonic spectra, non-integer ratios inharmonic
   ones; an amplitude envelope on the *index* is a spectral envelope (brass, woodwind, percussion in the paper).
   [DOC] (abstract and summary read; the full mathematical treatment is textbook and is what the lab verifies).
2. **K. Shirriff, "Reverse-engineering the Yamaha DX7's sound chip from die photos"** and parts III–VI
   (righto.com, 2021–22). What the two DX7 chips do: sine from a **1024-entry quarter-wave log-sine ROM, 14-bit output
   (13-bit absolute + 12-bit deltas, 5344 bits)**, phase = `(n + ½)/1024 · π/2`; **envelope is a 12-bit Q8 base-2 log
   gain** (`linear = 2^(v/256)`, ≈ 0.0234 dB per step, ≈ 96 dB range) and operator scaling is *addition in the log
   domain* followed by an exponential ROM; **sample rate 49,096 Hz** (16 voices × 3,069 Hz per voice-slot, 20.4 µs
   per 16-voice cycle); feedback = "output of the last iteration is added to the phase accumulator value used as the
   input for the next"; output through a **12-bit DAC (BA9221) with pseudo-floating-point scaling** (sign + 11-bit mantissa +
   2-bit exponent, ~15 effective bits), two sample-and-holds summing the last two samples, **Sallen-Key ~16 kHz lowpass**;
   Shirriff notes the time-division multiplexing artefacts "probably contribute to the DX7's characteristic sound".
   [DOC]
3. **ajxs, "Yamaha DX7 Technical Analysis"** (ajxs.me): corroborates 6 operators × 16 voices, 49,096 Hz, 14-bit log-sine
   quarter wave, 12-bit envelope, 15-bit-effective floating DAC, 16 kHz output filter. [DOC]
4. **Dexed / music-synthesizer-for-android (MSFA) envelope notes** (`wiki/Dx7Envelope.wiki`, via the project wiki and
   the Zenn "Re-implementing DX7 in Swift" write-up): level in 0.0235 dB units (256 steps per amplitude doubling),
   `qrate = (rate·41)/64`; decay rate 0.2819·2^(qrate/4)·(1+0.25·(qrate mod 4)) dB/s i.e. **decay is exponential
   (linear in dB)**; **attack is a non-linear curve: the level jumps to ~40 dB above minimum, then rises with a speed that
   depends on the distance to full scale** (multiplier 2 + ⌊(full − level)/256⌋) — "a crisper attack"; output-level
   scaling ≈ 0.7526 dB per unit; MSFA phase accumulator Q24, sine by 1024-entry table + linear interpolation. [DOC]
   (quoted from secondary write-ups of the reverse engineering, consistent with each other and with the chip analysis;
   I did not have the DX7 service manual.)
5. **DX7 feedback scale**: from the Dexed/MSFA implementation (feedback added as `(y₀ + y₁) >> (9 − level)`-class
   shifts, average of the last two outputs) and forum/manual lore: maximum modulation index of the DX7 is ≈ 13 rad;
   feedback level 7 corresponds to a self-modulation of roughly π rad (average of two outputs). [DOC, partly inferred
   — I could not open the source file, so the exact shift is not quoted here; treat "≈ π rad at level 7" as
   [DSP]-grade.]
6. **Yamaha OPZ / YM2414 (TX81Z)** (Wikipedia "Yamaha YM2414", furnace OPZ docs, TX81Z programmer pages): 4 operators, 8
   channels, **8 selectable operator waveforms**, fixed-frequency mode per operator, two LFOs. The first Yamaha FM
   instrument with non-sine operators. [DOC]
7. **Elektron Digitone user manual / Perfect Circuit / Sound On Sound**: four operators in three groups **C, A, B (B1+B2
   macro-mapped)**, **eight algorithms with two carrier outputs X and Y**, ratios restricted to multiples of 0.25, **HARM
   = bipolar operator waveform control**, feedback on one operator ("a value around 35 results in a sawtooth wave"),
   separate A and B envelopes. [DOC] This is the architecture Polyharmonicon's existing engine is modelled on (see §2) and
   the one this pass deliberately keeps (§14).
8. Numerics and method carried over from the earlier passes: half-band IIR design (SR-1, `SR1Halfband`), the leak-free /
   deterministic-render measurement habit of `synth_lab`.

Not consulted (no access in this session): the DX7 service manual, Yamaha patents (US 4,554,857 etc.), Elektron's DSP
source (closed; nothing below claims how the Digitone is implemented internally — only what its manual exposes), TX81Z
oscilloscope captures beyond the descriptions above.

---

## 2. What the existing (CLASSIC) engine actually does — audit

`M2DXCore.swift`, "M2DX-Core mk2 — LostFrequencyModulator", 727 lines. It is a **Digitone-class 4-operator engine**, not
a DX7 clone. [DOC: read the code]

| Area | What it is |
|---|---|
| Operators | 4: **C** (carrier), **A**, **B1**, **B2**; sine by a 4096-entry table with Float linear interpolation, phase in Double cycles. |
| Frequencies | C × ratioC (1), A × ratioA (× matrix/haunt), B1/B2 × pair ratio; `DTUN` spreads A/B1/B2 by +6 / −14 / +22 ¢ at full; `OFFSET` adds a fixed ±8 Hz to the B pair (constant beat rate). No fixed-frequency operators. Ratios: one 25-value table for A, a 20-entry coupled pair table for B1:B2 (Digitone style). |
| Index | per-route index in **cycles**; `levA·envA·depthMul·keyScale·1.3` (1.3 cycles = 8.2 rad max, cap 2.2 cycles = 13.8 rad); TONE is one macro knob, `levA = TONE^1.6`, `levB = 0.6·levA·M LVL`. |
| Algorithms | 8 (CHAIN, PAIRS, FORK, DUAL, ORGAN, CROSS, TRI, ADD4), two output taps X/Y crossfaded by MIX, B2 never modulated. |
| Feedback | one op per algorithm, average of the last two outputs (as the DX7), 0.3 cycles at FDBK 100 % × 0.92 (β ≤ 1.73 rad); GROWL adds up to 0.22 cycles + tanh + noise. |
| Envelopes | Amplitude: linear attack, exp decay (`e^{−3x}`, normalised to land on its endpoint), exp release (`e^{−4.2x}`). Modulators: **one** linear-attack / exp-decay-to-`end` envelope for A *and* B (the panel copies A to B). **No modulator release** — the M REL knob exists but is not connected. |
| Velocity | multiplies amplitude (8 ms glide) and is a matrix source (VEL). Nothing else. |
| Key scaling | optional K.TRK (index × (C4/f)^(0.55·k)). Default off. |
| Aliasing | only `m2dxAliasGuard`: an operator's *own frequency* fades out approaching Nyquist. No oversampling, no bandwidth management. |
| Smoothing | ~35 parameters smoothed **per sample** (20 ms), a `FMRuntimeConfig` (array-carrying struct) rebuilt **per sample and voice**. |
| Polyphony | 16 voices/track, quietest-voice steal, 5 ms fade-in on every note-on, 1/√(active voices) output normalisation (smoothed). |
| Output | per-voice Chamberlin SVF (optional), `m2dxSoftClip`, stereo spread. |
| Numerics | Double phase, Float ops; 44.1 → 192 kHz: pitch exact, amplitude identical [MEASURED]. |
| Persistence | `FMTrackParams` (Codable, all mk2/mk3 extras optional so old saves decode). |

### What is genuinely good — kept

- **The index maths is exact.** [MEASURED] Against Bessel theory (§4): fitted modulation index equals `2π·lev·1.3` rad to
  0.1 %, every sideband of every case within **0.08 dB**, integer and non-integer ratios, reflected sidebands included.
  Sine operators: THD+N −140 dB, tuning 0.0000 ¢ from 33 Hz to 4 kHz. The table-interpolated sine is *better* than the
  DX7's 14-bit log-sine; there is nothing to fix.
- **The front panel vocabulary** (TONE · RATIO · ALGO · COLOR · FDBK · MIX · DTUN · HAUNT, two envelopes, OFFSET, matrix)
  is already the small musical vocabulary the brief asks for.
- Digitone-style X/Y taps, HARM waveshaping, constant-Hz OFFSET, the ghost/haunt and matrix extras: distinctive and kept
  in PRISM unchanged (same maths, evaluated at control rate).

### What was preventing it from sounding exceptional

1. **Punch.** [MEASURED] A patch with a 0.5 ms attack needs **5.3 ms to reach half level and ~20 ms to reach 91 %**
   (`fm-lab env`): the 5 ms note-on fade-in and the 8 ms level glide from zero (which starts every note at 0 and
   approaches the level exponentially) round every transient. EP 10→90 % rise 28 ms, bell 16 ms.
2. **Velocity is volume only.** [MEASURED] Spectral centroid of the EP patch at velocity 0.1 … 1.0 is **484 Hz at every
   velocity**; energy above 2 kHz identical. Only level moves (−28 → −8 dB).
3. **One envelope for both modulator stacks, no release.** The panel's "M REL" does nothing. A bell or EP cannot darken in
   its release; upper and lower partials cannot decay on their own clocks.
4. **Fold-back.** [MEASURED, leak-free metric §9] Energy that is not a true partial: PAIRS ratio 3, 4.1 rad: −59 dB at C6,
   −24 dB at G6, −7 dB at C#7; CHAIN 2/3/1 at index 0.4: −34 dB at C4, −11 dB at E5. Feedback above ~60 % folds back
   from ~500 Hz. (Nothing in the engine reduces the index as sidebands approach Nyquist.)
5. **`m2dxSoftClip` is discontinuous**: for |x| > 0.9 it returns `tanh(0.88x)` ≈ 0.66 where the input was 0.9 — a jump
   at the knee, audible as a click-like edge when loud voices cross it. [DSP: by inspection/arithmetic]
6. **Real-time hygiene/CPU.** ~200 ns per voice-sample at low voice counts (fixed per-sample smoothing overhead);
   `FMRuntimeConfig()` default-constructs a `[Float]` per sample per voice (heap allocation on the render thread),
   and array literals in the matrix loop. [DOC: code read; allocation count by inspection] CLASSIC keeps this
   exactly as it is (invariant 7); PRISM does not have it.
7. Loudness: chord normalisation counts released voices until they are freed, so a chord pumps up as it dies away.

---

## 3. FM mathematics used

**[DOC]** `y = sin(ω_c t + I sin ω_m t) = Σ_n J_n(I) sin((ω_c + nω_m)t)`. In phase-modulation form used by both voices
the index is the peak phase deviation `β` (rad). Amplitude of partial n: `|J_n(β)|`, with negative frequencies reflecting.
The spectrum is centred on the carrier, with ≈ β+1 significant sidebands each side (Carson). Integer ratio → harmonic
series of the common fundamental; non-integer → inharmonic. Cascades multiply the modulator's spectral width. Self
feedback `y = sin(θ + β y)` has harmonics `2J_n(nβ)/(nβ)`: exponentially decaying for β < 1, power-law (saw-like) from
β ≈ 1, and (discretely delayed) chaotic above ≈ 2.

**[DSP]** *rms-frequency rule for bandwidth* (used by PRISM's spectral management, §8): for an operator phase-modulated by
signals with rms frequencies f_i at indices β_i, `f_rms² = f_c² + ½ Σ β_i² f_rms,i²` (exact for one sinusoidal modulator:
`sqrt(f_c² + β² f_m²/2)`); the top significant partial is ≈ k·f_rms with k ≈ 2.2 for a single pair and growing with the
number of modulation stages above the operator.

---

## 4. Theory as a unit test — Bessel, measured [MEASURED]

`fm-lab math` renders PAIRS (A → C), 440 Hz carrier, constant envelopes, eleven ratio/index combinations (1, 2, 3, ½,
3/2, 5/2, 7/2, √2; index 0.8 … 6.1 rad), and fits `(β, scale)` to the measured partial amplitudes against `|Σ J|` (with
reflected sidebands added in phase).

| | CLASSIC | PRISM |
|---|---|---|
| fitted β / predicted `2π·lev·1.3` | within 0.10 % (all) | within 0.10 % |
| worst sideband amplitude error (sidebands > −34 dB of carrier) | **0.08 dB** | **0.08 dB** |
| carrier scale | 0.5400 (= 0.5 × 1.08) | 0.4300 (= 0.5 × 0.86, −2 dB trim) |

So: the modulation-index knob means exactly what the maths says (β = 2π · 1.3 · TONE-stack level); frequency ratios
(including the irrational ones) are exact; amplitudes are exact. The initial test showed an apparent 12 dB mismatch for ratios 2
and ½ — that turned out to be the **harness**: the engine's parameter smoothers glide ratioA from 1 to 2 over 20 ms
while the operator phase accumulates, leaving a start-phase offset that commensurate ratios are sensitive to. With a 300 ms
pre-roll the error vanishes. (A patch that *moves* RATIO mid-note therefore changes a commensurate spectrum's phase
relation — normal FM behaviour, not an engine error.) Regression tests: `FMPrismTests.testSidebandsFollowBessel`.

**Feedback vs theory** (`fm-lab env`, 65 Hz so the 1.5-sample delay is negligible): harmonics H1…H6 match
`2J_n(nβ)/(nβ)` to 0.0–0.5 dB up to β ≈ 1.2 rad on both voices; above β ≈ 1.4 they diverge (delay + saw-like
aliasing) — the expected regime change. `FMPrismTests.testFeedbackHarmonicsFollowTheory`.

Pure operators: THD+N −140.2 dB, DC < 3e-6, tuning error 0.0000 ¢ at 33–4186 Hz; sample rates 44.1/48/88.2/96/192 kHz all exact.

---

## 5. Historical FM hardware — what it teaches

**[DOC] DX7 (1983)** 6 operators, 32 algorithms, one feedback loop per algorithm; 1024-entry quarter-wave log-sine ROM,
14-bit; log-domain envelope and level scaling (add logs, exp ROM); 12-bit envelope; ~49 kHz sample rate; 12-bit
pseudo-float DAC; ~16 kHz output filter. The hardware sine is coarse next to a double-precision table; the quantisation
(14-bit log) and the 12-bit-mantissa DAC add a noise floor around −75…−90 dB and some distortion that *is* part of the
instrument's identity, but **[DESIGN]: none of it is worth copying** (see §10).

**[DOC] What the DX7 gets right and we keep the idea of:**
- *Operator level = log-scaled, envelopes exponential* — amplitude decays linear in dB. CLASSIC's amp and index
  envelopes are already exponential; PRISM keeps them.
- *Attack is not linear*: a jump then a saturating rise ⇒ an immediate, "crisp" onset. PRISM's answer is a true 0.5 ms
  attack plus the STRIKE burst; we do not copy the DX7's attack curve because its rate table is tied to 4-stage rate/level
  editing we do not expose.
- *Keyboard level scaling*: higher notes get lower modulator output so they do not shriek. PRISM gets this from the
  bandwidth estimate automatically (§8) and keeps K.TRK as the musician's override.
- *Velocity sensitivity per operator*: velocity on modulators ⇒ brightness. PRISM: TOUCH (§7).

**[DOC] DX7II / TX81Z / TX-series / SY-TG / later**: DX7II added more precise scaling, EG/level resolution and
detailed velocity curves; the TX81Z (OPZ) is 4-op, 8 waveforms, fixed-frequency, **more fast envelopes** for percussive
FM; later SY77 / FM-X added sampled/complex waveforms and filters. [DOC, summary-level — I did not read their service
manuals.] Two lessons used: (a) **4 operators are enough** for the classic repertoire (the OPZ did e-piano, bass, bell,
brass on 4) — PRISM keeps 4; (b) per-operator waveform and fixed-frequency are the TX81Z's extensions — see §10.

**Uncertain/disputed [DOC]:** the exact DX7 feedback shift (see source 5); whether a hardware bit of "DAC zipper"
contributes to character (Shirriff: "probably"); exact DX7II envelope resolution. None is load-bearing for the design.

---

## 6. Envelopes — FM envelopes *are* the synthesis

[DOC] Chowning's examples and every DX patch: the index envelope is the timbre. A bell is a high index that decays
fast (upper partials vanish first) over a long amplitude decay; an electric piano is a fast-decaying index over an
exponential amplitude decay (the "tine" thump then a mellow tone); brass is an index that rises with the amplitude.

**[MEASURED] CLASSIC (`env.txt`, `env_*.csv`, `plots/env_*`)** — EP: centroid 576 Hz at 30 ms → 267 Hz at 300 ms
(works); but onset rise 28 ms (punch), no spectral change during release (centroid stays 263 Hz while the level falls 25 dB: the
index `end` level is held), and upper/lower stacks identical.

**PRISM [DSP/DESIGN]:**
- amplitude envelope: same shapes as CLASSIC, **attack floor 0.5 ms**; decay `e^{−3x}` normalised, release `e^{−4.2x}`
  (kept: they are already dB-linear, matching the DX7's exponential decay).
- **index envelope**: linear attack, exp decay to `end`, plus a **real release** (`M REL`, 30 ms … 2.5 s) — the spectrum
  can darken while the note rings out, or keep its brightness (M REL long, M SUS high).
- **B stack decays 0.7× as long as the A stack** (`bDec = 0.7·aDec`, [DESIGN, ears decide]): the high, inharmonic
  partials let go before the body, the way a struck tine or bell does.
- **STRIKE** — an extra index burst at the onset: `×(1 + 1.6·strike·(0.35 + 0.65·vel)·e^{−t/18 ms})`. A fast "hit" of
  brightness independent of the slow modulator decay: mallets, tines, plucks, slaps. Velocity-weighted.
- Envelopes are evaluated at control rate (every 32 samples = 0.67 ms) and linearly ramped: no zipper, and far less
  work than CLASSIC's per-sample evaluation of every smoother.

**[MEASURED] PRISM:** EP rise 28 → 12 ms (its body is meant to swell from a soft first transient), bell **16 → 1 ms**, a 0.5 ms
attack reaches 50 % in **0.35 ms** and full level within 2 ms (CLASSIC 5.3 ms / 20 ms); bell centroid at 30 ms **5146 Hz**
(3743 CLASSIC) relaxing to 2479 Hz at 300 ms and 875 Hz at 900 ms, **546 Hz** deep into the release (647 CLASSIC).
Regression: `FMPrismTests.testPrismAttackIsImmediate`.

We did **not** build Yamaha 4-stage rate/level envelopes per operator: the two envelopes (amp, mod) × (A decay, B decay
ratio, STRIKE burst, release) already give the independent spectral motion a DX patch needs for EP, bell, bass, brass and metallic
percussion in the listening tests; 4-stage × 4 operators would double the panel for marginal gain [DESIGN].

---

## 7. Velocity and playability

**[MEASURED] CLASSIC:** centroid constant at 484 Hz for every velocity; >2 kHz energy −88.6 dB at every velocity.
**PRISM (TOUCH 60, STRIKE 55):** centroid **334 → 538 Hz** (vel 0.1 → 1.0), >2 kHz energy **−113 → −70 dB** (43 dB);
level −29 → −8.7 dB. `plots/velocity_brightness.svg`.

**[DESIGN] law:** `index × max(0.15, 1 + TOUCH·1.4·(vel − 0.6))` (vel 1: ×1.56, vel 0.3: ×0.58 at TOUCH 1), applied to both
stacks; the STRIKE burst is velocity-weighted; amplitude stays linear in velocity (so sequencer velocities keep their
loudness meaning). TOUCH 0 restores a volume-only response (`testVelocityChangesBrightness`). Soft notes become rounder and
closer to sine, hard notes bite: two gestures, not two volumes.

---

## 8. Aliasing and spectral bandwidth management

### What we measure (and why the metric is leak-free)

FM makes broadband spectra: a cascade or feedback can put partials far above 24 kHz, which fold back as inharmonic
partials that sound like fizz. A naive FFT "inharmonic energy" metric is unusable for dense spectra (window leakage of
the harmonics fills the floor at −40…−50 dB). So `fm-lab alias` renders **exactly 512-periodic notes** (f₀ = 93.75·p Hz,
p odd, exactly p cycles per 512 samples at 48 kHz) and uses a **rectangular 32768-point FFT**: true partials (all test
patches use integer ratios) land on bins that are multiples of 64p; fold-back (at 48000·m ± n·f₀) lands elsewhere; there is **no
window leakage at all** (floor −140 dB). `fold` = energy off the partial grid vs total (20 Hz – 20 kHz); `bright` =
spectral centroid / centroid of the ideal 192 kHz CLASSIC rendering of the same patch.

### Results [MEASURED] (`results/alias.txt`, `plots/fold_*`, `brightness_vs_pitch.svg`)

| case (48 kHz) | CLASSIC fold | PRISM fold | PRISM brightness kept |
|---|---|---|---|
| PAIRS r3, 4.1 rad, C6 (1031 Hz) | −58.7 dB | **−141 dB** | 100 % |
| … G6 (1594 Hz) | −23.9 dB | **−134 dB** | 95 % |
| … C#7 (2156 Hz) | −7.4 dB | **−125 dB** | 91 % |
| … F#7 (2906 Hz) | −2.3 dB | **−110 dB** | 114 % |
| PAIRS r2, index 1.0, C6 | −55.4 dB | **−138 dB** | 100 % |
| CHAIN 2/3/1, index 0.4, C4 | −34.3 dB | **−129 dB** | 100 % |
| CHAIN, index 0.4, E5 | −11.0 dB | −61.6 dB | 80 % |
| CHAIN, index 0.6, C4 | −11.0 dB | −66.2 dB | 95 % |
| feedback 0.7, C6 | −77 dB | −107 dB | 123 % |
| TRI 8/12/16, index 0.3, C6 | −4.4 dB | −43 dB | 93 % |

So: ordinary FM, including bright bells and EP tines across the whole keyboard, is **alias-free (≤ −110 dB)**. Deep
cascades and extreme ratios on high notes are reduced to −45…−66 dB and brightness is traded, not sterilised: the loudest
explosive patches (three parallel modulators at ratios 8/12/16) cannot keep their full spectrum without an unreasonable
oversampling factor, and PRISM gives up brightness (59–93 %) rather than alias. Feedback above FDBK ≈ 85 % is
**chaotic, not aliasing** (β ≥ 2.1 rad, §9) and is left wild on purpose.

### Strategy [DSP/DESIGN]

1. **Estimate** the top partial of every audible operator every 32 samples with the rms-frequency rule (§3), using a
   stage-depth-dependent margin (depth 1: 3.0, depth 2: 3.75, depth ≥ 3: 4.5) and, for feedback operators, an edge of
   `f(1 + 12β)`. Constants were tuned on 90 random patches (`fm-lab tune`, `results/tune.txt`) to put the median
   fold-back at −141 dB, the 90th percentile at −59 dB, with median brightness 100 %.
2. **Oversample only when needed.** At note start (using the index the note can reach: attack peak × velocity × STRIKE
   burst) a note whose top partial would exceed 0.15·fs (7.2 kHz) runs its operators at **2×** with the SR-1/ANALOG
   half-band IIR decimator (−99 dB stopband). The decision is per note, never changes mid-note (no click, no timbre jump),
   and the decimator's latency is identical for every voice. A 2× note runs at 96 kHz: partials up to 38 kHz (the 0.8·fs
   budget) are represented, everything between 24 and 48 kHz is removed by the decimator, and only components above
   ≈ 72 kHz could fold into the audio band — two octaves of margin over the estimate.
3. **Ease the index** with one common factor (6-step bisection per control block, one-pole smoothed: fast down, slow up)
   when the estimate still exceeds the budget (1×: 0.40·fs = 19 kHz, 2×: 0.8·fs). It is key-scaling that follows the
   spectrum rather than the pitch.
4. The operators' own frequency guard (`m2dxAliasGuard`) is kept, evaluated at the rate they really run at.

Result: 2× is used by **few notes in ordinary playing** (EP, bell, bass patches at normal pitches stay at 1×) and
always by the extreme ones, so the CPU cost falls where the aliasing would have been (§13).

Considered and rejected: fixed 2× for every voice (doubles the cost of every simple sine tone); a fixed lowpass
(darkens everything, cannot fix fold-back that already happened); a post-hoc alias detector (cannot distinguish an
alias from an inharmonic partial); raising the sample rate of the whole engine.

---

## 9. Feedback

**[DOC]** DX7: one loop per algorithm, the average of the last two operator outputs added to its own phase; beyond
β ≈ 1 the spectrum flattens toward a saw, then a noise-like region.

**[MEASURED] regimes of single-operator feedback** (`fm-lab dbgfb` style scan, forced 2× to remove aliasing; fold =
non-periodic energy): **β < 1.0 rad — harmonic enrichment** (partials decay exponentially, −140 dB of fold-back);
**1.0 … 2.0 rad — saw-like** (power-law spectrum; fold-back only from aliasing; −142 dB at 2×, −64 dB at 1 kHz at 1×); at
**β ≈ 2.1 rad the period-locked solution breaks down and the output becomes chaotic** (fold −18 → −8 dB, a noise floor
that *rises* with β). This structure — enrichment → saw → noise — is exactly "moves progressively from harmonic
enrichment toward wildness", and it sets the knob law.

**PRISM law [DESIGN]:** `β = 2.6 · FDBK^1.15` rad (β=0.18 at 10 %, 0.91 at 40 %, 1.17 at 50 %, 2.0 at 80 %, chaos from
≈ 85 %, 2.6 at 100 %). The saw arrives around FDBK 45 % (the Digitone manual's "about 35 of 127" is in the same
neighbourhood). **GROWL** extends the range (+1.6 rad at 100 %, tanh drive, grit noise) past the curve's end.
CLASSIC's knob tops out at β = 1.73 (saw-like, never noisy); its GROWL is the only way there.

**Sample-rate dependence [MEASURED/DSP]:** the feedback recursion's delay is a *time*. CLASSIC uses 1.5 samples, i.e. 31 µs at
48 kHz, 7.8 µs at 192 kHz — the spectrum changes with sample rate (verified: at 192 kHz the same patch differs at high
β). PRISM takes the two history taps at `y[n−m]`, `y[n−2m]` with `m = operator-rate/48 kHz` (1, 2 at 2×, up to 4), so the
feedback is identical at 1× and 2× and is 1.5 samples @ 48 kHz at any host rate (`prismFeedbackBeta`, `fbh` ring).

---

## 10. Oscillators: are ideal sines the right target?

**[MEASURED]** Our sine (4096-entry table, linear interpolation in Float, Double phase): THD+N −140 dB; amplitude exact.
**[DOC]** DX7 sine: 14-bit log-sine, 12-bit envelope, ~15-bit DAC ⇒ quantisation noise ≈ −75…−90 dB and a harmonic
distortion signature; TX81Z offers 8 waveforms (sine, half, abs, quarter-abs, and "sample-and-hold"-like pulses);
Digitone offers HARM (bipolar waveform morph of C/A/B1).

**Quantisation (sine table, phase, envelope steps, DAC, frequency, level): is it musical?** [DESIGN, argued not
measured against a DX7 — I had no reference recordings]: the audible signature of a DX7 is dominated by its **algorithms,
envelope exponentials, non-fixed-gain level scaling and ~16 kHz filter + TDM sample-and-hold droop**, not by sine-table
resolution. Reproducing 14-bit log-sine noise would add a −75 dB hiss-and-distortion floor to *every* patch including
the glassy ones, for no perceptual benefit (FM patches are already harmonically rich far above that). **Nothing of the
hardware's quantisation is emulated.** The "vintage digital dirt" options (bit truncation, phase quantisation, DAC
droop) are rejected as sterile nostalgia; if Christopher ever wants a dirty FM, the existing FX bit-crusher is the right tool.

**Alternate operator waveforms:** not added. The engine already has COLOR (bipolar HARM: `sin(φ + k sin 2φ)` on the
carriers or the modulators), which gives the harmonic variants that matter (asymmetry, 2nd-harmonic colour) without a
second waveform table, and all Bessel predictions stay valid for the sine core. TX81Z-style fixed-frequency is
covered musically by OFFSET (constant-Hz beating of the B pair).

---

## 11. Algorithms and routing

The 8 algorithms (two output taps, B2 unmodulated on top of every stack) are a musically complete subset: serial stacks (CHAIN), two
independent pairs (PAIRS, e-piano + tine), branched modulators (FORK), multiple modulators into one carrier (DUAL, TRI),
feedback placement (B2 or B1), additive (ORGAN, ADD4). [DESIGN] **No algorithms are added**: DX7's 32 add combinations,
not new behaviours; the brief says stay immediate. The bandwidth estimator reads the real routing masks, so every
algorithm is managed correctly. Open question for ears: a true "two carriers each with its own 2-stack" (the DX7's
algorithm 5-ish) is PAIRS with B1/B2 and is already covered.

---

## 12. PRISM architecture — the chosen design

```
note-on (velocity) ─ per-voice state (phases, feedback history, envelopes by elapsed time)
every 32 samples (control rate):
   amp/A/B envelopes (+ release, + STRIKE burst, + velocity TOUCH) → per-route index (radians/2π)
   matrix/haunt (same as CLASSIC) → ratio/depth/feedback/harm
   top-partial estimate (rms-frequency rule, routing-aware) → 2× decision (note start) → index taper
   linear ramps of index, feedback, gain, tap guards across the block
per sample (1× or 2×):
   ops D→C in algorithm order (only operators that are audible or feed one)   sine = table + lerp
   feedback from a history ring (taps m, 2m)   X/Y taps, MIX → (2× → half-band decimate) → TPT SVF (optional)
   × gain × fade-in (0.4 ms; 3 ms if the slot was stolen) → C¹ soft clip → stereo spread
per block: loudness normalisation 1/max(1, sqrt(Σ level²·env²)) smoothed 40 ms; 0.86 gain (−2 dB vs CLASSIC)
```

- 4 operators, 8 algorithms, X/Y mix, HARM, DTUN, OFFSET, haunt, 4×4 matrix, filter: **identical meaning to CLASSIC**.
- **New controls: VOICE, STRIKE, TOUCH** (three knobs on pages that already existed, slots that were blank):
  FILT slot 4 (VOICE), MOD slots 7–8 (STRIKE, TOUCH). M REL now works on PRISM. No other UI changed
  (the desktop FM card got the two knobs; `linux/ui/EngineFM.qml`).
- Numerics: Double phases, Float signal, guarded `psin` (non-finite/absurd phases return 0; per-sample finite check
  resets the voice), NaN-flushing filter; no allocation, locks or syscalls on the render thread (scratch buffers and the voice array
  are allocated once; envelope maths is analytic).

### Identity [DESIGN]
"Crystalline when it wants to be, metallic, deep, violent, delicate": the engine leaves the spectrum free up to where
aliasing would start, tells the truth about the maths, hits hard at the attack (STRIKE), lets the spectrum follow the hand (TOUCH), moves the
spectrum on its own clock (index envelope with release, B sooner than A), and lets feedback run from sine through saw to
noise. There is no saturation, no vintage filter, no "warmth".

---

## 13. CPU [MEASURED] (`results/bench.txt`, 256-frame blocks, 48 kHz, budget 5.333 ms, this machine, one core)

| patch | voices | CLASSIC avg µs (% budget) | PRISM avg µs (% budget) |
|---|---|---|---|
| sine | 16 | 313 (5.9 %) | 140 (2.6 %) |
| EP (PAIRS) | 16 | 321 (6.0 %) | 185 (3.5 %) |
| CHAIN + feedback 92 %, matrix, filter, haunt, growl, strike | 16 | 598 (11.2 %) | 791 (14.8 %, all voices at 2×) |
| same, 16 voices re-triggered every 0.2 s (steal storm) | 16 | avg 603, **worst block 1.006 ms** | avg 868, **worst block 1.037 ms** |

Worst block in any realistic case ≈ 1.1 ms = 21 % of the 5.33 ms budget. Typical patches cost 40–60 % of CLASSIC; only
the heaviest (every voice at 2× with filter, matrix, growl) costs more (+32 %). Per-sample overhead that dominated CLASSIC
(35 smoothers + config rebuild, per voice) is gone. No allocation on the render thread. The other tracks (SR-1 downstream, SUB,
etc.) are unchanged; FM is one track's engine.

---

## 14. The Digitone lineage — kept on purpose

Christopher likes the Digitone. The existing engine already shares its architecture (C/A/B1/B2, eight algorithms with X/Y
outputs, HARM, coupled B ratios, separate A/B envelopes, feedback on one operator). PRISM **keeps every one of those
and their panel names**; this pass improves how they *behave* (punch, velocity, release, bandwidth, feedback progression),
not what they are. Specific Digitone-flavoured decisions:
- HARM/COLOR bipolar morph kept as is; ratio tables kept (Digitone-like quarter steps plus musical intermediates).
- Separate A/B envelopes: PRISM gives B its own decay (0.7× A) and a real mod release; a fully independent B envelope
  on the panel is a candidate next step (an ears question, §17).
- Feedback law: saw at ≈ 45 % (Digitone: "around 35" on a 0–127 scale ≈ 28 %), then chaos — documented in §9.
Nothing here copies Elektron's (undisclosed) DSP; this is a manual-level correspondence only. [DOC]

---

## 15. Compatibility [DESIGN]

- `FMTrackParams.voice` is optional. **Anything saved before PRISM has no `voice` key → decodes to nil → CLASSIC,
  bit-identical.** Tested: the CLASSIC engine's raw sample bits hash equal to the pre-PRISM file with the PRISM additions
  stripped (`FMPrismTests.testClassicIsBitIdentical`, `fm-lab classichash`); a real project file with its `voice`
  keys deleted reloads as CLASSIC (`linux/tests/fm.c`).
- **New FM tracks start on PRISM** (`FMTrackParams()` default `voice: 100`, STRIKE 40, TOUCH 60). Switching VOICE on a
  track changes the sound (feedback law, envelopes), as SUB's VOICE does; the knob values are kept.
- Voice model switches are clean: CLASSIC voices are cut when PRISM takes over and vice versa; the voice pool announces
  the model before it drains note-ons so a note in the switch block goes to the right voice.
- iOS: `FMPrism.swift`/`AppState.swift` are Foundation-only / shared; **not compiled on iOS in this session** (Linux build
  and tests only), same caveat as SUB ANALOG.

---

## 16. Validation summary [MEASURED]

| check | result |
|---|---|
| CLASSIC bit-identical | hash 910063aaa797a904 / 2d55afcdb6f082f6 equal to pre-PRISM source |
| Bessel sidebands (both voices) | 0.08 dB worst error, β within 0.1 % |
| sine purity / tuning | THD+N −140 dB / 0.0000 ¢ |
| sample rates 44.1 … 192 kHz | tuning and level exact |
| silence, release to exact 0 | max |x| = 0 |
| 240 random patches (160 extreme), 6 notes each | 0 non-finite samples (both voices) |
| parameter slam every 5.3 ms | 0 non-finite |
| voice stealing (40 held notes / 1 s into 16 voices) | 0 non-finite, largest step 0.21 |
| voice-model switch mid-note | finite, both models sound (`testModelSwitchMidNote`) |
| attack | 0.35 ms to 50 % (CLASSIC 5.3 ms) |
| velocity | centroid 334 → 538 Hz; >2 kHz energy 43 dB (CLASSIC: none) |
| fold-back | ≤ −110 dB on ordinary FM, −45…−66 dB worst deep cascades |

---

## 17. Not done, and open questions for Christopher's ears

**Deliberately omitted:** 6-operator DX7 routing; Yamaha 4-stage rate/level envelopes per operator; fixed-frequency
operators; extra waveforms; vintage quantisation/DAC/filter emulation; an independent B-envelope panel; per-note
detune drift (SUB-style voice card) — FM's precise tuning is part of its sound.

**Questions for the ears:**
1. **PUNCH:** is STRIKE 40 / attack 0.5 ms the right hit? (listening 05 mallet, 06 woody, 12 metallic)
2. **TOUCH 60** default: does a soft EP note feel like a soft note? Too dramatic? (16 velocity-ladder)
3. **B stack 0.7× decay**: bells/EP — do the highs vanish naturally? (03 bell, 02 EP)
4. **Bandwidth management:** are the brightness trade-offs at the extremes (deep cascades on high notes) acceptable, or should
   2× go to 4× for those? (14 inharmonic texture, 12 metallic)
5. **Feedback curve:** saw at ~45 %, chaos from 85 % — should chaos start later/earlier? Does GROWL still earn its place?
   (17 feedback sweep, 13 aggressive)
6. **Loudness:** PRISM gain is −2 dB vs CLASSIC (≈ 0.7 LU louder after that at equal panel); fine?
7. **Ratios:** the 25-value RATIO table has only a handful of inharmonic ratios (3.5, 4.5, 5.5, 1.33, 1.67, 2.67, 3.33) plus
   the pair table and DTUN/OFFSET. Is that enough "struck metal"? (A curated "harmonic → inharmonic" PRISM ratio family would be the
   first addition.)
