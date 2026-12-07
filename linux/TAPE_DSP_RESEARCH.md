# SR-1 tape path — research, model and measurements

The SR-1 is the stereo tape machine on the right of the desktop faceplate. With TAPE ON, the instrument's output is
recorded through a model of a **pristine, professionally aligned late-1960s/1970s 2-inch studio machine** and played
back. Examples of that class are the Ampex MM-1000/MM-1200, Studer A80, 3M M79 and MCI JH-16, running 456-class
"standard bias" tape. The target is a machine that sounds clean at sensible levels and dense when hit hard. It is not
lo-fi, cassette or damaged tape.

Every claim below is tagged:

- **[DOC]**: documented behaviour, from manufacturer data, standards, measurements or the physics literature.
- **[DSP]**: our approximation of a documented behaviour.
- **[DESIGN]**: a subjective or product choice, including numbers picked within a plausible range where no single
  documented value exists.

Code: `Packages/PolyharmoniconCore/Sources/PolyharmoniconCore/SR1Tape.swift` (DSP) and
`Packages/PolyharmoniconLinux/Sources/PolyharmoniconInstrument/TapeMachine.swift` (host: meters, RECORD).
Lab: `linux/tape_lab/`, which holds the measurement tool, the physics study, the fits, the plots and the listening
renders.

---

## 1. Sources consulted

Primary and technical sources read during this work:

1. **EMTEC/BASF *Studio Master 911* technical data sheet** (2006), fullcompass.com/common/files/6764-SM911.pdf.
   SM911 is a 456-class standard-bias studio tape. It gives MOL at 3 % and 1 %, SOL10 and SOL16, THD3 at the
   reference level and at +4 dB, bias noise (A-weighted and CCIR), print-through and saturation flux at 30, 15 and
   7.5 ips. It also lists the test head gaps (Studer: 7 µm record, 3 µm playback) and the equalisations. **This is the
   main calibration source.**
2. **Quantegy 456 Grand Master technical data** (03/2003), stereo-hifi.com/wp-content/uploads/2017/10/Quantegy_456.pdf.
   Coercivity 320 Oe (25.5 kA/m), retentivity 1500 G, 12.7 µm oxide, THD3 0.1 % at reference, 3 % at +12.3 dB,
   modulation-noise ratio −76 dB, print-through −55 dB.
3. **J. Chowdhury, "Real-time Physical Modelling for Analog Tape Machines", DAFx-19**,
   dafx.de/paper-archive/2019/DAFx2019_paper_3.pdf. Covers the Jiles–Atherton hysteresis equations, the RK4 solver,
   Langevin numerics, the playback loss terms (spacing e^(−kd), thickness (1−e^(−kδ))/kδ, gap sin(kg/2)/(kg/2), with
   k = 2πf/v) and the oversampling requirement.
4. **J. Pope (CCRMA), "Magnetic Recording: Analog Tape"** lecture notes, ccrma.stanford.edu/~jay/…/Lecture7. Covers
   the physics of record and playback, the 6 dB/oct playback differentiation, why AC bias linearises, self-erasure,
   spacing loss (54.6 dB per wavelength of separation), gap loss, head bump as a head-length/wavelength effect, and
   typical gap lengths.
5. **Jack Endino, "Response curves of analog recorders"**, endino.com/graphs. These are measured responses of real
   multitracks (Ampex MM1200, Otari MTR-90/100, Studer A827, MCI, Tascam) at 15 and 30 ips. Head-bump positions move
   one octave per speed doubling, and 30 ips LF roll-off varies a lot between machines.
6. **IASA TC-04 §5.4.10, replay equalisation** (iasa-web.org) and related references. They give the time constants:
   NAB 15 ips 3180 + 50 µs, IEC1/CCIR 15 ips ∞ + 35 µs, AES/IEC2 30 ips ∞ + 17.5 µs. There is no NAB standard at
   30 ips.
7. **Ampex MM-1200 specifications** (historyofrecording.com, vintagedigital.com.au): flutter at 15 and 30 ips is
   0.04 % NAB-weighted and 0.08 % DIN-weighted peak.
