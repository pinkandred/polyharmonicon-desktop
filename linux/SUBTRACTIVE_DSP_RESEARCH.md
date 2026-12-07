# SUB engine ANALOG voice — research, model and measurements

This document covers the rebuild of Polyharmonicon's subtractive (SUB) engine voice. The goal: a superb subtractive
voice informed by the late-1960s/1970s Moog sound (Minimoog Model D, Moog modular ladder), clean and beautiful at
conservative settings, progressively denser when driven, never "vintage = dark".

The new voice is called **ANALOG**. The voice every project was made with until now is kept, bit for bit, as
**CLASSIC**. Both live side by side; the FILT page's new **VOICE** knob picks one per track.

Every claim is tagged, as in `TAPE_DSP_RESEARCH.md`:

- **[DOC]**: documented behaviour (manufacturer manuals, service manuals, published papers).
- **[MEASURED]**: measured in this work, from real-instrument recordings or from our own code in `linux/synth_lab`.
- **[DSP]**: our numerical approximation of a documented behaviour.
- **[DESIGN]**: a product or taste decision, including numbers picked inside a plausible range.

Code: `Packages/PolyharmoniconCore/Sources/PolyharmoniconCore/AnalogVoice.swift` (the voice), hooks in `VoicePool.swift`
and `Voices.swift`, panel/state in `AppState.swift`. Lab: `linux/synth_lab/` (measurements, plots, benchmark,
listening renders). Listening tests: `~/Music/Polyharmonicon Subtractive listening tests/`.

---

## 1. Sources

1. **Moog Music, *Minimoog operation manual*** (funkwerkes.com mirror). Mixer, filter and contour behaviour as the
   manufacturer describes it: oscillators "capable of" feeding the filter hot; filter contour "initial rise … as short
   as 10 milliseconds"; KEYBOARD CONTROL switches (1/3, 2/3, both = full tracking) and why ("higher notes … will sound
   duller"); EMPHASIS 10 self-oscillation as "a sixth sound source … a pure sine wave".
2. **R. J. Folkman, *Minimoog Model D Technical Service Manual*** (Moog Music, 7/73; synfo.nl). Oscillators are
   "three independent and non-synchronous" sawtooth cores, triangle and rectangles derived by waveshaping. Filter
   calibration: regeneration must start "when EMPHASIS is between 7 and 8"; Filter Range/Scale are trimmed with the
   filter **self-oscillating** against A-440 and must track three octaves. Tuning is checked with mixer volumes at 4.
   Two transistor VCAs whose gain is set by their current sources, with a balance trim against key thumps.
   Factory modification: filter-board resistor changes "to reduce **intermodulation distortion which occurs when mixing
   two or more signals**", and oscillator-board changes "to improve tracking and pitch stability".
3. **A. Huovilainen, "Non-linear digital implementation of the Moog ladder filter", DAFx-04.** Large-signal ladder:
   each stage `dVc/dt = (Ictl/C)(tanh(Vin/2Vt) − tanh(Vc/2Vt))`, feedback into the input differential pair; Euler
   solution at 2× with a half-sample feedback delay and tuning tables; "the 'warmth' is determined by the input
   amplitude".
4. **S. D'Angelo, V. Välimäki, "An improved virtual analog model of the Moog ladder filter", ICASSP 2013**, and the
   authors' reference implementation (via ddiakopoulos/MoogLadders `ImprovedModel.h`): input stage saturates on
   `(input − feedback)`, trapezoidal state update, validated against SPICE harmonic distortion.
5. **V. Zavalishin, *The Art of VA Filter Design* 2.1.0** (Native Instruments). Ch. 5: ladder small-signal transfer
   `1/((1+s)^4 + k)`, self-oscillation at k = 4, passband gain `1/(1+k)`, TPT/zero-delay-feedback ladder. Ch. 6:
   the transistor-ladder nonlinear 1-pole `ωc(tanh x − tanh y)` ("cutoff reduction at large levels"), and the cheap
   non-iterative solutions of the delay-free loop (linearisation at zero / at the operating point / by secant).
6. **T. Stilson, J. O. Smith, "Analyzing the Moog VCF with considerations for digital implementation", ICMC 1996.**
   Linear analysis and the delay-free-loop problem of discretising the ladder.
