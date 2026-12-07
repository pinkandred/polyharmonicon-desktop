POLYHARMONICON DISTORTION LISTENING TESTS
=========================================

Nothing here ranks anything. Each folder answers one design question; you make the musical call.

How the files are made
- Dry sources are synthesised in the distortion lab (sine, bass, saw, power chord, pad chord, e-piano, drums, hi-hat loop) or rendered from the REAL
  instrument with no FX ("stem_sub" = ANALOG, "stem_fm" = PRISM, "stem_wave" = FLOW, "stem_gran" = QUANTA, "stem_smpl" = SMPL, "stem_song" = the demo song;
  all in "source materials"). The effects are the shipping engines (PolyharmoniconCore) run in 256-frame blocks exactly as the instrument runs them:
  the signal goes in as mid + side exactly as the instrument's FX chain gets it. Delays, reverbs and SR-1 are the shipping ones, used only where a folder's title says so.
- LEVELS: inside every folder all files are matched to that folder's "A dry" reference (BS.1770 integrated loudness), so you hear the effect, not a level change.
  The folder is lowered as a whole if any peak would pass -1 dBFS. loudness.txt lists every gain. A big gain in loudness.txt (e.g. +7 dB on a bass) is real information:
  a saturating effect makes a loud, low-heavy input RELATIVELY quieter (it compresses and the tight high-pass removes the fundamental). The match brings it back so you can judge
  tone, not volume.
- Every file is 24-bit / 48 kHz stereo WAV. Settings are in the file names (BITS / RATE / DRIVE / GAIN values are knob positions 0-100; "= 8.5 BIT" style names show what they mean).
- SUBTLE / MEDIUM / HEAVY / ABSURD: the same four steps on every material so you can compare modes. TAPE SAT DRIVE 25 / 50 / 75 / 100 (ABSURD also KNEE 70);
  DISTORTION DRIVE 25 / 50 / 75 / 100 (ABSURD also CLIP 100); FUZZ GAIN 40 / 60 / 80 / 100 (ABSURD also STARVE 40);
  BIT CRUSH BITS+RATE 85+92 / 65+75 / 45+55 / 12+25.

Folders worth hearing FIRST
  06 TAPE SAT on drums: clean -> ABSURD: the crest comes down, the top squashes before the body.
  45 TAPE SAT vs SR-1 on drums: TAPE SAT 50 against SR-1 0.5; F is the BIAS 0 grit, G / H move where it compresses (FOCUS).
  49 DISTORTION on a power chord: the sludge test (DRIVE 20 -> 100): do the two notes stay two notes?
  51 DISTORTION TIGHT on bass: the low end stays clean as TIGHT goes up; 52 BODY puts the weight back.
  60 FUZZ against DISTORTION at the same gain on the same chord: one is a different instrument, not a different knob.
  55 / 56 / 57 FUZZ BIAS and STARVE: gated, spitty, sagging, dying: the "fuzz is a circuit" folders.
  61 / 63 BIT CRUSH bit sweep and rate sweep on a saw: the two mechanisms one at a time. 65 both together. 66 dither. 67 the anti-alias FILTER on a hat.
  72 TAPE SAT into SR-1 on the whole song; 69 DISTORTION into DELAY and the other way round; 73 QUANTA into FUZZ; 74 SMPL into BIT CRUSH.

What each folder is asking
  01-44  Each mode on each material, SUBTLE to ABSURD (TAPE SAT 01-11, DISTORTION 12-22, FUZZ 23-33, BIT CRUSH 34-44), materials in the order sine, bass, saw, chord, e-piano,
         drums, hat, SMPL, FLOW, QUANTA, full music. Does SUBTLE sound like the song with something good happening? Is ABSURD really absurd but still musical rather than broken?
         Does any mode turn the bass or the chord to sludge? (BIT CRUSH ABSURD on a bass is meant to be ugly; the question is whether it is ugly in a useful way.)
  45-48  TAPE SAT against SR-1 (drums, e-piano, whole song, bass). The saturation curves are deliberately related (the same documented mechanism); the differences are what SR-1
         adds as a machine: hiss, head bump, drift. Is TAPE SAT a different enough tool, or should it do more?
  49-54  DISTORTION: drive on a power chord, clip shape, TIGHT on bass, BODY, SYM (even harmonics) on a sine, TONE on e-piano.
  55-60  FUZZ: BIAS, STARVE (sustained notes and a plucked phrase), OCT on a sine, CUT / TIGHT on a bass, FUZZ against DISTORTION.
  61-68  BIT CRUSH: bit-depth sweeps (saw, e-piano), sample-rate sweeps (saw, drums), both, DITHER at low bit depth, FILTER (anti-alias) on a bright source, DRIVE into the quantiser.
  69-74  Combinations: DISTORTION -> DELAY and DELAY -> DISTORTION; FUZZ -> REVERB and REVERB -> FUZZ; BIT CRUSH -> SR-1 and SR-1 -> BIT CRUSH; TAPE SAT -> SR-1;
         QUANTA -> FUZZ; SMPL -> BIT CRUSH (-> DELAY -> SR-1).

Decisions that need your ears (the engineer did not decide these)
  TAPE SAT: default DRIVE / KNEE, whether it needs even harmonics (it is odd-only; SR-1 has some even), whether BIAS 0 is useful grit or just a bug sound, FOCUS range.
  DISTORTION: default TIGHT (about 58 Hz) and BODY, the CLIP curve (is "diode" soft enough), the SYM range, whether DRIVE 100 should be even nastier.
  FUZZ: the STARVE amount (sag vs sputter), BIAS range (where gating starts), default GAIN, whether OCT should be a separate control or part of CUT.
  BIT CRUSH: the fractional bit depths (is 8.5 bit useful?), DITHER default 0, whether the RATE sweep needs a stepped (musical) mode, FILTER curve, RATE below 1 kHz.
  All four: the loudness compensation (does matched loudness feel right while playing, or do you want DRIVE to get louder?), the 8x oversampling cost on the iPad.

Where the design decisions live
  linux/DISTORTION_DSP_RESEARCH.md ... sources (what was and was not read), measurements, rejected approaches, controls, TAPE SAT vs SR-1
  linux/distortion_lab/results/ ....... the numbers (audit_legacy.txt, exp1-5, family.txt, gain_staging.txt, crush.txt, tape_vs_sr1.txt, cpu_family.txt, noalloc.txt, legacy_vs_head.txt)
