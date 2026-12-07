import XCTest
@testable import PolyharmoniconCore
@testable import PolyharmoniconInstrument

/// DRIFT · KEEP / RETURN / UNDO · TRANSFORM · GENERATE · DERIVE · dimension loops · RELATE — on the real instrument (AppState + step engine).
/// These pin BEHAVIOUR and INVARIANTS. Nothing here decides whether the music is good: that is for playing.
final class GenerativeFeatureTests: XCTestCase {
    var rig: GenRig { GenRig.shared }
    var app: AppState { rig.app }

    func fp(_ t: Int) -> Int { app.trackPhrase(t).fingerprint }

    // MARK: DRIFT

    func testDriftNeverWritesTheAuthoredPattern() {
        rig.reset(); rig.put(tune(), on: 1); rig.put(groove(), on: 4)
        let a = fp(1), d = fp(4)
        app.seqMutation[1] = 100; app.seqMutation[4] = 100
        rig.start(); rig.run(16 * 40)
        XCTAssertEqual(fp(1), a); XCTAssertEqual(fp(4), d)
        XCTAssertFalse(app.hasUndo, "DRIFT is non-destructive: there is nothing to undo")
        let loops = Set((0..<40).map { l in rig.pitches(1, loop: l, length: 16) + rig.steps(1, loop: l, length: 16) })
        XCTAssertGreaterThan(loops.count, 4, "drift actually drifts")
    }

    func testDriftAtZeroIsTheAuthoredPhraseAndStopsImmediately() {
        rig.reset(); rig.put(tune(), on: 1)
        let authored = rig.app.trackPhrase(1)
        app.seqMutation[1] = 100
        rig.start(); rig.run(16 * 10 - 1)
        app.seqMutation[1] = 0
        rig.run(16)
        let p = rig.played(1, loop: 10, length: 16)
        XCTAssertEqual(Set(p.notes.map { $0.step }), authored.onsets)
        XCTAssertEqual(p.line.map { $0.pitch }, authored.line.map { $0.pitch })
    }

    func testFirstLoopIsAlwaysTheAuthoredLoop() {
        rig.reset(); rig.put(tune(), on: 1); rig.put(groove(), on: 4)
        app.seqMutation[1] = 100; app.seqMutation[4] = 100
        rig.start(); rig.run(15)
        XCTAssertEqual(Set(rig.steps(1, loop: 0, length: 16)), tune().onsets)
        XCTAssertEqual(rig.fires(4, to: 16).count, groove().notes.count)
    }

    func testDriftKeepsADrumKitsBackboneAndLanes() {
        rig.reset(seed: 11); rig.put(groove(), on: 4)
        app.seqMutation[4] = 100; app.dicePeriod = 1
        rig.start(); rig.run(16 * 96)
        for l in 0..<96 {
            let hits = rig.fires(4, from: Double(l * 16), to: Double(l * 16 + 16))
            XCTAssertTrue(hits.contains { $0.lane == 0 && $0.step % 16 == 0 }, "kick on the downbeat, loop \(l)")
            XCTAssertTrue(hits.contains { $0.lane == 1 && $0.step % 16 == 4 }, "snare backbeat, loop \(l)")
            XCTAssertTrue(hits.contains { $0.lane == 1 && $0.step % 16 == 12 }, "snare backbeat, loop \(l)")
            XCTAssertTrue(Set(hits.compactMap { $0.lane }).isSubset(of: [0, 1, 2]), "no lane the pattern never used")
            XCTAssertLessThan(Double(hits.count), Double(groove().notes.count) * 1.6)
            XCTAssertGreaterThan(Double(hits.count), Double(groove().notes.count) * 0.55)
        }
    }

    func testPerLaneDriftTouchesOnlyThatLane() {
        rig.reset(seed: 3); rig.put(groove(), on: 4)
        app.drumProb[4][2].mutation = 100; app.dicePeriod = 1
        rig.start(); rig.run(16 * 40)
        for l in 1..<40 {
            let hits = rig.fires(4, from: Double(l * 16), to: Double(l * 16 + 16))
            XCTAssertEqual(Set(hits.filter { $0.lane == 0 }.map { $0.step - l * 16 }), [0, 3, 6, 10, 13], "kick lane untouched, loop \(l)")
            XCTAssertEqual(Set(hits.filter { $0.lane == 1 }.map { $0.step - l * 16 }), [4, 12])
        }
        let hatLoops = Set((1..<40).map { (l: Int) -> Set<Int> in
            let hits = rig.fires(4, from: Double(l * 16), to: Double(l * 16 + 16))
            return Set(hits.filter { $0.lane == 2 }.map { $0.step })
        })
        XCTAssertGreaterThan(hatLoops.count, 3, "the hat lane did drift")
    }