7. **J. Pekonen, V. Lazzarini, J. Timoney, J. Kleimola, V. Välimäki, "Discrete-time modelling of the Moog sawtooth
   oscillator waveform", EURASIP JASP 2011**, and its companion recordings of a **Minimoog Voyager** VCO output
   (98 Hz … 6.3 kHz, recorded straight from the oscillator, 44.1 kHz). The analog saw's rising ramp is "more a
   sinusoid than a linear function", and its spectrum departs from 1/k in an f0-dependent way.
8. **V. Välimäki, A. Huovilainen, "Oscillator and filter algorithms for virtual analog synthesis", Computer Music
   Journal 30(2), 2006**, and Välimäki et al. 2007 (PolyBLEP).
9. **H.-M. Lehtonen, J. Pekonen, V. Välimäki, "Audibility of aliasing distortion in sawtooth signals…", JASA 132(4),
   2012.** Aliases above the fundamental must be 0–41 dB down (f0 415 Hz … 3.95 kHz) to be inaudible at 60 dB SPL.
10. Forum/press material used only as corroboration, never as calibration: Moog forum and Sweetwater notes on the
    Minimoog mixer/filter overdrive ("fatter" when the overload lamp flickers), Mod Wiggler notes on the CP3 mixer
    (asymmetric ±rails), VCO thermal drift anecdotes (a good VCO drifts ~3 cents over 40 °C).

