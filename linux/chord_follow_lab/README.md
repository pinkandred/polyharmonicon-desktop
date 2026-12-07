# chord_follow_lab

Offline, deterministic lab for Polyharmonicon's CHORD suggestions, chord voicing and FOLLOW. Nothing here is part of the instrument build.

The lab drives the **real production code** (`AppState.computeSuggestions`, `voiceChordRefPlayback`, `noteFreqFollow`, …) through
`@testable import PolyharmoniconInstrument` in a debug build, headless, with no audio engine. Proposed models live only in this
package (`Proposed.swift`, `VoiceLab.swift`, `FollowLab.swift`).

    ./run_lab.sh            # everything → results/*.txt, listening renders → ~/Music/Polyharmonicon Chord+Follow listening tests/
    .build/debug/chord-follow-lab <audit-current|compare|sweep|walk|voice|variations|follow|quirks|bench|render>

Read `../CHORD_FOLLOW_RESEARCH.md` first. Files:

- `Sources/chord-follow-lab/Engines.swift` — the suggester protocol, the production adapter, role labels
- `AuditCurrent.swift` — transposition invariance, row shape, gravity, walks, corpus coverage of the production engine
- `Proposed.swift` — the experimental "four voices" suggester (tonic-relative, five readable terms)
- `Compare.swift`, `Walk.swift` — current vs proposed on situations, corpus, long random walks
- `Fixtures.swift` — 21 deterministic progressions across nine harmonic languages
- `VoiceLab.swift` — plain vs production SMOOTH vs proposed voicing, with metrics
- `FollowLab.swift` — production SNAP/TRANSPOSE vs proposals, with metrics and production quirks
- `Render.swift` — plain additive-synth WAV + MIDI renders for listening
- `corpus/` — Rock Corpus statistics script and its output (`rock_corpus_stats.txt/json`)
- `results/` — captured output of every command above