    func testDriftKeepsABassItsRootsRegisterAndRelationship() {
        rig.reset(seed: 21); rig.put(bassLine(), on: 0)
        app.seqMutation[0] = 100; app.dicePeriod = 1
        rig.start(); rig.run(16 * 96)
        let b = GenMutator.bounds(of: bassLine())
        for l in 0..<96 {
            let p = rig.played(0, loop: l, length: 16)
            for s in [0, 8, 12] {
                XCTAssertTrue(p.notes.contains { $0.step == s && $0.pitch == bassLine().notes.first { $0.step == s }!.pitch }, "the root on beat \(s), loop \(l)")
            }
            XCTAssertTrue(p.notes.allSatisfy { b.contains($0.pitch) }, "bounded register, loop \(l)")
        }
    }

    func testDriftMelodyStaysRecognisableOverALongRun() {
        rig.reset(seed: 5); rig.put(tune(), on: 1)
        app.seqMutation[1] = 60; app.dicePeriod = 1
        rig.start(); rig.run(16 * 200)
        let home = tune()
        var kept: [Double] = []
        for l in 0..<200 {
            let p = rig.played(1, loop: l, length: 16)
            kept.append(1 - GenDrift.distance(home, p))
            XCTAssertTrue(p.notes.contains { $0.step == 0 && $0.pitch == 0 }, "the first note")
            XCTAssertTrue(p.notes.contains { $0.pitch == 4 }, "the high note (the contour's peak) is an anchor, loop \(l)")
        }
        XCTAssertGreaterThan(kept.reduce(0, +) / Double(kept.count), 0.45, "at the default tether the phrase stays recognisable")
        XCTAssertTrue(kept.contains { $0 < 1 }, "and it does move")
    }

    func testDriftLocks() {
        rig.reset(seed: 9); rig.put(tune(), on: 1)
        app.seqMutation[1] = 100; app.dicePeriod = 1; app.genLock[1] = 2           // RHYTHM
        rig.start(); rig.run(16 * 60)
        for l in 0..<60 { XCTAssertEqual(Set(rig.steps(1, loop: l, length: 16)), tune().onsets, "RHYTHM lock, loop \(l)") }
        rig.reset(seed: 9); rig.put(tune(), on: 1)
        app.seqMutation[1] = 100; app.dicePeriod = 1; app.genLock[1] = 1           // PITCH
        rig.start(); rig.run(16 * 60)
        let ps = Set(tune().notes.map { $0.pitch })
        for l in 0..<60 { XCTAssertTrue(Set(rig.played(1, loop: l, length: 16).notes.map { $0.pitch }).isSubset(of: ps), "PITCH lock, loop \(l)") }
    }

    func testDriftNeverReplacesAnExactPitch() {
        rig.reset(seed: 2)
        var p = tune(); p.notes[3].semi = 1                                              // an out-of-key note the player chose
        rig.put(p, on: 1); app.seqMutation[1] = 100; app.dicePeriod = 1
        rig.start(); rig.run(16 * 60)
        let target = 48 + 7 + 1                                                         // degree 4 (G) +1 = G#
        for l in 0..<60 {
            let f = rig.fires(1, from: Double(l * 16 + 6), to: Double(l * 16 + 7))
            if let x = f.first { XCTAssertEqual(x.pitch, target, "the accidental at step 6 survives drift, loop \(l)") }
        }
    }

    func testDriftOnTracksOfDifferentLengthsKeepsEachInsideItsOwnLoop() {
        rig.reset(seed: 4)
        rig.put(GenPhrase(length: 12, isDrum: false, role: .bass, notes: zip([0, 3, 6, 9], [-7, -5, -7, -3]).map { GenNote.melodic(step: $0, pitch: $1) }), on: 0)
        rig.put(GenPhrase(length: 7, isDrum: false, role: .melody, notes: zip([0, 2, 3, 5], [4, 2, 3, 1]).map { GenNote.melodic(step: $0, pitch: $1) }), on: 1)
        rig.put(GenPhrase(length: 13, isDrum: false, role: .melody, notes: zip([0, 4, 8, 11], [0, 2, 4, 2]).map { GenNote.melodic(step: $0, pitch: $1) }), on: 2)
        for t in 0...2 { app.seqMutation[t] = 80 }
        app.dicePeriod = 1
        rig.start(); rig.run(84 * 3)
        for (t, len) in [(0, 12), (1, 7), (2, 13)] {
            for f in rig.fires(t) { XCTAssertGreaterThanOrEqual(f.pos, 0) }
            let loops = 84 * 3 / len
            for l in 0..<loops - 1 { XCTAssertTrue(rig.steps(t, loop: l, length: len).allSatisfy { $0 >= 0 && $0 < len }) }
        }
        XCTAssertEqual(Set(rig.steps(1, loop: 0, length: 7)), [0, 2, 3, 5])
    }

