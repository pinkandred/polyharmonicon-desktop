POLYHARMONICON — SUB ENGINE LISTENING TESTS
===========================================

Rendered by the real instrument (Linux build, the sequencer and SUB engine you play), TAPE OFF, no insert FX.
  A ... old CLASSIC  = the voice every project so far was made with
  B ... new ANALOG   = the Moog-informed voice (research: linux/SUBTRACTIVE_DSP_RESEARCH.md)
Same panel settings on both (the filters are kept at the same frequency when VOICE is switched), except
01/02, which play each voice's own fresh-track defaults. Every file is loudness-matched to -20 LUFS, so
"louder" never wins; raw levels are in loudness.txt. Listen A then B, then B then A, on speakers and on
headphones. Your ears decide.

01 default           A fresh track, nothing touched. Does B say "beautiful analog synth" straight away?
                     Listen for: fuller fundamental, a pluck that snaps then blooms, air on top.
02 held-note         One held low note, 10 s. A has a steady chorus (OSC 2 is always 17 cents sharp).
                     B has four free-running VCOs a few cents apart: slower, deeper, irregular breathing.
                     Does it live without sounding out of tune?
03 single-osc-bass   One saw (chain B closed down). Weight without mud? Note the attack: rounded but immediate.
04 three-osc-bass    Saw pair + saw an octave down (four VCOs). Organic beating vs sterile detune.
05 detuned-stack     Wide saw stack (DETUNE 75 ~ 14 cents). Rich, or seasick? (That knob decides.)
06 resonant-bass     RESO 66 %, squelchy 16ths. Resonance part of the note, or whistling on top?
                     B loses a little bass as resonance rises - the real ladder does too (half given back).
07 warm-lead         DRIVE 62 %. Creamy? Legato phrases should thicken, not fuzz.
08 bright-lead       Filter nearly open. Bright without brittle? B reaches 20 kHz but rolls off like a real VCO.
09 pluck             Filter-envelope pluck, accents on the downbeat. Snap, then the RC tail.
10 chords            Chord track, sustained. Width and beating inside each chord.
11 filter-sweep      Cutoff 20 -> 95 -> 20 over 14 s on a held note. Creamy and physical?
12 high-resonance    Same sweep at RESO 72 % (just below self-oscillation). Harmonics singing one by one.
13 self-oscillation  RESO 100 %, mixer nearly shut: the ladder is the oscillator (a sine that fattens as it moves).
                     A was clipping the output at this setting (raw -3 LUFS); B sits at a musical level.
14 driven            DRIVE 100 %, RESO 45 %. Denser and more compressed, not fizzier? Resonance tames itself.
15 clean             DRIVE 15 %, no detune, triangle + saw. Pristine. (B is quieter raw at low DRIVE -
                     that is the mixer level - matched here.)
16 sequence          Bass + lead together. Does it make you want to keep playing?
17 drive-sweep       B only: the bass of 14 with DRIVE 0 -> 100 over 14 s. Progressive richness, no knee?
18 sequence + SR-1   B with the SR-1 tape on (DRIVE 0.5, 15 ips): the synth's analog stage and the tape's are separate
                     stages - does the combination stack well?

What to try in the app afterwards:
- Your saved projects still open on CLASSIC. SOUND > FILT, knob 8 (VOICE) switches a track to ANALOG;
  the filter stays where it was. Knob 5 = DRIVE, knob 6 = DETUNE (ANALOG only).
- A new project / fresh track starts on ANALOG.

loudness.txt  raw and matched levels.   scan.txt  objective checks (clicks, DC, band balance, movement).
