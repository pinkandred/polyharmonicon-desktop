# DISTORTION family — research, measurements, decisions (2026-10-01)

TAPE SAT · DISTORTION · FUZZ · BIT CRUSH. Four mechanisms, not four flavours of one waveshaper. Everything below was decided by reading,
then measuring candidates in `linux/distortion_lab/` (numbers in `distortion_lab/results/`), then re-measuring the shipping code.

Labels used throughout:
**DOCUMENTED** — stated by a source that was actually read (see §1). **MEASURED** — a number from this lab. **DSP APPROXIMATION** — a standard
technique used knowingly as an approximation of a physical thing. **POLYHARMONICON DESIGN CHOICE** — decided here, for playing reasons.
**UNVERIFIED / FOLKLORE** — commonly repeated, not checked; nothing in the code depends on it.

## 1. Sources — what was actually read

| Source | How it was used | Status |
|---|---|---|
| ElectroSmash, *Fuzz Face* analysis (fetched and read) | two-transistor feedback pair; bias point decides which half-wave clips or cuts off; low input impedance makes it volume-knob/pickup sensitive | read |
| geofex.com, *Fuzz Face technology* (fetched and read) | bias vs symmetry; "cleanup" as the guitar volume comes down; germanium leakage / temperature sensitivity | read |
| Coda Effects, *Fuzz Face circuit analysis* (fetched and read) | which transistor half cuts off at which bias; starved-battery behaviour | read |
| ElectroSmash, *Tube Screamer* analysis (fetched and read) | op-amp stage with diodes in the feedback path; pre-clip high-pass (≈720 Hz corner at full gain) and post-clip tone filter: the bass is *not* clipped | read |
| ElectroSmash, *Big Muff Pi* analysis (fetched and read) | two cascaded clipping stages, tone stack after the clipping; sustain from cascading | read |
| Parker, Zavalishin, Bilbao, *Reducing the aliasing of nonlinear waveshaping using continuous-time convolution*, DAFx-16 (PDF fetched and read) | first-order antiderivative antialiasing (ADAA1) formula and its limits | read |
| Chowdhury, *Real-time physical modelling for analog tape machines*, DAFx-19 (PDF fetched and read) | hysteresis is the source of tape's level-dependent, bias-dependent behaviour; bias sets the dead-zone / linearity trade | read |
| Yeh's publication page, Stanford CCRMA (fetched: **index only**) | pointer to the thesis and papers. **The thesis / the DAFx-07 paper (Yeh, Abel, Smith) were NOT read this pass.** | index only |
| Search results for Yeh's thesis and for Fuzz Face analyses | snippets only | **snippets** |
| `linux/TAPE_DSP_RESEARCH.md` + `SR1Tape.swift` (this repository) | the SR-1 tape machine: emphasis → curve → inverse emphasis, speed-dependent saturation, head/gap response; used as the explicit comparison for TAPE SAT | read (local) |
| Quantisation and dither theory (6.02 N + 1.76 dB; TPDF dither linearises the quantiser) | **no source fetched.** Standard textbook result, used as the *test oracle* and then checked: lab SNR is within 0.6 dB of theory at every bit depth (`results/crush.txt` §1) | from knowledge; MEASURED |

"Filter → memoryless nonlinearity → filter" as the right model for pedal clippers is the Yeh/Abel/Smith framing. It is stated here as background, **UNVERIFIED
against the paper**; what the code depends on is what the ElectroSmash analyses show (pre-clip high-pass, clipper, post-clip tone) and what the lab measured.

## 2. Audit of the first processors (kept as the "v1" modes)

`distortion_lab/results/audit_legacy.txt`. The old SOFT CLIP / TAPE SAT / WAVESHAPER / FUZZ (`PHShaper`, 2× half-band, 39-sample dry delay) and the four bit
crushers were measured through the real `TrackFXProcessor`. MEASURED findings that shaped the new design:

* **All four shapers are tanh-shaped with a different pre-gain.** SOFT CLIP: pure odd harmonics (odd/even > 110 dB), THD 10.9 % at −12 dBFS. TAPE SAT v1 is biased tanh: strong H2 (−21 dB) at *every* level, THD 0.15 % even at −50 dBFS — it is *not* linear at low level, which real tape is. It has no emphasis, so bass and treble compress equally (−2.7 dB at 60 Hz, 1 kHz, 5 kHz, 10 kHz).
* **Gain staging was a free-for-all.** +10…+31 dB small-signal gain; SOFT CLIP/TAPE v1 get ~5 LU *louder* from DRIVE 0 → 50, FUZZ v1 gets 4 LU quieter. DRIVE was a volume control with distortion attached.
* **Aliasing.** FUZZ v1 −24.8 / −19.8 / −15.0 dB at 5 / 8 / 12 kHz (hard clip + 2× is not enough); WAVESHAPER −46 / −38 / −36 dB.
* **Bit crusher.** BIT-ONLY at the lowest setting: 3 distinct output levels, and the *peak goes up* (0.4 → 0.5) — a mid-tread rounding quantiser without dither; DC and anything below half a step collapse to exactly 0. SAMPLE-ONLY: the hold counter is an integer count of samples (`phase += 1; if phase >= hold`), so the rate only moves in jumps of whole samples and the hold runs are 3/92 samples wide at one setting (jittery clock). Both channels share one hold counter (coherent, fine). The pre-saturator (tanh ×1.4) in front of the quantiser means BITS 100 does not return the input (0.999× only at −40 dB; it is a soft clip at full level).
* **Robustness.** SOFT CLIP / TAPE SAT v1 / WAVESHAPER pass NaN through and *latch* it: 5900 of 6000 samples non-finite after one NaN in. SOFT CLIP and WAVESHAPER emit denormals for denormal input.
* **MIX.** Exact dry at MIX 0 for all (residual 0 at lag 39 / 0). No problem there.
* **CPU.** Shapers ~100 µs per 256-frame stereo block (1.9 % of the 5.33 ms budget); crusher 2–5 µs.

Decision (POLYHARMONICON DESIGN CHOICE): the old modes stay, bit-identical, as "… v1" (`distortion_lab/legacy_check.sh` compares the cut-out code with `git show HEAD:FXChain.swift` byte for byte). The four new modes are separate engines.

## 3. Shared infrastructure

**Oversampling** (MEASURED, `results/exp1_alias.txt`, `exp5_oversampling.txt`). Alias level = inharmonic energy ≤ 20 kHz re total, 0.5-amplitude sine.

| Strategy | tanh @ 12 kHz, gain 8× | hard clip @ 5 kHz, gain 8× | CPU |
|---|---|---|---|
| 1× | −10.8 dB | −21.1 | 1× |
| 2× half-band | −24.9 | −34.9 | 2.4× |
| 4× | −51.6 | −51.0 | 4.5× |
| ADAA1, no oversampling | −24.8 | −33.0 | ~1.3× |
| ADAA1 inside 2× | −45.1 | −55.2 | 2.6× |

ADAA1 is **not enough alone** at the drives these effects reach (it removes the first-order foldover but not the broadband hard-clip spectrum) and **expensive in complexity for the asymmetric / folding / stateful stages** (every antiderivative must be closed-form and the ill-conditioned `x[n] ≈ x[n−1]` branch handled). Plain oversampling is simple, handles everything including the dynamic stages, and costs what the table says. **Chosen strategy:** polyphase half-band oversampling, TAPE SAT 4×, DISTORTION 8×, FUZZ 8×, BIT CRUSH none (aliasing is its mechanism). Shipping alias levels (control 75, −12 dBFS, `results/family.txt` §3): TAPE SAT −96 / −90 / −86 / −71 / −56 dB at 1 / 3 / 5 / 8 / 12 kHz; DISTORTION −80 / −84 / −78 / −60 / −56; FUZZ −76 / −75 / −71 / −69 / −66. (The 12 kHz columns are limited by the harmonics folding at 48 kHz — the output rate itself, not the processing.) ADAA stays a documented option, not shipped.