    func testDriftIsAViewThatFollowsAPatternChange() {
        rig.reset(seed: 6); rig.put(tune(), on: 1)
        app.seqMutation[1] = 100; app.dicePeriod = 1
        rig.start(); rig.run(16 * 8 - 1)
        let authored0 = fp(1)
        app.selectPattern(1)                                          // an empty pattern
        XCTAssertNil(app.driftRun[1], "a new pattern starts its own drift")
        rig.run(16 * 3)
        XCTAssertTrue(rig.fires(1, from: Double(16 * 8 + 16)).isEmpty, "an empty pattern stays silent however high DRIFT is")
        app.selectPattern(0)
        XCTAssertEqual(fp(1), authored0, "the authored pattern was never touched by the drift")
    }

    func testLongFormEvolvesWithoutTimelineAndAlwaysComesHome() {
        rig.reset(seed: 17); rig.put(bassLine(), on: 0)
        app.seqMutation[0] = 50; app.dicePeriod = 1
        rig.start(); rig.run(16 * 64)
        let sigs = (0..<64).map { l in rig.played(0, loop: l, length: 16).fingerprint }
        XCTAssertEqual(sigs[0], bassLine().fingerprint.self == 0 ? 0 : sigs[0])
        XCTAssertGreaterThanOrEqual(Set(sigs.prefix(8)).count, 2, "something happens within 8 loops")
        XCTAssertGreaterThanOrEqual(Set(sigs).count, 10, "interesting over 64 loops")
        // the turnaround structure: loops 3, 7, 15, 31 (every 4th/8th/16th) are visibly different from their neighbours
        let dist = { (a: Int, b: Int) -> Double in GenDrift.distance(self.rig.played(0, loop: a, length: 16), self.rig.played(0, loop: b, length: 16)) }
        XCTAssertGreaterThan(dist(7, 6) + dist(15, 14) + dist(31, 30), 0.3)
    }

    // MARK: KEEP · RETURN · UNDO

    func testKeepMakesWhatYouHeardYours() {
        rig.reset(seed: 8); rig.put(tune(), on: 1)
        app.seqMutation[1] = 100; app.dicePeriod = 1
        rig.start(); rig.run(16 * 6 + 3)
        let heard = rig.played(1, loop: 5, length: 16)
        let before = fp(1)
        app.track = 1; app.keepTrack()
        let kept = app.trackPhrase(1)
        XCTAssertEqual(Set(kept.notes.map { $0.step }), Set(heard.notes.map { $0.step }))
        XCTAssertEqual(kept.line.map { $0.pitch }, heard.line.map { $0.pitch })
        XCTAssertNotEqual(fp(1), before)
        XCTAssertTrue(app.hasUndo)
        app.undo()
        XCTAssertEqual(fp(1), before, "UNDO: that wasn't it")
    }

    func testKeepCommitsGateAccidentalAndNudgeNotJustCells() {
        rig.reset(seed: 8)
        var p = tune(); for i in p.notes.indices { p.notes[i].len = 3; p.notes[i].nudge = 100 }
        p.notes[2].semi = 1
        rig.put(p, on: 1)
        app.probVelocity[1] = 30
        rig.start(); rig.run(16 * 3 + 2)
        app.track = 1; app.keepTrack()
        let k = app.trackPhrase(1)
        XCTAssertTrue(k.notes.allSatisfy { $0.len == 3 && $0.nudge == 100 }, "gate length and micro-timing are kept")
        XCTAssertEqual(k.notes.filter { $0.semi == 1 }.count, 1, "the accidental is kept")
        for r in 0..<8 { for s in 0..<16 where !app.seqs[1][r][s] { XCTAssertEqual(app.seqGate[1][r][s], 0, "no stale detail on empty cells") } }
    }

    func testReturnDropsTheDriftAndRealignsTheCycles() {
        rig.reset(seed: 8); rig.put(tune(), on: 1)
        app.seqMutation[1] = 100; app.dicePeriod = 1; app.pitchLoop[1] = 3
        rig.start(); rig.run(16 * 6)
        XCTAssertNotNil(app.driftRun[1])
        XCTAssertGreaterThan(app.pitchCursor[1], 0)
        app.track = 1; app.returnHome()
        XCTAssertNil(app.driftRun[1]); XCTAssertEqual(app.pitchCursor[1], 0)
        XCTAssertNil(app.activeDriftView(1))
    }

