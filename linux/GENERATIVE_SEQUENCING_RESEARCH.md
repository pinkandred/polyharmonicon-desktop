# Polyharmonicon — Generative Sequencing: research, audit, lab (2026-10-02)

**Status (read this first): this is the RESEARCH report, written against the instrument as it was on the morning of 2026-10-02. The overhaul it proposes was implemented the same day — see `CLAUDE.md` § GENERATIVE SEQUENCING for what exists now. Sections 1–4 and the measured tables below describe the code BEFORE the overhaul (the lab's `results/` are that snapshot).** At the time of writing no production file had been modified. Everything measured here comes from `linux/generative_lab/` (`./run_lab.sh`, results in `generative_lab/results/`), which drives the **real** `AppState.step()` headlessly (debug build, `@testable import`, no audio device) and reads what the engine would sound out of its scheduled-event queue. Proposed models live only in the lab. Not validated on iPad.

How to read this document: §1–4 are the audit of what exists. §5–10 are the research. §11–19 are findings by topic. §20–21 are the experiments and metrics. §22–29 are the proposal. §30 is what only your hands and ears can answer.

Evidence labels used throughout: **[measured]** = produced by the lab on the real code or on a lab model; **[code]** = read in the source, not separately run; **[doc]** = from a manual or official page I fetched; **[snippet]** = from a search-result summary only; **[recall]** = background knowledge I did not re-verify; **[inference]** = my reading. Nothing in the metrics is a "musicality score". There is none.

---

## 0. Method and limits

* **Audit:** read `AppState.swift` (`step`, `advanceStep`, `fireGenerativeNow`, `fireGenerative`, `stepRNG`, `applyMutation`, `mutateNow`, `captureTrackLoop`, `applyEuclidFromEncoder`, `conditionPasses`, `ratchetCount`, `applyNoteZone`, `arpTick`, `arpFireSlot`, `voiceChordRefPlayback`, `followResolve`, pattern/undo/persistence code), `PanelActions.swift` (encoder map), `FollowLine.swift`. Then **ran** each behaviour: 14 fixtures (four-on-the-floor, syncopated drums, sparse percussion, bass ostinato, bass pedal, simple melody, syncopated melody, repeating motif, arpeggio, chord rhythm, sparse ambient, dense electronic, odd length 13, polymeter 16/12/7/5) through the real step engine.
* **Observation tap:** `Rig.swift` calls `tick()` by hand with `PH_OFFLINE=1`, then reads the private `scheduled` queue of `VoicePool` by reflection and flushes it. Drum lanes are identified by giving each pad a sample of a distinct length (no synthesis cost). It is a read-only tap; no production code is touched.
* **Validation of the lab's phrase-space model of today's mutation** against the real thing: simple-melody, MUT 100, noteKept at loop 1/4/16/64 — model 0.93/0.77/0.38/0.06, production 0.95/0.86/0.43/0.09 [measured, `model_check.txt`]. Close enough for the evolution comparisons; the model is slightly more destructive.
* **Research sources.** Fetched and read: Seaside Modular **Proteus manual v1.4.1** (PDF, pp. 1–20) [doc]; OXI ONE MKII guides EP.4 (accumulator) and EP.8 (Matriceal) on takazudomodular.com, Sound On Sound review of OXI ONE MKII [doc]; Torso T-1 quick-commands page (docs.torsoelectronics.com), sinesquares.net and MusicRadar reviews [doc, reviewer summaries]; Fugue Machine Classic "Main Features" page and the XLR8R interview [doc]; Cirklon manual p.163 (accumulator events) and p.141 (randomise / masks) via manualslib [doc, partial]. **Search snippets only** (not read in full): OXI Stochastic mode details, OXI "Random Perform"/drum generator parameters, T-1 "temp" function, Cirklon community usage examples (ModWiggler/Gearspace), Music Thing Turing Machine, Mutable Instruments Grids. **Not fetched, from memory [recall]:** Toussaint on Euclidean rhythms, Elektron conditional trigs / parameter locks, Steve Reich phase music, Xenakis/Markov composition, Longuet-Higgins & Lee syncopation, Dowling on melodic contour recognition. Community discussion was only seen as search-result excerpts; I did not read forum threads, so **user opinion vs documented behaviour is separated by label, not by deep reading**.
* **Gaps I could not close:** the T-1 manual PDF (manualzz/manualslib returned 403 for the full text), so T-1 `Random` per-parameter semantics are known only at the level of its quick-command page; the Cirklon manual's wrap/clamp behaviour of accumulators is not stated in the page I could read; OXI's accumulator probability ("Acm%") semantics are one line in a tutorial.

---

## 1. Current Polyharmonicon generative sequencing architecture

All of it lives in `AppState.swift` and is driven from `tick()` → `step()` on the main thread, one step ahead (60 ms lookahead), scheduling events at exact sample positions. There are **two kinds** of generative behaviour, and they must not be confused:

| kind | what it does to the pattern | features |
|---|---|---|
| **play-time dice** (non-destructive) | the stored grid is never changed; each fire is re-decided | TRIG (drop), VEL jitter, OCT ±1, NOTE zone, RATCHET, CONDITION (+ per-step cond), HUMAN timing push, SPREAD pan, SWING, arp CHANCE/PULSE/SPICE/ACCENT/WALK/RND, play direction RND/BROWN, fills (SCRAMBLE etc.) |
| **writes** (destructive) | changes `seqs` / `seqOct` etc. | MUTATION (per loop, encoder 8 and drum-lane MUT), MUTATE key (one burst), EUCLID (encoders SHIFT+5/6), RANDOMIZE TRACK (menu), CAPTURE TRACK LOOP (commit last played loop), edits |

### Signal path, user action → sound

```
encoder / panel  (PanelActions.applyEncoder)               stores one Int 0…100 per track (or per drum lane):
   probTrig probVelocity probOctave probNote(0…5) probRatchet seqCondition(0…8) seqMutation seqMutReset probTime(HUMAN)
        │                                                    drumProb[track][lane] = same set per lane  (max(lane, track) wins)
        ▼
step():  for each track: advanceStep()  (direction, wrap → loopCount++, MUT HOME restore, applyMutation)
         for each lit cell: fireGenerative()  → HUMAN push (seeded by stepRNG) → withSchedule(offset)
              fireGenerativeNow():
                 rng = stepRNG(track,row,step)          FREE: fresh entropy per fire · DICE n: seeded by projectSeed^pattern^track^row^step^(loop/n)
                 CONDITION × TRIG (both gate) → VELOCITY jitter → OCTAVE → NOTE zone → log for CAPTURE
                 → accidental (seqSemi) kept only if the degree was not re-rolled → RATCHET count → SPREAD pan
                 → triggerHit():  drum → playDrum ·  melodic → ARP pool, or exact pitch (bypasses FOLLOW), or followNote() (FOLLOW) → playPitched
         arpTick() per track: age pool, then arpFireSlot() per slot (PULSE euclid → CHANCE → pitch by mode → SPICE → ACCENT)
```

### The classification you asked for (every feature)

| feature | modifies pattern permanently | reinterprets temporarily | generates during playback | deterministic | uses randomness | preserves original | undoable | accumulates over time |
|---|---|---|---|---|---|---|---|---|
| TRIG / VEL / OCT / NOTE zone / RATCHET | no | **yes** | **yes** | only under DICE | yes (per fire) | **yes** (grid untouched) | n/a | no (memoryless) |
| CONDITION 2ND…4TH, 1ST | no | yes | yes | **yes** (loop counter) | no | yes | n/a | no |
| CONDITION 1:2 / 1:3 / 1:4 | no | yes | yes | only under DICE | yes | yes | n/a | no |
| per-step condition override | no (it is authored data) | yes | yes | as above | as above | yes | edit undo | no |
| HUMAN (timing push, late only ≤ 25 % step) | no | yes | yes | only under DICE | yes | yes | n/a | no |
| SPREAD (pan) | no | yes | yes | seeded when sequenced; live notes unseeded | yes | yes | n/a | no |
| SWING / NUDGE / QUANTIZE | nudge is authored; QUANTIZE rewrites nudge | yes | no | **yes** | no | nudge yes | QUANTIZE undoable | no |
| play direction FWD/REV/PING | no | yes | yes | **yes** | no | yes | n/a | no |
| play direction RND / BROWN | no | yes | yes | **never** (global RNG, DICE ignored) [measured] | yes | yes | n/a | no |
| **MUTATION** (encoder 8, drum lane MUT) | **yes** (every loop) | no | no | **never** (global RNG) [measured] | yes | only if MUT HOME ≠ OFF, and only the boolean grid | **no** [measured] | **yes**, unbounded |
| MUT HOME (SHIFT+7: 1/2/4/8/16 loops) | restores `seqs[t]` | no | no | yes | no | restores the pre-drift booleans | n/a | resets |
| MUTATE key | yes (3 toggles) | no | no | no | yes | no | yes, one level | no |
| EUCLID hits / rotate | yes (one-shot write) | no | no | **yes** | no | no | yes (one snapshot per gesture) | no |
| RANDOMIZE TRACK | yes, total | no | no | no | yes | no | yes | no |
| CAPTURE TRACK LOOP | yes (commits what was heard) | no | no | yes | no | no | yes | no |
| ARP modes UP/DOWN/UPDN/PLAYED/PEDAL/CONV | no | yes | yes | yes | no | yes | n/a | no |
| ARP RND | no | yes | yes | only under DICE | yes | yes | n/a | no |
| ARP WALK | no | yes | yes | **no, even under DICE** (stateful `arpWalkPos`) [measured] | yes | yes | n/a | position carries across loops |
| ARP CHANCE / PULSE / SPICE | no | yes | yes | CHANCE & SPICE only under DICE; PULSE yes | partly | yes | n/a | no |
| Fills BUILD/ROLL/HALF/DBL/REV/FREEZE/DROP | no | yes (while held) | yes | yes | no | yes | n/a | no |
| Fill SCRAMBLE | no | yes | yes | **no** (global RNG) [code] | yes | yes | n/a | no |
| chord STRUM roll | no | yes | yes | **no**: wall-clock main-thread timer, ±10 % unseeded [code] | yes | yes | n/a | no |
| FOLLOW SNAP / LINE / TRANSPOSE | no | yes | yes | **yes** (no randomness) | no | yes | n/a | memory of previous note only |

Persistence: `projectSeed`, `dicePeriod`, `seqMutReset`, `probTime`, per-lane `DrumLaneProb` are saved in the project snapshot; `mutationAnchor` (the MUT HOME) and the CAPTURE log are **not** saved (session only). Defaults are all zero ("Universal Zero Rule": the pattern plays exactly as authored).

Note on what *does not exist*: `seqProb` (default 100) and `seqRepeats` are saved/loaded but **never read** by the sequencer [code: only declared and in the snapshot]. The "STEP PROB" of older designs is gone; TRIG is a *drop* chance. There is no seeded or unseeded *melody generation*, no rhythm generation (other than EUCLID and RANDOMIZE), no relationship between tracks other than FOLLOW (pitch) and chord sources, and no long-form control other than the song chain and loop-count conditions.

---

## 2. Strengths (keep these ideas)

1. **The Zero Rule.** Everything defaults to "plays as authored". The instrument is trustworthy because of this.
2. **Probability is play-time and non-destructive** (TRIG/VEL/OCT/zone/RATCHET/HUMAN/CONDITION). The authored grid is never harmed. This is exactly the OXI "Random Perform" / T-1 "temp" idea [snippet].
3. **DICE is the right idea.** Seeding each decision on `(project seed, pattern, track, row, step, loop ÷ period)` makes variation *reproducible and arrangeable*. Measured: with DICE 2/4/8 two runs with the same seed are bit-identical (64 loops) and loops come in shared blocks (32/16/8 distinct loops of 64) [measured, `audit_dice.txt`]. DICE 1 gives a fresh but reproducible roll every loop (64 distinct).
4. **Per-lane drum probabilities** (`drumProb[t][lane]`, max with the track value).
5. **Exact pitches (accidentals) outrank FOLLOW**, and a hit knows to skip a re-roll that would destroy the accidental only when the degree is unchanged.
6. **CONDITIONS are deterministic where they can be** (2ND/3RD/4TH use per-track loop counters, so a 12-step and a 16-step track meet on different absolute bars: a free polymetric long-form) [measured: 4TH on a 16-step track fires at steps 0, 64, 128, 192; on a 12-step track at 0, 48, 96, 144, 192].
7. **CAPTURE TRACK LOOP** — "commit what you just heard" — is the single best curation primitive already in the instrument.
8. **MUT HOME** — the idea of tethering drift to an authored home — already exists; it is just manual, periodic and boolean-only.
9. Sample-accurate scheduling of every sub-step offset (nudge, swing, ratchet, human). The proposals below add **no audio-thread work**.
10. Euclid is **exact** (below).

## 3. Weaknesses

* **The vocabulary is "probability of a mechanical event", not "musical idea".** There is no notion of role (drums / bass / melody / chord), of anchor notes, of contour, of harmony beyond the single `CHORD` zone, or of distance from the authored phrase.
* **The three families are collapsed.** Evolution (MUTATION) is implemented as *transformation by coin toss* and is unbounded; generation is RANDOMIZE; transformation is nearly absent (no rotate / reverse / invert / thin / derive-a-voice).
* **No way back.** Drift is not undoable, is written into the stored pattern, and its home is forgotten at any pattern change (§4).
* **Randomness is not under the DICE umbrella** for MUTATION, RND/BROWN direction, ARP WALK, SCRAMBLE, STRUM roll, so "same seed, same result" is false for exactly the features that change the most (§4, §19).
* **No inter-track musical relationship** beyond FOLLOW.
* **One knob does two jobs** (RATCHET: chance and burst size; MUTATION on drums: all lanes at once).

## 4. Bugs / accidental behaviours (all reproduced in the lab)

Severity is my reading of how likely you are to hit it by playing.

**A. Real bugs**

1. **ARP hold is off by one: a step of gate *g* feeds the arp for *g−1* steps; AUTO (0) and gate 1 never sound under ARP.** `arpAddSequenced` pools `expiry = max(1, gate)`, but `arpTick` decrements before it fires, so an expiry-1 note is removed before its first slot. Held triad, ARP UP, 1/16: gate AUTO → **0 hits**, gate 1 → 0, gate 2 → 1, gate 4 → 3, gate 16 → 15 per bar. Same for chord tracks: a STAB chord (hold 0, GATE off) under ARP is **silent**, hold 2 → 1 hit, hold 4 → 3 [measured, `audit_arp.txt`]. (The stress-test scene hides this because it sets every gate to 2.)
2. **RATCHET under ARP kills the note.** The ratchet branch calls `triggerHit` without the gate length, so each sub-hit is pooled with expiry 1 and removed before it fires: held chord + ARP UP + RATCHET 100 → **0 arp hits** (vs 15) [measured].
3. **RATCHET × FOLLOW SNAP flams between two chord tones.** The stateful tie-break "not the note just played" treats each sub-hit as a new note, so a D between C and E ratcheted ×4 plays **C E C E**; with FOLLOW off it is D D D D [measured, `audit_probability_ratchet.txt`].
4. **EUCLID puts the first pulse off the downbeat.** The generator is the floor-formula `(s+1)·k/len > s·k/len`; for 5 pulses in 16 it writes steps **3, 6, 9, 12, 15** (cinquillo, but starting on the "a" of beat 1), and for 4 pulses by the formula steps 3, 7, 11, 15 — i.e. "four on the floor" lands a 16th *before* every beat at rotation 0. It *is* a valid Euclidean pattern: all 560 (len 1–32 × pulses) cases equal Bjorklund up to rotation, but only 64 are identical without rotation [measured, `audit_euclid.txt`]. Canonical convention (Bjorklund/Toussaint, and the T-1 manual's examples) starts on step 0.
5. **Melodic EUCLID deletes the melody.** It clears every row and writes the pulses on `lastPlayed`'s row: a 7-note, 4-pitch melody becomes 5 notes of one pitch (contour agreement 0.00) [measured]. Undoable, but it reads as a rhythm tool.
6. **Drum MUTATION at track level touches all 16 lanes every loop,** including lanes the pattern never used. Four-on-the-floor (4 lanes) at track MUT 20 → **16 of 16 lanes populated** after 64 loops; the kick lane goes from 4 hits to a mean 7.75 (the fixed point of "toggle a random step" is 50 % density per lane); the whole kit saturates (density 1.0 after 512 loops) [measured, `audit_mutation.txt`, `audit_interplay.txt`].
7. **Mutation on a chord track writes a hidden grid.** `advanceStep` + `applyMutation` run for chord tracks; with MUT > 0 hidden cells light (8 after 40 loops), the progression is untouched, and `patternHasData` turns true for a pattern that has no notes [measured].
8. **`1ST` condition fires only in the first loop of the transport.** `loopCount` is reset by PLAY, not by pattern change, so a pattern switched in at loop 3 never plays its 1ST steps [measured: `1......`].

**B. Surprising-by-design (probably unintended consequences)**

9. **Drift is irreversible and invisible to undo.** Per-loop MUTATION never takes an undo snapshot (`hasUndo` stays false after 10 loops). It is written into the live grid, which `selectPattern` stores into the pattern slot. Leaving and coming back keeps the drifted pattern and **forgets the home** (`touchAuthoredAll`), so MUT HOME stops restoring: after a switch before the boundary the grid stayed at noteKept 0.71 against the authored phrase instead of returning to 1.00 [measured, `audit_patterns_undo.txt`]. Bounce/chain playback goes through `selectPattern`, so a **bounce can rewrite stored patterns** [code, not run].
10. **MUT HOME restores only the boolean grid** (`seqs[t] = home`); `seqOct` set by added notes, and the velocity/gate/accidental of cells that were toggled, stay. Notes added by mutation get the cell's *stale* detail or the default 0.7 velocity [code].
11. **Note zones.** OCTAVE picks from {−1, 0, +1} uniformly, so a third of notes do not change and the others flip contour (noteKept 0.33, contour 0.67). ADJACENT clamps instead of reflecting: degrees 0 and 7 stay put 48 %/46 % of the time, middle degrees never do. IN-SCALE/WILD ignore register and neighbours: contour agreement with the authored melody 0.43–0.49, interval distribution distance 0.61–0.84, and 628 strong-beat non-chord tones of which only 18 % resolve by step [measured]. CHORD zone: 100 % triad tones, contour 0.36–0.39.
12. **A note-zone re-roll loses an accidental:** 8 notes authored +1 semitone under IN-SCALE keep the out-of-key pitch in only 70 of 801 fires (≈ 9 %, the 1/8 chance the same degree is drawn) [measured]. **FOLLOW SNAP overrides the zone entirely:** zones OFF/IN-SCALE/WILD all land on {C, E, G} [measured] — the zone control is dead under FOLLOW.
13. **DICE does not cover** MUTATION, RND/BROWN direction (both measured non-identical across two same-seed runs), ARP WALK (stateful: 16 distinct bars of 16 even under DICE 2), SCRAMBLE, the chord STRUM roll (`DispatchQueue.main.asyncAfter`, ±10 % unseeded; also not sample-accurate) [measured/code]. Also RND direction makes `loopCount` advance irregularly (182 mutation events in 3200 ticks vs 200 for FWD), so conditions/MUT HOME fire at random times.
14. **RATCHET: one knob sets chance *and* burst size** (2 hits up to 33, 3 at 34–67, 4 from 68; P(burst) = knob). A burst is a fixed ×0.72 velocity decay at even spacing inside one step and can spill past the next step boundary once swing/nudge/HUMAN are stacked (swing 50 + nudge 30 % + HUMAN 50 + ratchet 100: hits at 1.64, 1.89, 2.14, 2.39) [measured].
15. **HUMAN** pushes each *cell* independently: kick and hat on the same step flam by up to 0.24 step (mean 0.10 at HUMAN 100), and the three notes of a stacked triad on one melodic step play in random order (low→high in 9–11 of 50 strikes across runs; 1 in 6 expected from a random order) [measured].
16. **RANDOMIZE TRACK** wipes all step detail (velocity, gate, nudge, accidental, condition): gate lengths kept on new notes 0.00; melodic density ≈ 0.50, drum cells 20 %; a four-on-the-floor kit goes to density 0.97 and noteKept 0.20 [measured].
17. **CAPTURE** commits row, step, velocity, octave of the last loop, but not gate/accidental/nudge: after capturing an IN-SCALE-zone loop, all 4 lit cells have **no gate** while 4 off cells still carry the old gate length (stale; re-applies if a note is later placed there) [measured].
18. **Drum NOTE and OCT dice are inert** (identical to baseline) but still occupy encoder slots [measured].
19. `seqProb`, `seqRepeats` are dead state (above).

---

## 5. What OXI ONE MKII teaches us

*Sources: [doc] takazudomodular EP.4 (accumulator) and EP.8 (Matriceal); [doc] Sound On Sound review; [snippet] Flow / Random Perform / drum generator.*

**Model.** OXI has no single "random" function. It has *several independent sequencing dimensions* and a handful of cheap, orthogonal ways to make them disagree with each other.

* **Matriceal mode:** four sequencers, each with **ten parallel lanes** — Trig, Note, Interval, Pulses, Velocity, Octave, Gate, Trigger Probability, Retrigger, CV Glide — and **each lane has its own length, time division and direction** [doc]. The guide's own advice: "Setting the Trig lane to 8 steps and the Note lane to 5 steps means each loops independently, creating an evolving sequence." Rhythm and pitch are separate loops of different length: the combined pattern repeats only at the least common multiple. The tutorial's design philosophy is restraint — minimal elements, then let differing lane lengths do the work.
* **Interval lane:** instead of pitches, values that *accumulate* within the scale, cycling at limits. **Pulses lane:** repeats/ties/ratchets with three trigger modes. **Retrigger lane:** ratchets, "probability around 30 % creates random accents".
* **Accumulator:** per step (or per track): `Amt` (semitones, scale-quantised: "notes move within the scale you've set"), `Acml+/−` limits, four limit modes **Clip / Wrap / Pendulum / Hold**, and a trigger rule: accumulate on **All**, **Step** only, **Repetition** only (first trigger original), or **None** (counts silently). There is a probability/logic gate (`Acm%`, Flow-linked) and a **Poly mode: "all notes on that step are offset simultaneously, enabling automatic chord progressions."** [doc]
* **Flow / Random Perform [snippet]:** variations (and randomisation of chosen parameters) that are *set up in advance and engaged by a performance gesture*, applied **non-destructively**. The reviewer's point: capture pleasing states into pattern slots, "contrasting with instruments where once you've moved on there's no going back." [doc, SOS]
* **Drum pattern generator [snippet]:** an X/Y pattern space, per-track density, and **Chaos = "the amount of variation per playback cycle"**.
* **Harmonisation [doc, SOS]:** a track can follow the chord progression of another track, "imposing order on chaos" with generative sequencers.
* **Stochastic mode [snippet only]:** note probability, octave range, time-division range, pitch and rhythm randomisation; its documentation I could not read, so I make no claim about its algorithm.

**Lessons that matter here.**
1. **Decouple the dimensions and give them different lengths.** Polymeter between *lanes of one track* is the cheapest way to turn a few authored bars into a long form without any randomness. Polyharmonicon already has per-track length; per-**dimension** length (pitch loop 5 vs rhythm loop 8) does not exist. [inference: this is the highest-ratio idea in the OXI manual; see §29.]
2. **Accumulators are scale-aware and bounded** (limits + a limit *behaviour*). Bounded drift is controllable; unbounded drift is not. Contrast with MUTATION today.
3. **Deterministic evolution is performable:** the accumulator is a counter, so the musician can predict it and use it as arrangement.
4. **Probability is non-destructive and gated by a performance gesture.** A Flow-like "engage" is the instrument-like form of "temporary reinterpretation".
5. **Harmony is imposed by following another track**, not baked into the generator; the generator stays harmony-agnostic.

## 6. What Torso T-1 teaches us

*Sources: [doc] docs.torsoelectronics.com quick commands; [doc/reviewer] sinesquares.net, MusicRadar; [snippet] manualslib text on Euclid redistribution. The full manual was not readable.*

**Model.** The T-1 gets complexity from **a few orthogonal numbers per parameter, evaluated together every step**:
* Rhythm: **Steps, Pulses, Rotate, Division** (Euclid): "a pulse is an event applied to a step"; if the step count changes, "any Euclidean generated pulses will be redistributed evenly" [snippet]. So Euclid is a **live rule, not a write**. Each track has its own length (polymeter) and division.
* **Every parameter is itself a short pattern** (velocity, pitch, repeat/gate...) with its own length, so rhythm and pitch loops of different length interlock (the same lever as OXI Matriceal) [reviewer summaries].
* **RANDOM:** hold Random and turn a parameter to assign randomisation of that parameter; the *amount* is set with the Random knob and the **rate/smoothing** with CTRL+turn [doc]. Randomness is *per parameter and bounded*, never "replace the pattern". (Exact distribution not documented in what I could read.)
* **Pitch:** a note-interval value per step, quantised to a scale, plus **Harmony** (transposes "in a harmonic way, mostly for chords") and **Voicing**, which "works like an arpeggiator", reorders or inverts the notes of the chord [reviewers].
* **Cycles:** up to **16 per-track snapshots of the *full parameter state*, played one after another** ("store/recall up to 16 per-track snapshots", double-tap Cycles) [doc]; "a Cycle is essentially another pattern that can have completely different values." With 64 steps × 16 cycles, "up to 1024 steps" [reviewer]. This is *authored* long-form: small parameter sets chained.
* A **temporary-change function that reverts automatically** is reported by MusicRadar [snippet-level; I could not verify exact behaviour].
* The reviewer's honest limitation: you cannot place each note where you want; you must treat it "as a collaborator" — the opposite of Polyharmonicon's promise. **The T-1 is a generator you steer; Polyharmonicon should be an authored phrase you can push.**

**Why small input gives complex output** [inference, supported by the lab's polymeter/accumulator runs]: (a) Euclid distributes pulses with a *maximal-evenness* prior that is musically good by construction (all 560 PH cases are maximally even too: §14); (b) several short, mutually prime loops interlock; (c) each parameter has a *range* (bounded), so nothing leaves its register; (d) cycles are authored, so the long form is the musician's.

**Lessons.** (1) Euclid should be a *relationship* (steps↔pulses↔rotation survives a length change), at least as a lane "RESHAPE" that re-times existing notes (§28). (2) Randomness is a property of a **parameter**, with an amount and a rate — "VEL jitter 40 %" is already so; "mutation" is not. (3) **Snapshots of whole parameter states chained in a list are a ready-made arrangement unit** and map straight onto Polyharmonicon's existing patterns/chain/`patternVels…` storage (§29).

## 7. What Cirklon teaches us

*Sources: [doc] Cirklon manual pp. 141 and 163 (manualslib; partial text); [snippet] ModWiggler/Gearspace usage examples.*

**Model.** The Cirklon's P3 patterns carry **aux events** (internal controller messages) that act on *playing* pattern values (note, velocity, length, delay) or on pattern settings. Relevant groups [doc]:
* **Three accumulators**, each able to modify **note, velocity, or aux-D**. Events: absolute offsets (0–127) and **relative offsets (−127…+127)**, accumulator limits settable by events, **defeat events** (note/velo/auxD acc defeat) that stop the accumulator affecting *this step only* ("accumulators are not reset; any offset events on the same step still apply"), and events that apply the aux-D accumulator to **step length and delay** ("add dAcc to leng / dlay").
* **Randomise** group: add a random amount to any numeric pattern value, or **random masks**: "the value sets the probability that a step with the gate already active will remain active" — i.e. mask = a *thinning* probability.
* Not conditional steps as such; but **accumulator-masked gating** gives conditions: "mask gate unless dAcc > n" prevents a step from playing until an accumulator has reached a value [snippet, community]. Community use [snippet]: an aux D accumulator transposes each step, aux B/C change that accumulator by ±2 per step, aux A decides how often the process triggers; or an alternate "Set Note" sequence is **unmasked gradually over time** by an accumulator, with randomised masking probability per step per pass.

**The idea you asked about — parameters affecting parameters.** One lane's *values* are inputs to another lane's *effect*, evaluated each step, with state held in small counters that persist across loops. That yields *controlled evolution*: deterministic, inspectable, with every dependency authored. The effect of a counter is bounded by limits and defeatable per step (an "anchor" mechanism: a step can opt out of the evolution).

**What I tested in the lab** (§20): an accumulator that moves a phrase ±3 scale steps as a pendulum has an exact cycle of 12 loops, **keeps contour 1.00** (it is a parallel transposition) and noteKept 0.17 — i.e. the *shape* is the identity, not the pitches; an accumulator that moves only the beat notes (anchors) keeps noteKept 0.79–0.88 and has a cycle of 8; a Cirklon-style "unmask 6 authored extras over a 16-loop wave" keeps noteKept **1.00 throughout** (base never touched) with an exact cycle of 32 loops [measured, `model_evolution.txt`].

**Lessons.** (1) Counter-driven, *deterministic* evolution is a first-class tool and costs nothing at runtime. (2) **Per-step defeat/opt-out** = per-note "locked" flag (the anchor idea). (3) Unmasking an *authored* second layer is the safest long-form generator: the musician wrote every note that can ever sound. (4) Randomness appears only as thinning probabilities ("mask"), never as pitch replacement.

## 8. What Proteus teaches us

*Source: Proteus manual v1.4.1 [doc], read in full for the sections quoted.*

Proteus is the clearest model of the **machine-suggests / human-selects boundary**. Facts [doc]:
* "The tension between predictability and surprise is central to the experience of music … Proteus is a tool that allows you to explore the balance between repetition and novelty."
* It **generates a sequence, then repeats it**. At the end of each pass there is a probability it scraps it and makes a new one; that probability *rises with time* ("patience"), and **fully patient = never**. Three ways to make a new melody: button, trigger, or boredom.
* **COMPLEXITY** shapes the *next generated* melody: CCW = "very simple, sometimes only one or two different notes… a more rhythmic melody, a simple bassline"; noon = more complex, "emphasise ascending and descending runs"; CW = "most complex… a pre-curated balance of the internal parameters". The manual says why: people "tend to move in ascending or descending trains, and they tend to use certain notes of the scale more often than a purely random selection would".
* **Scale weights:** each scale degree has a *weight* = the probability it is chosen when generating (custom scales can set the weights).
* **DENSITY:** what percentage of notes play; "notes appear and disappear **in an order that is specific to the sequence — the 'rest order'**. If you turn Density down to 10 %, up to 90 %, and back to 10 %, you go back to the exact same notes at 10 %." A new rest order appears only when the length changes.
* **OCTAVE:** probability of an octave transposition; it *strays only one octave up or down from base, and "if the melody transposes up one octave, the next octave transposition will always be back down"*.
* **MUTATE:** probability that **a single note** will change in the next cycle; the changed note is shown in pink.
* **LOCK (a physical switch):** "In the up position the melody will never change. This also prevents octave transpositions and mutations." Different from patience ∞, which only stops *new melodies*. 
* **Pattern bank (4 slots):** save a melody you like; "Preserve melody parameters" makes a loaded melody sound exactly as saved; tip: "load the melody from memory, let it mutate, and then reset it to its original form periodically by sending a trigger into NEXT." Saved melodies are stored in their *base-octave form*.
* **First note is always root** (option), **ROTATE** (settings: rotate the sequence by one step per knob step), gate length, slew.
* **Knob lock:** after a mode change or load, a knob does nothing until returned to its saved position (shown blue/red → purple) so touching a control never silently changes the melody.

**The boundary between suggestion and curation** [inference]: Proteus draws it at four places, all *instrument-like*: (1) **NEW** (suggestion), (2) **LOCK/patience** (stop change), (3) **pattern bank** (keep), (4) **NEXT** (return). Mutation is *one note per cycle*, shown, and *lockable*. Randomness never silently replaces what you kept.

**Lessons.** (1) **Rest-order** (a fixed per-phrase permutation; density as a prefix of it) makes thinning *reversible and nested* — the lab confirms nested sets for 50 seeds, while today's TRIG is a fresh roll per hit (§14). (2) **Weighted, run-biased melody generation** beats uniform random: generated melodies had 0.43–0.45 stepwise motion, 0.14–0.23 leaps, 0.70 strong-beat chord share against 0.23 / 0.47 / 0.49 for a uniform pick per note (today's WILD zone) [measured]. (3) **Complexity 0 = one or two pitches repeated** is also useful (bass). (4) Mutation size is one note per cycle, not "toggle anything". (5) **Locking must be one gesture and must stop every kind of change.** (6) Octave moves should be *paired* (up then back) so the register is bounded.

## 9. What Fugue Machine teaches us

*Sources: Fugue Machine Classic Main Features page [doc]; XLR8R interview [doc]. Why results stay recognisable is my analysis from lab measurements.*

**Model** [doc]. **One authored sequence is read by up to four playheads.** Each has: speed relative to master tempo (÷8 … ×8, plus dotted/triplet), a start offset, direction/style (forward, reverse, forward-reverse, reverse-forward), octave and single-note (pitch) transposition, a harmonic **invert** switch, and its own velocity range; plus a global transpose. The creator's words: "the most eloquent technical design was to have one music sequence being read multiple times", automating what he used to do by hand in a piano roll — "copy/paste notes, stretch them, reverse them, shift them up and down" — and "the idea of applying mathematical operations to music always fascinated me" (Bach).

**Why it is generative without randomness.** Every derived voice is a **function of the authored phrase** (time-scale, time-shift, reverse, transpose, invert). The interval content is either preserved exactly or negated exactly, so the derivation is *provably related* to the source.

**Lab measurements** (`model_derived_voices.txt`) [measured]. For the motif cell, simple melody and arpeggio, two playheads:
* A **half-speed** voice (period 32): **100 % of its interval trigrams occur in the source** (and 0 % inverted). The same for the arpeggio at ½×.
* **Offset canon at the same pitch** (offset 3): trigrams in source 0.50–0.80, harmonic collision 0 for the simple melody.
* **Parallel voice a third above (+2 steps)**, offset 4: consonant fraction 0.62–0.75; **a fifth above (+4)** at offset 8 on the arpeggio: consonant fraction **0.19** — the same transform is musical or not depending on the phase and the interval: derived voices need a *harmonic* check (consonance with the other voice / the frame), not just a time check.
* **Inversion about the tonic:** trigrams in source 0.00, in the inverted source **1.00** (the voice is the mirror image).
* **2×/3⁄2×** voices need sub-step timing (the lab renders them on a 2× grid); the sequencer already has half-step offsets (DBL-TIME).

**Lessons.** (1) *Transformation of authored material is generative.* Time-related voices of one phrase give contrapuntal richness with **0 random bits**. (2) Recognisability is a *measurable invariant*: speed/offset keep intervals; reverse/invert keep their negation. (3) Phase and ratio relationships matter more than the number of voices (3:2 gives period 32 loops from a 16-step phrase). (4) For Polyharmonicon the natural expression is **"derive this track from that one"** (ECHO/CANON voice onto another track), where FOLLOW already handles harmony.

## 10. Other relevant systems

* **Music Thing Turing Machine [snippet + Music Thing page]:** a 16-bit **looping shift register**; as the bit leaves it is flipped with probability 1−lock and re-inserted. One knob goes **random ↔ slips (occasionally changes a note) ↔ locked ↔ double-locked**. This is the cleanest published model of **tethered evolution with one control and exact lock**, and it makes the point that "drift" = *bounded edit rate on a looping memory*, not a random walk away. My `Evolve.tethered` is the same idea with musical edit operators and a pull toward home.
* **Mutable Instruments Grids [snippet, official docs excerpt]:** a drum map "obtained through machine learning" on a corpus of drum loops: **X/Y picks the skeleton, per-channel density morphs "from a sparse backbone to a frantic pattern"**, a CHAOS knob adds per-cycle randomness, plus a "vanilla Euclidean" mode. Lesson: **density as a prefix of a ranked list of positions** (backbone first) — the same idea as Proteus' rest-order, drum-shaped.
* **Elektron conditional trigs and parameter locks [recall]:** `1:2`, `3:4`, `FILL`, `PRE`, `NEI`, `1ST`… PH's CONDITION is already in this lineage; PRE/NEI (condition on whether the *previous* conditional step fired) is the cheapest "inter-step relationship".
* **Euclidean rhythms (Toussaint) [recall]** and **syncopation measures (Longuet-Higgins & Lee) [recall]:** used here only as *descriptors*.
* **Phase music (Reich) [recall]:** the canon runs in §9 are the discrete version (two loops, ratio 1:1 with drifting offset or 3:2).
* **Markov / constrained random walks [recall]:** the melody generator in the lab is a first-order interval Markov with direction persistence and metrical chord-tone weighting — not a corpus model, deliberately tiny.
* **Not added:** cellular automata, L-systems, constraint solvers: they did not beat the simple models on any measurement below and do not map to an instrument gesture.

---

## 11. Generation vs transformation vs evolution

| family | what the musician provides | machine does | example verbs | today | lab model |
|---|---|---|---|---|---|
| **A. Generation** | a role + a few dials | makes material where none existed | NEW, DENSITY, COMPLEXITY | RANDOMIZE (uniform), EUCLID (rhythm only) | `Generate.melody / drums / bass` |
| **B. Transformation** | a phrase | derives related material | ROTATE, REVERSE, INVERT, THIN/FILL, ECHO/CANON (another track), MUTATE (n small edits) | MUTATE key (3 coin-toss toggles), RANDOMIZE | `Transform.*`, `Mutator`, `Canon` |
| **C. Evolution** | a phrase + rules | changes it *over time* under rules | DRIFT, ACCUMULATE, UNMASK, CONDITION ladder | MUTATION encoder (unbounded), CONDITIONS, DICE, MUT HOME | `Evolve.tethered`, `Accumulator`, `Unmask`, ladder |

They differ in **when** (instant vs over loops), **where the result lives** (written vs played-through-a-view), and **what is allowed to change**. Collapsing them into a single RANDOM button is the main design error to avoid. The proposal (§22) gives each its own verb and its own place to store the result.

## 12. Rhythm findings

* **Rotation is a groove change, not a variation.** For E(5,16) the syncopation index of the 16 rotations ranges **3.0–7.0**; for E(7,16) 4.0–8.0 [measured, `model_generation.txt`]. A rotation of a *whole* kit keeps relationships (kick against snare) but rotating one lane changes the feel. Today's EUCLID rotation knob is therefore musically powerful, and its **default rotation is wrong** by convention (§4.4).
* **Syncopation is controllable with one dial.** The lab's drum generator (`Generate.drums`) sweeps `sync` 0→1: kick syncopation 0.29 → 8.30, kit onset entropy 2.32 → 3.11 bits, density 0.32 → 0.54, **backbeat snare kept 1.00 at every setting** — an anchor that does not move (the identity of the groove) [measured].
* **Groove survives edits that protect anchors.** syncopated-drums, 64 loops, mean of 40 runs [measured, `model_groove.txt`]: today's drum MUT 6 % (≈ 1 toggle/loop) → backbone (kick on beats + snare backbeat) kept 0.90, density × 1.00; MUT 20 % → backbone 0.73; role-aware tethered → backbone **1.00**, noteKept 0.88–0.90, syncopation change 0.03. Note this is the honest result: **at low rates today's drum drift is not catastrophic for 64 loops; the damage is the unbounded fixed point** (every lane 50 % dense, §4.6) and the loss of the backbone at higher rates.
* **Ghost notes work in the syncopation slots** (the 16ths *before* strong positions). The proposed ghost operator places quiet (vel 0.32) hits there; syncopation delta stays ≤ 0.07.
* **Ratchets** are musical when they are rare and tied to metrical position; today's single knob forces ×4 at ≥ 68 (§4.14).
* **Microtiming:** HUMAN is late-only by design (no lookahead for rushing) — keep; but it should be *per voice-group*, not per cell (the kick/hat flam and the strum-order scramble are accidents).
* **Pattern-length interaction:** per-track lengths already give polymeter (verified 16/12/7/5 and the condition phase table in §2). Not exposed: *per-lane* lengths (OXI/T-1).

## 13. Melody findings

* **Today's MUTATION removes notes from stepwise melodies quickly and then grows them back as random pitches.** simple-melody, noteKept at 1/4/16/64 loops: MUT 20 → 0.98/0.93/0.75/0.46; MUT 50 → 0.98/0.89/0.62/0.16; MUT 100 → 0.95/0.86/0.43/0.09. Contour agreement (direction of consecutive intervals) at loop 64: 0.76 (MUT 20), 0.48 (50), 0.54 (100). The added notes are uniformly random degrees (8 rows) at the track's commonest octave, with the cell's stale velocity [measured/code]. Time to lose half the notes ≈ 50 loops (MUT 20), ≈ 25 (MUT 50), ≈ 12 (MUT 100). The *rate ceiling* on melodic tracks is one toggle per loop.
* **Contour is the identity of a melody; pitch identity is secondary** [measured]: an accumulator that transposes by up to ±3 steps keeps contour 1.00 with noteKept 0.17; today's zones keep noteKept 0.05–0.33 *and* lose contour (0.36–0.67).
* **The lab's contour-preserving neighbour operator** (a note may move one scale step as long as no adjacent interval changes sign) holds contour at 0.86–0.99 for n = 1–2 edits (0.99–1.00 with pitch locked, i.e. rhythm-only edits) and the anchors (first/last/highest/lowest/beat notes) at 1.00 for all n ≤ 8, vs the coin-toss at anchors 0.59 for n = 8 [measured, `model_identity_curves.txt`].
* **Generation:** run persistence + chord-weighted strong beats matter (stepwise 0.43, run length 1.47–1.63, strong-beat chord share 0.68–0.70) vs uniform (0.23, 1.28, 0.49). Complexity 0 gives 1.94 distinct pitches (bass/riff), complexity 1.0 gives 6.12 [measured].
* **Pitch constraints:** every PH melodic dice stays in the key; none has a *register* concept (WILD/IN-SCALE ignore the octave of the source note; the lab's generator takes `lo…hi`).

## 14. Drum findings

* **Role matters.** Kick on beats and snare backbeat are the identity; hats/ghosts are decoration. The lab's anchor rule (kick on strong positions, snare on 4/12) is enough: with it, role-aware edits keep anchors at 1.00 and change onsets by ≤ 0.12 at distance 0.3 [measured].
* **Density thinning as a ranked prefix** (Grids/Proteus) is reversible; TRIG is not. `Transform.thin` keeps downbeats/accents last.
* **Today's per-lane controls are good** (lane TRIG/VEL/RATCHET/COND/MUT). The problems are the track-level macro writing to all lanes (§4.6) and the inert NOTE/OCT slots.
* **Euclid:** equivalent to Bjorklund up to rotation for every case 1…32 × 0…n [measured]; default rotation puts pulses off the beat (§4.4); not re-shaped on length change (E(5,16) → length 12 keeps 3 pulses: steps 3, 6, 9) [measured].
* **Fills** are performance gestures with their own algorithms (BUILD/ROLL/SCRAMBLE/DROP) and are *not* part of the generative design; they should be left alone except for seeding SCRAMBLE.

## 15. Bass findings

* A bass line is **a rhythm derived from the kick plus a root, with approach notes**. The lab's `Generate.bass(kick:frame:)`: with the kick of the syncopated kit, follow 0.5/1.0 gives bass onsets on kick 0.83/0.80, bass/kick count 0.77/1.29, and across kick counts 2–8 the bass count correlates with kick count at 0.85 [measured, `model_inter_track.txt`].
* Anchors for bass: root on step 0 and on strong beats; mutation freedom for pickups and passing tones. Pedal tones (bass-pedal fixture): the only safe edits are octave/gate; the role-aware mutator touched it with noteKept 1.00, contour 1.00.
* **ARP/ratchet interplay on bass is where today's bugs bite** (§4.1–3): a gate of 0/1 under ARP is silent.

## 16. Harmonic-context findings

* **Frame:** the lab classifies each note against the chord frame as *chord, tension, passing, neighbour, appoggiatura, free* [measured, `model_harmony.txt`]. Authored melodies: chord share 0.67–0.75; today's WILD re-roll: chord 0.49, **free 0.42**, and of 628 strong-beat non-chord tones **18 % resolve by step**; today's CHORD zone: 1.00 chord tones (blandly "correct", contour destroyed); proposed pitch-only mutation (rhythm locked, distance 0.5): chord 0.61, tension 0.05, passing 0.04, free 0.28, resolved 0.23; proposed generator: chord 0.53, tension 0.07, passing 0.06, neighbour 0.04, appoggiatura 0.01, resolved 0.34.
* The numbers show *where musical tension comes from*: **non-chord tones on weak steps that move by step, and strong-step non-chord tones that resolve by step.** The generator and the `chordtone` operator encode "strong step → chord tone; weak step → neighbouring tension tone" and leave 27–30 % of tones outside the chord on purpose. **Musical does not mean diatonic**: nothing here removes chromatic exact pitches (they bypass everything, as today).
* **Use of existing context:** `currentChordPCs` (union of sounding chord sources) and `activeChordRef` exist; `ChordSense.localCollection` gives the established key. A generator/mutator needs only a `Frame{chordDegrees}` (computed from those) and the scale; history-awareness can wait.
* **FOLLOW is orthogonal and should stay at playback.** Generative changes should be made in *scale-step space* of the authored phrase; FOLLOW then maps the result. (Today FOLLOW SNAP *overrides* NOTE zones, §4.12; if zones become musical operators, FOLLOW will still win on chord tones — intended; but the zone UI should say so.)

## 17. Long-form evolution findings

*Bass ostinato, 64 loops, [measured, `model_longform.txt`, `model_evolution.txt`].* Horizons 4/8/16/64 loops; "distinct loops" counts different bars:

| strategy | distinct @4/8/16/64 | mean distance from authored per 8 loops |
|---|---|---|
| flat repeat | 1/1/1/1 | 0.00 (all) |
| **ladder** (every 4th loop a turnaround, every 8th a bigger answer, every 4th block of 16 a thinned breakdown) | 2/3/5/16 | 0.05 0.05 0.05 0.05 0.04 0.04 0.46 0.46 |
| today MUT 20 drift | 2/2/3/11 | 0.11 0.14 0.14 0.27 0.50 0.57 0.64 0.71 |

The ladder is deterministic, authored by rules, **always returns to the phrase**, and is interesting at every horizon: bar 1 is the phrase, bars 4/8 carry small answers, 16 and 64 carry structure. Today's drift moves *monotonically away* from the phrase (0.11 → 0.71); within 64 loops it has abandoned it.

Evolution models [measured, 40 runs, simple-melody, 256 loops, noteKept at 4/16/64/256; contour at 256]:

| model | noteKept | contour@256 |
|---|---|---|
| today (toggle, no pull) | 0.76 / 0.34 / 0.07 / 0.06 | 0.47 |
| role-aware edits, no pull | 0.65 / 0.34 / 0.17 / 0.16 | 0.48 |
| tethered, gravity 0.15 | 0.70 / 0.42 / 0.31 / 0.30 | 0.64 |
| tethered, gravity 0.40 | 0.73 / 0.50 / 0.46 / 0.49 | 0.82 |
| tethered, gravity 1.00 | 0.80 / 0.66 / 0.68 / 0.69 | 0.96; returns to the *exact* authored phrase in ≈ 4.5 of 240 loops |

Gravity is a **stationary distance**: a single dial sets how far the phrase breathes. (The tethered models lose some density — ×0.79–0.82 at gravity ≥ 0.15 — a tuning item: the revert step currently prefers restoring/removing; ghost-add balance should be symmetric.)

## 18. Inter-track findings

[measured, `model_inter_track.txt`] Which relationships produce useful music:
* **Bass from kick (follow + pickups): works** (above): the bass locks to the kick (0.80–0.83 of bass onsets on kick), density follows (r = 0.85), syncopation matches the kick's when follow = 1.
* **Melody leaves room for the bass: works cheaply.** Collision of the syncopated melody with the bass ostinato 0.83 → 0.00 by moving colliding notes one step later; no notes lost; contour kept 1.00.
* **Percussion answers the melody's rests: works** (0.00 overlap by construction, density 0.19, syncopation 0.00 — the answer is on-beat or near it, which may be too tame; **ears needed**).
* **Random 6-note line against the bass** collides 0.44: chance level. Any deliberate relationship beats chance by a wide margin.
* Not tested because it needs more than one track's harmony: "chord rhythm → accompaniment rhythm". The chord track's rhythm is already a data structure (`chordTrackProgression` with holds); deriving a track from it is a *transformation* verb (§22).

## 19. Human-curation / undo / locking findings

* **Existing primitives (keep):** CAPTURE (commit what you heard), UNDO (one level), MUT HOME (return), DICE (repeatable variation), exact pitches (a note you've fixed).
* **Missing:** KEEP vs RETURN as one gesture each; LOCK that stops *every* kind of change on a track (Proteus has one switch; here, mutation, zones, dice and arp each have their own); per-**dimension** protection; per-**note** protection (anchor flag, Cirklon "defeat").
* **Findings:** drift is neither undoable nor tethered nor stored with its home (§4.9). CAPTURE leaves stale detail (§4.17). The lab's dimension locks work as intended [measured, `model_roles_locks.txt`]: *rhythm locked* → rhythmEd exactly 0.00, onsets kept 1.00 (notes still change, contour 0.87–0.95); *pitch locked* → contour 0.98–1.00, rhythm edit 0.09; *velocity locked*/*density locked* leave the rest alone.
* **Simplest instrument-like interaction** [inference]: three things on the panel and nothing else — a **DRIFT** amount (what MUTATION already is: encoder 8), a **MUTATE** key (tap = one small musical edit; hold longer = more), and the existing **CAPTURE/UNDO/MUT HOME**; plus a SHIFT-layer **LOCK** row of three toggles (PITCH · RHYTHM · VELOCITY) that apply to both. No menus.

---

## 20. Experiments performed

All reproducible with `./run_lab.sh` (≈ 5 min in debug, of which ≈ 3 min is the heavy `bench`). Files in `linux/generative_lab/results/`.

**On the real instrument** (`Rig` → `AppState.step()`):

| file | question | headline |
|---|---|---|
| `audit_mutation.txt` | how does MUTATION drift, per fixture/level/loop? | §13; drums saturate; MUT HOME restores booleans only; MUTATE key = 3 toggles |
| `audit_probability_ratchet.txt` | do TRIG/VEL/OCT/zone/RATCHET do what they say? | TRIG exact; VEL sd 0.21 at 100 (cap ±0.45); OCT symmetric; zones §4.11; ratchet table; **SNAP flam**; **ARP + ratchet silent** |
| `audit_human.txt` | what does HUMAN do to simultaneity/order/seeding? | max push 0.25 step; flam 0.10 mean; strum order random; seeded only under DICE |
| `audit_dice.txt` | what does DICE make repeatable? | per-hit dice yes; MUTATION & RND direction no |
| `audit_conditions.txt` | loop patterns of each condition; 1ST; polymeter | deterministic ones exact; `1ST` once per transport; random ones 0.51/0.34/0.27 of loops |
| `audit_playdir.txt` | direction & loop counter | RND 11–13/16 distinct steps in a 16-tick window; irregular loop counter |
| `audit_euclid.txt` | Euclid vs Bjorklund | 560/560 equal up to rotation; 64 equal unrotated |
| `audit_arp.txt` | arp gate, modes, repeatability, chance/pulse/spice | **off-by-one**; modes listed; WALK not repeatable |
| `audit_patterns_undo.txt` | pattern change, undo, chord-track mutation | drift persists; home forgotten; no undo; hidden chord cells |
| `audit_interplay.txt` | accidental × zone, FOLLOW × zone, timing stack, drum dice, drum MUT lanes | §4.11–12, 4.14, 4.18, 4.6 |
| `audit_randomize_capture.txt` | what RANDOMIZE and CAPTURE leave behind | §4.16–17 |
| `bench_rig_debug.txt` | cost | §27 |

**On lab models** (pure Swift): `model_check.txt` (validation), `model_identity_curves.txt` (n = 1,2,4,8 edits × 10 phrases × 4 operators × 300 trials), `model_evolution.txt`, `model_derived_voices.txt`, `model_generation.txt`, `model_roles_locks.txt`, `model_harmony.txt`, `model_inter_track.txt`, `model_groove.txt`, `model_longform.txt`.

**Not done on purpose:** no listening renders (the final test is playing it), no iPad run.

## 21. Metrics and results

**Descriptive metrics implemented** (`Metrics.swift`, none combined): onset retention/addition, note retention (step+pitch), rhythmic edit distance (plain and rotation-minimised), density ratio, syncopation (LHL-style, per bar), contour agreement (sign of consecutive intervals on shared onsets), pitch-class (degree) histogram distance, register shift, interval-histogram distance, accent-step Jaccard, motif (interval-trigram) Jaccard, onset entropy (bits), chord-tone ratio (all/strong), tone-class shares, collision, exact period / first repeat of a loop sequence, "distinct loops".

**What the metrics showed about preserving the idea** (rhythmic identity, contour, anchors, chord tones, motif, repetition structure, accents, density, register, phrase boundaries, syncopation, harmonic function):

* *Rhythmic identity* is preserved by **keeping the onset set and metrical anchors**; the coin-toss changes rhythmEd 0.06 per edit for melodies and 0.12–0.34 as edits accumulate; with the rhythm lock it is exactly 0.
* *Contour* is the sensitive one: **a single IN-SCALE re-roll costs 0.5 contour agreement**; neighbour-step edits cost 0–0.07.
* *Anchors* (first/last/high/low/beat notes) are the best single predictor I found that a phrase "is still the same phrase", because they are what the other metrics move *around*. They are cheap to compute. They are **not** a quality score.
* *Density* is the quiet failure of today's operators: ×1.4–2.2 for sparse material at 8 edits (the 50 % fixed point), ×0.66 for dense (arpeggio / dense bass).
* *Time before exact repetition:* flat 1 loop; ladder 16 distinct in 64 and no exact cycle inside 64; unmask cycle 32; accumulator ±3 pendulum 12; today's drift: none (and never returns).

There is no number here that says "this variation is good". The tables say *what changed*. You decide.

---

## 22. Proposed Polyharmonicon architecture

**Principle:** *the authored pattern is never overwritten by generative playback; everything generative is a pure function* `view(authored, projectSeed, loopIndex, settings, frame)`. State is (seed, loop counter), so DICE determinism, RETURN, "same seed same result" and zero-cost undo come for free. Three layers, matching §11:

1. **EVOLVE (play-time, per track, deterministic):** a *tethered drift* generalising MUTATION — role-aware edit operators, protected anchors, bounded by a gravity toward home. Plus **accumulators** (deterministic, bounded, scale-aware) and an optional **UNMASK layer** (authored extras). Never writes `seqs`.
2. **TRANSFORM (one-shot write with undo, or derive to another track):** ROTATE / REVERSE / INVERT / THIN-FILL (rank) / ECHO/CANON voice onto another track. These replace RANDOMIZE for "do something to *this*".
3. **GENERATE (one-shot write with undo, role-aware):** NEW for melody (complexity, density with fixed rest-order, register, frame), drums (sync dial; anchor backbeat), bass (from the kick + chord root). Replaces RANDOMIZE TRACK; the old uniform random remains as a "CHAOS" option for people who liked it.
4. **KEEP/RETURN** unify existing CAPTURE / MUT HOME / UNDO: `KEEP` = commit the current *view* into the authored pattern (CAPTURE, completed with gate/accidental/nudge); `RETURN` = drop drift to home immediately.

**Data model (additive only; all optional with Zero-Rule defaults):**
* `driftGravity[t]`, `driftRate[t]` (reuse `seqMutation` as rate; gravity default 0.0 → identical behaviour to today when `mutationModel == 0`), `trackLocks[t]` bitmask (pitch/rhythm/velocity/density), `noteLock` per cell (optional bit array, anchor override), `accumulator[t]` {amount, limit, mode, scope}, `variationSeed[t]` (RESEED).
* **Edit operators live outside the audio thread**, run once per loop on the main thread, in scale-step space on the authored phrase; FOLLOW/exact pitches are applied afterwards at fire time as today.
* **Frame** = `(chord degrees from currentChordPCs/activeChordRef, scale)`; no new theory required.

**Determinism rule (fixes §4.13):** every random draw goes through `stepRNG`-style seeds `(projectSeed, pattern, track, loop÷period, op index)`. Includes mutation, RND/BROWN direction, ARP WALK (store the walk as a function of slot, not state), SCRAMBLE, STRUM roll (and move the strum onto the sample clock). FREE (period 0) keeps today's fresh entropy.

## 23. Proposed controls / interaction model

*Conceptual; not UI work, and not required.* No new pages; reuse the encoder-8 slot and the SHIFT layer:
* **Encoder 8 = DRIFT** (today MUTATION). 0 = authored. Raising it increases edits per loop *and* the allowed distance. Existing projects keep the old operator unless the user opts in (`mutationModel`).
* **SHIFT + 7 = TETHER** (today MUT HOME period): becomes *gravity*: OFF · 16 · 8 · 4 · 2 · 1 loops — same six detents, now meaning "how strongly the drift is pulled back" (4 = breathes within a phrase; 1 = returns almost immediately). Old projects' stored values map to the same detents.
* **MUTATE key** (desktop PatternsPanel already has it): tap = one small role-aware edit with an undo point; hold longer / repeated taps = a larger distance. No dialog.
* **LOCK chips (SHIFT layer, 3 toggles):** PITCH · RHYTHM · VELOCITY (density follows rhythm). Apply to MUTATE, DRIFT, GENERATE. "Mutate it but keep the rhythm" = tap PITCH off, RHYTHM on → measured exactly 0.00 rhythm change.
* **KEEP** = CAPTURE (menu today); **RETURN** = one key/long-press on MUTATE; **UNDO** as today. **RESEED** = DICE cycle + a "new roll" press (variationSeed++) — the Proteus NEW button.
* **Hold-to-lock a note** (existing held-step gesture): toggles the anchor flag.
* **Distance dial?** Not a literal knob. The distance is implied by *how long you hold MUTATE* and by DRIFT; "close / moderate / adventurous" = 1 / 3 / 8 edits for a 16-note phrase, which the identity curves give a feel for (noteKept ≈ 0.9 / 0.65–0.8 / 0.5–0.65).

## 24. What should remain exactly as it is

Zero Rule defaults; TRIG/VEL/OCT/RATCHET/HUMAN/SPREAD/CONDITION semantics (including that 2ND/3RD/4TH are exact); per-lane drum probabilities; per-step condition override; **DICE seeding scheme** (extended, not changed); exact pitches outrank FOLLOW; sample-accurate sub-step scheduling; MUTATE key meaning "something happens, undoable"; CAPTURE; CHORD/FOLLOW/STRUM behaviour as just built; the 8×16 grid and 4×8 performance surface; euclid *as a write* (a one-shot is fine), with its rotation fixed (§28).

## 25. What should be removed or replaced

* Track-level drum MUT writing all 16 lanes → replace with used-lane-only, density-neutral edits (and keep lane MUT).
* RANDOMIZE TRACK as the only generator → keep as CHAOS but add role-aware GENERATE.
* `seqProb`, `seqRepeats` dead state (keep decoding old saves; stop writing).
* Drum NOTE/OCT encoder slots (inert) → reassign (e.g. lane ratchet *count* vs chance, or lane swing).
* NOTE zones as uniform re-rolls (OCTAVE/ADJACENT/IN-SCALE/WILD) → replaced by role/frame-aware operators; **CHORD** zone kept (it's useful) but contour-preserving (nearest chord tone) rather than random.
* Ratchet single-knob coupling → chance and count as two things (count tied to metric position by default).

## 26. Compatibility implications

* **Invariant 7 (old projects sound identical):** introduce `mutationModel` (absent → 0 = today's algorithm and RNG), new arrays decode to zero, `projectSeed` unchanged. DICE-FREE playback of old projects is unchanged by construction. No saved field changes meaning.
* Fixes in §4 that change *sound* (ARP off-by-one, ratchet+ARP, SNAP ratchet, Euclid rotation) change old projects' output; each needs a snapshot flag (like `granSynthEra`/`subVoice` in CLAUDE.md) — recommended: ship them under an `engineEra` flag that defaults to the old behaviour for loaded projects and the new for fresh ones, *or* decide by ear that they are plain bug fixes (the ARP gate bug is almost certainly one).
* **iPad:** nothing here needs a platform API; the lab ran the shared Swift on Linux; iOS compile not tried. `AppState.swift` stays Linux-compilable.
* Tests: extend `PolyharmoniconInstrumentTests` with the lab's checks (arp gate counts, ratchet×SNAP, euclid start-on-0, DICE reproducibility incl. mutation, undo of drift).

## 27. CPU / realtime implications

* **The generative decisions are not a cost.** Per-fire dice are a few RNG draws inside the existing `fireGenerativeNow` (µs). The rig's per-tick time is dominated by `tick()` housekeeping (`pushFM`/`pushGranular`), not generative code: 8-track scene, baseline vs everything-on (trig/vel/oct/zone/ratchet 50 on all tracks) = 2557 µs vs 2566 µs per tick in the release build [measured, `bench`]; debug 6027 vs 5890. (That 2.5 ms/tick baseline is a property of the headless rig with 8 loaded tracks and unsubscribed `@Published`; I did not chase it.)
* **Mutation write cost** (release): one melodic track 0.01 ms per mutation event; one drum track (16 lane rolls + anchor copy) **0.34 ms** per loop event — fine on the main thread inside the 60 ms lookahead, but note the nested-array `@Published` write path.
* **Proposed models** (release, pure Swift, per call) [measured, `benchmodels`]: `Mutator.mutate` 7-note melody, 1 edit **1.7 µs**; 25-note drum kit, 4 edits **9.5 µs**; 16-note bass, 8 edits **15.6 µs**; a whole 256-loop `tethered` run 826 µs (≈ 3 µs/loop); `thin` 2.7 µs; one canon voice render 2.7 µs; melody generator 0.7 µs; drum generator 0.4 µs; the metric comparison 18 µs. All of it runs once per loop (or on a key press) on the main thread, **no audio-thread work, no allocation on the render thread**.
* **Realtime contract preserved:** the audio engine keeps receiving sample-stamped events exactly as now; derived voices (canon on another track) are *events scheduled by the sequencer*, not DSP.

## 28. Smallest high-value improvements (each is small, each is independently testable)

Ordered by value/effort. 1–4 are bug fixes; 5–10 are behaviour you'd hear as better without a new concept.

1. **ARP hold off-by-one** (§4.1) — age the pool *after* the slot is dealt, or pool `expiry = gate + 1`. Also fixes chord STAB + ARP (silent today).
2. **Ratchet under ARP** — pool the gate length for the first sub-hit (§4.2).
3. **Ratchet-aware FOLLOW memory** — do not update `followPrevSrc/Out` for sub-hits after the first (§4.3).
4. **`1ST` re-arms on pattern change** (§4.8).
5. **EUCLID starts on step 0** (`(s·k) % len < k`), melodic EUCLID *re-times the existing notes* instead of wiping the other rows (T-1-style redistribution of what you have) (§4.4–5).
6. **Mutation that stays in its lane:** drum track-level MUT only toggles lanes already in use, and adds/removes in balance (kills the 50 % fixed point; §4.6). Melodic MUT adds a note by copying a neighbour's pitch/velocity/gate and removes the *weakest* note, not a random one.
7. **First drift takes an undo snapshot; `RETURN` restores home (also after pattern changes: store the home with the pattern);** MUT HOME restores octave/velocity/gate too (§4.9–10).
8. **Put every random draw under DICE** (§22 determinism rule), STRUM roll onto the sample clock.
9. **Guard chord tracks:** no mutation on chord tracks, no hidden grid (§4.7).
10. **CAPTURE commits gate/accidental/nudge** and clears them on emptied cells (§4.17).

## 29. More ambitious possibilities

* **Role-aware MUTATE / DRIFT** (the `Mutator`): anchors, contour-preserving neighbour moves, chord/tension tones on strong/weak steps, ghost notes in syncopation slots, locks, tether. Everything in §13–17 argues for it.
* **Derived voices:** "ECHO / CANON → another track" (speed ratio, offset, transposition, reverse, invert), with a harmony check (§9: a fifth at the wrong offset was 19 % consonant).
* **Per-dimension lengths** (pitch loop vs rhythm loop vs velocity loop) — the OXI/T-1 lever; the biggest ratio of musical variety to authored data, 100 % deterministic, and fits the 8×16 grid as a "lane length" detail.
* **Accumulators** (bounded, scale-aware, per-track, defeatable per step) and **UNMASK B-layer** (authored extras revealed over a 16-loop wave): deterministic long-form.
* **Ladder rules** per pattern ("every 4th loop turnaround, every 8th answer, every 16th breakdown") as a small preset set, not a UI forest.
* **Role generators** NEW (melody with COMPLEXITY, drums with SYNC dial and backbeat anchor, bass from kick) with Proteus-style **rest-order density**.
* **Inter-track relations:** bass follows kick density; melody leaves room for bass; perc answers rests; chord rhythm → accompaniment — as *derive* operations, written or live.
* **Cycles** (T-1): a chain of parameter snapshots per track maps to the existing pattern chain.
* **Performance "engage" gesture** (OXI Flow): hold a pad to apply a stored variation non-destructively; releasing returns.

## 30. Questions that can only be answered by playing

1. **How far is "close"?** Is 1 edit/loop at gravity 0.4 (noteKept ≈ 0.5 long-run) still *your* melody, or does it need to be ≥ 0.7? The metrics cannot say; they only show where 0.5/0.7 sit.
2. **Do anchors feel right?** Are "first/last/highest/lowest/beat notes" the notes *you* would protect? Maybe the user should choose (hold-to-lock) rather than the machine.
3. **Is bounded drift more interesting than unbounded drift** after 5 minutes of listening, or does the tether feel like rubber-banding?
4. **Ghost-note placement:** are syncopation-slot ghosts (quiet, before strong steps) musical for *your* grooves, or too polite?
5. **Tension tones:** is ~28–30 % non-chord tones the right proportion, and do strong-step non-chord tones that resolve by step feel like "beautiful" or like "mistakes" in a pad context? Does it depend on the chord track being audible?
6. **Derived voices:** which relationships (½×, ⅔×, offset-3, +2/+4, invert) do you hear as "a descendant of my phrase", and which as noise? Need ears; consonance is only a proxy.
7. **Per-dimension lengths:** does pitch-loop 5 against rhythm-loop 8 sound like *evolution* or like *broken*?
8. **Euclid default:** with the pulse on step 0, is E(5,16) what you expect from the encoder? Should rotation be 0-based from the downbeat or from the first pulse?
9. **KEEP / RETURN / LOCK:** is a tap/hold on MUTATE plus three lock chips the right *amount* of interface, or should locks be per-lane?
10. **DICE semantics:** is "REPEAT n LOOPS" understood as "the same roll for n loops", or do you expect "the same variation every n loops"? (Today it is the former.)
11. **ARP gate fix:** is the arp-fed hold meant to be exactly the gate, or gate + 1? (Listening decides whether notes should ring across the step boundary.)
12. **Ratchet:** do you want chance and count separate, and what should the count follow (position? velocity?)
13. **Is there ever a reason to keep today's WILD zone?** If yes, as CHAOS.

---

## Appendix A — files added / changed

Added (all new, none production):
* `linux/GENERATIVE_SEQUENCING_RESEARCH.md` (this file)
* `linux/generative_lab/` — `Package.swift`, `README.md`, `run_lab.sh`, `Sources/generative-lab/{main,Rig,Phrase,Metrics,AuditHelpers,AuditMutation,AuditProb,AuditMisc,Models,Generators,ModelExperiments,Smoke}.swift`, `results/*.txt` (22 files). Build products live in the git-ignored `.build/` and `linux/build/generative_lab_release/`.

Changed: `CLAUDE.md` (one short section pointing at the lab and listing the findings; the file already carried uncommitted edits from the CHORD/FOLLOW pass), nothing else.

**Production code modified: none.** Verified by `git diff` before/after: the tracked diff outside `CLAUDE.md` is byte-identical to the snapshot taken at the start; the only new untracked entries are `linux/generative_lab/` and this report.

## Appendix B — dependencies

None beyond the repo's own packages. The lab depends on `Packages/PolyharmoniconLinux` (path dependency) exactly like `chord_follow_lab`; Swift toolchain only. Optional release numbers: `swift build -c release -Xswiftc -enable-testing --scratch-path ../build/generative_lab_release`. No corpus, no network, no Python at run time.