The oversampler is a cascade: stage 1 an 79-tap half-band (M = 39, β = 9), stage 2 M = 20 (β = 8), stage 3 M = 40 (β = 9). Total latency is an **integer** number of base-rate samples — 39 (2×), 49 (4×), 59 (8×) — so the dry path of MIX is delayed by exactly the same amount and never combs. Identity error of the chain (up → down, 6000 samples, 4 chunk sizes, 1 kHz + 9 kHz): below −85 dB at 2×, 4× and 8× (`testOversamplerIsAPureDelayAtEveryFactorAndChunking`). An earlier, shorter stage 2/3 measured −60 / −67 dB: audible as passband ripple on the 9 kHz partial, hence the longer filters.

**MIX law** (POLYHARMONICON DESIGN CHOICE; project rule): out = dry·(1 − m) + wet·m, `m` reaches 0 and 1 exactly (the smoother snaps inside 1e-3). MIX 0 is the latency-matched dry signal bit-for-bit, MIX 100 is the processed signal and nothing else. Engines write the wet only. Tests: `FXMixEndpointTests`, `DistortionFamilyTests`, `tests/fx_mix.c` (through the real instrument).

**Gain staging** (MEASURED, `results/gain_staging.txt`). K-weighted loudness of a chord + drums + bass-pluck mix vs the primary control (0 → 100): TAPE SAT ±0.01 LU, DISTORTION 0.01–0.16 LU, FUZZ 0.00–0.02 LU. The compensation tables (`DSLoud`) were *measured* in the lab and are linear-interpolated. The family's job is to change density, not volume; the optional LEVEL (±12 dB) is for the player. Loudness is level-dependent by nature (a quieter source gets more from the same DRIVE) — the compensation is tuned to a typical ‑14 dBFS-RMS programme and the unit test uses a −22 dBFS-per-partial chord with a 3 dB bound.

**Stereo** (POLYHARMONICON DESIGN CHOICE). The instrument feeds a mono bus plus a side bus; every engine processes **L and R independently with the same parameters**. An odd, memoryless curve keeps anti-phase content anti-phase (correlation −1.000 for TAPE SAT, DISTORTION, BIT CRUSH; −0.81 for FUZZ, whose asymmetric stages deliberately create even harmonics that do not cancel) and a hard-left signal leaks nothing into R (−240 dB). BIT CRUSH shares one hold clock (both channels step on the same samples — a coherent hold, 99.3 % coincidence) with independent dither streams.

**RT safety** (MEASURED). Zero heap allocation inside `process()` for every mode, mono and stereo, with every control changing every block, with mode switching every block, with hostile input (NaN, ±Inf, 1e30, denormals): `distortion_lab noalloc` under an `LD_PRELOAD` malloc counter, 0.000 allocations per block after subtracting the lab's own. All state is allocated in `prepare()` on the non-render thread. `dsSafe` flushes anything below 1e-25 and replaces non-finite values, so one NaN never latches (v1 latched it).

## 4. TAPE SAT

**Mechanism.** The *recording medium* deliberately overdriven: record emphasis (FOCUS) → dead zone (under-bias) → saturating curve (KNEE; over-bias hardens it and removes HF) → the exact inverse emphasis. 4× oversampled. Controls: DRIVE, KNEE, BIAS, FOCUS, TONE, MIX, (bank B) LEVEL.

Experiment 2 (`results/exp2_tape.txt`, MEASURED) compared candidates T1–T4 against the old TAPE SAT and against SR-1:

* T1 static curve: 0.02 % THD at −26 dBFS, 2.55 % at −8 dBFS; **no HF/LF dependence** (−0.6 dB everywhere). Too plain.
* T2 emphasis → curve → inverse: same THD, but 10 kHz compresses −6.4 dB vs −0.6 dB at 1 kHz at the same level. This is the documented behaviour of tape (treble saturates first; the medium's saturation level is much lower at HF) and what SR-1 does. **Chosen**, with FOCUS to move the emphasis (T2b: bass-first, −3.0 dB at 60 Hz).
* T3 adds level-dependent HF loss (self-erasure): −23.9 dB at 10 kHz at +12 dB. Sounded like a lowpass pulled shut; **rejected** as a default (the over-bias HF loss survives as BIAS > 50).
* T4 under-bias (dead zone): THD **13.3 % at −26 dBFS** falling to 1.8 % at −8 dBFS, gain at −50 dBFS 37 dB below the −20 dBFS gain — crossover distortion that *disappears as the level rises*, which is the documented effect of too little bias. **Kept as BIAS < 50** (a texture control, not a bug).
* T4b over-bias: 0.00 % at −26, 1.13 % at −8, HF loss −5.9 dB at 10 kHz. **Kept as BIAS > 50.**

**Difference from SR-1** (`results/tape_vs_sr1.txt`, measured on the shipping code):

| | TAPE SAT | SR-1 |
|---|---|---|
| silence in | exactly 0 (−240 dB) | tape hiss, −84.6 dBFS |
| small-signal response (40 Hz … 16 kHz, re 1 kHz) | 0.00 dB everywhere | +0.55 / +1.00 dB (head bump), −0.44 / −1.03 dB (gap loss) |
| strongest 4–30 Hz sideband on a 1 kHz sine (wow/flutter) | −93 dB | −43 dB |
| second harmonic at −12 dBFS, drive mid | −143 dB (odd harmonics only) | −56 dB (even content from the machine) |
| treble compression (1 kHz → 10 kHz, drive mid) | −2.8 → −6.2 dB | −2.3 → −6.2 dB |
| controls | DRIVE, KNEE, BIAS, FOCUS, TONE, LEVEL — per track | DRIVE and SPEED — one machine on the master |

So the **saturation curves are deliberately similar** (the same documented mechanism: emphasis → curve → inverse); what differs is everything SR-1 adds as a machine (transport, hiss, head response, even harmonics) and the insert-only controls (BIAS dead-zone, FOCUS, KNEE). Wow/flutter, hiss, head bump and "age" are **omitted** from TAPE SAT on purpose: they belong to SR-1; a per-track insert that wobbled would detune every track it sat on. TAPE SAT and SR-1 run happily in series (`listening tests: TAPE SAT into SR-1`).

## 5. DISTORTION

**Mechanism.** Conditioning high-pass TIGHT → smooth clipper (CLIP: 1.5 = rounded, diode-like, to 12 = near-hard op-amp) with asymmetry (SYM) → the *low band of the dry signal blended back* (BODY) → TONE tilt. 8× oversampled. Controls: DRIVE, CLIP, TIGHT, BODY, TONE, MIX, (bank B) LEVEL, SYM.

Experiment 3 (`results/exp3_dist.txt`, MEASURED; every row level-matched before reading the metrics): at +24 dB of drive into the clipper, a *power chord* (E2 + B2) through the old tanh has roughness −7.3 dB (intermodulation sludge: energy off the notes' harmonic series), through D2 (Tube-Screamer-like: high-passed clip path + dry) −19.8 dB, through D3c (hard clip with a 400 Hz pre-high-pass) −17.0 dB, and the SMPTE intermodulation of D2/D3c is ~0 % against 109 % for tanh. The mechanism that removes sludge is **not clipping the bass**: low notes that go through the clipper generate difference tones with each other; the high-pass in front keeps them out. The price is weight: the tight variants lose 6–7 dB of energy below 200 Hz ("bass low" −6.6 … −7.3 dB for D3c against +0.3 dB for tanh), which is why BODY exists — it mixes the *unclipped* low band of the dry signal back after the clipper, so a bass stays thick without feeding the clipper's intermodulation. Cascaded soft stages (D4) and a split-band design (D5) were rejected: D4 was not cleaner (roughness −13.7 / −17.5 dB for chord / power chord at 12 dB drive against D2's −18.2 / −27.7) for twice the work; D5 had the worst intermodulation of the set (SMPTE 89–131 % at 24–36 dB).

Shipping DISTORTION (`results/family.txt` §6, level-matched): chord roughness at control 25/50/75/100 = −15 / −9 / −7 / −6 dB, power chord −15 / −10 / −9 / −8 dB, drum crest 14 / 10 / 8 / 6 dB (input 17.2). TIGHT defaults to 30 (≈ 58 Hz: 20 Hz · 35^0.3; the knob runs 20 … 700 Hz), CLIP to 40.

## 6. FUZZ

**Mechanism.** Two cascaded **asymmetric conduction stages**: the positive side rounds into saturation, the negative side cuts off at −m (CUT). BIAS moves the operating point (documented: it decides which half-wave clips or gates). STARVE lets loudness pull the operating point toward cut-off — a supply-sag model (**DSP APPROXIMATION** of a dying battery: gating, sputter, dynamic compression, "touch"). TIGHT = input-coupling high-pass, an inter-stage high-pass keeps it from turning to mud, OCT blends in the rectified signal (**POLYHARMONICON DESIGN CHOICE**: the classic octave-up face as an explicit control). 8× oversampled. Controls: GAIN, BIAS, STARVE, CUT, TONE, MIX, (bank B) LEVEL, TIGHT, OCT.

Experiment 4 (`results/exp4_fuzz.txt`, MEASURED) vs the first FUZZ:

* v1 is a hard clip → tanh with an envelope: **touch** (output level at −40 dBFS in re −10 dBFS) −2.1 dB (a square-wave machine: playing softer does nothing), H2 −132 dB (no even harmonics), alias at 5 kHz −29.5 dB.
* F2 (two asymmetric stages): touch −14.7 dB, H2 −17.4 dB, alias −68.7 dB. With STARVE 0.8: touch at −10 dBFS −4.2 dB (the sag compresses the loud end — dynamics), THD 54.6 %, crest 5.5 dB. With starved bias + STARVE: touch −15.3 / −8.8 / −9.8 dB, crest 7.0 dB: gated, sputtering, dying.
* "F2 drive 18 dB (cleanup region)": touch −24.2 dB, THD 11.5 %: lower the input and the fuzz cleans up, the documented Fuzz Face behaviour.

**Why this is not DISTORTION with a different knob:** FUZZ has *even* harmonics by construction (shipping H2 −11 … −17 dB at 220 Hz against DISTORTION's −104…−110 dB: odd/even −7 dB vs +89 dB), its gain curve responds to how hard you play (DRIVE/GAIN small-signal gain +14 dB at −50 dBFS falling to −5 dB at −6 dBFS), and its bias and supply are controls. The two can be A/B'd in `listening tests/FUZZ against DISTORTION at the same gain`.

## 7. BIT CRUSH

**Mechanism.** Two **independent** mechanisms. **Sample-rate reduction**: a zero-order hold on a *fractional* clock (RATE = sr · 2^(−8(1−r)), 48 kHz … 187.5 Hz, continuous — the old crusher's integer sample counter is gone). **Amplitude quantisation**: mid-tread rounding at a fractional bit depth (1 … 16 bits), optional TPDF dither (DITHER; the dither generator is seeded, so the effect is deterministic). DRIVE sets the level into the "converter"; past full scale it clips hard, as a converter does. The loudness compensation (`DSLoud.crush`) was added after the first listening render showed DRIVE 0 → 100 changing the loudness of a drum loop by 28 dB (the converter gain is 1:1 in dB until it overloads: measured −12.0 / −6.0 / 0 / +6.0 / +11.0 / +14.2 / +16.0 dB at DRIVE −12 … +24 dB); with it the same sweep is flat to ±0.01 dB (`results/gain_staging.txt`). FILTER is the anti-alias filter in front of the sampler: 0 = none, and the foldover is part of the sound. No oversampling — aliasing is the mechanism. Controls: BITS, RATE, DRIVE, FILTER, DITHER, MIX, (bank B) LEVEL, TONE.

MEASURED against theory (`results/crush.txt`): SNR of a −1 dBFS sine at 2 / 4 / 6 / 8 / 10 / 12 / 16 bits = 12.3 / 25.4 / 36.6 / 49.1 / 61.0 / 73.0 / 97.1 dB against theory 12.8 / 24.8 / 36.9 / 48.9 / 61.0 / 73.0 / 97.1; hold runs at RATE 75 = 3–4 samples, mean 4.00 (exact 4.00); at RATE 25 mean 63.95 (64.00). Truncation vs rounding: rounding chosen (no DC offset in the error; the truncating alternative adds −½ LSB of DC). Dither: a −50 dBFS sine at 8 bits has THD 26.5 % without dither, 10.3 % at DITHER 50, 2.4 % at DITHER 100, at the cost of the error floor rising from −53.5 to −48.1 dBFS: the textbook trade (linearisation for noise), and the control is there so that either is one knob away. FILTER at R = 8 kHz: a tone at 7.5 kHz folds to 500 Hz at −0.1 dB (FILTER 0) and at −27.9 dB (FILTER 100).

Silence in → exactly 0 out; a DC of 0.01 at 4 bits (step 0.125) → 0, no stuck offset.

## 8. Controls (≤ 8 encoders; banks where needed)

Encoders 2…7 are bank A (six parameters); the hardware path flips to bank B by re-selecting the slot page. No encoder is dead in any mode.

| Mode | Bank A | Bank B |
|---|---|---|
| TAPE SAT | DRIVE · KNEE · BIAS · FOCUS · TONE · MIX | LEVEL |
| DISTORTION | DRIVE · CLIP · TIGHT · BODY · TONE · MIX | LEVEL · SYM |
| FUZZ | GAIN · BIAS · STARVE · CUT · TONE · MIX | LEVEL · TIGHT · OCT |
| BIT CRUSH | BITS · RATE · DRIVE · FILTER · DITHER · MIX | LEVEL · TONE |

The generic per-slot TONE is skipped for the family (TONE is a mode parameter with a mode-specific shelf/tilt). Readouts are in musicians' units (dB of drive, NOMINAL / STARVED / OVER bias, bits, kHz, FLAT / DARK / BRIGHT).

## 9. Dynamics / playing feel

* TAPE SAT: gain curve at 1 kHz = linear to −20 dBFS, ~2.3 % THD at −12, 8.8 % at −6, 19.9 % at 0 (default DRIVE); treble compresses first.
* DISTORTION: small-signal gain +5.6 dB at default, THD 21 % at −12 dBFS, saturation from about −24 dBFS in. Drum crest drops 17.2 → 10 dB at control 50.
* FUZZ: strong touch sensitivity (§6); STARVE adds dynamics, GAIN low = cleanup.
* BIT CRUSH: level-independent in the digital sense — a quiet signal gets proportionally more quantisation error (the SNR table), which is the right feel for a crusher.

## 10. CPU

(`distortion_lab/results/cpu_family.txt`, release build, one core, 256-frame stereo block at 48 kHz, % of the 5.33 ms budget) TAPE SAT 2.1 %, DISTORTION 2.5 %, FUZZ 3.6 %, BIT CRUSH 0.3 %; at 96 kHz (2.67 ms budget) 4.3 % / 5.0 % / 7.1 % / 0.6 %. Through the real instrument (`tests/distortion_bench.c`, paced): eight tracks with a worst-case FUZZ each, p99 1.44 ms (27 %); all four modes → REVERB → DELAY + SR-1 on eight tracks, p99 2.12 ms (40 %); the abusive case (every track TAPE SAT → DISTORTION → FUZZ → BIT CRUSH at worst, SR-1 on, four dense chord tracks) p99 3.04 ms (57 %), worst block 3.26 ms. The 8× oversampling of DISTORTION and FUZZ is what the budget was spent on; 4× would save ~50 %, and alias would rise by 18–25 dB (§3 table).

## 11. What was *not* done, and why

* **No ADAA** in the shipping path (§3).
* **No wow/flutter, hiss, age or head bump in TAPE SAT** — SR-1 owns them.
* **No cabinet / speaker simulation** — out of scope; TONE and TIGHT shape the spectrum before and after the clipper.
* **No tube-sag or transformer model in DISTORTION** — the FUZZ STARVE is the one supply-model control.
* **iPad / iOS:** the engines are in the shared `PolyharmoniconCore` package and use only portable Swift (no Apple frameworks), but **nothing was compiled or run on iOS or iPadOS**. `ON_DEVICE_CHECKLIST.md` has a DISTORTION FAMILY section for that.
