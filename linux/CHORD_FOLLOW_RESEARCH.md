# CHORD + FOLLOW — musical-intelligence audit, research and experiments

Status: **the audit below was written BEFORE implementation and describes the code at checkpoint d555da5.** The improvements were implemented afterwards
(2026-10-02): see `CLAUDE.md` ▸ "CHORD SENSE + FOLLOW" and `ON_DEVICE_CHECKLIST.md` §22. The production suggestion engine is now `ChordSense.swift` (not the lab's "four voices"
prototype: SURPRISE and the established-colour memory were redesigned), FOLLOW has SNAP / LINE / TRANSPOSE. In the lab, "CURRENT" now means the NEW production engine; the "before"
numbers in this document are the checkpoint's. No commit, no push.
Lab: `linux/chord_follow_lab/` (reproduce everything with `./run_lab.sh`). Listening renders: `~/Music/Polyharmonicon Chord+Follow listening tests/` (43 files: FLAC + MIDI).

Evidence labels used throughout, so a measurement is never mistaken for a rule:

| Label | Meaning |
|---|---|
| **THEORY** | documented music theory (a source I actually read is named) |
| **CORPUS** | empirical statistics from the Rock Corpus I downloaded and ran |
| **MEASURED** | behaviour of the production code, observed by driving it in the lab |
| **HEURISTIC** | an algorithmic rule of thumb in a proposed model |
| **DESIGN** | a Polyharmonicon choice that needs Christopher's judgment |

The lab drives the real `AppState` (`computeSuggestions`, `voiceChordRefPlayback`, `noteFreqFollow`, `chordFreqsFor`) through `@testable import` of the debug build, headless. Every "CURRENT" line below is the production code, not a re-implementation. Proposed models exist only inside the lab package.

---

## 1. Exactly how CHORD works today

**Representation (MEASURED, code).**

- Scale = one of six names in `Theory.scales` (Major/Ionian, Minor/Aeolian, Dorian, Phrygian, Lydian, Mixolydian) as 7-note semitone arrays. Key = root pitch class 0–11 (`Theory.keys`).
- A chord is a `ChordRef { root, scale, degree, variation?, label, hold }` (`AppState.swift:8268`). It is **always a stacked-thirds triad built on a scale degree**: `f(degree), f(degree+2), f(degree+4)` in `ref.scale` rooted on `ref.root`. Quality is whatever the scale gives (`triadQuality` returns maj / min / dim).
- `variation` (`maj7, 7th, sus4, add9, Inv1, Inv2, Ext, Bass`) is applied at voicing time. `7th` is the scale's own seventh; `maj7` is a true major seventh (`root × 2^(11/12)`); `sus4` replaces the third with `degree+3`; `Inv1/Inv2` raise the lowest notes an octave; `Ext` adds 7th+9th; `Bass` adds a low root octave.
- **Borrowed / chromatic chords are not a separate concept.** A borrowed chord is a `ChordRef` whose `scale` differs from the global scale (iv in major is `Minor, degree 3`). A chromatic chord such as E major in C is `ChordRef(root: E, scale: Major, degree 0)`. A `ChordRef` carries its own `root` and `scale`, so what the user commits is **explicit and absolute**: it does not change when the global key or scale later changes.
- There is no secondary-dominant concept, no tonicization logic, no chord-quality list beyond the three triad types plus the eight variations. "V7/ii" is simply a chord someone authored (e.g. root A, Major, degree 0, variation `7th`).

**Where chords come from.**

- The CHORD surface is a "discovery climb": row 0 is the global key's seven diatonic chords; each higher row is a *locked key* whose seven chords are shown. Taps audition (`auditionLockedChord`).
- The row above the last-tapped locked row is the **suggestion row** (up to 7 pads). Tapping a suggestion auditions it; SHIFT-tap *commits* it: `bestFitHome` makes the suggested chord the **I of a new locked row** (its quality picks Major or Minor), and the next suggestion row opens above it. Each suggestion pad also shows the key it would become (`→ F MAJ`).
- So the suggestion row is simultaneously "a chord to play next" and "a key to climb to". The code comment calls this a "~70/30 modulation bias"; as built it is 4 diatonic + 3 borrowed candidates (57/43).
- Chords go to a track by placing them in the progression holder / tapping with a step held / recording live (`recordActiveChord`) / `deskChordSet`. The "holder" *is* the selected chord track's `chordTrackProgression` (a 64-step `[ChordRef?]`, per pattern).

**Playback (MEASURED, code).**

- Live pad: `voiceChordRef` → `chordFreqsFor` → `voiceChord`: root-position stacked triad (plus variation), sorted. Registered with `padOctave[t]`; root of the scale at MIDI 48 + root (so C major plays C3 E3 G3).
- Sequencer chord: `voiceChordRefPlayback`. With `chordVoiceLead[t]` ("VOICE: SMOOTH") it runs `voiceLead`: try every inversion × octave {½, 1, 2} of the chord, cost = Σ over new notes of distance to the *nearest* previous note + 0.25 × |lowest note − root-position lowest note|. First chord after launch/with SMOOTH off: root position as authored. Then STRUM (`chordStrum` 0–100 → 0–120 ms roll, ±10 % human, wall-clock, cancellable by token), `chordSustain` (STAB/HOLD), per-step `hold`, and ARP (the voiced chord becomes the arp pool).
- STRUM touch strip: `harpFreq` plays `lastChordFreqs[deg % n]` with octave stepping; a redirect (`strumDest`) sends plucks to a melodic track and records them as grid notes + `seqSemi` accidentals (`strumGridNote`).
- Order inside a tick: **all chord tracks are voiced first, then all other tracks fire** (`step()`, "Pass 1 / Pass 2"). So a melodic FOLLOW note on the same step as a chord change already sees the new chord.

**Persistence (MEASURED, code).** Saved: `chordTrackProgression` (explicit `ChordRef`s, per pattern), `lockedScaleRows`, `progressionHolder`, `chordVoiceLead`, `chordStrum`, `chordSustain`, `strumDest`, `follow`, `followMode`, `seqSemi`, and all step data. **Not saved:** `suggestionRow`, `suggestionZone`, `selectedDiscoveryChord`, `activeChordRef`, `currentChordPCs`, `lastVoicedFreqs`. Suggestions are therefore recomputed fresh, never stored.

