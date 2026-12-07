POLYHARMONICON DELAY LISTENING TESTS
====================================

Nothing here ranks anything. Each folder answers one design question; you make the musical call.

How the files are made
- Dry sources are synthesised in the delay lab (percussion, snare, pluck, e-piano chords, pad, bass, vocal formants, drum loop) or rendered from the REAL
  instrument with no delay: "stem_sub" = ANALOG, "stem_fm" = PRISM, "stem_wave" = FLOW, "stem_gran" = QUANTA (all in "source materials").
- The delays are the shipping engines (PolyharmoniconCore), run in 256-frame blocks exactly as the instrument runs them. Reverbs (HALL / PLATE / SPRING /
  SHIMMER) and SR-1 are the shipping ones too, used only where a folder's title says so.
- Tempo-synced examples run on the sources' own grid: drums 110 bpm, snare / percussion / e-piano 120, pluck 133, bass 67, the instrument stems 128 (their own
  clock). The scale-aware examples are told the scale and the notes the source was played with — exactly what the instrument tells the effect while you play
  (the pluck is in G major; the QUANTA stem in C minor).
- LEVELS: inside every folder all files are matched to that folder's "A dry" reference (BS.1770 integrated loudness), so you hear the delay, not a level change.
  The folder is lowered as a whole if any peak would pass -1 dBFS. loudness.txt lists every gain. (Folders 41 and 42 have no dry file: they compare SR-1
  off/on, matched to file A.) Self-oscillation and cloud examples are loud by nature: the match brings them down to the dry's loudness, so their PEAKS are
  often much lower than the dry's.
- Every wet file has a tail long enough to ring out. The settings are in the file names. 24-bit / 48 kHz stereo WAV.

Folders worth hearing FIRST
  02 TAPE ECHO ........ on a snare: clean -> evolved -> pushed -> near-oscillation -> self-oscillation (F and G ring on after the notes)
  04 TAPE ECHO ........ the machine repitches its own repeats when TIME moves (B slides down, C slides up)
  06 MULTI-TAP ........ on a snare: simple rhythm -> ping-pong -> the 3 : 4 and 5 : 4 polyrhythms; 08 E: the whole pattern repeats
  10 SLAPBACK ......... dry -> size -> doubling -> slap -> obvious slap on a snare; 16: the 20 ms .. 110 ms region on one pluck
  18 REVERSE .......... an isolated snare returning backwards onto the grid (B 1/4, C 1/8, D 1/2), F = free-running for contrast
  23 PITCH SHIFT ...... STACK: every echo another fifth / fourth / octave; F FIXED; G ALT; 26: against SHIMMER
  27 GRANULAR ......... normal -> pitched -> reversed -> pitched + reversed, on a pluck;  29 rhythmic fragmentation on the drum grid
  31 GRANULAR ......... pitch that follows the project scale (B SCALE, C ARP up, D ARP down, E CHROMA for contrast)
  32 GRANULAR ......... FBACK: a played note becoming a backward, pitched memory of itself
  35 QUANTA into GRANULAR (the real instrument's QUANTA voice)

What each folder is asking
  01-05  TAPE ECHO: does "tape" mean repeats that AGE (each pass a little darker, softer, more compressed, more wobbly) rather than just "dark"? Is B (clean-ish)
         still clear? Is the self-oscillation in G musical or just loud? 03: heads 1:2:3 and the stereo placement of the heads. 04: the repitch ballistic
         (seconds, like the real machine) - too slow, or exactly right? 05: tempo-synced (1/8 and dotted 1/8).
  06-09  MULTI-TAP: clean, exact, no colouration. Does PATTERN + TAPS + SHAPE get a good structure quickly? Do the polyrhythms read as two voices (left every
         4 steps, right every 3)? 09: old MULTI-TAP v1 and PING-PONG against the new one.
  10-17  SLAPBACK: B/C are the doubling region (< ~35 ms: size and thickness, no echo); D/E are slaps. Does it make the source feel larger and more energetic
         immediately? F is the old SLAPBACK v1 for comparison. 16: where does doubling turn into an echo for you? 17: WIDTH (mono vs decorrelated) and PUNCH
         (only the hits grow, not the held notes).
  18-21  REVERSE: onsets land on the grid by construction. Listen to the swell (the reversed note builds and ends where the original attacked), the seams
         (there should be none), and E in 18 / D in 19-21 (FBACK: every repeat is another swell). 21: whole chords come back backwards.
  22-26  PITCH SHIFT: the echoes themselves become a harmonic sequence. 22 single intervals; 23 generations (STACK / FIXED / ALT); 24 left-up / right-down split;
         25 drums and the 85 ms of shifter latency (the echo still lands on time); 26 discrete echoes (this) against a diffuse shimmering tail (SHIMMER).
         Known: the first 50-100 ms of a pitched pluck echo can wobble by 10-30 cents - is that audible?
  27-34  GRANULAR: at restrained settings you should still recognise what you played (27 B). C/D pitch the grains; E reverses them; F does both; G alternates
         direction and uses a set of consonant intervals. 29: fragments locked to the 110 bpm grid. 30: fragments -> stream -> thick -> cloud (DENS and
         SCATTER). 31: scale-aware pitch; it should always sound "in the key"; E (CHROMA) is the contrast. 32: feedback generations. 33: FREEZE and extremes.
         34: the window-order experiment: B keeps the transient of each reversed grain, C windows it away.
  35-38  QUANTA / ANALOG / PRISM / FLOW through all six delays at their defaults (35 adds three GRANULAR extremes on the QUANTA stem).
  39-40  delay into reverb, and the other order. Does the order matter to you? E: REVERSE into HALL is the classic reverse-reverb swell; the reverse order is not.
  41-42  with SR-1: do the delay repeats glue or dull?

Decisions that need your ears (the engineer did not decide these)
  TAPE: default intensity / drive / age / wow, how quickly the speed should follow TIME when SYNC is on, the amount of hiss, the self-oscillation threshold.
  MULTI-TAP: the pattern list and the default tap-level shape. SLAPBACK: how much comb you want in the doubling region, the secondary reflection (level and 1.6x spacing),
  PUNCH range. REVERSE: forward comb vs alternating feedback, BLEND range. PITCH SHIFT: the interval list, ALT's meaning, the pitched pluck onsets. GRANULAR: default
  overlap and size, whether SCATTER deserves two knobs, the SCALE / ARP degree sets, how the reference note should behave for chords, the default window shape.

Where the design decisions live
  linux/DELAY_DSP_RESEARCH.md ... sources (what was and was not read), measurements, rejected approaches, controls, tempo behaviour
  linux/delay_lab/results/ ....... the numbers (tape.txt, multitap.txt, slapback.txt, reverse.txt, shifters.txt, pitch.txt, granular.txt, extras.txt, bench.txt ...)
