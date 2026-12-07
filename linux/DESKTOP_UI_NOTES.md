# Desktop UI redesign — mapping notes

Reference images: `New UI Reference Images/` (7 unique). Reference details that do NOT match real functionality and were
mapped or left out: synth "Osc A/B waveform pickers, Physical/Effects engine tabs, Mod Matrix (Mod Wheel/Aftertouch)" → real
SUB/WAVE/SMPL/GRAN/FM/MIDI engines and their real pages; FX list (chorus, EQ, flanger…) → the real five effect types × modes
in four slots; MIX "send A/B" → the track's real insert chain chips (no send buses exist); chord "6ths/9ths/inversion" rows →
TRIAD / 7TH / SUS4 / ADD9 (variations the engine has); project "Awake", clock list → project slots, INTERNAL / MIDI SYNC;
strum panel LATCH/MODE/RATE → the engine's STRIP mode + HUMANIZE; melodic PLAY "link" → omitted.

Known limits: chord events have step-grid start (no chord micro-timing); nudge is late-only (0–99.9 % of a step; earlier =
previous step + large nudge); tape has no playback; grain cloud is a parameter-driven illustration, not a tap of the audio thread;
the FX chain order cannot be re-ordered (slots run 1→4); in very tall windows the panels stretch vertically.

GRAN engine, QUANTA voice (2026-09-30): the ENGINE workspace swaps the granular layout by voice (`EngineGran.qml`, `ei.granVoice`). QUANTA: SAMPLE · GRAIN FIELD (the same parameter-driven illustration, fed with
DENS / GRAIN / SPRAY / CHAOS / SHIFT) · VOICE ENVELOPE + SOURCE on top; TIME & PLACE · GRAINS · PITCH & TIMBRE · PLAYING underneath — all 16 knobs are real slots of the TEXTURE and SHAPE pages. CLASSIC keeps its layout and gains a VOICE knob.