8. **Studer A80 / A800 data** (reel-reel.com, UA Studer A800 manual, analogsoundware): A80 wow and flutter is 0.04 %
   (DIN 45507) at 15 ips. A800 response is 30 Hz–20 kHz ±2 dB at 15 ips and 50 Hz–20 kHz ±2 dB at 30 ips.
9. **Scrape flutter**: Sound On Sound glossary, Wikipedia "Wow and flutter measurement", audiomasterclass. Scrape
   flutter is stick-slip vibration of the tape across heads and guides, with resonances at about 3–10 kHz. It shows
   up as modulation noise and sidebands, and pro machines damp it with rollers.
10. **US patent 4,490,691 and related headroom-extension patents**: the 3180 µs (+3 dB at 50 Hz) record boost causes
    low-frequency tape saturation.
11. **Mikkonen, Wright, Moliner, Välimäki, "Neural modeling of magnetic tape recorders"**, DAFx-23
    (arxiv 2305.16862). The measured delay trajectories of real transports contain both cyclic and stochastic
    components, and the paper splits a tape recorder into lumped hysteresis + filtering, a fluctuating delay, and
    additive noise.
12. Tape-bias background: Wikipedia "Tape bias" (history, AC versus DC bias, bias frequencies) and alignment notes
    (Barry Rudolph, analogrules.com). The 456 recommendation is 3–3.5 dB overbias at 10 kHz at 15 ips.

Background textbooks the design relies on, which were **not re-read in this session**: Mee & Daniel, *Magnetic
Recording Technology*; Bertram, *Theory of Magnetic Recording*; Jorgensen, *The Complete Handbook of Magnetic
Recording*. In particular, the idea that AC-biased recording is an anhysteretic-remanence process comes from these;
a brief AC-bias analysis in IEEE Trans. Magn. (doc. 1161630) states the same.

---

## 2. Physical phenomena, and what they do to sound

### 2.1 Magnetisation, hysteresis, bias

- **[DOC]** Tape coating is acicular γ-Fe₂O₃, with coercivity ≈ 25 kA/m and remanence ≈ 1450–1500 G for 456/SM911.
  Unbiased recording follows the hysteresis loop. Small signals cannot beat the switching threshold, which gives a
  dead zone and crossover distortion of more than 10 %.
- **[DOC]** AC bias adds a large high-frequency (≈ 100–400 kHz) field to the signal. As a tape element leaves the
  record-gap trailing edge, the bias field decays over a few bias cycles. The element is left at the **anhysteretic
  remanence** for the signal field present at that instant. Linear sensitivity rises by more than 10×.
- **Key consequence for the model.** The signal changes negligibly during the few µs an element takes to leave the
  gap, so **the recorded remanence is a memoryless function of the instantaneous record field**. Hysteresis sets the
  *shape* of that function, but it gives the audio signal no memory. Everything with memory is linear and spatial:
  record-zone averaging, self-demagnetisation, head losses.
- **[DOC]** Bias setting trades sensitivity, HF response, MOL, noise and distortion against each other. Standard
  practice for 456 is to peak the 10 kHz output and then overbias by 3 dB (15 ips) or 1.5 dB (30 ips). Overbias
  lowers distortion and HF sensitivity. The SM911 figures are at that recommended bias.

**Our own physics check** (`tape_lab/ja_bias_study.c`, **[DSP]** study). We simulated a Jiles–Atherton particle
(Chowdhury's constants; k ≈ 456's coercivity) passing a gap field carrying signal + real AC bias. The bias was
integrated with RK4 at 64 steps per bias cycle, and the remanence left afterwards was read out:

| bias field (kA/m) | 0 | 10 | 30 | 80 | 150 |
|---|---|---|---|---|---|
| small-signal sensitivity (relative) | 0.09–0.25 | 2.6 | 1.55 | 0.80 | 0.50 |

- Bias raises sensitivity by 10–30× and removes the dead zone. Past the peak, more bias (overbias) lowers
  sensitivity, as documented.
- The resulting transfer curve is odd, smooth and memoryless.
- **But** Langevin/JA anhysteretic curves have a far softer knee than real tape. In the JA result, THD3 grows only
  ≈ A^1.3 below MOL; the SM911 data grows ≈ A^2.4 (15 ips) to A^3 (30 ips). JA's soft-magnet Langevin law does not
  describe single-domain, square-loop tape particles. **So the curve shape is calibrated to the tape data, not to JA
  constants.**

