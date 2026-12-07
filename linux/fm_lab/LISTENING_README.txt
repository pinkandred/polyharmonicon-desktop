POLYHARMONICON — FM ENGINE LISTENING TESTS
==========================================

Rendered by the real instrument (Linux build: the sequencer and FM engine you play), TAPE OFF, no insert FX.
  A ... old CLASSIC  = the FM voice every project so far was made with
  B ... new PRISM    = the rebuilt voice (research: linux/FM_DSP_RESEARCH.md)
Same panel settings on both (FILT > VOICE is the only difference; STRIKE and TOUCH exist only on PRISM and are
ignored by CLASSIC), except 01 which plays each voice's own fresh-track defaults. Every file is loudness-matched to
-20 LUFS (raw levels in loudness.txt), so "louder" never wins. PRISM plays ~2-3 LU louder than CLASSIC at equal panel
before the match (punch + brightness); the match removes that. Listen A then B, then B then A, on speakers and on
headphones. Your ears decide.

01 fresh-track        A new FM track, nothing touched. Sine-ish EP voice: a touch more immediate on B?
02 electric-piano     PAIRS, tine pair on MIX. The hit should bloom into a mellow body; on B, playing harder is also brighter
                      (TOUCH), and the tine lets go sooner than the body. Listen for the release: B darkens as it fades.
03 bell               3.5:1 inharmonic modulator, long decay. B: bright strike (STRIKE) that relaxes; shimmer that thins out
                      over seconds. Is the top of the bell clean, not fizzy?
04 glass              ORGAN + high ratio, low index, slow bloom, upper register. Crystalline without fizz?
05 mallet             Short struck tones, velocity-varied. Does B have a physical attack — the stick — before the tone?
06 woody-percussion   Low struck wood (ratio 2, feedback 35). PUNCH: immediate on B, rounded on A.
07 fm-bass            Deep FM bass, 16ths. Elastic and authoritative? Note the first 20 ms of every note.
08 bright-bass        Ratio 2, feedback 45: biting bass. B should bite at the attack and settle; A is brighter throughout.
09 digital-brass      Index rises with the amplitude (mod attack 14), TOUCH 80. Swell and speak.
10 crystalline-pad    Chords, slow attack, 3:1 pair. Delicate and glassy; width from MIX/DTUN. No aliasing shimmer?
11 evolving-pad       DUAL algorithm, slow modulator envelope, haunt 55, GHOST drift on DEPTH/RATIO. Does it move?
12 metallic-percussion TRI algorithm, 5.5 ratio, high index, upper register. A is brighter because it ALIASES (the extra top end
                      is fold-back); B keeps the metal and loses the fizz. Which do you prefer musically?
13 aggressive-feedback FDBK 80, GROWL 60, filter. Violent but usable. On B feedback is sine -> saw -> noise by the knob.
14 inharmonic-texture CROSS algorithm, ratio 2.67 pair, haunt 70, GHOST on depth/ratio. Strange without being unusable?
15 delicate-high      Quiet, two octaves up, velocity 30-65. Stays beautiful and not thin?
16 velocity-ladder    The same EP, one note at each of 8 velocities (0.15 ... 1.0, then 0.25). A: same note, different volume.
                      B: different physical gestures. THE velocity test.
17 feedback-sweep     FDBK 0 -> 100 over 14 s on a held note (TONE 40, CHAIN). Harmonic enrichment -> saw (~45 %) -> chaos (~85 %).
                      On A the knob stops at a gentle saw (beta 1.7 rad max).
18 tone-sweep         TONE 10 -> 80 while a bell arpeggiates in the top register. B eases the index before it folds back (no
                      rising fizz); A fizzes as TONE passes ~50.
19 sequence           Bass + EP lead + bell, three FM tracks together: the context test.

What to listen for overall: PUNCH (struck sounds), GLASS (no digital fizz), METAL (complex but controllable), BASS,
ENVELOPES (the spectrum changing through the note AND its release), VELOCITY (gesture, not volume), FEEDBACK
(progressive), HIGH REGISTER (gorgeous rather than aliased), WEIRDNESS, PLAYABILITY.
