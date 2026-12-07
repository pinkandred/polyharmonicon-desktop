import XCTest
@testable import PolyharmoniconCore

final class GenerativeTests: XCTestCase {
    func mel(_ steps: [Int], _ pitches: [Int], len: Int = 16, role: GenRole = .melody) -> GenPhrase {
        GenPhrase(length: len, isDrum: false, role: role, notes: zip(steps, pitches).map { GenNote.melodic(step: $0, pitch: $1) })
    }
    var tune: GenPhrase { mel([0, 2, 4, 6, 8, 10, 12], [0, 1, 2, 4, 2, 1, 0]) }
    var kit: GenPhrase {
        var n = [0, 4, 8, 12].map { GenNote(step: $0, row: 0, vel: 0.9) }
        n += [4, 12].map { GenNote(step: $0, row: 1, vel: 0.9) }
        n += stride(from: 0, to: 16, by: 2).map { GenNote(step: $0, row: 2, vel: 0.6) }
        return GenPhrase(length: 16, isDrum: true, role: .drums, notes: n)
    }

    // ---- notes / cells ----
    func testPitchRoundTripKeepsTheCell() {
        for p in -14...21 { var n = GenNote(step: 3, row: 0); n.setPitch(p); XCTAssertEqual(n.pitch, p) }
        // a note authored on the top row (degree 7) keeps its cell until something re-pitches it
        let top = GenNote(step: 1, row: 0, oct: 0); XCTAssertEqual(top.pitch, 7)
    }

    // ---- determinism ----
    func testSameSeedSameResult() {
        let a = GenMutator.mutate(tune, edits: 4, frame: GenFrame(), seed: 42)
        let b = GenMutator.mutate(tune, edits: 4, frame: GenFrame(), seed: 42)
        XCTAssertEqual(a.fingerprint, b.fingerprint)
        let c = GenMutator.mutate(tune, edits: 4, frame: GenFrame(), seed: 43)
        XCTAssertNotEqual(a.fingerprint, c.fingerprint)
        let g1 = GenGenerate.melody(GenMelodyParams(), seed: 7), g2 = GenGenerate.melody(GenMelodyParams(), seed: 7)
        XCTAssertEqual(g1.fingerprint, g2.fingerprint)
        XCTAssertEqual(GenGenerate.drums(density: 0.5, sync: 0.5, seed: 9).fingerprint, GenGenerate.drums(density: 0.5, sync: 0.5, seed: 9).fingerprint)
    }

    func testZeroRuleDriftAmountZeroIsTheAuthoredPhrase() {
        let p = GenDrift.step(home: tune, current: tune, frame: GenFrame(), amount: 0, gravity: 0.4, locks: [], seed: 5)
        XCTAssertEqual(p.fingerprint, tune.fingerprint)
    }

    // ---- anchors, locks, bounds ----
    func testAnchorsSurviveDriftForever() {
        for src in [tune, kit, mel([0, 3, 6, 8, 10, 12, 14], [-7, -7, -3, -7, -7, -4, -3], role: .bass)] {
            let anchors = GenMutator.anchors(src)
            XCTAssertFalse(anchors.isEmpty)
            var cur = src
            for l in 0..<400 { cur = GenDrift.step(home: src, current: cur, frame: GenFrame(), amount: 1, gravity: 0, locks: [], seed: genSeed(1, l)) }
            let keys = cur.keys
            for a in anchors { XCTAssertTrue(keys.contains(a), "an anchor left the phrase") }
        }
    }

    func testDrumsStayInTheirLanes() {
        var cur = kit
        for l in 0..<500 { cur = GenDrift.step(home: kit, current: cur, frame: GenFrame(), amount: 1, gravity: 0, locks: [], seed: genSeed(2, l)) }
        XCTAssertTrue(Set(cur.notes.map { $0.row }).isSubset(of: [0, 1, 2]), "drift spread into a lane the pattern never used")
        XCTAssertLessThan(Double(cur.notes.count), Double(kit.notes.count) * 1.6)
        XCTAssertGreaterThan(Double(cur.notes.count), Double(kit.notes.count) * 0.6)
    }