### 2.2 Saturation, compression, and why treble saturates first

- **[DOC]** SM911, 1 kHz: THD3 is 0.10 % at the reference (320 nWb/m), 0.25 % at +4 dB, 1 % at +9 dB and 3 % at
  +12.5 dB (15 ips). At 30 ips it is 0.04 %, 0.17 %, 1 % at +10 dB and 3 % at +13 dB. So 30 ips is cleaner at normal
  levels, but its knee is harder and both speeds reach MOL at nearly the same level.
- **[DOC]** Distortion is dominantly **third harmonic**, which is why datasheets specify THD3. Even harmonics come
  mainly from asymmetry in the electronics or heads.
- **[DOC]** Saturation flux is 2320 nWb/m, which is 7.25× (+17.2 dB) the 320 nWb/m reference.
- **[DOC]** Saturation output at high frequency is lower than at 1 kHz:
  - 15 ips: SOL10 +10.5 dB, SOL16 +7.5 dB.
  - 30 ips: SOL10 +11.5 dB, SOL16 +9.0 dB.
  - The twin-tone MTL at 16 kHz is +3.0 dB (15 ips) and +4.5 dB (30 ips).
  - This comes from short-wavelength self-demagnetisation and bias erasure, plus the record-EQ treble boost needed to
    reach the standard flux. Loud cymbals and transients therefore compress before the midrange does.
- **[DOC]** The NAB 3180 µs characteristic records bass hotter (+3 dB at 50 Hz, more below) and cuts it again on
  playback. So at 15 ips NAB, deep bass saturates earlier; the patent literature calls this a known LF saturation
  problem. 30 ips (AES) has no LF time constant.

### 2.3 Speed: 15 versus 30 ips

- **[DOC]** Wavelength λ = v/f doubles at 30 ips. As a result:
  - Head bumps move up one octave (Endino: MM1200 at 15 ips has its bump at 35–40 Hz; at 30 ips it is +1.5 dB at
    100 Hz with a roll-off below 85 Hz).
  - Gap and spacing losses (∝ 1/λ) move up an octave, so the HF extension is better.
  - Rotating-part flutter frequencies double.
- **[DOC]** Noise is lower at 30 ips. SM911 bias noise (A-weighted) is −63.5 dB at 30 ips versus −60.5 dB at 15 ips.
  Low-level distortion is also lower (THD3 0.04 % versus 0.10 %).
- **[DOC]** 30 ips raises "asperity" low-frequency noise, and many 30 ips machines have a weaker extreme low end
  (A800: 50 Hz–20 kHz ±2 dB at 30 ips, versus 30 Hz–20 kHz ±2 dB at 15 ips).
- **[DOC] (engineering folklore, widely repeated):** 15 ips is favoured for rock because of the fat low end and head
  bump; 30 ips for fidelity.

### 2.4 Heads and equalisation

- **[DOC]** Playback voltage ∝ dΦ/dt, a 6 dB/oct rise that the playback EQ integrates away. The standard time
  constants define the recorded flux characteristic, and an aligned machine is flat within ±1–2 dB to 18–20 kHz.
  Losses:
  - spacing e^(−kd), i.e. 54.6 dB per wavelength of separation
  - gap sin(kg/2)/(kg/2), with g ≈ 3 µm
  - thickness (1−e^(−kδ))/kδ
- **[DOC]** Head bump is the playback head's finite pole-piece length relative to λ. The largest peak comes where λ is
  about twice the pole length, a dip where they are equal, then a decaying ripple over a couple of octaves above that.
  It is a *playback* phenomenon, so it acts after the tape's nonlinearity.

### 2.5 Transport

- **[DOC]** Pro machines of the era: A80 0.04 % at 15 ips; MM-1200 0.04 % NAB-weighted and 0.08 % DIN, weighted peak.
- **[DOC]** Real delay trajectories contain periodic components (capstan, pinch roller, idlers, reels) and stochastic
  ones (tension, friction, servo).
- **[DOC]** Scrape flutter is 3–10 kHz stick-slip; its audible product is modulation noise.
- **[DOC]** Both channels ride the same tape. They share one speed variation; only azimuth and skew differ between
  tracks, as tiny time offsets.

