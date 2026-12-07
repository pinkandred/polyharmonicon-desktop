# generative_lab

Offline, deterministic lab for Polyharmonicon's generative sequencing. Nothing here is part of the instrument build; **no production file is modified**.

The lab drives the **real** `AppState.step()` (mutation, per-step dice, ratchet, conditions, arp, FOLLOW, euclid, patterns, undo) through `@testable import` in a debug build, headless (`PH_OFFLINE=1`, no audio). `Rig.swift` calls `tick()` by hand and reads the engine's private scheduled-event queue by reflection, so every hit/note the sequencer would sound is observed with its fractional step position, velocity and gate. Proposed models (role-aware mutation with anchors/locks, tethered evolution, accumulators, unmask layer, derived voices, generators, inter-track relations) are pure Swift in `Models.swift` / `Generators.swift`.

    ./run_lab.sh                                   # everything -> results/*.txt  (~5 min)
    .build/debug/generative-lab <command>          # one experiment

Commands: `mutation prob human dice conditions playdir euclid arp patterns interplay randomize bench` (real instrument) · `modelcheck identity evolution canon generation roles harmony inter groove longform` (models) · `benchmut benchmodels` (best run from a release build, see run_lab.sh) · `smoke`.

Read `../GENERATIVE_SEQUENCING_RESEARCH.md` first. Files: `Rig.swift` (harness + tap + reset), `Phrase.swift` (14 fixtures, install/readback), `Metrics.swift` (descriptive metrics; there is no quality score), `Audit*.swift` (experiments on the real code), `Models.swift`, `Generators.swift`, `ModelExperiments.swift`.

An AppState costs ~1.2 s to build, so one `sharedRig` is reset between experiments. Drum pads get samples of distinct length so a scheduled hit says which lane fired.

**After the overhaul (2026-10-02):** the `audit_*` experiments were written against the pre-overhaul instrument and their committed `results/` are that snapshot. The lab still builds against the production code and re-running an audit now shows the FIXED behaviour (ARP gate counts, canonical Euclid, one-pitch ratchet bursts, lane-bounded mutation …). `benchgen` (release build) measures the cost of DRIFT and the gestures.