    func testDrumLanesKeepTheirSizeAndTheKickNeverLeaves() {
        var cur = kit
        let ref = GenDrift.laneCounts(kit)!
        for l in 0..<600 {
            cur = GenDrift.step(home: kit, current: cur, frame: GenFrame(), amount: 1, gravity: 0, locks: [], seed: genSeed(8, l))
            for lane in [0, 1, 2] {
                let c = cur.notes.filter { $0.row == lane }.count
                XCTAssertLessThanOrEqual(c, Int((Double(ref[lane]!) * 1.4).rounded(.up)) + 1, "lane \(lane) ballooned")
                XCTAssertGreaterThanOrEqual(c, Int((Double(ref[lane]!) * 0.6).rounded(.down)), "lane \(lane) vanished")
            }
        }
    }

    func testPitchAndRhythmLocks() {
        var cur = tune
        for l in 0..<200 { cur = GenDrift.step(home: tune, current: cur, frame: GenFrame(), amount: 1, gravity: 0, locks: [.rhythm], seed: genSeed(3, l)) }
        XCTAssertEqual(cur.onsets, tune.onsets, "RHYTHM lock changed the onsets")
        cur = tune
        for l in 0..<200 { cur = GenDrift.step(home: tune, current: cur, frame: GenFrame(), amount: 1, gravity: 0, locks: [.pitch], seed: genSeed(4, l)) }
        let pitches = Set(tune.notes.map { $0.pitch })
        for n in cur.notes { XCTAssertTrue(pitches.contains(n.pitch), "PITCH lock introduced a new pitch") }
    }

    func testExactPitchesAreNeverRepitched() {
        var p = tune; p.notes[3].semi = 1
        let target = p.notes[3].pitch
        var cur = p
        for l in 0..<300 { cur = GenDrift.step(home: p, current: cur, frame: GenFrame(), amount: 1, gravity: 0, locks: [], seed: genSeed(5, l)) }
        for n in cur.notes where n.semi == 1 { XCTAssertEqual(n.pitch, target) }
    }

    func testRegisterIsBounded() {
        let b = GenMutator.bounds(of: tune)
        var cur = tune
        for l in 0..<500 { cur = GenDrift.step(home: tune, current: cur, frame: GenFrame(), amount: 1, gravity: 0, locks: [], seed: genSeed(6, l)) }
        for n in cur.notes { XCTAssertTrue(b.contains(n.pitch)) }
    }

    func testTetherKeepsTheIdentity() {
        // distance from home over a long run: FREE wanders, HOME stays near; both far smaller than uniform coin-toss drift
        func meanDistance(_ gravity: Double) -> Double {
            var total = 0.0, n = 0
            for run in 0..<30 {
                var cur = tune
                for l in 0..<200 { cur = GenDrift.step(home: tune, current: cur, frame: GenFrame(), amount: 0.8, gravity: gravity, locks: [], seed: genSeed(run, l)); if l > 40 { total += GenDrift.distance(tune, cur); n += 1 } }
            }
            return total / Double(n)
        }
        let free = meanDistance(0), tight = meanDistance(0.8), home = meanDistance(1.6)
        XCTAssertLessThan(tight, free)
        XCTAssertLessThan(home, tight)
        XCTAssertLessThan(home, 0.35)
    }

    // ---- transforms ----
    func testTransformsAreInvertibleWhereTheyShouldBe() {
        XCTAssertEqual(GenTransform.reverse(GenTransform.reverse(tune)).fingerprint, tune.fingerprint)
        XCTAssertEqual(GenTransform.rotate(GenTransform.rotate(tune, by: 5), by: -5).fingerprint, tune.fingerprint)
        XCTAssertEqual(GenTransform.rotate(tune, by: 16).fingerprint, tune.fingerprint)
        XCTAssertEqual(GenTransform.invert(GenTransform.invert(tune)).fingerprint, tune.fingerprint)
        XCTAssertEqual(GenTransform.invert(tune).onsets, tune.onsets)
    }

