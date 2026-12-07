POLYHARMONICON REVERB LISTENING TESTS
=====================================

Nothing here ranks anything. Each folder answers one design question; you make the musical call.

How the files are made
- Dry sources are synthesised in the reverb lab (percussion, snare, pluck, e-piano, pad, sparse notes, bass, vocal formants, drum loop) or rendered
  from the REAL instrument with no reverb: "stem_sub" = ANALOG, "stem_fm" = PRISM, "stem_wave" = FLOW, "stem_gran" = QUANTA (source materials/).
- The reverbs are the shipping engines (PolyharmoniconCore), run in 256-frame blocks exactly as the instrument runs them.
- LEVELS: inside every folder all files are matched to that folder's "A dry" reference (BS.1770 integrated loudness), so you hear the reverb, not
  a level change. The folder is lowered as a whole if any peak would pass -1 dBFS. loudness.txt lists every gain.
  (Folders 32 and 33 have no dry file: they compare SR-1 off/on, matched to file A.)
- Every wet file has a tail long enough to ring out. MIX is stated in the file name where it matters (default 30-35 %).
- SR-1 ON = the tape model, 15 ips, DRIVE 0.4, on the stereo result (as the instrument does).

Folders worth hearing FIRST
  02 snare .................. the four algorithms side by side on the simplest transient
  13 old vs new - snare ..... v1 against the new engine, same settings family
  22 SPRING - chirp ......... CHIRP 15 / 55 / 100 and LENGTH: the dispersion you can hear on a rim shot
  25 SHIMMER - octave accumulation  and  27 harmonic ghosts
  16 HALL - small to enormous
  19 PLATE - snare bloom
  28 QUANTA to SHIMMER

What to listen for
  HALL    (01-12, 15-18, 29, 30)  depth and distance. 15: ER/gap only (DECAY 0) - does the snare sit "in a room"? 16: SIZE should change the room, not the
          decay time. 17: long decay should stay clean (no metallic ring, no loop). 18: DAMP is air; default 25 is deliberately NOT dark.
  PLATE   (19-21)  immediate density, no room cues, bright and smooth. 20 D (WIDTH 0) = one pickup: mono wet. Compare with HALL on the same snare.
  SPRING  (22-24)  each hit is followed by a rising chirp ("boing") recurring every LENGTH ms; CHIRP widens/narrows the sweep. 24: subtle vs pushed.
  SHIMMER (25-28)  the TAIL climbs: later notes of the tail are higher/more numerous, not a layer on top. 26: intervals. 27: ghosts after sparse notes.
          Check that intervals stay in tune with the dry (they are exact to a few cents; the v1 shimmer drifted sharp/flat).
  v1 vs new (13, 14)  v1 is the old engine, unchanged; in 14 note how its wet level and tail loudness differ.
  SR-1 (32 pad, 33 drums)  the reverb tail through the tape: does it glue or dull?

Decisions that need your ears (the engineer did not decide these)
  PLATE dispersion amount; SPRING top end (HF branch) and how regular the pulses should be vs blurred; HALL default DAMP (25) and early-reflection level;
  SHIMMER AMOUNT range, interval list (OCT- 4TH+ 5TH+ OCT+ 5+OCT 2OCT+ DUAL), and the 43 ms shifter latency inside the loop.

Where the design decisions live
  linux/REVERB_DSP_RESEARCH.md ... sources, measurements, rejected approaches
  linux/reverb_lab/results/ ....... numbers and plots (plots/*.png = spectrograms, ir_*.wav = impulse responses)
