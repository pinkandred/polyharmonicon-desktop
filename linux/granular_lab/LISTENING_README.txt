POLYHARMONICON — GRAN ENGINE LISTENING TESTS
============================================

Rendered by the real instrument (Linux build: sequencer, the shared granular engine, voice envelope, master glue; no insert FX; tape OFF except 24).
  A ... old CLASSIC  = the granular voice every project so far was made with, at settings chosen to be its own best equivalent of the patch
  B ... new QUANTA   = the new voice (research: linux/GRANULAR_DSP_RESEARCH.md)
  C ... (only 12)    = QUANTA with TOUCH and VEL>POS turned off, to isolate what velocity does
Files without an A are QUANTA-only demonstrations of one control (CLASSIC has no equivalent).
Source material is synthetic and reproducible (folder "source materials": pad, vowel, drums, noisy, bass, full) so every result can be regenerated.
Every file is loudness-matched (BS.1770 integrated, raw levels in loudness.txt) so "louder" never wins. Listen A then B, then B then A, on speakers and on
headphones. Your ears decide; the research document says what was measured, not what is better.

What QUANTA is, in musician's words
-----------------------------------
Pitch, timbre and time are three separate hands.
  * PITCH is the keyboard: the grain clock itself is locked to the key (DENS at KEY), so a drum loop, a noise bed and a voice are all in tune.
  * TIMBRE is the material: it is read at its own speed, so a vowel stays the same vowel on every key. SHIFT moves the formants on purpose.
  * TIME is where the note starts (POS), how fast it moves on (TIME: centre = a frozen moment, +1x = the sample at natural speed, negative = backwards), and how blurred that is (SPRAY).
DENS turns the grain stream from separate grains through rhythm and texture into the tuned tone; CHAOS loosens a tone into a cloud. Hitting harder can start
deeper in the sample (VEL>POS) and make tighter grains (TOUCH).

LISTEN TO THESE FIRST
---------------------
  13 density-travel     one held note, DENS 0 -> 100 over 14 s: single grains, rhythm, texture, then the pitch appears. The one idea of the instrument.
  03 vocal-formant      the same vowel at every pitch (B) against a vowel that shrinks and swells with the key (A).
  12 velocity           A / B / C: does playing harder feel like a different place and gesture, or only louder?
  01 fresh-track        a new GRAN track, nothing touched. Does B already feel like an instrument?

THE EXAMPLES
------------
01 fresh-track          Untouched defaults of each voice, a chord progression on a sustained pad. B: in tune with the sample at natural speed, A: whatever the density does.
02 sustained-tone       Pad, chords. B should hold a stable tone; listen for A's density "comb" (level and tone that depend on the grain rate, not the key).
03 vocal-formant        Vowel (a-i-u glide), a melody. THE formant test: does B keep one vowel across the keyboard?
04 drums-transients     Drum loop played at a low key. B: the loop becomes a tuned, time-stretched pulse; is the attack still a drum? (the first grain of every note is a sharp one)
05 bass                 Plucked bass sample played as a bass line. Weight and tuning.
06 complex-source       Full mix at natural speed, two chords. Does the identity of the source survive? B at the root should be the source.
07 frozen-texture       Pad, TIME frozen, SPRAY 38 %, DENS 62 (free clock), CHAOS 45, a long chord. A texture: B has pitch inside it (SPRAY keeps pitch, CHAOS dissolves it).
08 sparse-grains        Vowel, DENS low, short grains: individual grains. Are they placed in time like events (B), or does the clock wander (A)?
09 dense-grains         Full mix, DENS 78 / GRAIN 85 / CHAOS 35: a dense cloud. Smooth and steady in level (B), A pumps with the grain rate.
10 pitched-playing      Vowel, an arpeggio at speed. Tuning and note starts (B restarts its clock on every note).
11 extreme-transposition  Vowel from very low to very high (G1 ... G6). A aliases and chipmunks at the top; B keeps its formants and rolls off smoothly (darker, by design).
12 velocity             Vowel, eight notes at velocities 0.15 ... 1.0 then 0.25. A: just volume. B: VEL>POS 100 % (harder = starts deeper in the vowel) + TOUCH 100 %.
                        C: the same QUANTA with both off (only volume). THE expression test.
13 density-travel       (see above)
14 chaos-travel         Vowel, a held note, CHAOS 0 -> 100 (SPRAY 12 %): from an exact periodic grain train to an asynchronous cloud. Where does the pitch go?
15 shift-formant        Vowel, a held note: SHIFT -12 -> +12 at one pitch (the vowel changes shape, not pitch); then four notes at SHIFT 0 (keys move, vowel does not).
16 time-travel          Vowel, a held note: TIME -2 -> 0 (frozen) -> +2. Backwards, a held vowel, then the sample at twice speed, always at the key's pitch.
17 position-scrub       Full mix, TIME frozen, POS 0 -> 100 over 12 s: scrubbing through the material as a tuned instrument.
18 stereo-width         Pad chord, WIDTH 0 -> 100 -> 0. Wide without turning to mush? (Check it in mono, too.)
19 slow-transformation  Full mix, 17 s: POS, TIME, SHIFT, FILTER and SPRAY drift slowly on their own.
20 microscopic-rhythm   Drums at a low key, DENS 34 -> 66: the grain clock is a rhythm (about 4 -> 25 Hz) that blurs into a tone.
21 window-shapes        Drums, notes in three groups: WINDOW swell / Hann / percussive. A has the same control (its own window).
22 reverse-grains       Drums, DIR FWD / REV / ALT / REV in turn.
23 extreme-settings     Everything near its limit (CHAOS 100, SPRAY 85, GRAIN 100, SHIFT +24 with sweeps, WIDTH 100). Does it fail musically (A is also at its limits)?
24 through-sr1          Pad chords with the SR-1 tape machine ON (drive 0.6). GRAN downstream of nothing but itself; the tape sits on the master.

DECISIONS THAT NEED YOUR EARS
-----------------------------
 1. The defaults: DENS KEY, GRAIN 2.1 periods, TIME +1x, TOUCH 40 (01).
 2. The DENS crossing into KEY: for a moment two pitches are present (13). Characterful or confusing?
 3. The CHAOS curve: how quickly the pitch dissolves (14).
 4. SHIFT: a +12 shift should sound like a smaller mouth, not a thinner one (15).
 5. TOUCH / VEL>POS: a different gesture, or only louder (12)?
 6. WIDTH: wide enough / too wide / phasey (18)?
 7. Level beside ANALOG / FLOW / PRISM, and chord peaks (any example with chords).
 8. The darker upward transposition (11).
 9. Whether the engine should estimate the sample's root itself (a wrong ROOT makes a pitched sample lock less cleanly).