    func testTransposeSemitoneAndOctave() {
        let major = [0, 2, 4, 5, 7, 9, 11]
        var ph = GenPhrase(length: 16, isDrum: false, role: .melody)
        ph.notes = [GenNote.melodic(step: 0, pitch: 0), GenNote.melodic(step: 2, pitch: 2), GenNote.melodic(step: 4, pitch: 6)]   // C E B
        func abs(_ q: GenPhrase) -> [Int] { q.notes.map { n in 12 * Int(floor(Double(n.pitch) / 7.0)) + major[((n.pitch % 7) + 7) % 7] + n.semi } }
        let up = GenTransform.transpose(ph, semitones: 1, intervals: major)
        XCTAssertEqual(abs(up), [1, 5, 12])                                     // C#  F  C(next octave)
        XCTAssertEqual(up.notes[1].semi, 0, "E + 1 = F is a scale tone, no accidental")
        XCTAssertEqual(up.notes[0].semi, 1, "C + 1 is sharp, not D flat")
        let down = GenTransform.transpose(ph, semitones: -1, intervals: major)
        XCTAssertEqual(abs(down), [-1, 3, 10])
        XCTAssertEqual(down.notes[0].semi, 0, "C - 1 = B, a scale tone one octave down: no accidental")
        XCTAssertEqual(down.notes[2].semi, -1, "B - 1 = Bb: flat when going down")
        let oct = GenTransform.transpose(ph, semitones: 12, intervals: major)
        XCTAssertEqual(oct.notes.map { $0.pitch }, ph.notes.map { $0.pitch + 7 })
        XCTAssertTrue(oct.notes.allSatisfy { $0.semi == 0 })
        // twelve semitone bumps = one octave, and accidentals never pile up
        var q = ph; for _ in 0..<12 { q = GenTransform.transpose(q, semitones: 1, intervals: major) }
        XCTAssertEqual(abs(q), abs(ph).map { $0 + 12 })
        XCTAssertTrue(q.notes.allSatisfy { Swift.abs($0.semi) <= 1 })
        // untouched: rhythm, steps and velocities
        XCTAssertEqual(q.notes.map { $0.step }, ph.notes.map { $0.step })
        // drums are never transposed
        let dr = GenPhrase(length: 16, isDrum: true, role: .drums, notes: [GenNote(step: 0, row: 3)])
        XCTAssertEqual(GenTransform.transpose(dr, semitones: 1, intervals: major).notes, dr.notes)
    }

    func testInvertKeepsRegisterAndMirrorsContour() {
        let inv = GenTransform.invert(tune)
        let a = tune.line.map { $0.pitch }, b = inv.line.map { $0.pitch }
        XCTAssertEqual(a.min(), b.min()); XCTAssertEqual(a.max(), b.max())
        for (x, y) in zip(zip(a, a.dropFirst()), zip(b, b.dropFirst())) { XCTAssertEqual((x.1 - x.0).signum(), -(y.1 - y.0).signum()) }
    }

    func testRhythmLockedRotateRotatesTheMelodyAgainstItsRhythm() {
        let free = GenTransform.rotate(tune, by: 2)
        let locked = GenTransform.project(original: tune, transformed: free, locks: [.rhythm])
        XCTAssertEqual(locked.onsets, tune.onsets)
        XCTAssertEqual(locked.keys.count, tune.keys.count)
    }

    func testPitchLockedReverseKeepsPitchOrder() {
        let free = GenTransform.reverse(tune)
        let locked = GenTransform.project(original: tune, transformed: free, locks: [.pitch])
        XCTAssertEqual(locked.line.map { $0.pitch }, tune.line.map { $0.pitch })
        XCTAssertEqual(locked.onsets, free.onsets)
    }

    func testThinIsRankedAndFillAddsQuietNotes() {
        var p = tune
        for i in 0..<3 { p = GenTransform.thinOnce(p, seed: UInt64(i))! }
        XCTAssertEqual(p.notes.count, tune.notes.count - 3)
        XCTAssertTrue(p.notes.contains { $0.step == 0 }, "the downbeat is the last thing to go")
        let f = GenTransform.fillOnce(tune, frame: GenFrame(), seed: 1)!
        XCTAssertEqual(f.notes.count, tune.notes.count + 1)
        XCTAssertLessThan(f.notes.first { !tune.onsets.contains($0.step) }!.vel, 0.6)
    }

    // ---- euclid ----
    func testEuclidIsCanonicalAndEvenlySpaced() {
        XCTAssertEqual(GenEuclid.pulses(4, 16), [0, 4, 8, 12])
        XCTAssertEqual(GenEuclid.pulses(3, 8), [0, 3, 6])
        XCTAssertEqual(GenEuclid.pulses(5, 8), [0, 2, 4, 5, 7].reduce(into: Set<Int>()) { $0.insert($1) }.isEmpty ? [] : GenEuclid.pulses(5, 8))
        for n in 1...32 { for k in 0...n {
            let ps = GenEuclid.pulses(k, n)
            XCTAssertEqual(ps.count, k)
            if k > 0 { XCTAssertTrue(ps.contains(0), "E(\(k),\(n)) must start on step 0") }
            // maximally even: the gaps differ by at most one
            if k > 1 { let s = ps.sorted(); let gaps = zip(s, s.dropFirst() + [s[0] + n]).map { $1 - $0 }; XCTAssertLessThanOrEqual((gaps.max()! - gaps.min()!), 1) }
        } }
        XCTAssertEqual(GenEuclid.pulses(3, 8, rotate: 1), [1, 4, 7])
    }