### 2.6 Noise and other imperfections

- **[DOC]** Bias noise: SM911 on a ¼-inch 2-track head is −60.5 dB(A) re 320 nWb/m at 15 ips and −63.5 dB(A) at 30
  ips. Narrower tracks are noisier, roughly 10·log(width); a 2-inch 24-track track is 1.8 mm against 2.6 mm here.
- **[DOC]** Modulation noise: 456 has a modulation-noise ratio of −76 dB. It is the grain the signal itself carries.
- **[DOC]** Print-through is −55 to −58 dB. It appears as pre- and post-echo roughly one reel wrap (≈ 1–2 s) away,
  and only on stored tape.
- **[DOC]** Crosstalk is mostly between adjacent tracks at low frequencies, and is relevant to multitrack overdubs.

### 2.7 Electronics

- **[DOC]** Record and playback amplifiers of the era were discrete, often transformer-balanced (MM-1000/1200, A80).
  They clip well above tape MOL, at about +24–28 dBu against a reference of about +4–8 dBu. Their distortion at
  operating level is low and mainly second harmonic.
- **[DOC]** Transformers distort at low frequencies and high levels, because core flux ∝ ∫V dt ∝ V/f. They also
  AC-couple, so there is no DC path.

---

## 3. What matters perceptually, and what is a gimmick

Heard and worth modelling:

- level-dependent third-harmonic saturation with the right knee
- treble saturating before the mids (cymbals and transients soften)
- 15 ips NAB bass saturating earlier
- head bump plus low-frequency contour, which differs clearly per speed
- the gentle top-end roll-off and its level dependence
- subtle, correlated wow and flutter that you feel rather than hear
- hiss at a realistic level
- hitting the tape harder lowers the relative noise floor

Real but negligible, or harmful, in this product:

- **Print-through**: needs one to two seconds of look-ahead latency for the pre-echo, and it is a storage artefact of
  a tape on a shelf.
- **Dropouts and damage**: explicitly out of scope; this is a well-maintained machine.
- **Cross-talk between L and R**: they need not be adjacent tracks, and it would only narrow the stereo image.
- **Erase and bias remnants**: inaudible on a working machine.
- **Scrape flutter as FM**: its audible product is folded into modulation noise.
- **Explicit hysteresis loop on the audio signal**: see §2.1. On a biased machine it is a modelling error that
  produces an under-biased, cassette-like smear.

---

## 4. The model (signal path)

Per channel; the transport is shared by both channels.

```
input (post master fader)
 │ sanitize (NaN/Inf→0, clamp ±64) × record gain (DRIVE, smoothed 25 ms)
 │ input coupling (4 Hz HP)                                             [DOC→DSP]
 │ NAB LF record boost (s+ω₅₀)/(s+ω₁₂), 15 ips only                     [DOC→DSP]
 ▼ ── 2× (half-band A, 8 coefs, −99 dB) ── 4× (half-band B, 6 coefs, −115 dB) ──
 │   record amp: +H2 term, soft limit at +21.6 dB re ref                [DOC→DSP, amount DESIGN]
 │   HF emphasis E(s) = (1+s/ωz)/(1+s/ωp)                               [DSP, fitted to SOL10/SOL16]
 │   magnetic transfer y = x / (1+|x/s|^p)^(1/p)  (table, 8192 pts)     [DSP, fitted to THD3 data]
 │   de-emphasis E⁻¹                                                    [DSP]
 │   residual HF loss (2nd-order LP, 27.5 / 40 kHz)                     [DOC→DSP]
 ▲ ── back to 2× ──
 │   playback amp H2 term                                               [DESIGN]
 │   transport delay: 4-point Hermite, τ(t) shared L/R, ± azimuth weave [DOC→DSP]
 ▼ ── back to 1× ──
 │ modulation noise: y·(1+m(t)), m band-limited                         [DOC→DSP]
 │ + hiss (white → +6 dB treble tilt → HF LP), independent per channel  [DOC→DSP]
 │ NAB LF playback cut (exact inverse), head contour HP, bump, dip      [DOC→DSP]
 │ output transformer: y − k·φ³, φ = 10 Hz low-passed y                 [DSP, amount DESIGN]
 │ output coupling (3 Hz HP) × playback trim (= 1/record gain)
 ▼ on/off and speed cross-fades (40 ms), then meters and RECORD
```

