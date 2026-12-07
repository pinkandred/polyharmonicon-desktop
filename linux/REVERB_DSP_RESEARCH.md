# REVERB DSP research — HALL · PLATE · SPRING · SHIMMER

Pass of 2026-10-01. Code: `PolyharmoniconCore/Sources/PolyharmoniconCore/ReverbCore.swift` (shared blocks), `ReverbFamily.swift` (four engines + slot wrapper).
Lab: `linux/reverb_lab` (`./run_lab.sh`, raw output in `results/`). Tests: `ReverbFamilyTests`, `linux/tests/reverb.c`, `reverb_bench.c`, `reverb_lab/classic_hash_check.sh`.
Listening folder: `~/Music/Polyharmonicon Reverb listening tests/`.

Claim labels: **DOCUMENTED** (read in a source I fetched in this session) · **MEASURED** (lab, this repo) · **DSP APPROXIMATION** · **DESIGN CHOICE** · **FOLKLORE** (weak or unverified).

## 0. Source access — what was and was not read

Fetched and read (full text or large parts):
- Gamper/Välimäki-group DAFx-11 paper 39, *Automated Calibration of a Parametric Spring Reverb Model* (Leem Pro KA-1210 numbers) — dafx.de PDF.
- Välimäki, Parker, Savioja, Smith, Abel, *Fifty Years of Artificial Reverberation*, IEEE TASLP 2012 — the preprint text I could download (spring and FDN history sections).
- Russo, *Physical Modeling and Optimisation of a EMT 140 Plate Reverb*, Master's thesis, AAU (EMT 140 geometry/material, modal-density statement, damper).
- Abel & Huang, *A Simple, Robust Measure of Reverberation Echo Density*, AES 121 (lecture-note PDF): normalised echo density definition.
- Dattorro, *Effect Design Part 1* (1997): plate-class (Griesinger-style) tank — read in part.
- Valhalla DSP, *ValhallaShimmer manual/notes*: shimmer topology, history, the shifter's character.