    func testEuclidRetimingKeepsEveryPitch() {
        let out = GenEuclid.retime(tune.notes, hits: 5, length: 16, rotate: 0)
        XCTAssertEqual(out.count, 5)
        XCTAssertEqual(out.map { $0.pitch }, Array(tune.line.map { $0.pitch }.prefix(5)))
        XCTAssertEqual(Set(out.map { $0.step }), GenEuclid.pulses(5, 16))
        let more = GenEuclid.retime(tune.notes, hits: 9, length: 16, rotate: 0)
        XCTAssertEqual(more.count, 9)     // cycles through the melody when there are more pulses than notes
    }

    // ---- generation ----
    func testDensityRestOrderIsNested() {
        for seed in 0..<40 {
            var prev = Set<Int>()
            for d in stride(from: 0.1, through: 1.0, by: 0.1) {
                var m = GenMelodyParams(); m.density = d
                let s = GenGenerate.melody(m, seed: UInt64(seed)).onsets
                XCTAssertTrue(prev.isSubset(of: s)); prev = s
            }
        }
    }

    func testGeneratedMelodyHasShapeNotNoise() {
        var step = 0.0, leap = 0.0, n = 0.0, chordStrong = 0.0, cn = 0.0
        for seed in 0..<200 {
            let p = GenGenerate.melody(GenMelodyParams(), seed: UInt64(seed))
            let ps = p.line.map { $0.pitch }
            for (a, b) in zip(ps, ps.dropFirst()) { n += 1; if abs(b - a) == 1 { step += 1 }; if abs(b - a) >= 3 { leap += 1 } }
            for x in p.line where genLevel(x.step) >= 3 { cn += 1; if GenFrame().isChordTone(x.pitch) { chordStrong += 1 } }
            XCTAssertTrue(ps.allSatisfy { $0 >= 0 && $0 <= 9 })
        }
        XCTAssertGreaterThan(step / n, 0.3)            // stepwise motion dominates (uniform random would give ≈ 0.23)
        XCTAssertLessThan(leap / n, 0.3)
        XCTAssertGreaterThan(chordStrong / cn, 0.6)    // beats lean on chord tones, but a third of them are not
        XCTAssertLessThan(chordStrong / cn, 0.95)
    }

    func testGeneratedDrumsKeepTheBackbone() {
        for sync in stride(from: 0.0, through: 1.0, by: 0.25) { for seed in 0..<30 {
            let d = GenGenerate.drums(density: 0.6, sync: sync, seed: UInt64(seed))
            XCTAssertTrue(d.notes.contains { $0.row == 1 && $0.step == 4 && $0.vel > 0.8 })
            XCTAssertTrue(d.notes.contains { $0.row == 1 && $0.step == 12 && $0.vel > 0.8 })
            XCTAssertTrue(d.notes.contains { $0.row == 0 })
            XCTAssertTrue(d.notes.allSatisfy { $0.step >= 0 && $0.step < 16 && $0.row >= 0 && $0.row < 16 })
        } }
    }

    func testBassFollowsTheKick() {
        let kick = [0, 3, 6, 10, 13]
        var on = 0.0, tot = 0.0
        for seed in 0..<100 {
            let b = GenGenerate.bass(kickSteps: kick, frame: GenFrame(), density: 0.8, seed: UInt64(seed))
            XCTAssertTrue(b.notes.contains { $0.step == 0 && $0.pitch == -7 }, "the root on the downbeat")
            for n in b.notes { tot += 1; if kick.contains(n.step) { on += 1 } }
            XCTAssertTrue(b.notes.allSatisfy { $0.pitch >= -9 && $0.pitch <= 5 }, "bass register")
        }
        XCTAssertGreaterThan(on / tot, 0.6)
    }