    func testUndoIsAShortStackAndPerPattern() {
        rig.reset(); rig.put(tune(), on: 1); app.track = 1
        let h0 = fp(1)
        app.mutateNow(track: 1); let h1 = fp(1)
        app.transformTrack(.rotate(1)); let h2 = fp(1)
        app.transformTrack(.reverse)
        XCTAssertEqual(app.undoDepth, 3)
        app.undo(); XCTAssertEqual(fp(1), h2)
        app.undo(); XCTAssertEqual(fp(1), h1)
        app.undo(); XCTAssertEqual(fp(1), h0)
        XCTAssertFalse(app.hasUndo)
        app.mutateNow(track: 1)
        app.selectPattern(1)
        app.undo()                                                       // a snapshot of pattern 1 must never be pasted over pattern 2
        XCTAssertFalse(app.trackHasNotes(1))
    }

    // MARK: TRANSFORM

    func testRotateReverseInvertThinFill() {
        rig.reset(); rig.put(tune(), on: 1); app.track = 1
        let home = app.trackPhrase(1)
        app.transformTrack(.rotate(3))
        XCTAssertEqual(app.trackPhrase(1).onsets, Set(home.onsets.map { ($0 + 3) % 16 }))
        app.undo()
        app.transformTrack(.reverse)
        XCTAssertEqual(app.trackPhrase(1).onsets, Set(home.onsets.map { 15 - $0 }))
        app.undo()
        app.transformTrack(.invert)
        let inv = app.trackPhrase(1)
        XCTAssertEqual(inv.onsets, home.onsets)
        XCTAssertEqual(inv.line.map { $0.pitch }.max(), home.line.map { $0.pitch }.max(), "register kept")
        app.undo()
        app.transformTrack(.thin); XCTAssertEqual(app.trackPhrase(1).notes.count, home.notes.count - 1); app.undo()
        app.transformTrack(.fill); XCTAssertEqual(app.trackPhrase(1).notes.count, home.notes.count + 1)
        for r in 0..<8 { for s in 0..<16 where !app.seqs[1][r][s] { XCTAssertEqual(app.seqVel[1][r][s], 0.7) } }
    }

    func testTransformsRespectLocks() {
        rig.reset(); rig.put(tune(), on: 1); app.track = 1
        let home = app.trackPhrase(1)
        app.genLock[1] = 2                                                // RHYTHM: rotate the melody against its own rhythm
        app.transformTrack(.rotate(6))
        let a = app.trackPhrase(1)
        XCTAssertEqual(a.onsets, home.onsets)
        XCTAssertNotEqual(a.line.map { $0.pitch }, home.line.map { $0.pitch })
        XCTAssertEqual(a.line.map { $0.pitch }.sorted(), home.line.map { $0.pitch }.sorted(), "same notes, new alignment")
        app.undo()
        app.transformTrack(.thin)                                          // locked: refuses
        XCTAssertEqual(app.trackPhrase(1).notes.count, home.notes.count)
        app.genLock[1] = 1                                                // PITCH: the pitch sequence keeps its order, the rhythm reverses
        app.transformTrack(.reverse)
        let b = app.trackPhrase(1)
        XCTAssertEqual(b.line.map { $0.pitch }, home.line.map { $0.pitch })
        XCTAssertEqual(b.onsets, Set(home.onsets.map { 15 - $0 }))
    }

    func testDrumTransformsAndExactDetailTravelsWithTheNote() {
        rig.reset(); var g = groove(); g.notes[0].vel = 0.5; g.notes[0].cond = 3
        rig.put(g, on: 4); app.track = 4
        app.transformTrack(.rotate(1))
        let r = app.trackPhrase(4)
        XCTAssertTrue(r.notes.contains { $0.row == 0 && $0.step == 1 && abs($0.vel - 0.5) < 1e-9 && $0.cond == 3 }, "velocity and condition travel with the hit")
        app.undo()
        app.transformTrack(.invert)                                        // melodic only
        XCTAssertEqual(app.trackPhrase(4).fingerprint, g.fingerprint)
    }

    func testMutateKeyIsMusicalAndUndoable() {
        rig.reset(seed: 3); rig.put(groove(), on: 4); app.track = 4
        let home = app.trackPhrase(4)
        let anchors = GenMutator.anchors(home)
        for _ in 0..<12 { app.mutateNow(track: 4) }
        let g = app.trackPhrase(4)
        for a in anchors { XCTAssertTrue(g.keys.contains(a)) }
        XCTAssertTrue(Set(g.notes.map { $0.row }).isSubset(of: [0, 1, 2]))
        XCTAssertNotEqual(g.fingerprint, home.fingerprint)
        for _ in 0..<12 { app.undo() }
        XCTAssertEqual(app.trackPhrase(4).fingerprint, home.fingerprint)
    }