## 2. Exactly how suggestions are generated and ranked

Input: **one `ChordRef`** (the last tapped chord). `computeSuggestions(from:)`:

1. `suggestedChords(scale, degree)` builds candidates by **scale-degree offset from the anchor within its own scale**: degree +3, +4, +5, +1 (mod 7), in that order, labelled with roman numerals; then a **fixed block of three borrowed chords that does not depend on the anchor**: in a major-like scale `iv (Min)`, `bVI (Maj)`, `bVII (Maj)` (all taken from `Minor` rooted on the same tonic); in a minor-like scale `IV (Maj)`, `V (Maj)`, `VI (Maj)`. Duplicates by (scale, degree) are dropped; first 7 kept.
2. Remove any candidate with the same triad pitch classes as the anchor.
3. Sort by score = (number of shared pitch classes between the two triads, 0–3) **+2** if the candidate's root is a perfect fourth above the anchor's (root motion "down a fifth") **+1** if a perfect fifth above. Ties keep candidate order.

So the algorithm is **scale-degree based with a tiny root-motion/common-tone re-ranker**. Not a transition table, not weighted random (it is fully deterministic: no RNG), not history-based, not cadence-based, and not voice-leading-based.

**What influences it:** the anchor's scale, its degree, its triad pitch classes. **What does not:** previous chords, the progression so far, the holder, repetition, phrase position, the active modifier, the selected track, whether the chord is the tonic or a borrowed chord reached earlier, or any musical context beyond the anchor's `(scale, degree)`.

**MEASURED, key of C, all six scales × 7 degrees × 12 roots** (`results/current_audit.txt`):

- Row size is 7 in 34 situations and **6 in 8**. Because only ≤7 candidates exist and all are shown, **the ranking only reorders pads; it never chooses what is offered.**
- 12 of 42 rows contain two pads that sound the identical triad (e.g. Dorian i offers `iv = F` and `IV (Maj) = F`).
- Transposition invariance: **462 transposed situations, 0 mismatches.** Same labels, same order, same relative pitch classes in every key. Good.
- The borrowed block is the same three chords for every anchor: 118 of 286 pad cells (41 %).
- **Modal labels are wrong.** Rows use `romanMajor` or `romanMinor` only, so in Mixolydian the pad labelled `V` plays G minor, in Lydian `IV` plays F♯ diminished, in Dorian `iv` plays F major. The sounds are right; the names are not. (The name shown on the faceplate comes from `romanLabel`, so this is user-visible.)
- Pad 1 from I is IV; from the other six degrees pad 1 is `vi`, `ii`, `iii`, `V`, `I`, `bVII`: all seven of the major-scale degrees give seven different pad-1s, and in minor `bIII` is pad 1 twice. There is no "safe" slot.
- Root intervals offered at pad 1 in major: always up a fourth (7 of 7); in minor, 6 of 7 up a fourth.
- **Deterministic walks** (always press pad N): pad 1 from C goes `C → F → Bb → Eb → Ab → Eb → Ab → …`, sliding round the flat side of the circle of fifths and then oscillating; pad 2 cycles `C Fm Cm F`; pad 3 cycles `C G Em`; pad 4 settles on `Fm F Fm F`. The chord just played is treated as the new frame, so the "home" is forgotten after one step.
- **Random-press walks** (3000 chords × 10 seeds, pads 1–4): the engine returns to the tonic only **6.3 %** of the time; `bVII` (13.6 %), `IV` (13.1 %) and `iv` (12.1 %) dominate. It never leaves C major ∪ C minor (0 %), but it also has no gravity toward home. Corpus chord share for comparison: I 32.7 %, IV 24.9 %, V 17.0 %.

## 3. Strong parts of the current CHORD design

1. **Transposition-clean and deterministic.** Zero mismatches over 462 cases; reproducible on dedicated hardware.
2. **It is an *explorer*, not a composer.** Seven pads, no auto-play, no "correct" answer; commit is an explicit SHIFT-tap. That is exactly the human-control stance the brief wants and it should not move.
3. **Commit semantics are musically honest.** The pad shows the key it will become; the player is never "led" into a modulation unknowingly.
4. **Explicit and absolute chords.** Saved chords are `(root, scale, degree)` and are immune to later algorithm or key changes.
5. **Cheap.** 13.6 µs per call (release build, `results/bench_release.txt`).
6. **The root-motion re-rank is sound.** Up-a-fourth first is the strongest single regularity in the rock corpus too (see §5).
7. **Real borrowed-chord vocabulary** (iv, bVI, bVII; IV, V, VI in minor) is present at all.

## 4. Weaknesses demonstrated by the lab (CHORD)

All MEASURED unless marked.