Not consulted (no access in this session): original Model D schematics (the Folkman manual says they were "not
available"), Moog modular 904A service data.

---

## 2. What the existing (CLASSIC) voice actually does — audit

Signal path per note (`VoicePool.renderVoiceChainStandalone`, twice — chain A = OSC 1, chain B = OSC 2):

```
mip-table oscillator → softSat(×1.25) → sp_moogladder (2×, Soundpipe) → VCA ramp × 1.5 × (1+0.4·res) → softSat(×1.1)
chains summed 50/50 (MORPH is fixed at 0.5 on SUB; only WAVE lets the strip move it)
```

| Area | Finding | Consequence |
|---|---|---|
| Oscillators | Additive mip tables, 8 octave bands (220/110/55… harmonics), linear interpolation, harmonic-number rolloff (−3 dB at the 96th). | **[MEASURED]** Clean (aliasing −72…−98 dB) but brightness stops at **9–12 kHz on every note** (`osc.txt`, `brightness_saw.svg`); band switch at 100/200/400… Hz halves the bandwidth within a semitone. A 41 Hz saw has no content above 9 kHz. |
| Ladder | Faithful port of Soundpipe's `sp_moogladder` (Huovilainen via Csound), 2×. **Its tanh arguments are scaled by `THERMAL = 0.000025`** — correct for Csound's ±32768 sample scale, but with ±1 floats the tanh never leaves its linear region. | **[MEASURED by inspection + DSP]** The ladder is **effectively linear**. All "analog" nonlinearity is the fixed softSat before and after it: resonance and drive never interact, the filter never saturates, level never changes the filter. |
| Resonance | `k = 4·res·poly(fc)`; self-oscillation only at res = 1; output ×(1+0.4 res). | Resonance "layered on top"; RESO 100 % screams (−2.9 LUFS in the listening render). |
| Cutoff | `180 Hz + 10 kHz·knob`, **linear in Hz, no key tracking**. | Musically important 100 Hz–1 kHz lives in the bottom 8 % of the knob; sweeps/LFOs move in Hz, not octaves. |
| Filter envelope | Linear **in octaves** over DECAY, then stops dead. | "wah" rather than a snap; a corner at the end of the sweep. |
| Amp envelope | Attack linear; decay `S+(1−S)e^{−4x}` then **jumps to S** (1.8 % of 1−S step, visible in `amp_contour.svg`); release `e^{−5x}` then **hard cut at 0.7 %**. | Small discontinuities; audible on long sustains/releases in quiet passages. |
| Pitch | Per-note re-seeded ±2.2 ¢ random target walk; chains fixed ±0.8 ¢; OSC 2 always ×1.01 (**+17 ¢**). | Permanent chorus between the chains; "random pitch LFO" rather than a VCO. |
| CPU | 113 ns per voice-sample (both chains) **[MEASURED]**. | 16 voices = 10.2 % of a 256-frame budget. |

What is good and kept: band-limited oscillators (no digital fizz), per-note random phase (real VCOs free-run), the
inline RT-safe ladder architecture, block-ramped control, steal-tail crossfades, the whole panel.

---

## 3. Oscillators

**[DOC]** Model D oscillators are three independent, non-synchronous sawtooth cores; triangle and rectangles are
derived from the saw by waveshaping (Folkman). They free-run: a key press does not reset them.

**[MEASURED]** (`synth_lab moogsaw`, real Voyager VCO recordings, `moogsaw*.txt`, `saw_signature.svg`):

- At 98 and 220 Hz, relative to a textbook 1/k saw normalised at the fundamental: **H2 −1.7 dB, H3 −2.5 dB, H4…H40
  a flat ≈ −3.0 dB.** Put the other way round: the analog saw carries a **+3 dB heavier fundamental**, H2 +1.3 dB,
  H3 +0.5 dB, and is textbook above. Both takes agree to 0.3 dB. The averaged period shows the curved, sinusoid-like
  rise the paper describes.
- An f0-independent **output droop** on top: flat to ~5 kHz, −3.5 dB at 9.4 kHz, −10 dB at 15 kHz. Fitted
  (harmonic k of each high take against harmonic k of the 98 Hz take, so the shape cancels): 2nd-order Butterworth
  corner **9.4 kHz, 0.80 dB rms error** over 50 points (a 1st-order fit is worse, 1.24 dB). Part of the > 14 kHz
  roll-off may be the recording interface; the 5–12 kHz part cannot be.
- The reset is faster than the recording can resolve (10–90 % fall < 2 samples at 44.1 kHz).

**Caution [DOC]:** the recordings are a Voyager, whose VCO descends from the Model D core. We model the Moog-family
character they show, not a claim that every Model D measures identically.

**Model [DSP]:**
- Phase accumulator per VCO at **2× the output rate**; saw = `2φ−1` minus a 2-sample **PolyBLEP**; square =
  comparator on the core (two BLEPs); triangle = folded core with PolyBLAMP corners; sine exact.
- The measured low-harmonic signature is added to the saw as a smooth periodic curve (harmonics 1–3 only, fitted in
  sine *and* cosine, so phase — and therefore the waveform's peak shape that drives the ladder — is also matched).
  Result: `H2 −1.7, H3 −2.5, H4… −3.0 dB` (`osc.txt`) — the Voyager numbers.
- Output droop: 2nd-order Butterworth at 9.4 kHz on every waveform (they share the output stage) **[DESIGN: apply to
  all waves]**.
- Half-band IIR decimator (the SR-1's 8-coefficient HIIR design: −99 dB stopband, flat to 20 kHz).

**Aliasing [MEASURED]** (`osc_alias.csv`, `alias_*.svg`): non-harmonic energy −95 dB (41 Hz) … −63 dB (5 kHz saw);
worst single alias line −70 dB at a 5 kHz fundamental, ≤ −85 dB below 1 kHz. Lehtonen et al. put audibility at
0–41 dB below the fundamental: we are 29–70 dB beyond it. CLASSIC measures cleaner (−85…−100 dB) **because it stops at
9–12 kHz**; the ANALOG VCO keeps harmonics to 19–20 kHz on every note (`brightness_*.svg`). 4-point BLEP / 4×
oversampling were considered and rejected: the remaining aliases are already inaudible and would cost ~30 % more.

**Tuning [MEASURED]:** a card with no calibration residue is exact to ±0.001 ¢ at 55 Hz … 3.5 kHz.

---

## 4. Mixer and gain staging

**[DOC]** The Minimoog mixer sums the oscillators into the filter; the filter input can be overdriven by the
oscillators alone; players set volumes around 5 for clean and push toward 10 (or loop the output into the external
input) for the fat, compressed sound. Folkman documents **audible IMD when mixing two or more signals into the filter**
and a factory mod to reduce it — so the "thickness" of stacked oscillators is partly the ladder input pair
saturating on their sum. The mixer itself is linear resistive/op-amp summing until its rails; the modular CP3's
asymmetric-rail clipping is a separate, modular-only colour.

**Model:**
- **[DSP]** Mixer is linear. All saturation happens where the documents put it: the ladder's input differential pair
  (`tanh(x − k·y4)`) and its stages. Two VCOs in one chain therefore drive the ladder with their *sum*: peaks rise when
  they are in phase and fall when they are not, so the beating modulates saturation and IMD — not a saturation
  plug-in after a clean mix.
- **[DESIGN]** New **DRIVE** knob = mixer level into the ladder, exponential (audio-taper) 0.08 … 4.8 in 2·Vt units.
  Default 40 % (≈ 0.41: a sine shows ~2 % THD). Below 40 % it behaves like a real mixer volume (quieter and cleaner:
  DRIVE 0 = −14.5 dB, 0.07 % THD). Above 40 % a post-VCA make-up rides the output down along the saturation curve
  `m/√(1+(m/1.2)²)`, so turning it up changes character, not loudness (+1.9 dB over 40→100 %). The make-up never
  boosts: an earlier version did below the default and made self-oscillation 16 dB louder at DRIVE 0 (caught in the
  listening renders).
- **[DESIGN]** New **DETUNE** knob: each oscillator becomes a free-running VCO pair; the four VCOs of a voice spread
  evenly over the DETUNE width (A1 −½, B1 −⅙, A2 +⅙, B2 +½), 0 … 25 ¢ (squared law, default 45 % = 5.1 ¢). Evenly
  spread because on SUB both chains always sound together: coincident VCOs at a random phase can cancel for seconds.
  The pair is loudness-normalised (−3 dB each), like a player trimming two mixer volumes.

**[MEASURED]** (`voice.txt` §2, `drive_*.svg`), 110 Hz sine, filter 1.1 kHz: THD 0.07 / 0.53 / 4.1 / 12.8 / 24 / 28 %
at DRIVE 0 / 25 / 50 / 65 / 80 / 100 %, H3 dominant — progressive, no knee. With RESO 55 % the same knob runs
0.04 → 16 %, because resonance steals input-pair headroom.

---

## 5. Transistor ladder

**[DOC]** Four buffered differential-pair stages, each `dy/dt = ωc(tanh(in) − tanh(y))` in 2·Vt units; the input pair
sees `input − k·output`; small signal `1/((1+s/ωc)^4 + k)`, oscillation at k = 4, passband gain `1/(1+k)` (−14 dB at
k = 4 — the Moog's well-known bass loss with EMPHASIS). Large signals lower the effective cutoff (Zavalishin's
"cutoff reduction") and compress resonance. The Minimoog's filter is calibrated by ear while self-oscillating.

**Candidates** (`synth_lab ladders`, `ladder_compare.txt`, plots `ladder_*.svg`), same units and nonlinearity:

| | Small-signal error vs analog (fc ≤ 16 kHz, k ≤ 3.6) | Self-osc pitch vs Newton ref. at 12 kHz | THD vs Newton ref. | Cost / internal sample |
|---|---|---|---|---|
| A Huovilainen (Euler, ½-sample delay, tuning polys), 2× | ≤ 2.4 dB | −17 ¢ | within 0.3 dB | 44 ns |
| **B ZDF/TPT trapezoidal, one-pass secant solve, 2×** | **≤ 1.7 dB** (bilinear warping near 20 kHz only) | **+13 ¢** | **within 0.3 dB** | 62 ns (32 ns when two run interleaved) |
| B at 1× | 6–9 dB | | | |
| C Newton–Raphson ZDF, converged, 8× (reference) | — | — | — | 1.7 µs |

All four agree with each other in THD (e.g. 110 Hz sine, fc 1 kHz: 0.10 / 2.5 / 9.9 / 23.6 % at input 0.1 / 0.5 / 1 /
2), which is the reassuring part: the nonlinearity is the physics, not the solver. **B was chosen [DESIGN]**: exact
small-signal tuning without tables, no delay in the loop (stable under audio-rate cutoff FM, k up to 6, input ±50 —
peak output 1.2, finite), and it tracks self-oscillation best at high cutoff. Its cost problem (division latency) is
solved by running chain A and chain B interleaved — the CPU overlaps them (63 ns for both vs 62 ns for one).
Rejected: 1× (cutoff error up to 9 dB, near-Nyquist resonance wrong); full Newton (27× the cost, identical results
at 2×); D'Angelo's model (same large-signal structure as B with explicit delay; nothing to gain over ZDF).

**Calibration [DOC → DSP]:** the large-signal loop oscillates below its small-signal cutoff (−36 ¢ at k 4.4 in every
model, reference included). As the Folkman procedure trims the filter against A-440 *while oscillating*, the voice
adds `96.8·(k−4) − 24.8·(k−4)²` cents above k = 4 (least-squares fit, `selfosc.txt`).

**Mapping [DOC → DESIGN]:**
- RESO → `k = 4·res/0.75`: regeneration starts at ¾ of the knob (Folkman: EMPHASIS 7–8), full knob = k 5.33.
- Passband: half the `1/(1+k)` loss is given back after the ladder (√(1+k), capped at k 4) **[DESIGN]** — the bass
  still thins with resonance, as on the real filter, but not by 14 dB.
- CUT → **exponential, 20 Hz · 2^(10·knob) at C3** (1 V/oct). Key tracking **2/3** (the Minimoog's switch L).
- Level-dependence is emergent, not programmed (`filter_level.txt`, `filter_vs_level_*.svg`): at k 3.5 the resonant
  peak is +3 dB for a 0.05 input and gone at input 1; at k 0 the −3 dB point slides from ~500 Hz toward 300 Hz at
  input 3.

**Numerics:** Lambert continued-fraction tanh (error < 2·10⁻⁷, one divide gives both tanh and the secant slope);
coefficients re-aimed every 16 output frames and ramped per sample; knob moves smoothed (~5 ms); states flushed below
10⁻²⁰; any non-finite state resets the voice at the block end (`testNaNRecovery`).

---

## 6. Contours (envelopes)

**[DOC]** Moog contours are capacitor charge/discharge: exponential curves, attack 1 ms–10 s, decay 4 ms–35 s;
filter-contour rise "as short as 10 ms". Both contours are ADS(R) shapes in *control voltage*, so a filter contour
moves the cutoff exponentially in octaves.

**Model [DSP/DESIGN]** — the classic knob→seconds laws are kept so every knob means what it meant:
- Attack: RC charge toward 1.3, turning at 1.0 (reaches the peak exactly at ATTACK; fast start, rounded top).
- Decay: exponential toward SUSTAIN, τ = DECAY/4 (≈ 98 % at DECAY — the classic's timing) and no step at the end.
- Release: discharge toward −0.004, so it reaches true zero in finite time (≈ RELEASE) with no final cut; the voice is
  freed at 1.15 × RELEASE or as soon as both contours are done (earlier than before for short notes).
- Filter contour: ENV/F.DEC keep their meaning (octaves travelled from CUT; F.DEC = its time). A pluck (negative ENV)
  now rises from the closed position to CUT over the chain's ATTACK (the Moog contour's rise), then falls as an RC
  discharge — fast then slow — instead of a straight line that stops (`filter_contour.svg`). Positive ENV = RC charge.
- Timing **[MEASURED]** (`voice.txt` §3): peak at 104 ms for a 105 ms ATTACK, sustain 0.403 for 0.40, −60 dB 584 ms
  after gate-off for RELEASE 650 ms. Retrigger semantics unchanged (new note = new voice; stolen voices crossfade).

---

## 7. VCA and output

**[DOC]** Two transistor VCAs, gain set by their current sources, trimmed for no thump. A differential-pair VCA
applies tanh to the *signal*; its control current scales the result — so VCA colour depends on signal level, not on
the envelope.

**Model [DSP]:** AC coupling (5 Hz) after the ladder — DC never reaches the VCA, so contours cannot thump; then
`env · H·tanh(x/H)` with generous headroom (H = 2.2 ladder units: nearly transparent at normal levels, rounding only
resonant peaks and hot drive). Level matched to the classic default patch (±1.5 dB, `voice.txt` §1).

---

## 8. Component variation and movement

**[DOC]** Well-designed VCOs drift a few cents over tens of degrees; Moog issued mods for "tracking and pitch
stability"; the service procedure tunes to zero beat. Nothing documents a random pitch LFO.

**Model [DESIGN within DOC magnitudes]** — per voice slot, a persistent "voice card" (`VoiceCard`), advanced by the
render clock even between notes:
- calibration residue per VCO ±0.8 ¢; tracking error ±0.35 ¢/octave from C4;
- thermal wander: Ornstein–Uhlenbeck, board-common (τ 60 s, σ 0.8 ¢) + per VCO (τ 20 s, σ 0.45 ¢);
- short-term instability: OU τ 0.15 s, σ 0.12 ¢ per VCO;
- filter calibration ±3 %, regeneration ±2 %, contour capacitors ±3 %.

**[MEASURED]** (`voice.txt` §6, `drift.svg`): one VCO held 28 s moves σ 0.2–0.4 ¢, 0.12 ¢ between half-second
windows, and two voice slots sit at +1.05 / −1.41 ¢. Alive before detuned. Deliberately **not** modelled: crackle,
bleed-through, key thump, osc-3 cross-modulation, HF tracking droop — all documented as faults a service fixes.

---

## 9. Coherence: why it behaves differently (not just "warmer")

- The saw carries a heavier fundamental and stays open to ~20 kHz on every note, then rolls off like a real output
  stage — fuller bass *and* more air than the classic tables.
- The mixer level decides how hard the ladder's input pair works; resonance competes for the same headroom; the
  filter's cutoff and resonance sag and compress with level. That is why DRIVE gets *denser* rather than "distorted",
  and why resonance sounds part of the note rather than on top of it.
- Stacked VCOs are summed *before* the nonlinear ladder, so their beating moves the saturation and the IMD.
- Contours are RC curves in control voltage, so plucks snap and bloom instead of sweeping linearly.

---

## 10. Controls, defaults and compatibility

- FILT page (SUB engine only) gains slots 4/5/7: **DRIVE**, **DETUNE**, **VOICE** (ANALOG / CLASSIC). DRIVE and DETUNE
  are LFO/MAP targets (`sound-t-filt-drive/-detune`). No transistor, oversampling or tolerance parameters exposed.
- **Old projects and presets** (no `subVoice` in the file) load **CLASSIC** and sound exactly as saved (invariant 7).
  Verified end-to-end on the Linux instrument (a project without the new keys loads VOICE CLASSIC, DRIVE/DETUNE "—");
  the SR-1 test reproduces its pre-change numbers exactly (crest 2.215 → 2.189) on the classic stimulus.
- New tracks start ANALOG: CUT 84/80 (the classic defaults' 6.7/5.2 kHz on the new knob law), ENV −2.5 oct (the RC
  pluck falls faster, so the shallower depth keeps the sustain as open as the classic default), DRIVE 40, DETUNE 45.
- Switching VOICE converts both CUT knobs so the filter stays at the same frequency (at C3) — a fair A/B on any track.
- Other engines (WAVE, SMPL, GRAN, FM, MIDI) are untouched.

---

## 11. Real-time behaviour and CPU

No allocation, locks or unbounded loops in `AnalogVoice.render`; one fixed-cost pass per sample; per-block pitch
update and hygiene. **[MEASURED]** (`bench.txt`, this machine, one core, 256-frame blocks, full `VoicePool.render`):

| | ns per voice-sample | 16 voices avg | 16 voices worst block |
|---|---|---|---|
| CLASSIC | 113 | 544 µs (10.2 % of 5.33 ms) | 0.65 ms |
| ANALOG, one VCO per chain | 174 | 794 µs (14.9 %) | 0.86 ms |
| ANALOG default (VCO pairs) | 183 | 830 µs (15.6 %) | 1.04 ms |
| ANALOG, RESO 85 % + live cutoff sweeps on all tracks | 182 | 823 µs (15.4 %) | 1.08 ms |

≈ 1.6× the classic voice. The first version cost 224 ns: whole-struct copies in the VCO path; fixing them saved 20 %.
Hotspot is the ladder's division-latency chain (5 sequential divides per internal sample), hidden by A/B interleaving.
The instrument's own headroom test (`tests/bench.c`, demo pattern) stays at 38× real time.

---

## 12. Validation summary

`synth_lab`: `moogsaw` (reference data), `osc`, `ladders`, `selfosc`, `filterlevel`, `voice`, `bench`, `scan`;
`python3 plot.py` draws `results/plots/*.svg`. Core unit tests `AnalogVoiceTests` (7): classic default, note → exact
silence and voice freed, 16 extreme corners finite and ≤ 0 dBFS after the master, tuning ±0.05 ¢, NaN recovery,
VOICE cutoff round trip, regeneration threshold. `voice.txt` §5: 192 extreme cases (CUT/RES/DRIVE/DETUNE corners ×
MIDI 12–120 × 4 waves) all finite. Fast repeated chords with voice stealing: largest sample step 0.15 vs 0.43 classic.

Test changes: `tests/desk.c` pitch detector now climbs to its correlation peak (the old "first lag above 92 %" was
biased 2 % sharp on rounder tones; pitch itself is exact). `tests/tape.c` pins its stimulus to the classic tone its
crest-factor check was designed around (the rounder ANALOG tone's crest can rise through tape phase shift).

---

## 13. Listening tests

`~/Music/Polyharmonicon Subtractive listening tests/` — rendered by the real instrument (C bridge, sequencer, TAPE
OFF), A = CLASSIC, B = ANALOG on the same panel, every take loudness-matched to −20 LUFS. `README.txt` there says
what to listen for. `synth_lab/render_listening.sh` re-renders everything (~1.5 min).

## 14. What only ears can decide

Default DRIVE (40) and DETUNE (5 ¢); key-tracking 2/3; the 2nd-order 9.4 kHz droop (measured on a Voyager, maybe a
touch dark for a Model D); half-compensated resonance bass loss; ENV −2.5 oct default; whether the drift is enough.