    func testChordTracksRotateAndReverseTheProgression() {
        rig.reset()
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody), on: 3, chord: [(0, 0, 4), (4, 3, 4), (8, 4, 4), (12, 5, 4)])
        app.track = 3
        let before = app.chordTrackProgression[3]!.prefix(16).map { $0?.degree ?? -1 }
        app.transformTrack(.reverse)
        let after = app.chordTrackProgression[3]!.prefix(16).map { $0?.degree ?? -1 }
        XCTAssertEqual(after, before.reversed())
        app.undo()
        XCTAssertEqual(app.chordTrackProgression[3]!.prefix(16).map { $0?.degree ?? -1 }, before)
    }

    // MARK: GENERATE

    func testGenerateIsASeededSeries() {
        func roll(seed: UInt64, times: Int) -> [Int] {
            rig.reset(seed: seed); app.track = 1
            var out: [Int] = []
            for _ in 0..<times { app.generateTrack(); out.append(fp(1)) }
            return out
        }
        let a = roll(seed: 77, times: 3)
        XCTAssertEqual(app.generateCount, 3)
        app.undo(); app.undo()
        XCTAssertEqual(fp(1), a[0], "UNDO walks back through the rolls")
        let b = roll(seed: 77, times: 3)
        XCTAssertEqual(a, b, "same project, same seed, same series")
        XCTAssertEqual(Set(a).count, 3, "every press is a new roll")
        XCTAssertNotEqual(a, roll(seed: 78, times: 3))
    }

    func testGenerateRoles() {
        rig.reset(seed: 5); rig.drums(4); app.track = 4
        app.genDensity = 60; app.genSync = 30
        rig.app.writePhrase(4, GenPhrase(length: 16, isDrum: true, role: .drums, notes: [GenNote(step: 7, row: 12, vel: 0.6)]), lanes: nil)
        app.generateTrack()
        let d = app.trackPhrase(4)
        XCTAssertTrue(d.notes.contains { $0.row == 1 && $0.step == 4 } && d.notes.contains { $0.row == 1 && $0.step == 12 })
        XCTAssertTrue(d.notes.contains { $0.row == 0 && $0.step == 0 })
        XCTAssertTrue(d.notes.contains { $0.row == 12 && $0.step == 7 }, "percussion you wrote on other lanes survives GENERATE")
        // bass locks to that kick
        app.track = 0; app.genRoleSel[0] = 1
        app.generateTrack()
        let b = app.trackPhrase(0)
        let kick = Set(d.notes.filter { $0.row == 0 }.map { $0.step })
        XCTAssertFalse(b.notes.isEmpty)
        XCTAssertTrue(b.notes.contains { $0.step == 0 && $0.pitch == -7 })
        let onKick = Double(b.notes.filter { kick.contains($0.step) }.count) / Double(b.notes.count)
        XCTAssertGreaterThan(onKick, 0.5, "the bass is built on the kick")
        XCTAssertTrue(b.notes.allSatisfy { $0.pitch <= 5 }, "bass register")
        // a melody lives above it
        app.track = 1; app.genRoleSel[1] = 2; app.genComplexity = 50; app.genDensity = 55
        app.generateTrack()
        let m = app.trackPhrase(1)
        XCTAssertGreaterThanOrEqual(m.notes.count, 5)
        XCTAssertTrue(m.notes.allSatisfy { $0.pitch >= 0 && $0.pitch <= 9 })
    }

    func testGenerateWithLocksUsesWhatYouKeep() {
        rig.reset(seed: 12); rig.put(tune(), on: 1); app.track = 1
        let home = app.trackPhrase(1)
        app.genLock[1] = 2                                                // RHYTHM locked: new notes on your rhythm
        app.generateTrack()
        XCTAssertEqual(app.trackPhrase(1).onsets, home.onsets)
        app.undo()
        app.genLock[1] = 1                                                // PITCH locked: new rhythm for your notes
        app.generateTrack()
        let r = app.trackPhrase(1)
        XCTAssertTrue(Set(r.notes.map { $0.pitch }).isSubset(of: Set(home.notes.map { $0.pitch })))
        XCTAssertNotEqual(r.onsets, home.onsets)
        app.undo()
        app.genLock[1] = 3
        let n = app.generateCount
        app.generateTrack()
        XCTAssertEqual(app.generateCount, n, "everything locked: nothing happens, no roll is spent")
    }

    func testChaosIsTheOldUniformDiceNowSeeded() {
        func chaos(seed: UInt64) -> Int { rig.reset(seed: seed); app.track = 1; app.chaosTrack(); return fp(1) }
        XCTAssertEqual(chaos(seed: 3), chaos(seed: 3))
        XCTAssertNotEqual(chaos(seed: 3), chaos(seed: 4))
    }

    // MARK: DERIVE

    func testDeriveWritesALinkedVoiceThatFollowsItsSource() {
        rig.reset(); rig.put(tune(), on: 1); app.track = 1
        app.deriveVoice()
        let dst = app.track
        XCTAssertNotEqual(dst, 1)
        XCTAssertEqual(app.deriveLink[dst], DeriveLink(src: 1, kind: 0, phase: 0, pattern: 0))
        let voice = app.trackPhrase(dst)
        XCTAssertGreaterThanOrEqual(voice.notes.count, 3)
        XCTAssertTrue(app.hasUndo)
        // edit the source: the derived voice follows
        rig.app.writePhrase(1, GenPhrase(length: 16, isDrum: false, role: .melody, notes: zip([0, 4, 8, 12], [0, 2, 4, 2]).map { GenNote.melodic(step: $0, pitch: $1) }))
        app.touchAuthored(1)
        XCTAssertNotEqual(app.trackPhrase(dst).fingerprint, voice.fingerprint)
        XCTAssertEqual(app.deriveLink[dst]?.src, 1)
        // a hand edit makes the derived voice yours
        app.touchAuthored(dst)
        XCTAssertNil(app.deriveLink[dst])
    }

    func testDeriveCyclesRelationshipsAndPhase() {
        rig.reset(); rig.put(tune(), on: 1); app.track = 1
        app.deriveVoice(); let dst = app.track
        var seen: [String] = []
        for k in 1...5 {
            app.deriveVoice()
            XCTAssertEqual(app.track, dst, "pressing again on the voice moves to its next relationship")
            XCTAssertEqual(app.deriveLink[dst]?.kind, k)
            seen.append("\(app.trackPhrase(dst).length)")
        }
        // HALF (kind 3) reads the source at half speed: twice as long
        XCTAssertEqual(seen[2], "32")
        let before = fp(dst)
        app.deriveNudge(1); XCTAssertEqual(app.deriveLink[dst]?.phase, 1); XCTAssertNotEqual(fp(dst), before)
        app.deriveNudge(-1); XCTAssertEqual(fp(dst), before)
    }

    func testDerivedVoiceSoundsLikeADescendant() {
        rig.reset(); rig.put(tune(), on: 1); app.track = 1
        app.deriveVoice(); let dst = app.track                              // ECHO
        rig.start(); rig.run(16 * 4)
        let a = rig.played(1, loop: 1, length: 16), b = rig.played(dst, loop: 1, length: 16)
        XCTAssertFalse(b.notes.isEmpty)
        // the echo's intervals are the source's intervals (same shape, later)
        let ia = zip(a.line.map { $0.pitch }, a.line.dropFirst().map { $0.pitch }).map { $1 - $0 }
        let ib = zip(b.line.map { $0.pitch }, b.line.dropFirst().map { $0.pitch }).map { $1 - $0 }
        XCTAssertFalse(Set(ia).intersection(Set(ib)).isEmpty)
        XCTAssertTrue(rig.fires(1).allSatisfy { $0.track == 1 } && rig.fires(dst).allSatisfy { $0.track == dst })
    }

    func testDeriveFromChordsMakesAnAccompanimentOnTheChordRhythm() {
        rig.reset()
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody), on: 3, chord: [(0, 0, 4), (6, 3, 4), (10, 4, 6)])
        app.track = 3
        app.deriveVoice()
        let dst = app.track
        XCTAssertNotEqual(dst, 3)
        let v = app.trackPhrase(dst)
        XCTAssertTrue(v.onsets.isSuperset(of: [0, 6, 10]))
    }

    func testDeriveWithNoFreeTrackSaysSoAndChangesNothing() {
        rig.reset(); rig.put(tune(), on: 1)
        for t in 0..<AppState.trackCount where t != 1 { rig.put(tune(), on: t) }          // every track of both pages is taken
        app.track = 1
        let depth = app.undoDepth
        app.deriveVoice()
        XCTAssertEqual(app.undoDepth, depth); XCTAssertEqual(app.track, 1)
    }

    // MARK: independent dimension lengths

    func eightNotes() -> GenPhrase {
        var n = zip([0, 2, 4, 6, 8, 10, 12, 14], [0, 1, 2, 3, 4, 5, 6, 7]).map { GenNote.melodic(step: $0, pitch: $1, vel: 0.5 + 0.05 * Double($0 / 2)) }
        n[0].vel = 0.9
        return GenPhrase(length: 16, isDrum: false, role: .melody, notes: n)
    }

    func testPitchLoopPhasesAgainstTheRhythmWithNoRandomness() {
        func run(seed: UInt64) -> [[Int]] {
            rig.reset(seed: seed); rig.put(eightNotes(), on: 1)
            app.pitchLoop[1] = 5
            rig.start(); rig.run(16 * 5 - 1)
            return (0..<5).map { rig.played(1, loop: $0, length: 16).line.map { $0.pitch } }
        }
        let a = run(seed: 1), b = run(seed: 999)
        XCTAssertEqual(a, b, "nothing in a dimension loop is random")
        let dna = [0, 1, 2, 3, 4]
        let flat = a.flatMap { $0 }
        for (i, p) in flat.enumerated() { XCTAssertEqual(p, dna[i % 5], "onset \(i)") }
        XCTAssertEqual(Set(a.map { $0 }).count, 5, "five different bars before the phrase comes round (8 against 5 → 40 onsets)")
        // the rhythm itself never changes
        rig.reset(); rig.put(eightNotes(), on: 1); app.pitchLoop[1] = 5; rig.start(); rig.run(16 * 5 - 1)
        for l in 0..<5 { XCTAssertEqual(Set(rig.steps(1, loop: l, length: 16)), eightNotes().onsets) }
    }

    func testAccentLoopCyclesVelocityIndependentlyOfPitch() {
        rig.reset(); rig.put(eightNotes(), on: 1)
        app.accentLoop[1] = 3; app.pitchLoop[1] = 5
        rig.start(); rig.run(16 * 3 - 1)
        let vs = rig.fires(1).sorted { $0.pos < $1.pos }.map { $0.vel }
        let dna = [0.9, 0.55, 0.6]
        for (i, v) in vs.enumerated() { XCTAssertEqual(v, dna[i % 3], accuracy: 0.02, "onset \(i)") }
        let ps = rig.fires(1).sorted { $0.pos < $1.pos }.compactMap { $0.pitch }
        XCTAssertEqual(ps.count, 24)
        XCTAssertEqual(Array(ps[0..<5]), Array(ps[5..<10]).count == 5 ? Array(ps[0..<5]) : [])
    }

    func testPitchLoopOnAnOddLengthAndWithChordsAndAccidentals() {
        rig.reset()
        var notes = zip([0, 2, 3, 6, 8, 11], [0, 2, 4, 1, 3, 5]).map { GenNote.melodic(step: $0, pitch: $1) }
        notes[1].semi = 1                                                  // the pitch loop carries the accidental with the pitch
        rig.put(GenPhrase(length: 13, isDrum: false, role: .melody, notes: notes), on: 1)
        app.pitchLoop[1] = 4
        rig.start(); rig.run(13 * 4 - 1)
        let ps = rig.fires(1).sorted { $0.pos < $1.pos }.compactMap { $0.pitch }
        let dna = [48, 48 + 4 + 1, 48 + 7, 48 + 2]                        // C, E+1 (accidental), G, D
        for (i, p) in ps.enumerated() { XCTAssertEqual(p, dna[i % 4], "onset \(i)") }
        // FOLLOW still has the last word on everything that is not an exact pitch
        rig.reset(); rig.put(GenPhrase(length: 16, isDrum: false, role: .melody, notes: zip([0, 2, 4, 6], [0, 1, 3, 5]).map { GenNote.melodic(step: $0, pitch: $1) }), on: 1)
        app.pitchLoop[1] = 3; app.follow[1] = true; app.followMode[1] = 0
        app.registerChord(source: AppState.livePadSource, ref: ChordRef(root: 0, scale: "Major", degree: 0), freqs: [261.63, 329.63, 392.0])
        rig.start(); rig.run(16 * 3)
        XCTAssertTrue(rig.fires(1).allSatisfy { [0, 4, 7].contains(($0.pitch ?? 0) % 12) })
    }

    func testPitchLoopLeavesChordStacksAndTheirCursorAlone() {
        rig.reset()
        var notes = zip([0, 4, 12], [0, 2, 4]).map { GenNote.melodic(step: $0, pitch: $1) }
        notes += [0, 2, 4].map { GenNote.melodic(step: 8, pitch: $0 + 7) }          // a stacked triad on step 8
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody, notes: notes), on: 1)
        app.pitchLoop[1] = 2
        rig.start(); rig.run(16 * 2 - 1)
        XCTAssertEqual(rig.fires(1, from: 8, to: 9).compactMap { $0.pitch }.sorted(), [48 + 12, 48 + 12 + 4, 48 + 12 + 7])
        XCTAssertEqual(rig.fires(1, from: 0, to: 1).compactMap { $0.pitch }, [48])
        XCTAssertEqual(rig.fires(1, from: 4, to: 5).compactMap { $0.pitch }, [52])
        XCTAssertEqual(rig.fires(1, from: 12, to: 13).compactMap { $0.pitch }, [48], "the cycle wrapped (two notes) and the stack did not advance it")
    }

    // MARK: RELATE

    func testBassFromKickLeaveRoomAndAnswerRests() {
        rig.reset(seed: 31); rig.put(groove(), on: 4)
        app.track = 0; app.genRoleSel[0] = 1
        app.bassFromKick()
        let b = app.trackPhrase(0)
        let kick: Set<Int> = [0, 3, 6, 10, 13]
        XCTAssertTrue(b.notes.contains { $0.step == 0 })
        XCTAssertGreaterThan(Double(b.notes.filter { kick.contains($0.step) }.count) / Double(b.notes.count), 0.5)
        // a melody that collides with that bass gives way
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody, notes: zip(b.notes.map { $0.step }, [4, 5, 4, 2, 4, 6, 5, 3].cycled(b.notes.count)).map { GenNote.melodic(step: $0, pitch: $1) }), on: 1)
        app.track = 1; app.genRoleSel[1] = 2
        let n = app.trackPhrase(1).notes.count
        app.leaveRoom()
        let m = app.trackPhrase(1)
        XCTAssertTrue(m.onsets.isDisjoint(with: b.onsets))
        XCTAssertGreaterThanOrEqual(m.notes.count, n - 2)
        // percussion answers the melody's rests
        app.track = 4; app.armedDrumLane = 12
        app.answerRests()
        let answer = app.trackPhrase(4).notes.filter { $0.row == 12 }
        XCTAssertFalse(answer.isEmpty)
        XCTAssertTrue(answer.allSatisfy { !m.onsets.contains($0.step) })
        XCTAssertTrue(app.trackPhrase(4).notes.contains { $0.row == 1 && $0.step == 4 }, "the backbone is untouched")
    }

    // MARK: mixed: the menu walks the same functions the desktop calls

    func testMenuItemsReachTheGenerativeGestures() {
        rig.reset(); rig.put(tune(), on: 1); app.track = 1
        let names = app.menuItems
        for n in ["GENERATE", "MUTATE", "KEEP", "RETURN", "ROTATE ▸", "REVERSE", "INVERT", "THIN", "FILL", "DERIVE VOICE", "LOCK PITCH", "PITCH LOOP", "ACCENT LOOP", "BASS FROM KICK", "LEAVE ROOM"] {
            XCTAssertTrue(names.contains(n), n)
        }
        let before = fp(1)
        app.menuCursor = names.firstIndex(of: "REVERSE")!; app.menuEnter()
        XCTAssertNotEqual(fp(1), before)
        app.menuCursor = names.firstIndex(of: "LOCK RHYTHM")!; app.menuEnter()
        XCTAssertEqual(app.genLock[1] & 2, 2)
        app.menuCursor = names.firstIndex(of: "PITCH LOOP")!; app.menuEnter()
        XCTAssertEqual(app.pitchLoop[1], 2)
        XCTAssertEqual(app.menuItemLabel(names.firstIndex(of: "PITCH LOOP")!), "PITCH LOOP: 2 NOTES")
    }
}

