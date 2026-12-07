import XCTest
@testable import PolyharmoniconCore
@testable import PolyharmoniconInstrument

/// The foundation: every bug the audit reproduced is pinned here, plus the Zero Rule, DICE determinism, legacy-project compatibility and persistence.
final class GenerativeFoundationTests: XCTestCase {
    var rig: GenRig { GenRig.shared }
    var app: AppState { rig.app }

    // MARK: Zero Rule

    func testZeroRulePatternPlaysExactlyAsAuthored() {
        rig.reset()
        rig.put(tune(), on: 1); rig.put(groove(), on: 4); rig.put(bassLine(), on: 0)
        rig.start(); rig.run(16 * 8 - 1)
        for l in 0..<8 {
            XCTAssertEqual(Set(rig.steps(1, loop: l, length: 16)), [0, 2, 4, 6, 8, 10, 12])
            XCTAssertEqual(rig.pitches(1, loop: l, length: 16), rig.pitches(1, loop: 0, length: 16))
            XCTAssertEqual(rig.fires(4, from: Double(l * 16), to: Double(l * 16 + 16)).count, groove().notes.count)
            XCTAssertEqual(Set(rig.steps(0, loop: l, length: 16)), [0, 3, 6, 8, 10, 12, 14])
        }
        XCTAssertTrue(rig.fires.allSatisfy { abs($0.pos - $0.pos.rounded()) < 1e-6 }, "nothing is off the grid when nothing generative is set")
    }

    func testNewProjectStartsInTheDriftEraAndOldProjectsDoNot() {
        rig.reset(); XCTAssertEqual(app.driftEra, 1)
        XCTAssertEqual(AppState().driftEra, 1)
    }

    // MARK: ARP

    func testArpGateGivesExactlyThatManyHits() {
        for gate in [0, 1, 2, 4, 8] {
            rig.reset()
            let chord = [0, 2, 4].map { var n = GenNote.melodic(step: 0, pitch: $0); n.len = gate; return n }
            rig.put(GenPhrase(length: 16, isDrum: false, role: .melody, notes: chord), on: 1)
            app.arpMode[1] = 1
            rig.start(); rig.run(15)
            XCTAssertEqual(rig.fires(1, to: 16).count, max(1, gate), "gate \(gate) must deal \(max(1, gate)) arp window(s)")
        }
    }

