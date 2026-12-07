# Approved visual redesign — Linux desktop

The eleven images in `New UI Reference Images/` are the visual targets for the Qt/QML instrument. This implementation changes the physical construction and workspace composition while retaining the underlying performance, synthesis, tape, sequencing and project behaviors.

| Area | Implemented construction |
| --- | --- |
| Transport | Three adjacent, wide physical PLAY / STOP / RECORD keys in the original transport recess. |
| SR-1 | Existing reels, tape path and VU meters retained; lower panel groups tape enable and its lamp, substantial 15/30 IPS selectors, and an enlarged record-level dial. Tape DSP is unchanged. |
| ENGINE | Full pastel-painted physical modules with dark instrumentation wells and dimensional knobs. WAVE oscillator, filter and envelope modules are grouped by function; other engines and drum voices use the same material construction with their real controls. |
| MOD | Nine independently painted modules in a 3 × 3 rack. Each equipped bay has a dark trace display, real LFO/RANDOM controls and a mapping target. The existing ARP and library remain accessible from the secondary panel. |
| FX | Six live insert slots per track in a 3 × 2 processor rack. Each has effect and mode selection, an instrumentation display and core controls. Detail opens extended/bank-B controls and delay sync. The former dedicated FX modulation bank has moved into MOD. |
| MIX | Pastel console channel strips, dark pan knobs and fader tracks, cream caps, narrow meters, S/M buttons and a master strip. No FX mini-buttons. |
| PLAY | Cream molded performance pads with dark legends in petrol recesses, across melodic, chord and drum variants. |
| SEQ | Smoked grid with procedural phosphor events: constant-size bright head at the right endpoint, duration-proportional trail extending left, and soft bloom. The note edit hit areas and sequencing semantics remain intact. |
| SCALE | Pastel-coded fifths wheel, physical mode selectors, cream keyboard and harmonic analysis panels, with brass as a restrained structural accent. |
| PTRN | Upper smoked display for the selected pattern's track/step contents; lower horizontal electronic chain timeline with playhead and physical operation bank. |
| STRUM | Existing phosphor ribbon and behavior retained. |

Six-slot chains and six FX LFOs are padded when old four-slot/three-LFO projects or presets load. The new slots use the existing effect algorithms. MOD currently exposes the real synthesis and FX LFO generators, including their RANDOM waveform and mapping. Envelope, follower, step, macro and STRUM-derived modulation generators are not present in the current DSP and are not simulated as fake controls.

The desktop screenshots used for visual review are in `linux/build/redesign-review/` (ignored build output). Functional checks and any known remaining limitations should be reported from actual test runs rather than inferred from screenshots.