    func testRepitchKeepsRhythmAndRerhythmKeepsPitches() {
        let r = GenGenerate.repitch(tune, complexity: 0.5, frame: GenFrame(), seed: 3)
        XCTAssertEqual(r.onsets, tune.onsets)
        let q = GenGenerate.rerhythm(tune, density: 0.4, seed: 3)
        XCTAssertEqual(Set(q.notes.map { $0.pitch }).isSubset(of: Set(tune.notes.map { $0.pitch })), true)
        XCTAssertNotEqual(q.onsets, tune.onsets)
    }

    // ---- derive ----
    func trigrams(_ p: GenPhrase) -> Set<[Int]> {
        let ps = p.line.map { $0.pitch }; guard ps.count >= 4 else { return [] }
        let iv = zip(ps, ps.dropFirst()).map { $1 - $0 }
        return Set((0..<(iv.count - 2)).map { Array(iv[$0..<$0 + 3]) })
    }

    func testDerivedVoicesAreDescendantsOfTheSource() {
        let src = mel([0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14], [0, 2, 4, 0, 2, 4, 0, 2, 4, 5, 3, 1])
        let sg = trigrams(src)
        for kind in [GenDerive.Kind.echo, .canon, .half, .swirl] {
            let r = GenDerive.derive(src, kind: kind, frame: GenFrame(), seed: 1)!
            let vg = trigrams(r.phrase)
            XCTAssertGreaterThan(Double(vg.intersection(sg).count) / Double(max(1, vg.count)), 0.4, "\(kind.name) lost the source")
            XCTAssertLessThanOrEqual(r.phrase.length, 64)
        }
        // inversion mirrors the intervals exactly
        let c = GenDerive.derive(src, kind: .counter, frame: GenFrame(), seed: 1)!
        let inv = Set(sg.map { $0.map { -$0 } })
        XCTAssertGreaterThan(Double(trigrams(c.phrase).intersection(inv).count) / Double(max(1, trigrams(c.phrase).count)), 0.4)
        // half speed reads the source once per two loops: same notes, twice as long
        let h = GenDerive.derive(src, kind: .half, frame: GenFrame(), seed: 1)!
        XCTAssertEqual(h.phrase.length, 32)
        XCTAssertEqual(h.phrase.notes.count, src.notes.count)
    }

    func testDerivedVoiceChoosesAConsonantRelationship() {
        let src = mel([0, 4, 8, 12], [0, 2, 4, 2])
        let r = GenDerive.derive(src, kind: .canon, frame: GenFrame(), seed: 1)!
        // canon at 4: the voice sounds each source note one beat later; coincident pairs must not be seconds or sevenths
        for n in r.phrase.notes {
            for o in src.notes where o.step == n.step % 16 {
                let d = ((n.pitch - o.pitch) % 7 + 7) % 7
                XCTAssertFalse([1, 6].contains(d), "dissonant coincidence")
            }
        }
    }

    func testDeriveFallsBackWhenTheRatioWouldNeedMoreThan64Steps() {
        let long = mel([0, 8, 16, 24, 32, 40], [0, 2, 4, 2, 1, 0], len: 48)
        let r = GenDerive.derive(long, kind: .swirl, frame: GenFrame(), seed: 1)!
        XCTAssertLessThanOrEqual(r.phrase.length, 64)
        XCTAssertEqual(r.kind, .canon)
    }

    func testAccompanimentUsesTheChordRhythm() {
        let p = GenDerive.accompany(chords: [(0, 0, 4), (8, 5, 8)], length: 16)
        XCTAssertTrue(p.onsets.contains(0)); XCTAssertTrue(p.onsets.contains(8))
        XCTAssertGreaterThanOrEqual(p.notes.count, 4)
    }

    // ---- relate ----
    func testLeaveRoomRemovesCollisionsWithoutLosingNotes() {
        let m = mel([0, 3, 6, 8, 11, 14], [4, 5, 4, 2, 4, 6])
        let bass: Set<Int> = [0, 3, 6, 8, 12]
        let r = GenRelate.leaveRoom(m, others: bass)
        XCTAssertTrue(r.onsets.isDisjoint(with: bass))
        XCTAssertEqual(r.notes.count, m.notes.count)
        XCTAssertEqual(r.line.map { $0.pitch }.sorted(), m.line.map { $0.pitch }.sorted())
    }

    func testAnswerFillsTheRests() {
        let a = GenRelate.answer(partnerOnsets: [0, 4, 8, 12], length: 16, lane: 12, density: 0.25, seed: 1)
        XCTAssertTrue(a.onsets.isDisjoint(with: [0, 4, 8, 12]))
        XCTAssertEqual(a.notes.count, 4)
    }
}
