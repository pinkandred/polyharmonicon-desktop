POLYHARMONICON — WAVE ENGINE LISTENING TESTS
============================================

Rendered by the real instrument (Linux build: the sequencer, the WAVE engine, its filter and VCA), TAPE OFF (except 20), no insert FX.
  A ... old CLASSIC  = the WAVE voice every project so far was made with
  B ... new FLOW     = the new voice (research: linux/WAVETABLE_DSP_RESEARCH.md)
Same panel settings on both (FILT > VOICE is the only difference; SCAN ENV, VEL>SCAN and CHARACT exist only on FLOW and are ignored by CLASSIC),
except 01, which plays each voice's own fresh-track defaults, and 16, where the top of the M RATE knob means different things (see there).
Every file is loudness-matched to -20 LUFS (raw levels in loudness.txt) so "louder" never wins. Listen A then B, then B then A, on speakers and on
headphones. Your ears decide.

What FLOW is, in musician's words: the table position is now a live, moving thing instead of a number picked when the note starts. Turn SCAN on a held
note and you hear it. A note can travel the table by itself (SCAN ENV), harder playing can start further along and sweep further (VEL>SCAN), frames blend
"liquid" or switch "stepped" (CHARACT), MOTION can run up to audio rate, every frame of every table is the same loudness, and high notes thin out
smoothly instead of in steps. The oscillator starts every note at the same point in the wave and is exactly in tune (no drift).

01 fresh-track        A new WAVE track, nothing touched. Each voice's own defaults. Is B already more present / more alive?
02 static-warm        SILK, one fixed frame, nothing moving, slow attack. Is a static wave worth holding? Any difference in warmth/edge?
03 static-bright      BRASS SWELL, bright frame, nothing moving, upper register. Still beautiful, not fizzy? B should thin out gracefully.
04 slow-liquid-scan   Held chord. The SCAN *knob* travels 0 -> 100 over 9 s while the notes ring. A freezes each note at the position it started
                      on (it only moves for the next note); B follows the knob. THE live-position test. Liquid, or merely crossfaded?
05 motion-liquid      GLASS HARP, MOTION 0.5 Hz on held chord tones. Both voices move; listen to HOW: B lingers nowhere, keeps its level, and
                      its partials arrive and leave evenly. A swells and dips in loudness between frames.
06 stepped-digital    DIGITAL COMB, CHARACT 100 % (stepped), MOTION 2 Hz, arpeggio. On A the knob does nothing (it always blends). On B frames SWITCH,
                      always at the start of a cycle: hard and digital but never a click. Is it musical? Too smooth at lower CHARACT values?
07 glass              GLASS HARP in the top register, SCAN ENV + VEL>SCAN: each note starts on the brighter overtones and settles. Crystalline, not shrill?
08 hollow-woody       HOLLOW REED, melody. B: harder notes are reedier (VEL>SCAN) and start with a touch of breath (SCAN ENV). Woody, not thin?
09 vocal-formant      LIQUID VOWEL, held chord with MOTION drifting the vowel. The vowel rides the pitch (formants are at fixed harmonic numbers).
                      Does the vowel move smoothly, like a mouth, or jump from shape to shape?
10 evolving-pad       CHOIR STACK <-> AIR SHIMMER on MORPH, slow MOTION, UNISON 55 %, chords. Does it evolve naturally? B has no fixed +17 cent offset
                      on OSC 2, so the MORPH is a true blend and UNISON does the widening.
11 moving-bass        SUB DRONE, octave -2. B: each hit opens the table (SCAN ENV) and settles, harder hits open more (VEL>SCAN). Authority and
                      movement in the same bass? A: the same notes, static timbre.
12 metallic-scan      BELL STRIKE: the strike is the far end of the table, settling to the body. Metal without harshness? (SCAN ENV + VEL>SCAN.)
13 delicate-high      AIR SHIMMER, two octaves up, quiet. Does the highest register keep its character? B should keep it without foldback.
14 aggressive-high    The classic SYNC table, two octaves up, hard. A aliases a bit and steps in brightness as notes cross octave boundaries;
                      B rolls off smoothly. Which do you prefer musically? (Brightness is traded for clean: is it too clean?)
15 velocity-ladder    BRASS SWELL, one note at each of 8 velocities (0.15 ... 1.0, then 0.25). A: same note, different volume. B: different position in
                      the table and a different sweep = a different gesture. THE velocity test. Does playing harder feel different, not just louder?
16 fast-position-mod  ALIEN BLOOM, held dyad. M RATE travels 70 -> 98 during the note: slow travel, then (B) the top quarter of the knob is AUDIO-RATE
                      scanning at a ratio of the note's pitch (x0.5 ... x8): harmonic sidebands, new timbres. A tops out at 8 Hz (no audio rate), so the
                      contrast is the point. Does B's fast modulation give useful new territory?
17 strange-inharmonic ALIEN BLOOM chords (seeded random spectra and phases), UNISON 70 %, slow drift. Strange but usable?
18 eerie-drone        SUB DRONE <-> AIR SHIMMER, UNISON 100 %, very slow MOTION. Long tones; does it breathe?
19 sequence           Bass (SUB DRONE) + vowel lead (LIQUID VOWEL) + pad (CHOIR STACK <-> AIR SHIMMER): three WAVE tracks. The context test.
20 full-context       The same sequence with the SR-1 tape machine ON (drive 0.6). WAVE downstream of SR-1 still reads as itself?

scan approaches/      The same table, the same note (C3), SCAN travelling 0 -> 1 -> 0 over 12 s, five ways to get from frame to frame. For three tables
                      (Glass Harp = sparse partials, Liquid Vowel = moving formant, Brass Swell = a brightness dial):
                        A old bank          the classic linear blend of peak-normalised frames (loudness wanders)
                        B FLOW liquid       linear blend of loudness-matched, phase-aligned frames: the chosen default
                        C power-morph       equal power per harmonic (amplitude^2 interpolated): the research candidate that keeps every partial audible
                        D log-magnitude     a "spectral morph" (dB-domain magnitude, unwrapped phase): even spectral speed, but sparse partials vanish
                                            mid-way (the "hole in the middle")
                        E FLOW stepped      CHARACT 100 %: frames switch at the start of a cycle
                      Which feels most liquid? Which keeps the character the table was built for? (B was chosen; C and D are in the research doc
                      as measured and rejected — your ears can overrule that.)

What to listen for overall: LIVE POSITION (04), LIQUID vs CROSSFADED (04, 05, scan approaches), DIGITAL EDGE (06, 14), HIGH NOTES (03, 13, 14),
VELOCITY AS GESTURE (11, 15), STATIC BEAUTY (02, 03), EVOLUTION (10, 18), BASS AUTHORITY (11), NEW TERRITORY (16, 17),
and above all: does it make you want to keep playing?

Questions to answer:
 1. Does scanning feel liquid, or merely crossfaded?           5. Do high notes keep their character without ugly foldback?
 2. Is there enough digital edge? Are transitions too smooth?  6. Does velocity make the wavetable feel playable?
 3. Are deliberately stepped transitions musical?              7. Do static positions sound excellent without movement?
 4. Does fast modulation produce useful new territory?         8. Do moving pads evolve naturally; do basses keep authority?
 9. Does it feel different enough from SUB ANALOG and FM PRISM?
10. The default filter: a fresh WAVE track closes its filter ~3 octaves over the note (the classic default), which dulls a sustained FLOW note.
    Should FLOW start with less sweep?
11. The UNISON width / OSC 2 (no more fixed +17 cents): better or worse than before?
12. Most importantly: does it make you want to keep playing?