Why this ordering is physically motivated rather than "EQ → tanh → wow → hiss":

- The only strong nonlinearity sits between record EQ and playback EQ, as on the machine. Bass and treble reach it
  pre-emphasised, so they saturate earlier. The harmonics it creates are de-emphasised afterwards, which is why tape
  distortion sounds smooth.
- Head bump and contour act after saturation (playback), so the bump does not drive the tape harder.
- Hiss is added before the playback EQ, as it is on the tape, so it inherits the playback shaping and the NAB LF cut.
- DRIVE acts as the record level with the playback trimmed by the inverse amount, so it changes the character and
  keeps the loudness. As a physical consequence, hitting the tape harder lowers the relative hiss.

---

## 5. How DRIVE coordinates the model

DRIVE is **one physical variable: the record level into the tape.** Everything else follows from the physics above;
nothing is faked on the side.

- **[DESIGN]** Mapping: DRIVE 0 is −12 dB, the default 0.4 is 0 dB and 1.0 is +16 dB relative to the reference level.
  The taper is linear in dB on each side of 0.4.
- **[DESIGN]** Calibration: a −26 dBFS RMS sine at the machine input with DRIVE 0.4 is the reference level (0 VU).
  Polyharmonicon's mix at the default master level (0.6) then reads about −2.5 VU on average, with transient peaks
  10–15 dB higher, as on a sensibly lined-up desk. The master fader feeds the tape, as on a console, so turning the
  master up also drives the tape harder.
- As DRIVE rises, these follow automatically:
  - third-harmonic density rises, from ≈ A² growth to MOL
  - compression rises (the 1 kHz fundamental is −0.6 dB at +12 dB tape level, −3.5 dB at +20)
  - treble compresses earlier (10 kHz −2.8 dB and 16 kHz −5.3 dB at +12 dB, 15 ips)
  - at 15 ips, deep bass compresses earlier than the mids
  - hiss falls relative to the music
  - transients round off
- Flutter and head response do **not** change with DRIVE. They are mechanical; the old SR-1 wrongly deepened wow with
  drive.

---

## 6. Constants per speed, and their provenance

| | 15 ips (NAB) | 30 ips (AES) | tag |
|---|---|---|---|
| transfer curve s, p | 7.15, 2.44 | 6.55, 2.92 | [DSP] least-squares fit to SM911 THD3 (< 1 dB rms). s = 7.15 ≈ saturation flux / reference (7.25) is an independent check |
| HF emphasis zero / pole | 5.02 / 30 kHz | 6.51 / 30 kHz | [DSP] fit so the curve's HF saturation matches SOL10/SOL16 relative to the 1 kHz saturation level |
| LF record/playback EQ | NAB 3180 µs, boost limited at 12 Hz | none | [DOC] standard; the 12 Hz limit is [DESIGN] |
| head contour HP | 22 Hz, Q 0.62 | 33 Hz, Q 0.65 | [DOC] ranges (A800, Endino); exact values [DESIGN] |
| head bump / dip | +2.0 dB @ 48 Hz, −0.6 dB @ 104 Hz | +1.6 dB @ 95 Hz, −0.7 dB @ 205 Hz | [DOC] octave scaling, magnitudes within measured machines; exact [DESIGN] |
| residual HF LP | 27.5 kHz Q 0.65 (−2 dB @ 20 kHz) | 40 kHz (−0.9 dB @ 20 kHz) | [DOC] spec envelope → [DSP] |
| hiss, A-weighted re ref | −59 dB | −62 dB | [DOC] SM911 bias noise, narrowed to a 2-inch track width |
| hiss tilt zero / pole | 3 / 6 kHz | 6 / 12 kHz | [DSP] noise spectrum moves up with speed |
| capstan / roller | 4.85 Hz (0.008 %), 3.2 Hz (0.005 %) | 9.7 / 6.4 Hz, same deviation | [DOC] frequency ∝ speed/diameter; diameters (25 / 38 mm) [DESIGN] |
| reels | 0.55 + 0.78 Hz, 0.0045 % | 1.1 + 1.56 Hz, 0.003 % | [DESIGN] mid-pack radius |
| stochastic drift / flutter | 0.006 % rms < 0.9 Hz; 0.004 % rms 3–30 Hz | 0.004 % < 1.8 Hz; 0.0035 % 6–60 Hz | [DOC] both kinds exist; amounts [DESIGN] |
| azimuth weave (L−R time) | 1.0 µs rms | 0.5 µs rms | [DOC] skew time ∝ 1/speed; amount [DESIGN] |
| modulation noise | 0.025 % rms, 150 Hz–3 kHz | same, 300 Hz–6 kHz | [DOC] 456: −76 dB; [DSP] |
| L/R alignment mismatch | R bump +1.5 %, R HF corner −1.5 % | same | [DESIGN] no two channels align identically |
| record H2 / playback H2 / transformer k | 0.0005 / 0.0004 / 0.03 | same | [DESIGN] within documented low-level electronics behaviour |