1. **No history at all.** The player's last three chords cannot influence the next row. CORPUS: history does carry information (§5: next-chord uncertainty falls from 3.24 → 2.66 bits with one chord of context, → 2.51 with two), so this is a missed signal, though a small one after the first chord.
2. **No sense of home.** Tonic share 6.3 % in random walks vs 32.7 % in the corpus; walks drift around the circle of fourths (`C F Bb Eb Ab`).
3. **The borrowed block is context-blind novelty.** The same `iv / bVI / bVII` appear no matter where you are: `bVI` after `V` makes little harmonic sense, `bVII` after `IV` makes a lot. Three of seven pads are fixed.
4. **Misses the most frequent real moves.** Coverage of what songs actually do next (CORPUS, count-weighted, `results/compare_chords.txt`): major-tonic songs, real next chord is in the row 80.2 % (7 pads) but only 27.9 % as pad 1, 55.7 % in top 3. **Minor-tonic songs: 57.5 % in the row, 12.5 % as pad 1, 23.7 % in top 3.** Most frequent moves never offered: major `V→IV` (518), `bVII→I` (373), `vi→I` (221), `vi→V` (170); minor `i→bVII` (359), `V→i` (276), `bVI→i` (274), `i→ii` (168), `i→bIII` (118).
5. **Minor key is thin.** From `i` the row is `iv, IV, v, VI, V, ii°`: no `bIII` and **no `bVII`**; `bVII` is the second most frequent chord in minor-tonic songs (15.6 %) and `bIII` the sixth (6.5 %). The engine's natural-minor VII and III are only offered from certain anchors.
6. **Row pollution.** Duplicate triads (12 of 42 rows) and short rows (8 of 42).
7. **Modal rows are mislabelled** and treated as major/minor with a few swaps; the climb collapses every committed chord to Major or Minor (`bestFitHome`), so Dorian/Lydian/etc. exist only on row 0.
8. **Chromatic chords have no first-class suggestions** (no secondary dominants, no chromatic mediants, no bII, no #iv°). A chord outside the palette becomes the I of a new frame and the next row is generated from *that*, which discards the key it came from. (Lab: `C → E` as E-major-as-tonic gives `A, Am, B, Dbm, C, F#m, D`.)
9. **Variation chords are invisible to suggestions** (a G7 and a G are the same anchor). Probably right; noted only for completeness.

**Gravity check (the "four-chord pop" question).** The current engine does **not** over-produce I/IV/V/vi: only 39 % of its top-4 pads are in that set (CORPUS says 82 % of real chord onsets in major-tonic songs are). Its failure is the opposite one: borrowed chords and side-steps show with no relationship to context. Pop gravity exists in real music and is not by itself a problem; a *suggestion* engine should not be required to mirror it, and neither should it fight it.

## 5. Research (what I actually read, and what each says)

**Sources actually fetched and read in this pass:**

1. **de Clercq & Temperley, "A corpus analysis of rock harmony", *Popular Music* 30(1), 2011** — full PDF read (24 pp). Key findings used: root frequencies in the 99-song RS 5×20 set; I most frequent, then IV, V, bVII, VI (87 % of all harmonies); `bVII` "quite rare in common-practice music"; pre-tonic and post-tonic distributions are alike (IV, V, bVII) so "rock is not governed by rules of progression" in the common-practice pre-dominant→dominant→tonic sense; **root motion is direction-symmetric (+P4 2,266 vs −P4 2,220) and its frequency "decreases in a very regular way as circle-of-fifths distance increases"** (Table 6: P4/P5 ≫ M2 ≈ 1,385 ≫ m3/M3 ≈ 330–450 ≫ m2 ≈ 113–162 ≫ TT 20); trigram table: `IV V I` 352, `V IV I` 292, `bVII IV I` 146, `VI IV I` 126, `bVII bVI I` 103; the 1950s are >95 % I/IV/V while later decades broaden; inter-annotator agreement on chromatic root 92.4 %.
2. **Rock Corpus v2.1 harmonic analyses, RS200 (expanded format)** — downloaded and analysed here (`corpus/rock_corpus_stats.py`).
3. **D. Tymoczko, "The Geometry of Musical Chords", *Science* 313 (2006)** — report text read (first pages). Used: voice leading is judged by independent motion, **efficient (short) distances**, and **no voice crossings**; chords near symmetry connect by short line segments.
4. **Wikipedia: Chromatic mediant** — conservative definition (roots a major/minor third apart, **one common tone, same quality**: for C major, E, A, Eb, Ab major); Forte vs Benward & Saker disagree on the wider set. Used for the SURPRISE slot definition.
5. **Wikipedia: Borrowed chord** — modal interchange / mode mixture; "brief enough that the tonic is not lost"; bVI family named as the commonest in major. Used for the COLOUR tier.
6. **Wikipedia: Secondary chord** and **Voice leading** — read; used for terminology (secondary dominant = a major chord a fifth above a diatonic root; voice leading minimises leaps and favours common tones).

**What I did *not* read (and therefore do not cite as evidence):** Lerdahl's *Tonal Pitch Space* (tension model), Huron's *Sweet Anticipation*, Temperley's *Music and Probability*, the McGill Billboard corpus, any jazz corpus (iReal/Weimar), any film/electronic harmonic corpus, Burgoyne/Burgoyne-style Markov chord models. I know these approaches by name; the experiments below do not rely on them. Billboard in particular would be the natural second corpus (pop/R&B/soul, timed chord labels); I did not obtain it.

**CORPUS (Rock Corpus RS200, `dt` annotations; `corpus/rock_corpus_stats.txt`).**

Biases to keep in view: songs chosen from Rolling Stone's 2004 "500 Greatest" (canon-skewed, 1950s–90s, US/UK, guitar-band + soul); harmony typed *by ear as Roman numerals* by two analysts (agree ≈ 92 %), so voicing, inversion, register, rhythm are absent; every song is analysed in one key relative to a tonic (keyless drones get forced into a key); counts are chord *onsets* (a sustained chord counts once). It does not represent jazz, electronic, ambient, film, or modal music beyond what rock does. I use it as **one worked example of popular harmony, not as taste.** Tonic mode was guessed per song from whether `I` or `i` is more frequent (162 major-tonic / 38 minor-tonic songs).

- Major-tonic songs, share of chord onsets: **I 32.7 %, IV 24.9 %, V 17.0 %, vi 7.2 %, bVII 5.3 %, ii 3.6 %, iii 2.1 %**. I/IV/V/vi alone = 81.8 %.
- Minor-tonic songs: **i 31.3 %, bVII 15.6 %, bVI 12.6 %, V(maj) 9.5 %, IV 7.3 %, bIII 6.5 %, ii 5.0 %, iv 4.6 %**.
- Root motion between distinct chords (semitones up), major-tonic: +5 29.0 %, +7 26.7 %, +2 14.4 %, +10 12.1 %, +9 5.4 %, +3 3.9 %, +8 3.5 %, +4 1.8 %, +11 1.2 %, +1 1.4 %, +6 0.2 %. Symmetric around the circle of fifths, as the paper says.
- **Does history help?** Held-out cross-entropy of "next chord" (5-fold by song, add-k with backoff): unigram 3.24 bits, bigram 2.66, trigram 2.51 (`corpus/rock_corpus_stats.txt` last line). Most of the information is in the *current chord*; the second previous chord adds a further ≈0.15 bit. For *rock*. Songs here repeat verse/chorus loops, which flatters the trigram.
- Applied (secondary-dominant style) chords are only 276 of 18,481 onsets (1.5 %) in `dt`; dominant sevenths 488 (2.6 %). Colour is mostly modal (bVII, bVI, bIII, iv), not chromatic.

**Dimensions that seem to matter (judgement, from the above):**

1. *Root-motion strength by circle-of-fifths distance* — the cheapest single predictor; one 7-number table (**CORPUS + DESIGN**).
2. *Distance from home* — a tonic return should get more attractive the longer you have been away (**THEORY, HEURISTIC**; the corpus says I is 33 % of onsets).
3. *Which colours the key tolerates* — diatonic vs borrowed-mode vs secondary dominant vs chromatic (**THEORY**: borrowed chords, secondary dominants, chromatic mediants).
4. *Recent history* — for **what the player has already established** (if they have been playing Ab, Eb, Bb in C, the flat colours are now home vocabulary) and for **repetition** (don't offer the chord you just left).
5. Common tones and voice-leading distance matter for **how it plays**, not for **whether it is a good next chord**: a coverage sweep (`results/proposed_sweep.txt`) shows adding a common-tone term *lowers* agreement with real songs (major top-7 85 % → 72–81 %, minor 76 % → 65–69 %). So voice-leading belongs in the voicer, not the recommender.

**Not worth doing** (for now): a trained Markov table (one genre, bias, memory), tension models, jazz substitutions (tritone sub etc.; the corpus has none), cadence recogniser, pitch-class-set similarity (this reduces to common tones here).

## 6. Voice leading, separately (MEASURED)

`results/voice_leading.txt`. 21 fixtures (pop, minor, modal, rock, soul 7ths, jazz ii–V–I, chromatic mediants, drone, strange). Per transition, voices aligned from the top.

| strategy | total motion | worst single leap | common tones kept | bass motion | root in bass | centroid range |
|---|---|---|---|---|---|---|
| plain (SMOOTH off, root position) | 15.3 | 6.9 | 0.46 | 4.8 | 100 % | 7.8 |
| **SMOOTH (production)** | **4.4** | 2.8 | 1.00 | 1.2 | 52 % | 2.6 |
| proposed (assignment cost + max-leap + register + bass term) | 3.4 | 2.0 | 1.00 | 1.0 | 51 % | 2.5 |
| proposed, "rooted" (root in bass weighted ×6) | 3.6 | 2.1 | 0.95 | 1.1 | 57 % | 2.7 |

- **The production SMOOTH is already excellent**: it cuts the motion of plain voicing by 71 %. A proposed assignment-cost voicer gains a further ≈1 semitone of motion and trims the worst leap (2.8 → 2.0), which I would call "polish", not "improvement you would hear".
- **The real trade-off is bass identity.** Any smooth voicing keeps the lowest note near where it was, so the root is in the bass only about half the time (`G` becomes `B D G`; `Am` over `F` becomes `C E A`). That sounds *connected* but stops *saying the chord*. Whether the player wants one hand or a bass line is DESIGN, so I would offer it rather than decide.
- **Explicit variations are discarded when SMOOTH is on** (`results/variation_probe.txt`): `IV` with `Inv1`, with `Inv2`, and plain `IV` all become `C3 F3 A3` after a `C`. `Bass` keeps its F2 but rearranges the rest. Without history (first chord) the authored voicing is kept. This could surprise someone who set an inversion deliberately.
- **`sus4` on IV in a major key is F–B–C** (`degree+3` is the scale's own 4th above the root: B natural, not B♭). That is a "sus♯4" and probably not what a player expects from SUS4. Same effect on any chord whose diatonic fourth is a tritone (only IV in major scales; vii° and the like in other modes).
- Register: SMOOTH drifts a little below the anchor in flat-side progressions (`A2` under `F`). The 0.25 anchor weight is mild.
- Live pads (not sequenced) are always plain root position. Voice-leading at the pad is a separate decision.
- Listen: `voicing_01…07` in the listening folder play plain, SMOOTH, proposed back to back.

## 7. Proposed CHORD architecture ("four voices") — lab only, HEURISTIC + DESIGN

Small, readable, and tonic-relative (so transposition invariance is *by construction*).

**Inputs:** the **history** (last chord = current; up to ~8 recent), the key's scale name. **Universe:** all 12 major triads + all triads of the key and four neighbouring modes (Major, Minor, Mixolydian, Dorian, Lydian; Phrygian excluded) — about 24 chords. No chromatic *minor* chords (they were nonsense in the first draft).

**Five terms:**

1. `flow` — root-motion prior by circle-of-fifths distance: 1 step 1.0, 2 → 0.6, 3 → 0.45, 4 → 0.35, 5 → 0.25, 6 → 0.1 (shape from CORPUS Table 6; the numbers are DESIGN, compressed so rare moves remain reachable).
2. `fit` — tier: diatonic 1.0, "established" 0.9, borrowed 0.7, secondary dominant 0.55, chromatic 0.3, weight 0.4.
3. `home` — if the candidate is the tonic: +0.25 + 0.1 per chord since the last tonic (capped at 4), +0.5 more after a V or vii°.
4. `repeat` — −0.35 if the chord appeared in the last three; −0.6 if it is the chord just left (ping-pong).
5. `established` — chords whose notes all lie in *(key scale ∪ pitch classes introduced by the last four non-diatonic chords)* count as fit 0.9. If the player has played Ab–Eb–Bb in C major, Fm, Cm, Gm stop being "borrowed" and become home vocabulary. This is the "do not drag them back" mechanism and it is one set union.

Common tones are deliberately **not** a term (weight 0; see §5).

**Output: a small diverse row, not a ranked list.**

- `SAFE` — best-scoring diatonic/established chord.
- `MOVING` — best diatonic/established chord with a *different root motion* than SAFE that still shares a note or moves by a fourth/fifth.
- `COLOUR` — best borrowed or secondary chord that connects (shares a note or moves up a fourth).
- `SURPRISE` — a **chromatic mediant of the current chord** (major triad a third away, one shared note: E, A, Eb, Ab from C), chosen from the candidates by a **hash of the history**, so it is deterministic for a given progression and different for a different one; falls back to the best connected chromatic chord.
- then three fills by score with a small penalty for repeating the same tier (so it is not three borrowed minors in a row).

The four slots map onto the faceplate's first four pads; the remaining three keep the row at seven. Each pad can carry a conceptual role (`HOME, CADENCE, TENSION, DECEPTIVE, SECONDARY, BORROWED, CHROMATIC, SIDE-STEP`) if Christopher wants labels; none are required.

**Compared with the current engine (MEASURED, `results/compare_chords.txt`):**

| | CURRENT | PROPOSED |
|---|---|---|
| uses history | no | yes |
| major-tonic songs: real next chord is pad 1 | 27.9 % | **45.8 %** |
| … in the row (7 pads) | 80.2 % | **85.0 %** |
| minor-tonic songs: pad 1 | 12.5 % | **18.3 %** |
| … in the row | 57.5 % | **76.6 %** |
| top-3 (major / minor) | 55.7 / 23.7 % | 55.5 / 38.2 % |
| non-diatonic pads in the top 4 | 25 % | 50 % (by design: 2 of 4 slots are colour/surprise) |
| tonic share in random-press walks | 6.3 % | 15.0 % |
| outside C major ∪ minor in random-press walks | 0 % | 27 % |
| distinct chords per 16-chord window | 9.2 | 11.6 |

Honest reading: the proposed row is **more often what a song would do next and gives more of what is useful, at the cost of more out-of-key material.** The 27 % off-key figure is a *virtual player pressing pad 4 (SURPRISE) a quarter of the time*; the sweep and walk output show the model degrades gracefully but that **the SURPRISE slot is the dial that decides how adventurous it feels**, and that is for ears, not numbers. The "COLOUR always" deterministic walk wanders sharp-side (`C Fm Cm Gm D A E B F# …`), the same drift as the current engine's walk in the other direction; the "established colour" rule can ratchet and probably needs a shorter memory.

Weaknesses of the proposal: still misses `I→bVII` (514) because `iv` out-scores `bVII` for the COLOUR slot on flow (corpus says `bVII` is far more common in practice; theory says `iv` is the classic); the corpus used to *shape* the prior is the corpus used to *evaluate* it (mild circularity); 21 fixtures are hand-built.

## 8. Current-vs-proposed suggestion examples (key C; `results/compare_chords.txt`)

```
I  (history: C)
  CURRENT   IV  iv  V  vi  bVI  ii  bVII
  PROPOSED  SAFE IV(F) · MOVING V(G) · COLOUR iv(Fm) · SURPRISE bVI(Ab) · ii · v(Gm) · vi
C → F      (CURRENT cannot tell F-after-C from F-after-anything; its row is the same row it gives after C → Am → F)
  CURRENT   bVII  I  ii  iv  vii°  bVI  V
  PROPOSED  SAFE I · MOVING ii · COLOUR i(Cm) · SURPRISE VI(A) · bVII(Bb) · V · vi
Dm → G
  CURRENT   I  ii  iii  bVII  vi  iv  bVI
  PROPOSED  SAFE I · MOVING iii · COLOUR i(Cm) · SURPRISE III(E) · II(D) · IV · vi (deceptive)
C → Ab → Eb → Bb      (the player went flat)
  CURRENT   bIII  iv  v  IV  V  i  bVI          (identical to its row after just C → Bb)
  PROPOSED  SAFE IV(F) · MOVING V(G) · COLOUR II(D) · SURPRISE bII(Db) · iv(Fm) · I(HOME) · i(Cm)
            Fm, Cm, Gm now count as "established" home vocabulary and I is merely offered (pad 6), not pushed.
            COLOUR = D (V/V) is a weak pick here: a flaw of the lab model, not a feature.
C → E (E major authored as a chromatic chord)
  CURRENT   VI(A)  vi(Am)  VII(B)  bii(Dbm)  I(C)  #iv(F#m)  II(D)    (E treated as the I of a new key)
  PROPOSED  SAFE vi(Am) · MOVING vii°(Bdim) · COLOUR vii(Bm) · SURPRISE bII(Db) · VI(A) · VII(B) · ii
i  (key Cm)
  CURRENT   iv  IV  v  bVI  V  ii°                 (no bIII, no bVII)
  PROPOSED  SAFE iv(Fm) · MOVING v(Gm) · COLOUR IV(F) · SURPRISE VII(B) · V · ii° · bVII(Bb)
```
Listen: `suggest_01…08` (history, then every CURRENT pad, then every PROPOSED pad, voiced identically so the harmony is what you judge).

## 9. Exactly how FOLLOW works today

**Per-track switch** (`follow[t]`, `followMode[t]`, melodic tracks only; converting a track to a texture track forces it off). Faceplate: encoder shows `FOLLOW OFF / SNAP / TRANS`; mixer toggle cycles OFF → SNAP → TRANSPOSE → OFF. Persisted per track.

**What it listens to.** One global piece of state: `activeChordRef` (a `ChordRef`) and `currentChordPCs` (the actual pitch classes of the **last chord voiced anywhere**). It is set by: the sequencer's chord tracks (Pass 1, before melodic tracks fire), live chord-pad presses, auditioning a suggestion, PAD SELECT arming (silent), `recomputeActiveChordState` on a global root/scale change. It is **not** set by chord *tracks being muted or cleared*: it simply stays on the last chord.

**How a note is chosen** (`noteFreqFollow(track, degree, oct)`), at the moment a step fires or an arp slot fires:

- *Off:* `Theory.freq(root, scale, degree, oct)` — the grid note in the global key.
- *SNAP:* take that grid note; if its pitch class is in `currentChordPCs`, keep it exactly (preserving detune); otherwise move it to the nearest chord pitch class, searching ±1…±6 semitones; **if two chord tones are equidistant a coin is flipped** (`Bool.random()`, unseeded). Octave is whatever the nearest tone's is. `currentChordPCs` is built from the real voiced chord frequencies, so **variations and borrowed/chromatic chord tones are honoured** (7th, sus4, E major in C, etc.).
- *TRANSPOSE:* the note becomes `Theory.freq(root: ref.root, scale: ref.scale, degree: degree + ref.degree, oct)`: **parallel diatonic transposition by the chord's scale degree, in the chord's own scale and root.** The melody's degrees stay intact (contour preserved) and read relative to the chord. No pitch-class membership is checked.
- *No chord yet:* both modes pass the note through unchanged.

**Rhythm / articulation:** none. FOLLOW is pitch-only; the track's own steps, gates, ratchets, swing, nudge, probability, and arp clock determine rhythm. (STRUM → FOLLOW works via redirected plucks recorded as ordinary grid notes with accidentals.)

**Held notes:** a held (gated) note keeps the pitch it had when it triggered; nothing re-targets it on a chord change. Arp pools of *degrees* re-resolve through FOLLOW **at each hit**, so an arp follows each chord change; pools of fixed frequencies (live-held, accidental steps) do not.

**Interactions found by running the real code** (`results/follow_quirks.txt`):

1. SNAP's tie-break is an **unseeded coin flip**; over the 21 fixtures × 6 line patterns about **10 % of notes vary run to run** (up to 33 % in the worst case). The sequencer's step dice are seeded (`using: &rng`).
2. A **global scale or root change rewrites the *active* chord** in place (`recomputeActiveChordState` sets `ref.root = root; ref.scale = scale`): active F major (IV of C major) becomes F *minor* when the scale switches to Minor, or `C Eb G` when the root moves to G. Stored progressions are untouched. FOLLOW therefore briefly follows a chord nobody authored until the next chord step.
3. **Two chord tracks:** the **last one voiced** in the tick wins; there is no union.
4. **Exact-pitch steps lose their intent under SNAP.** The accidental (`seqSemi`) is applied *after* `noteFreqFollow`: a recorded G♯3 (degree G + 1) over F becomes F♯ or B♭ (snapped G, then +1), which is off the chord.
5. TRANSPOSE moves the register with the chord's degree: a root pedal under I-IV-V-vi becomes `C2 F2 G2 A2`, i.e. up to a major sixth above where it started, rather than folding to the nearest root.
6. `activeChordRef` is never cleared (stop, mute, delete, pattern change): FOLLOW keeps following a chord that is no longer playing. Not saved, so a cold-loaded project follows nothing until the first chord fires.
7. The note-probability CHORD zone (`applyNoteZone` zone 5) can only choose among the 8 *scale* degrees whose pitch class is in the chord; chromatic chord tones are unreachable there ("falls back to in-scale").

## 10. Strong parts of FOLLOW

- **Pitch-only identity.** FOLLOW does not touch rhythm; the player's pattern stays the player's pattern. Keep that.
- **Honours the actual chord**, including 7ths, sus, borrowed and chromatic chords (SNAP uses real pitch classes; TRANSPOSE re-roots the scale on the chord). Test: `C → E → Am` arp under SNAP gives `C E G E / B E G♯ E / C E A E`; it finds the G♯ and the B of E major even though neither is in C major.
- **Chord first, then melodic in the same tick**, so no one-step lag.
- **Cheap**: 0.17 µs per note (release).
- **Keeps in-chord notes exactly** (detune/fine-tune preserved).
- **Two genuinely different behaviours** exist and are both musically useful (see below), and they are not mixed.
- **Arp interaction is right**: degree pools re-resolve at each hit, so the arp follows chord changes without extra machinery.

## 11. Weaknesses demonstrated by the FOLLOW lab

`results/follow_lab.txt`; averages over 21 fixtures × 6 line patterns (arp, melody, bass, pedal, scale run, countermelody). `contour` = share of the source line's up/down moves preserved. `ct` chord-tone share. `clash` = notes a semitone away from a chord tone. `dev` = worst register deviation from the source note.

| pattern | mode | step | big leaps | repeats | contour | ct | clash | dev |
|---|---|---|---|---|---|---|---|---|
| arp | SNAP | 3.5 | 0.3 % | 9 % | 91 % | 100 % | 0 % | 2.0 |
| arp | TRANSPOSE | 3.7 | 5.0 % | 1 % | 92 % | 100 % | 0 % | 8.0 |
| **melody** | **SNAP** | 2.5 | 4.3 % | **46 %** | **54 %** | 100 % | 0 % | 2.0 |
| melody | TRANSPOSE | 2.6 | 5.9 % | 1 % | **99 %** | 62 % | **15 %** | 8.2 |
| **bass** | **SNAP** | 4.0 | **19.6 %** | 32 % | 100 % | 100 % | 0 % | 1.9 |
| bass | TRANSPOSE | 4.7 | 2.8 % | 27 % | 100 % | 100 % | 0 % | 7.9 |
| scale run | SNAP | 2.7 | 9.7 % | 49 % | 51 % | 100 % | 0 % | 2.0 |
| countermelody | SNAP | 1.9 | 0.2 % | 53 % | 47 % | 100 % | 0 % | 2.0 |

1. **SNAP flattens melodies.** Every note that is not a chord tone collapses onto a neighbouring chord tone: stepwise lines become plateaus (`G G G E E E E C`), repeated notes rise from 0 % to ~50 %, and only 47–54 % of the line's up/down contour survives. It is excellent for arpeggios and chord-tone patterns and poor for a melody, a scale run or a counter-line. This is "convergence to one boring note", measured.
2. **SNAP is the wrong tool for a bass line**: 19.6 % of bass steps leap more than a fifth, because a tonic-pedal bass moves to the nearest chord tone, which is often the third (`B1` under G) rather than the root.
3. **SNAP is nondeterministic** (10 % of notes; see §9).
4. **TRANSPOSE keeps contour (99 %) but not harmony** (62 % chord tones, 15 % of notes a semitone from a chord tone) and **rides up and down** (worst deviation 8.2 semitones from the source register). The harmony *is* right only when the pattern is chord-shaped.
5. **Exact-pitch accidentals are applied after SNAP** (§9.4).
6. **Chromatic chords are handled correctly** in SNAP (`ct` 100 % in every chromatic and strange fixture) and TRANSPOSE (re-rooted scale), which is a strength, but only because the `ChordRef` carries its own root and scale.
7. No register memory exists *or is needed*: both modes are stateless per note and anchored to the source note (`dev` ≤ 2.0 for SNAP), so nothing drifts. The problem is the opposite — nothing is *remembered*, so contour and direction are lost.

## 12. What should FOLLOW mean? (and the proposed architecture)

The two production modes are really **two musical roles**, and both are valid:

- **SNAP = "play only chord tones"** (arp / pad / stab roles). It should be **deterministic**.
- **TRANSPOSE = "move my line with the harmony"** (melody / counter-line / bass roles). It should not ride the register.

Lab proposals (HEURISTIC; `FollowLab.swift`; none touches the production path):

1. **SNAP-DET** (replace the coin flip): nearest chord tone, tie-breaker deterministic: cost = |Δ| + 0.35·|(new interval) − (source interval)|, i.e. the output line tries to *move like the source line*; ties continue the source's direction, otherwise resolve downward. Arps: contour 91 → 98 %, repeats 9 → 2 %. Melody: contour 54 → 62 %, repeats 46 → 38 %. Zero randomness. **This is the safest first step.**
2. **SNAP-PASS** (optional): like SNAP-DET but a non-chord tone on a *weak* step survives if it is a stepwise passing/neighbour tone (within 2 st of the previous output) and does not clash (no m2/M7 against a chord tone). Melody: contour 62 → 72 %, repeats 38 → 28 %, chord tones 100 → 87 %, clash 0 %. This is the only proposal that needs a notion of strong/weak step (lab used pattern-index parity); that is a DESIGN decision.
3. **TRANS-FOLD**: TRANSPOSE unchanged *per chord line*, but whole octaves are added so the chord root lands within −5…+6 semitones of the tonic. Bass: big leaps 2.8 → 2.2 %, deviation 7.9 → 4.6; melody contour stays 98 %. Folding per *chord* (not per note) is essential: folding per note splits a line at the tritone (my first attempt did exactly that).
4. **Do not add** common-tone holding, oblique/counter-motion engines, or rhythm: held notes behaving as held is already musical, and extra voices turn FOLLOW into an accompanist.

**Register** (§11.7): production has no register state because it needs none; the proposals keep anchoring to the *source* note, so there is still nothing to drift, no random octave jumps, and no "slow slide to the top".

**Rhythm/articulation:** pitch-only, as built. Do not move rhythm into FOLLOW.

## 13. Interaction with the rest of the instrument (checked by reading code + running it)

| System | Interaction | Concern |
|---|---|---|
| STRUM | strum redirect records plucks through `strumGridNote` ⇄ `noteFreqFollow`; test suite round-trips with FOLLOW **off** | any change to SNAP/TRANSPOSE changes how old *recorded* strum plucks replay when FOLLOW is on |
| ARP | degree pools re-resolve per hit (good); accidental steps pool as fixed freqs | an arp shifts with every chord change; deterministic SNAP makes arps repeatable |
| sequencer / patterns | chords are per pattern; FOLLOW evaluates at trigger | none |
| exact recorded pitches | `seqSemi` applied after SNAP | §9.4: not exact under FOLLOW |
| scale changes | rewrite the active chord live | §9.2 |
| DICE / generative | note-probability CHORD zone uses `currentChordPCs` | in-scale only |
| MIDI OUT | gets the same frequencies | none |
| ANALOG / PRISM / FLOW / QUANTA / SMPL / FX / SR-1 | pure consumers of frequency | **untouched**; all proposals live above the pitch layer |

## 14. What I would deliberately NOT change

1. `ChordRef`'s shape and meaning (root + scale + degree + variation, absolute and explicit).
2. The discovery-climb surface, the audition/commit split, and the "pad shows the key it becomes" honesty.
3. FOLLOW is pitch-only. No rhythm, no auto-accompaniment, no extra voices.
4. SNAP and TRANSPOSE as existing `followMode` values 0 and 1 (additive new modes only; see §15).
5. Chords-before-melodic ordering inside a tick.
6. Held notes are not re-targeted on a chord change (suspensions and common tones are the player's).
7. The SMOOTH voicing core. It already does most of the work.
8. Any DSP, voice, FX or sampler code.
9. No learned model, no runtime corpus, no network.

## 15. Compatibility implications

- **Suggestions are never persisted** (`suggestionRow` is reset on load). A new suggestion engine alters no saved song. The committed climb (`lockedScaleRows`) and every chord the player placed are explicit data and are unaffected.
- **FOLLOW output is not persisted**; it is computed at play time from stored degrees + the active chord. A new SNAP or TRANSPOSE therefore changes how *existing* songs sound. To keep legacy behaviour exactly, add new `followMode` values (2, 3, …); `followMode` is `[Int]?` in the snapshot and old files decode as 0/1 already. Only the *coin flip* is arguably a bug fix that could be applied to mode 0 (it is already nondeterministic, so nobody's song can depend on it) — but that is for you to approve.
- **Voicing.** `chordVoiceLead` is a Bool: a new voicer is a third value or a separate switch; changing SMOOTH itself changes how old songs sound. Fixing the explicit-variation override (Inv1/Inv2) is a behaviour change for songs that use SMOOTH + an inversion.
- **Recorded strum plucks** are stored as grid note + accidental computed through the destination's *current* FOLLOW at record time; the mapping function must stay stable per mode.
- **`ChordRef` Codable:** any new field must be optional with a default (as `hold` was).
- **Modal roman labels** are display-only (`label` is stored in `ChordRef`, so old files keep their old label strings; only the display path should change).
- **Existing tests** (`ReleaseHardeningTests`) exercise strum/FOLLOW round-trips only with FOLLOW off, so they pin none of the behaviours discussed.

## 16. Expected CPU and complexity

Release build, per call (`results/bench_release.txt`; debug numbers in `bench_debug.txt` are ~5× slower):

| | µs |
|---|---|
| current `computeSuggestions` | 13.6 |
| proposed suggest (lab, **unoptimised**: Sets and `pow` in the loop) | 525 |
| proposed voicer, triad / 7th chord | 5.4 / 26.4 |
| current SNAP per note | 0.17 |

The proposed suggester is run on a pad tap at human speed, not per audio block: even the unoptimised 0.5 ms is irrelevant against a 125 000 µs sequencer tick. A production version should precompute the 24-chord tier tables per scale at launch (integers, no `Theory.freq`), which I expect to land under 20 µs. SNAP-DET adds one `Int` of state per FOLLOW track (the previous source and output note); no allocation, no locks, no network, no model.

## 17. Smallest implementation with the largest musical improvement

In order of value per line of code:

1. **FOLLOW: deterministic contour-aware SNAP** (new mode or an approved fix of mode 0). ~30 lines. Removes a coin flip that changes 10 % of notes, restores the arp's shape (91 → 98 % contour).
2. **CHORD: pass the last 2–4 chords into `computeSuggestions`** and replace its hard-coded borrowed block with the tier/home/repeat scoring above; keep the same 7 pads, the same audition/commit surface, and the same absolute `ChordRef`s. ~80 lines. This alone fixes "no history", "no home", "context-blind borrowed block", minor-key `bVII`/`bIII`, short/duplicate rows, and lifts pad-1 hit rate from 28 % to 46 % in major-tonic songs.
3. **TRANS-FOLD as a third FOLLOW mode** for bass and counter-lines. ~15 lines.
4. **Bug fixes that are not taste:** modal roman labels (display); `sus4` on a tritone-fourth degree; keep an explicit `Inv1/Inv2/Bass` when SMOOTH is on.
5. Leave voicing alone unless you want the root-in-bass option.

What I would *not* build yet: SNAP-PASS, the SURPRISE slot's hashing, the "established colour" ratchet limit, any change to live-pad voicing. Those need ears.

## 18. Decisions that genuinely need Christopher's ears and judgment

1. **Row shape:** four labelled slots (SAFE / MOVING / COLOUR / SURPRISE) + three fills, or seven plainly ranked pads, or labels hidden but the order kept? Listen to `suggest_01…08`.
2. **How wild is SURPRISE?** Chromatic mediants of the current chord by history-hash (current lab choice) vs bII/#IV/tritone moves vs nothing. Always on pad 4, or only sometimes?
3. **COLOUR default in major:** `iv` (Fm, classic, what the old engine ranks first from I) or `bVII` (Bb, by far the commoner rock colour — 514 corpus moves from I that the proposal still doesn't offer first)?
4. **Home pull strength** (`homeBase/homePerBar`): should the engine nag you toward I at all, or only hint?
5. **"Established colour" memory:** four chords is arbitrary; it can ratchet away from the key in a long colour-only walk. How long should the engine believe you?
6. **FOLLOW:** is a *melody* under SNAP supposed to flatten, or should passing tones survive (SNAP-PASS)? And if so what is a strong beat on a 16-step grid (every 4th? every 2nd)? Listen to `follow_01…10`; source, SNAP, TRANSPOSE, SNAP-PASS, TRANS-FOLD play back to back.
7. **TRANSPOSE register:** parallel climb (current) or fold to nearest root for bass/counter-lines? (`follow_03` is the bass case.)
8. **Voicing identity:** one smooth hand, or smooth uppers over a root bass (the two proposed voicers differ by exactly that)? Should live pads be voice-led too?
9. **FOLLOW's harmonic source:** last chord voiced anywhere (today), the union of all sounding chord tracks, or the *selected* chord track only? And should muting/clearing/stopping clear the active chord?
10. **Accidentals under FOLLOW:** an exact-pitch step on a FOLLOW track — should it bypass FOLLOW (it was recorded as an exact pitch) or ride the snapped note (today)?
11. **Global scale change while a chord is live:** keep the live-reinterpretation of the active chord (today) or hold the chord as authored until the next one?

---

## Appendix A — musical experiments performed

1. All 6 scales × 7 degrees × 12 roots: suggestion rows of the production engine; transposition invariance (462 cases, 0 failures).
2. Row-shape statistics: size, duplicates, fixed-block share, pad-1 histogram, root intervals (major and minor).
3. Deterministic pad-N walks and 3000-chord random-press walks × 10 seeds, current vs proposed.
4. Corpus coverage (count-weighted) of the next chord by rank, current vs proposed, major-tonic and minor-tonic songs; sensitivity sweep over two weights (9 settings).
5. Corpus statistics (200 songs, two annotators): chord share, root-interval histogram, held-out unigram/bigram/trigram entropy.
6. Voicing: plain vs SMOOTH (real code) vs two proposed voicers over 21 fixtures; explicit-variation probe.
7. FOLLOW: 21 fixtures × 6 line patterns × {off, SNAP, TRANSPOSE, SNAP-DET, SNAP-PASS, TRANS-FOLD}; SNAP ambiguity quantified by 60 trials per note; production quirks demonstrated.
8. CPU timing in debug and release builds.
9. Listening renders (plain additive synth, no instrument voices): 7 voicing files, 10 FOLLOW files, 8 suggestion files, plus MIDI for voicing and FOLLOW.

**Fixtures** (`Fixtures.swift`): simple major pop (3), jazz-influenced ii–V triads, secondary dominant, rock/bVII (2), minor (2), modal (Dorian, Mixolydian, Lydian), soul/R&B extended 7ths (2), jazz ii–V–I and iii–VI–ii–V–I with 7ths (2), chromatic mediants (2), drone/modal, deliberately strange (2) = 21 progressions. They are not graded by functional-harmony rules; the metrics are movement, contour, chord-tone share, clash, register, repeats.

## Appendix B — limits of this pass

- One corpus (rock/soul canon, by-ear Roman numerals). Nothing here shows what *jazz*, *R&B* or *ambient* players would want next; the "soul" and "jazz" fixtures test the machinery, not taste.
- The lab never auditioned with the real instrument voices; the renders use a plain additive synth on purpose.
- The SURPRISE and SNAP-PASS ideas are not validated by any corpus; they are design proposals with measured side-effects.
- The proposed suggester is tonic-relative with a frame that comes from the key row; how the climb should re-frame after a committed chromatic chord is not designed here.
- No on-device or ear verification of anything. All "better" statements are about *measurable* things (motion, contour, coverage, home share); the listening files exist so that Christopher can overrule them.