Seen only as search-result summaries (NOT read; treat as secondary): Abel/Berners/Costello/Smith 2006 (spring, AES 121 #6954), Välimäki/Parker/Abel 2010 (JAES 58), Jot & Chaigne 1991, Beranek concert-hall criteria, Eventide/shimmer lineage articles.

**Not accessed**: Schroeder 1962, Moorer 1979, Gardner, Stautner & Puckette, Laroche & Dolson 1999 (phase-vocoder pitch shifting), EMT/Accutronics/Fender service documents, ISO 3382, Sabine/Eyring originals. Anything below attributed to them is from memory and marked FOLKLORE or used only qualitatively. The phase-vocoder shifter is verified by measurement (§6), not by citation.

## 1. Audit of the first reverb engine ("v1", `PHReverb`, modes hall/plate/spring/shimmer)

Code read: one 8-line FDN (Householder + rotate, lines 1123…3797 samples @48k scaled by sr and a per-mode SIZE), per-line one-pole damping, 4 input allpasses, two slowly modulated lines, mono input sum, 90 Hz input high-pass, wet/dry smoothing `mixSm += 0.0015·Δ`. SPRING = same FDN with size 0.34, allpass gain from RESO, faster modulation. SHIMMER = HALL-class tank + a dual-tap Doppler shifter (85 ms window) on the *sum of the 8 lines*, band-limited (240 Hz–8.5 kHz), Padé tanh, re-injected into all lines. No predelay, no early reflections, no stereo input (mono sum), saturation only inside the shimmer loop. Persistence: `FXSlotConfig{type,mode,params}` JSON; params by name; LFO targets by `fx-<track>-<slot>-<PARAM>` strings.

What is genuinely good (MEASURED, `results/ir.txt`): smooth exponential decay (EDC residual 0.14–0.19 dB), low late IACC (0.03–0.06), stable at every setting I tried, cheap enough (≈2 % of a 256-frame block per instance), sample-rate consistent (T20 spread ≤ 2.7 % over 44.1/48/96 kHz). → **kept, bit-identical, as the "v1" modes.**

What is limited or wrong (all MEASURED):
1. **Wet level runs away with DECAY**: 14 dB across the knob (HALL v1 −20.4 → −6.5 dB re input, PLATE v1 −18.8 → −6.1, SPRING v1 −17.3 → −6.5, SHIMMER v1 −16.6 → −1.0). Turning DECAY up is also turning the reverb up by ~14 dB (`levels.txt`).
2. **Shimmer loop gain > 1 at the extremes**: pink noise 0.1 rms in → 0.33 rms out (+10 dB) and peak 1.5 at AMOUNT/DECAY 100 (`shimmer.txt` C). The Padé tanh only bounds it by distorting.
3. **Shimmer interval error**: dual-tap shifter on a tone is **+13.8 ¢ (octave up), +9.2 ¢ (fifth), −28 ¢ (octave down), +20.7 ¢ (two octaves)**, because the two taps' phases slip every window (each wrap re-phases the tap). It accumulates per recirculation. Reproduced in Python outside the app.
4. **Spring v1 has no spring structure**: the 400 Hz band shows no regular pulse train (pulses at 41, 74, 114, 149… ms); no dispersion; it is a short bright FDN.
5. **No early reflections / predelay / stereo input**, so HALL v1 cannot place a source in a room; PLATE v1 differs from HALL v1 mainly by size and damping.
6. **Spectral peakiness**: ringing std 6.9–8.1 dB (ideal diffuse 5.6) with 49–147 narrow peaks > 12 dB (`peaks` column).
7. **Denormals / allocation**: HALL v1 leaves 2.8e-45 residue after 60 s at max decay; `process` makes 2.0 heap allocations per block (MEASURED with an LD_PRELOAD malloc counter, `results/noalloc.txt`); the new engines make 0.000.
8. NaN/Inf at its input poisons it (the instrument sanitises buses first — invariant 6 — so this is latent, not live).
9. Level and character of the four v1 modes differ by mode in ways the controls don't explain (e.g. PLATE "BRIGHT" is the damping cutoff).

## 2. Methods

Reverb lab = offline harness driving the *shipping engine objects* in 256-frame blocks exactly as `TrackFXProcessor` does. Measures: IR via stereo impulse; RT per octave band (two cascaded RBJ band-passes, forward-backward; Schroeder backward integration; T20 and "late T20" from 150 ms); EDT, C80, first arrival; normalised echo density profile (Abel & Huang; 20 ms Hann window; NED90 = ms to reach 0.9); spectral ringing (std of dB magnitude about a ±12 % smooth, and narrow-peak count); loop strength (autocorrelation of the late tail, envelope-flattened); IACC (±1 ms); wet level for pink noise; DC / NaN / silence / sustained-max; sample-rate sweep; modulation side effects (1 kHz sine); spring dispersion (first-pulse arrival per band vs analytic group delay); shimmer harmonic accumulation, interval accuracy, loop gain; CPU.

## 3. HALL

Perceptual facts used: early reflections define distance and room size; the initial time-delay gap (ITDG) relates to intimacy; late diffuse field with exponential decay whose rate falls with frequency (air + wall absorption) and rises at low frequency (bass ratio); low late inter-aural correlation = envelopment. Beranek ranges (RT 1.6–2.2 s, bass ratio > 1, ITDG ~20 ms) — **secondary source (summary only)**. FDN theory (Gerzon unitary matrices; Jot & Chaigne: per-line absorption `g_i = 10^(−3 m_i/(fs·T60))` so all modes in a band decay at one rate) — **DOCUMENTED in the review I read** (§III of *Fifty Years*), the original paper not read.

Architectures weighed:
- Schroeder parallel-comb + series-allpass: cheap, but metallic ringing and fluttery low density — rejected (qualitative; folklore from the review's history section).
- Moorer ER + combs: no better late field — rejected.
- Dattorro/Griesinger plate-class tank: smooth, but a *plate-class* topology, no per-frequency T60 law, no ER — kept as inspiration for PLATE's density only.
- **Chosen: FDN 16 lines (Hadamard, fast Walsh–Hadamard, 32 butterflies) + image-source ER + in-loop Schroeder allpass + Hermite-modulated lines.**

Final HALL (**DSP APPROXIMATION** of the physics, **DESIGN CHOICE** for constants):
- Predelay (0–200 ms, quadratic law, slewed). Input DC blocker 20 Hz.
- ER: 48 taps from a 22 × 34 × 14 m shoebox, source on stage, listener 4 m off axis, image sources to order 4, wall coefficients 0.72–0.86, 1/r law; lateral component → pan (decorrelating alternation for floor/ceiling taps); delays scale with SIZE (geometry ×0.4…×2). First reflection ≈ 22 ms at SIZE 55 (MEASURED 20 ms).
- Late field: input delayed ≈ 10 ms·size and diffused by 2 allpasses; 16 lines 1031…5591 samples @48k (×SIZE^0.85); output = two orthonormal vectors orthogonal to the injection vectors (Gram–Schmidt of seeded ±1 vectors — a Hadamard row would excite one line).
- Absorption per line from the *whole loop* (line + allpass delay): gain for T60(mid); **two** identical one-poles in series set T60(6 kHz)/T60(mid) = DAMP (0.85 → 0.10), pole backed off if it would pull 500 Hz below 85 %; low shelf at 250 Hz for bass ratio 1.18 (DESIGN CHOICE after Beranek's "bass ratio > 1").
- Loudness normalisation: output power = σ²/N · mean g²/(1−g²) (first pass reads nothing: output vectors ⟂ injection); inverse square root applied.
- Warm ≠ dark: HF loss is a physical parameter (DAMP), default 25 → T60(4 kHz)/T60(500 Hz) = 0.69 (MEASURED), highs are not rolled off by an EQ.

MEASURED (defaults, MIX 100): late RT 125 Hz…8 kHz = 3.00 2.79 2.46 2.37 2.21 1.71 1.01 s; EDC residual 0.13 dB (smooth); C80 −0.8 dB; NED90 150 ms; ringing std 6.0 / 5 peaks (v1: 6.9 / 54); IACC 0.07 early / 0.04 late (v1 0.12/0.04); wet level flat within 1 dB over DECAY (v1: 14 dB). SIZE 0…100 moves first reflection 9 → 45 ms with T60 held (`sweeps.txt`). Instrument-level DC/NaN/denormal checks pass.

## 4. PLATE

Facts: EMT 140 = 2 m × 1 m × 0.5 mm steel (E 2e11 Pa, ν 0.3, ρ 7872), electrodynamic exciter, two accelerometer pickups, porous damper 11–66 mm — **DOCUMENTED (Russo)**. Thin-plate bending waves are dispersive (group velocity ∝ √ω, high frequencies arrive first) — **DOCUMENTED in general physical terms by the review/Russo; the numbers are MY DERIVATION**: with c_b = h·√(E/(12(1−ν²)ρ)) = 0.76 m/s^½, modal density is **flat at A/(2c_b) ≈ 1.3 modes/Hz** (Russo states "approximately constant", citing Arcas). That flat, huge density is why a plate sounds dense from the first milliseconds, with no room-style early reflections.

Weighed: modal synthesis (thousands of modes; Russo prunes them; too heavy and no benefit here), finite-difference plate (Bilbao; too heavy), Dattorro tank (fast, but not dispersive), **FDN with dispersive allpass chains in every loop (chosen)**.

Final PLATE: mono exciter (stereo sum) → predelay → 2 allpasses → FDN 16 lines **16–49 ms**, each loop also has an in-loop allpass and a chain of 6 stretched allpass sections (K = 5…13 samples, a = −0.55: group delay falls with frequency, i.e. highs first — MEASURED analytically, early-energy centroid in highs ≈ 8 ms earlier than lows, `dispersion.txt`); two pickups = two orthonormal output vectors, WIDTH sets their correlation (MEASURED late IACC 1.00 / 0.71 / 0.43 / 0.04 at WIDTH 0/30/60/100). T60 0.25–8 s, DAMP ratio 0.97 → 0.18 (a steel plate loses little at high frequencies — DESIGN CHOICE).

First iteration used 8 short lines: ringing std 15.4, 470 peaks. Cause: modal overlap < 1 (total loop delay ≈ 0.08 s ⇒ 0.08 modes/Hz vs the plate's 1.3). Fix = longer lines + in-loop allpass: ringing std 6.7 / 34 peaks, NED90 **29 ms** (HALL 150 ms, PLATE v1 75 ms). "Not HALL but brighter": no ER, mono drive, dispersion, 5× faster density, centroid of the wet IR 2863 Hz vs HALL 1780 Hz on an impulse (`sources.txt`).

## 5. SPRING

**DOCUMENTED** (Välimäki 2010 via the DAFx-11 paper; Välimäki 2012 review): torsional-mode springs are highly dispersive; the response has low-frequency chirps below a transition frequency Fc recurring every pulse delay Td, plus a weaker wide-band high-frequency chirp series; echoes become more diffuse as they repeat; faint pre-echoes exist; structure = two parallel branches (delay line + stretched-allpass cascade A_M with a1, stretch K, loop gain g, DC blocker 40 Hz, random delay modulation, output 2nd-order resonator + low-pass). Calibrated Leem Pro KA-1210: Td 56 ms, Fc 4216–4300 Hz, M_low 100 (318 unconstrained), a1 0.62–0.69, g_lf −0.64…−0.8, M_high 189–200, a_high −0.34…−0.6, g_hf −0.77…−0.83. Level-dependent nonlinearity: the sources I read model none → **FOLKLORE for "spring splash"**; I added only gentle transducer headroom (DESIGN CHOICE).

Final SPRING: two springs (L/R, Td × 1.21 for the second), each: delay line (Td minus the cascade's DC group delay minus the blurring allpasses, so pulses really recur at Td — MEASURED 60.4 vs mapped 60.4 ms), M = 96 stretched interpolated allpass sections (K = fs/(2·4.3 kHz) = 5.58, integer part + first-order fractional allpass), slow wandering delay (filtered noise ±1.4 samples), two in-loop blurring allpasses (g 0.42), loop low-pass 2.2–5.6 kHz (DAMP), signed gain −0.45…−0.93 (DECAY), 3 faint pre-echo taps; plus a short wide-band chirp loop above 3.3 kHz (40 sections, a = −0.34, delay 0.31·Td) for top end.
Controls: DECAY, **LENGTH** (Td 28–100 ms), **CHIRP** (a1 0.30–0.74: the width of the dispersion knee), DAMP, MIX.
MEASURED: first-pulse arrival vs frequency equals the analytic group delay of the cascade to within 1 ms (`spring.txt`): flat to ~1.5 kHz, +2 ms at 2 kHz, +10 ms at 3.2 kHz, +29 ms at 4 kHz; pulses at 60.4/120.8/181.2 ms; no such structure in v1. Spectrogram: `results/plots/ir_SPRING_zoom.png`. Ringing std 11 (springs are combs by nature). **Cost** 2.1 % of a block per instance.
Rejected: "short FDN + resonant EQ" (what v1 is); full finite-difference spring (Bilbao–Parker; "not ideal for real-time" per the review).

## 6. SHIMMER

Lineage (**DOCUMENTED, Valhalla notes**): Eno/Lanois pitch-shifted feedback around a reverb (Eventide units); ValhallaShimmer = reverb with a shifter in the feedback path, +12 st and feedback ≥ 0.5 = the classic sound; its own shifter is deliberately a "texture" shifter. Mechanism: tail → shift → back into the tank, so each pass climbs the interval.

Audit of v1 (MEASURED): the loop works (octave energy climbs for seconds), but: (a) interval error +14/−28 ¢ per pass (§1); (b) loop gain > 1 at AMOUNT 100; (c) the shifted signal is a mono sum.

Final SHIMMER: tank = 16-line FDN (×1.15, T60 1.2–25 s) with in-loop allpass; **stereo phase-vocoder shifter in the loop** (Laroche–Dolson identity phase locking; N 2048 @48k, hop 512, Hann; both channels in one complex FFT; latency 43 ms) — MEASURED exact: 880.000 Hz for 440×2, 659.256 for ×1.4983 (0.00 ¢), vs +13.8 ¢ dual-tap; in the tank interval error < 4.3 ¢ (tank delay modulation). Then: high-pass 160 Hz (octaves stack, mud may not), low-pass from DAMP (3.5–12 kHz), 2 allpass diffusers per channel (diffusion after shifting), loop leveller (gain-only reduction above 0.30 rms; no distortion), feedback = AMOUNT·0.85. PITCH = OCT−, 4TH+, 5TH+, OCT+ (default), 5+OCT (19), 2OCT, DUAL (+12 and −12 in parallel, second shifter).
Not "HALL + octave layer": the output is the tank only; harmonic content arrives by recirculation. MEASURED accumulation (440 Hz burst, AMOUNT 90): 880 Hz band −6.6 dB re fundamental at 0.3–0.8 s, 1760 −18, 3520 −26; at 1–2 s 880 −6.4, 1760 −7.4, 3520 −16 (`shimmer.txt` A) — energy migrates upward through the passes. Loop stability: AMOUNT/DECAY 100, 0.1-rms noise for 60 s → 0.034 rms (v1 0.33) and peak 0.18 (v1 1.5).
Rejected: keeping the dual-tap shifter (error); granular pitch-synchronous shifting (polyphonic tank output has no single period); frequency shifting (inharmonic).

## 7. Controls and identity

Page = TYPE · MODE · ≤5 params · TONE (8 encoders). New ids `hall2 plate2 spring2 shimmer2` (labels HALL PLATE SPRING SHIMMER); the first engine keeps ids `hall plate spring shimmer`, labelled "HALL v1 …". New FXParam cases `predly length chirp` appended (raw values of old cases unchanged; LFO target strings are by name).
HALL: DECAY SIZE PREDLY DAMP MIX (50/55/20/25/30). PLATE: DECAY PREDLY DAMP WIDTH MIX (45/12/20/70/30). SPRING: DECAY LENGTH CHIRP DAMP MIX (50/45/55/40/30). SHIMMER: DECAY PITCH AMOUNT DAMP MIX (60/50/50/40/35). Readouts: DECAY in seconds (HALL/PLATE/SHIMMER), PREDLY and LENGTH in ms, PITCH as interval. Level: all four land at −10 to −11 dB wet re input on pink noise at their defaults (v1 −7.7…−10.6) and stay within ~1.7 dB across DECAY.

## 8. Compatibility

Old saves: reverb slot mode `""`/missing → decoded as `hall` (v1); ids hall/plate/spring/shimmer keep v1 engine and parameter names. `fxMode("reverb","")` also resolves to v1. New slots seed HALL (new). Proof: `classic_hash_check.sh` (v1 output bit-identical to the class at git HEAD, 4 modes), `ReverbFamilyTests.testLegacyReverbIsBitIdentical` (pinned hashes), `testOldSlotThroughTheTrackProcessorMatchesTheFirstEngine` (decoded old JSON through `TrackFXProcessor` equals the engine fed directly), `tests/reverb.c` (a project with the reverb `mode` key stripped loads as HALL v1 with its values; saved new modes reload).

## 9. Other measured results

Sample rates 44.1/48/96 kHz: T20 spread ≤ 3.1 %, level spread ≤ 0.2 dB (`samplerate.txt`). Stability: all engines finite after NaN/Inf; DC input leaves no residue; tails reach < 1e-6 within 40 s with no denormal samples; every corner of the parameter box gives a bounded decaying IR (`testEveryParameterCornerIsStable` — this found a real instability: DAMP 100 on the longest HALL lines had loop gain 1.38 with a single pole; fixed by the two-pole law). CPU (48 kHz, 256-frame blocks, budget 5.33 ms; this Linux box, release): one instance alone — HALL 1.2 %, PLATE 1.2 %, SPRING 2.1 %, SHIMMER 1.6 % (DUAL/worst settings 2.2 %, p99 3.5 %), v1 modes ≈ 2.1–2.2 % (`results/bench.txt`). Through the real instrument (`tests/reverb_bench.c`, mean / p99): demo song alone 10 % / 13 %; + 6 tracks with a HALL 17 % / 22 %, PLATE 16 % / 22 %, SPRING 23 % / 29 %, SHIMMER 19 % / 26 % (v1: 24–25 % / 30–32 %); worst sensible (8 tracks HALL/PLATE/SPRING/SHIMMER-DUAL, MIX 100, DECAY 100, two tracks with two reverbs) 28 % / 35 % mean/p99, worst block 41 %, unchanged with SR-1 on; ANALOG+PRISM+FLOW+QUANTA 6-note chords + a SHIMMER on each track 13 % / 21 % (+SR-1 14 % / 22 %); fast FX LFO on four reverbs 11 % / 19 %. Zero heap allocations per block (v1: 2.0). Full raw tables: `results/` and `linux/build/check/reverb_bench.txt`.
Test status: `swift test` 104 tests, 0 failures (incl. 20 ReverbFamilyTests); `tests/reverb.c` ALL OK; real PipeWire (`tests/reverb_pipewire.sh`) ALL OK; v1 bit-identical to HEAD. iOS/Xcode: NOT compiled or run.

## 10. Open items needing ears (not decided here)
PLATE dispersion amount; SPRING brightness (HF branch) and pulse regularity vs blur; HALL default DAMP and ER level; SHIMMER AMOUNT range, interval list and the 43 ms phase-vocoder latency in the loop; whether v1 modes should stay in the MODE list.