    func testStabChordUnderArpSounds() {
        rig.reset()
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody), on: 3, chord: [(0, 0, 0)])
        app.arpMode[3] = 1
        rig.start(); rig.run(15)
        XCTAssertGreaterThanOrEqual(rig.fires(3, to: 16).count, 1, "a STAB chord under ARP used to be silent")
    }

    func testRatchetUnderArpDoesNotKillTheNote() {
        rig.reset()
        let chord = [0, 2, 4].map { var n = GenNote.melodic(step: 0, pitch: $0); n.len = 16; return n }
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody, notes: chord), on: 1)
        app.arpMode[1] = 1
        rig.start(); rig.run(15)
        let plain = rig.fires(1, to: 16).count
        rig.reset(); rig.put(GenPhrase(length: 16, isDrum: false, role: .melody, notes: chord), on: 1)
        app.arpMode[1] = 1; app.probRatchet[1] = 100
        rig.start(); rig.run(15)
        XCTAssertEqual(rig.fires(1, to: 16).count, plain)
    }

    // MARK: RATCHET × FOLLOW

    func testRatchetBurstIsOnePitchUnderFollowSnap() {
        rig.reset()
        // D (between the chord's C and E) four times, ratcheted
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody, notes: [0, 4, 8, 12].map { GenNote.melodic(step: $0, pitch: 1) }), on: 1)
        app.probRatchet[1] = 100; app.follow[1] = true; app.followMode[1] = 0
        app.registerChord(source: AppState.livePadSource, ref: ChordRef(root: 0, scale: "Major", degree: 0), freqs: [261.63, 329.63, 392.0])
        rig.start(); rig.run(15)
        for s in [0, 4, 8, 12] {
            let burst = Set(rig.fires(1, from: Double(s), to: Double(s) + 1).compactMap { $0.pitch })
            XCTAssertEqual(burst.count, 1, "a burst is one pitch, not a flam between two chord tones")
        }
        XCTAssertEqual(rig.fires(1, to: 16).count, 16)
    }

    // MARK: EUCLID

    func testEuclidStartsOnTheDownbeatAndKeepsTheMelody() {
        rig.reset(); rig.drums(4)
        app.track = 4; app.armedDrumLane = 0
        app.applyEuclidFromEncoder(hits: 4, rot: 0)
        XCTAssertEqual((0..<16).filter { app.seqs[4][0][$0] }, [0, 4, 8, 12])
        app.lastEuclidTouch = .distantPast
        app.applyEuclidFromEncoder(hits: 3, rot: 0)
        XCTAssertEqual((0..<16).filter { app.seqs[4][0][$0] }, [0, 6, 11])

        rig.reset(); rig.put(tune(), on: 1); app.track = 1
        let pitchesBefore = Set(rig.app.trackPhrase(1).notes.map { $0.pitch })
        app.applyEuclidFromEncoder(hits: 5, rot: 0)
        let after = app.trackPhrase(1)
        XCTAssertEqual(after.notes.count, 5)
        XCTAssertEqual(after.onsets, GenEuclid.pulses(5, 16))
        XCTAssertGreaterThan(Set(after.notes.map { $0.pitch }).count, 1, "melodic EUCLID used to flatten the melody to one pitch")
        XCTAssertTrue(Set(after.notes.map { $0.pitch }).isSubset(of: pitchesBefore))
        // a second twiddle in the same gesture re-times the ORIGINAL notes (more hits bring the rest of the melody back)
        app.applyEuclidFromEncoder(hits: 7, rot: nil)
        XCTAssertEqual(Set(app.trackPhrase(1).notes.map { $0.pitch }), pitchesBefore)
        XCTAssertTrue(app.hasUndo)
    }

    func testEuclidOnOddLengths() {
        rig.reset(); rig.drums(4); app.track = 4; app.armedDrumLane = 2
        for len in [5, 7, 9, 12, 13] {
            app.seqLength[4] = len; app.lastEuclidTouch = .distantPast
            app.applyEuclidFromEncoder(hits: 3, rot: 0)
            XCTAssertEqual((0..<len).filter { app.seqs[4][2][$0] }.count, 3)
            XCTAssertTrue(app.seqs[4][2][0])
        }
    }

    // MARK: conditions

    func testFirstConditionRearmsOnAPatternChange() {
        rig.reset()
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody, notes: [GenNote.melodic(step: 0, pitch: 0)]), on: 1)
        app.seqCondition[1] = 7                                        // 1ST
        app.patterns[1] = app.seqs
        rig.start(); rig.run(16 * 3 - 1)
        app.selectPattern(1)
        rig.run(16 * 4)
        let hits = (0..<7).map { (l: Int) -> Int in
            let start = Double(l * 16)
            return rig.fires(1, from: start, to: start + 1).count
        }
        XCTAssertEqual(hits[0], 1)
        XCTAssertEqual(hits[1], 0); XCTAssertEqual(hits[2], 0)
        XCTAssertEqual(hits[3], 1, "the first full loop of the new pattern is its 1ST loop")
        XCTAssertEqual(hits[4], 0)
    }

    func testExactConditionsAndPolymeterPhasing() {
        rig.reset()
        let a = GenPhrase(length: 16, isDrum: false, role: .melody, notes: [GenNote.melodic(step: 0, pitch: 0)])
        let b = GenPhrase(length: 12, isDrum: false, role: .melody, notes: [GenNote.melodic(step: 0, pitch: 2)])
        rig.put(a, on: 1); rig.put(b, on: 2)
        app.seqCondition[1] = 3; app.seqCondition[2] = 3           // 4TH
        rig.start(); rig.run(16 * 12)
        XCTAssertEqual(rig.fires(1).map { Int($0.pos) }, [0, 64, 128, 192])
        XCTAssertEqual(rig.fires(2).map { Int($0.pos) }, [0, 48, 96, 144, 192])
    }

    // MARK: note zones

    func testAdjacentZoneReflectsAtTheEndsAndChordZoneLandsOnTheNearestTone() {
        rig.reset()
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody, notes: zip([0, 2, 4, 6, 8, 10, 12, 14], [0, 1, 2, 3, 4, 5, 6, 7]).map { GenNote.melodic(step: $0, pitch: $1) }), on: 1)
        app.probNote[1] = 2                                              // ADJACENT
        rig.start(); rig.run(16 * 100)
        for f in rig.fires(1) {
            let step = f.step % 16 / 2                                   // the authored degree of this step
            let rel = (f.pitch ?? 0) - 48
            let authored = [0, 2, 4, 5, 7, 9, 11, 12][step]
            XCTAssertNotEqual(rel, authored, "ADJACENT must move the note, also at the ends of the range (it used to stay put half the time)")
        }
        rig.reset()
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody, notes: [0, 4, 8, 12].map { GenNote.melodic(step: $0, pitch: 1) }), on: 1)   // D
        app.probNote[1] = 5; app.currentChordPCs = [0, 4, 7]
        rig.start(); rig.run(16 * 60)
        let heard = Set(rig.fires(1).compactMap { ($0.pitch ?? 0) % 12 })
        XCTAssertTrue(heard.isSubset(of: [0, 4]), "the D lands on the NEAREST chord tone (C or E), never leaps to the G: \(heard)")
        XCTAssertEqual(heard.count, 2, "a tie is decided by the dice, so both turn up")
    }

    // MARK: DICE determinism

    func playedSignature(dice: Int, seed: UInt64, setup: (AppState) -> Void, loops: Int = 24) -> [Double] {
        rig.reset(seed: seed)
        rig.put(tune(), on: 1); rig.put(groove(), on: 4); rig.put(bassLine(), on: 0)
        app.dicePeriod = dice
        setup(app)
        rig.start(); rig.run(16 * loops)
        return rig.fires.map { $0.pos * 1000 + Double($0.track) + Double($0.pitch ?? $0.lane ?? 0) / 1000 + $0.vel / 1e6 }
    }

    func testEveryRandomDrawIsSeededUnderDice() {
        let setups: [(String, (AppState) -> Void)] = [
            ("probabilities", { a in for t in [0, 1, 4] { a.probTrig[t] = 30; a.probVelocity[t] = 40; a.probOctave[t] = 20; a.probNote[t] = 2; a.probRatchet[t] = 40 } }),
            ("HUMAN", { a in for t in [0, 1, 4] { a.probTime[t] = 80 } }),
            ("conditions 1:2", { a in for t in [0, 1, 4] { a.seqCondition[t] = 4 } }),
            ("DRIFT", { a in for t in [0, 1, 4] { a.seqMutation[t] = 80 } }),
            ("play direction RND", { a in a.seqPlayDir[1] = 3; a.seqPlayDir[0] = 4 }),
            ("SPREAD", { a in for t in [0, 1, 4] { a.seqSpread[t] = 100 } }),
        ]
        for (name, setup) in setups {
            let a = playedSignature(dice: 2, seed: 99, setup: setup), b = playedSignature(dice: 2, seed: 99, setup: setup)
            XCTAssertEqual(a, b, "\(name): same project + same seed must play the same")
            let c = playedSignature(dice: 2, seed: 100, setup: setup)
            if name != "SPREAD" { XCTAssertNotEqual(a, c, "\(name): a different seed should play differently") }
        }
    }

    func testArpWalkAndRndAreSeededUnderDice() {
        func run(_ mode: Int, dice: Int, seed: UInt64) -> [Int] {
            rig.reset(seed: seed)
            let chord = [0, 2, 4].map { var n = GenNote.melodic(step: 0, pitch: $0); n.len = 16; return n }
            rig.put(GenPhrase(length: 16, isDrum: false, role: .melody, notes: chord), on: 1)
            app.arpMode[1] = mode; app.arpRange[1] = 2; app.dicePeriod = dice
            rig.start(); rig.run(16 * 8)
            return rig.fires(1).compactMap { $0.pitch }
        }
        for mode in [6, 8] {
            XCTAssertEqual(run(mode, dice: 2, seed: 5), run(mode, dice: 2, seed: 5), "arp mode \(mode)")
        }
        // under DICE the loops of a block repeat exactly (WALK restarts each loop)
        let w = run(6, dice: 2, seed: 5)
        let per = w.count / 8
        XCTAssertEqual(Array(w[0..<per]), Array(w[per..<2 * per]))
    }

    func testStrumRollIsOnTheSampleClockAndSeeded() {
        func run(seed: UInt64, dice: Int) -> [Double] {
            rig.reset(seed: seed)
            rig.put(GenPhrase(length: 16, isDrum: false, role: .melody), on: 3, chord: [(0, 0, 4), (8, 3, 4)])
            app.chordStrum[3] = 100; app.dicePeriod = dice
            rig.start(); rig.run(16 * 3)
            return rig.fires(3).map { $0.pos }
        }
        let a = run(seed: 7, dice: 2), b = run(seed: 7, dice: 2)
        XCTAssertEqual(a, b)
        XCTAssertFalse(a.isEmpty)
        // the roll stays inside its step (never spills onto the next chord) and has real sub-step positions
        for p in a { XCTAssertLessThan(p - p.rounded(.down), 0.95) }
        XCTAssertTrue(a.contains { $0 - $0.rounded(.down) > 0.05 }, "notes of a strummed chord are spread")
    }

    // MARK: legacy era (a project saved before the overhaul)

    func testLegacyDrumMutationStaysInItsLanesAndItsDensity() {
        rig.reset(era: 0); rig.put(groove(), on: 4)
        app.seqMutation[4] = 40
        let home = app.trackPhrase(4)
        rig.start(); rig.run(16 * 200)
        let g = app.trackPhrase(4)
        XCTAssertTrue(Set(g.notes.map { $0.row }).isSubset(of: [0, 1, 2]), "legacy mutation used to populate every lane")
        for lane in 0...2 {
            let a = home.notes.filter { $0.row == lane }.count, b = g.notes.filter { $0.row == lane }.count
            XCTAssertLessThanOrEqual(abs(a - b), 2, "lane \(lane) density must stay near home (was drifting to 50 %)")
        }
        XCTAssertTrue(app.hasUndo, "the first drift takes an undo point")
    }

    func testLegacyMutationAddsCleanNotesAndHomeSurvivesAPatternChange() {
        rig.reset(era: 0)
        var p = tune(); for i in p.notes.indices { p.notes[i].semi = 1; p.notes[i].len = 3 }
        rig.put(p, on: 1)
        app.seqMutation[1] = 100; app.seqMutReset[1] = 8
        rig.start(); rig.run(16 * 5)
        // every lit cell that is not an original has default detail, every unlit cell carries none
        for s in 0..<16 { for r in 0..<8 {
            if !app.seqs[1][r][s] { XCTAssertEqual(app.seqSemi[1][r][s], 0); XCTAssertEqual(app.seqGate[1][r][s], 0) }
        } }
        app.patterns[1] = app.seqs                          // a second pattern to visit
        app.selectPattern(1); app.selectPattern(0)
        app.seqMutation[1] = 0
        rig.run(16 * 4)                                      // crosses the MUT HOME boundary
        XCTAssertEqual(Set(app.trackPhrase(1).notes.map { $0.key }), Set(p.notes.map { $0.key }), "home was forgotten at the pattern change")
    }

    func testLegacyMutationNeverWritesAHiddenChordGrid() {
        for era in [0, 1] {
            rig.reset(era: era)
            rig.put(GenPhrase(length: 16, isDrum: false, role: .melody), on: 3, chord: [(0, 0, 4), (8, 3, 4)])
            app.seqMutation[3] = 100
            rig.start(); rig.run(16 * 30)
            XCTAssertFalse(app.trackHasNotes(3), "a chord track has no step grid to mutate (era \(era))")
            XCTAssertFalse(app.patternHasData(0))
        }
    }

    func testOldProjectFilesDecodeToTheLegacyEra() throws {
        rig.reset()
        app.projectSlot = 6
        XCTAssertTrue(app.saveProject())
        // strip the new fields from the saved file: that is what a project written before the overhaul looks like
        let url = appDocumentsDirectory().appendingPathComponent("Projects/project_7.json")
        var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        for k in ["driftEra", "driftTether", "genLock", "genRoleSel", "genComplexity", "genDensity", "genSync", "generateCount", "pitchLoop", "accentLoop", "deriveLink"] { obj[k] = nil }
        try JSONSerialization.data(withJSONObject: obj).write(to: url)
        app.driftEra = 1; app.pitchLoop[1] = 5
        XCTAssertTrue(app.loadProject())
        XCTAssertEqual(app.driftEra, 0, "a project saved before the overhaul keeps the old MUTATION")
        XCTAssertEqual(app.pitchLoop[1], 0)
        XCTAssertEqual(app.genLock, Array(repeating: 0, count: AppState.trackCount))
    }

    func testNewFieldsSurviveASaveAndLoad() {
        rig.reset(); rig.put(tune(), on: 1)
        app.driftTether[1] = 5; app.genLock[1] = 3; app.pitchLoop[1] = 5; app.accentLoop[1] = 3; app.genRoleSel[1] = 1
        app.genComplexity = 70; app.genDensity = 30; app.genSync = 80; app.generateCount = 9
        app.deriveLink[2] = DeriveLink(src: 1, kind: 2, phase: 3, pattern: 0)
        app.projectSlot = 5
        XCTAssertTrue(app.saveProject())
        rig.reset()
        app.projectSlot = 5
        XCTAssertTrue(app.loadProject())
        XCTAssertEqual(app.driftEra, 1)
        XCTAssertEqual(app.driftTether[1], 5); XCTAssertEqual(app.genLock[1], 3); XCTAssertEqual(app.pitchLoop[1], 5)
        XCTAssertEqual(app.accentLoop[1], 3); XCTAssertEqual(app.genRoleSel[1], 1)
        XCTAssertEqual(app.genComplexity, 70); XCTAssertEqual(app.genDensity, 30); XCTAssertEqual(app.genSync, 80); XCTAssertEqual(app.generateCount, 9)
        XCTAssertEqual(app.deriveLink[2], DeriveLink(src: 1, kind: 2, phase: 3, pattern: 0))
    }
}