---

## 7. What is intentionally not modelled

- **A hysteresis loop on the audio signal** (JA/Preisach). §2.1 explains why biased recording is memoryless in the
  audio band, and the JA-with-bias study shows it. An audio-rate JA without bias would model an unbiased or
  under-biased recorder, which is the lo-fi sound we do not want. JA's knee is also the wrong shape for tape
  (§2.1), so it would cost more and match the data worse.
- Print-through, dropouts, crosstalk, bias and erase remnants (§3).
- Tape-type and bias-setting choices, and NAB/IEC selection at 15 ips. A pro machine is aligned once. Exposing these
  would turn the SR-1 into an alignment simulator. 15 ips uses NAB because the US machines of the era did.
- Sel-sync (record-head playback) HF loss. We model mixdown through the repro head.
- Pack-radius drift of reel frequencies over a whole reel.
- Record-to-playback head gap delay (≈ 0.1–0.2 s at these speeds). It would be meaningless latency on a live
  instrument.

---

## 8. CPU, latency, real-time safety, numerical stability

- **CPU** (Ryzen 5 9600X, measured with `tape-lab bench`, 256-frame blocks): 1.0–1.2 % of one core, about
  0.2–0.24 µs per stereo frame, at both speeds. The worst block is 0.08–0.17 ms against a 5.33 ms budget.
  - In the whole instrument (`tests/bench.c` with the tape on at DRIVE 0.8): 20 s of audio renders in 0.78 s with the
    tape against 0.43–0.49 s without, i.e. +1.5 % of one core. The worst block stays ≤ 1 ms.
  - The previous SR-1 cost 0.27 %.
  - Coefficient setup (`prepare`) takes 0.65 ms and runs on the control thread in `TapeMachine.init`. It re-runs on
    the render thread only if PipeWire picks a rate other than 48 kHz (math only, once).
- **Latency**: the impulse peak comes out 0 samples late. The transport delay's 150 µs base delay (7 samples at
  48 kHz) is offset by the half-band group delay and the LF phase response, so the peak aligns within one sample.
  The previous SR-1 added 640 samples (13 ms) whenever it was on.
- **Real-time safety**:
  - All buffers are allocated in `init`, and filter state lives behind `UnsafeMutablePointer`, so the render loop
    pays no Swift array copy-on-write or exclusivity checks.
  - There are no locks, apart from the existing `tryWithLock` parameter snapshot in TapeMachine.
  - There is no file I/O on the render thread (RECORD still uses the existing SPSC ring and writer thread).
- **Numerical stability**:
  - The input is sanitized and clamped.
  - All LF filters run in Double.
  - State below 1e-25 is flushed every block, so silence never decays into denormals.
  - Every block checks all state for finiteness; if anything is non-finite the deck resets and outputs silence for
    that block.
  - The table lookup is bounded, and the transport delay is clamped to ±120 µs.
  - Measured: 1e6-amplitude square waves, NaN/Inf bursts and full-scale Nyquist all leave finite output and recover
    within 0.3 dB.
- **Aliasing**: the magnetic curve runs at 4×. The record and playback electronics' nonlinear terms also run
  oversampled; a first version at 2× aliased at −19 dB under absurd overdrive. With 4×, the worst measured
  non-harmonic component is −89 dB (13 kHz at +24 dB tape level) and typically below −98 dB.