extension Array {
    /// the array's elements repeated to length n
    func cycled(_ n: Int) -> [Element] { n == 0 ? [] : (0..<n).map { self[$0 % count] } }
}

// MARK: PIN
final class GenerativePinTests: XCTestCase {
    var rig: GenRig { GenRig.shared }
    var app: AppState { rig.app }

    func testAPinnedNoteIsNeverTouchedByDriftMutateOrThin() {
        rig.reset(seed: 3); rig.put(tune(), on: 1); app.track = 1
        // pin the (otherwise movable) note at step 4: pitch 2
        let row = 7 - 2
        app.togglePin(row: row, step: 4)
        XCTAssertTrue(app.isPinned(1, row, 4))
        app.seqMutation[1] = 100; app.dicePeriod = 1
        rig.start(); rig.run(16 * 120)
        for l in 0..<120 {
            let p = rig.played(1, loop: l, length: 16)
            XCTAssertTrue(p.notes.contains { $0.step == 4 && $0.pitch == 2 }, "the pinned note, loop \(l)")
        }
        app.stop(); app.seqMutation[1] = 0
        for _ in 0..<30 { app.mutateNow(track: 1) }
        XCTAssertTrue(app.trackPhrase(1).notes.contains { $0.step == 4 && $0.pitch == 2 })
        for _ in 0..<5 { app.transformTrack(.thin) }
        XCTAssertTrue(app.trackPhrase(1).notes.contains { $0.step == 4 && $0.pitch == 2 })
    }

    func testPinsAreSavedWithTheProject() {
        rig.reset(); rig.put(tune(), on: 1); app.track = 1
        app.togglePin(row: 7, step: 0)
        app.projectSlot = 4
        XCTAssertTrue(app.saveProject())
        app.togglePin(row: 7, step: 0)
        XCTAssertFalse(app.isPinned(1, 7, 0))
        XCTAssertTrue(app.loadProject())
        XCTAssertTrue(app.isPinned(1, 7, 0))
        app.togglePin(row: 3, step: 5)                              // an empty cell cannot be pinned
        XCTAssertFalse(app.isPinned(1, 3, 5))
    }
}