---

## 9. Measurements (`linux/tape_lab/results/`, plots in `results/plots/`)

Selected results; `results/report.txt` has the full set.

| | 15 ips | 30 ips | target |
|---|---|---|---|
| THD3 @ 0 / +4 / +10 / +14 dB | 0.084 / 0.26 / 1.33 / 3.7 % | 0.039 / 0.15 / 1.09 / 3.6 % | SM911: 0.10 / 0.25 / ~1.2 / ~3.5 %, and 0.04 / 0.17 / 1.0 / ~3.5 % |
| H2 @ 0 dB (electronics) | 0.045 % | 0.045 % | low, level-proportional |
| fundamental @ +12 dB: 1 k / 10 k / 16 k | −0.6 / −2.8 / −5.3 dB | −0.5 / −1.8 / −3.6 dB | treble saturates first; more at 15 ips |
| 40 Hz compression @ +16 dB (re its small-signal gain) vs 1 kHz | −3.3 vs −1.6 dB | −1.4 vs −1.5 dB | NAB bass saturates earlier at 15 ips only |
| small-signal response | +1.2 dB @ 50 Hz, −0.9 @ 32, −5 @ 20; −1.0 @ 16 k, −2.0 @ 20 k | +1.2 @ 100, −0.9 @ 50, −2.1 @ 40; −0.45 @ 16 k, −0.9 @ 20 k | A800-class ±2 dB windows |
| wow & flutter, weighted peak (≈IEC 386) | 0.026 % | 0.021 % | ≤ 0.04 % (A80/MM-1200) |
| strongest flutter lines | 4.82 Hz capstan, 3.17 Hz roller, 0.5–0.7 Hz reels | 9.70, 6.41, 1.1–1.5 Hz | octave-scaled |
| L/R weave | 1.0 µs rms | 0.5 µs rms | as designed |
| hiss (DRIVE 0.4) | −59.1 dB(A) re ref = −85 dBFS(A) | −62.1 dB(A) = −88 dBFS(A) | −59 / −62 |
| hiss unweighted at DRIVE 0 / 0.4 / 1 (15 ips) | −70 / −82 / −98 dBFS | — | falls as DRIVE rises |
| DC in | 0 out | 0 | tape cannot record DC |
| TAPE OFF | bit-identical to input | — | clean bypass |
| switching on/off, 15↔30 | largest step ≤ 1.03× steady-state | — | no click |

On the listening material (`~/Music/Polyharmonicon SR-1 listening tests/`), full-mix crest factor goes from 13.8 dB
(tape off) to 13.4 dB (DRIVE 0.65) and 11.2 / 10.6 dB (DRIVE 0.9, 15 / 30 ips). Loudness stays within 1 dB. The
previous SR-1 at DRIVE 0.65 cut 8–20 kHz by 7 dB; the new one takes 1.0 dB there at the same setting.

---

## 10. Differences from the previous SR-1

| previous | now |
|---|---|
| `tanh` at base rate (aliasing) with a fixed DC bias for "even warmth" | a tape transfer curve fitted to measured tape THD, at 4× oversampling; distortion is dominantly third harmonic, as on real tape |
| head bump = one-pole low-pass added back **before** saturation, so the bump drove the tape | head contour, bump and dip after the tape (playback), scaled per speed |
| top-end loss that got duller with drive (17 → 8 kHz corner) | flat treble at normal levels; treble compresses only when hot (frequency-dependent saturation) |
| wow 0.55 Hz + flutter 6.3 Hz sines, **opposite on L and R** (a chorus), deeper with drive | one shared transport: capstan, roller, reels, stochastic drift and flutter, all speed-scaled and independent of drive; only a µs-scale azimuth weave differs between channels |
| 640-sample (13 ms) delay when on; comb-filtering while cross-fading | about zero latency, 40 ms cross-fades, bit-exact bypass when off |
| no noise | calibrated hiss + modulation noise |
| no speed | 15 / 30 IPS that change EQ standard, bump, contour, HF, noise, flutter, distortion knee and HF saturation |
| loudness changed with drive (bass −2.8 dB at 0.65) | record-level/playback-trim pairing keeps loudness within 1 dB |
