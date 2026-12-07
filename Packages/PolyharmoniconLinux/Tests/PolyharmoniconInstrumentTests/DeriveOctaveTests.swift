import XCTest
@testable import PolyharmoniconCore
@testable import PolyharmoniconInstrument

/// The derived voice's own OCTAVE (−3 … +3): it belongs to the derived relationship, not to the source pattern.
/// SWIRL / CANON / ECHO / COUNTER / HALF / MIRROR and the chord accompaniment all go through the same path.
final class DeriveOctaveTests: XCTestCase {
    var rig: GenRig { GenRig.shared }
    var app: AppState { rig.app }

    func pitches(_ t: Int) -> [Int] { app.trackPhrase(t).notes.sorted { $0.step < $1.step }.map { $0.pitch } }
    func steps(_ t: Int) -> [Int] { app.trackPhrase(t).notes.map { $0.step }.sorted() }

    /// Track 2 derived from track 1 with the given relationship (0 ECHO · 1 CANON · 2 COUNTER · 3 HALF · 4 SWIRL · 5 MIRROR).
    func derived(kind: Int, from src: Int = 1) -> Int {
        rig.reset(); rig.put(tune(), on: src); app.track = src
        app.deriveVoice(kind: kind)
        XCTAssertNotEqual(app.track, src)
        return app.track
    }

    func testEveryRelationshipShiftsOnlyTheDerivedVoiceByWholeOctaves() {
        for kind in 0..<GenDerive.Kind.allCases.count {
            let dst = derived(kind: kind)
            let source = app.trackPhrase(1).fingerprint
            let base = pitches(dst), baseSteps = steps(dst)
            XCTAssertFalse(base.isEmpty, "kind \(kind)")
            for o in AppState.deriveOctaveRange {
                app.setDeriveOctave(o, track: dst)
                XCTAssertEqual(pitches(dst), base.map { $0 + 7 * o }, "kind \(kind): OCTAVE \(o) is the same notes \(o) octaves up / down")
                XCTAssertEqual(steps(dst), baseSteps, "kind \(kind): the rhythm never moves")
                XCTAssertEqual(app.deriveLink[dst]?.octaveShift, o)
                XCTAssertEqual(app.trackPhrase(1).fingerprint, source, "kind \(kind): the source is never rewritten")
            }
        }
    }

    func testOctaveIsClampedToTheSevenSettings() {
        let dst = derived(kind: 4)
        let base = pitches(dst)
        app.setDeriveOctave(9, track: dst); XCTAssertEqual(app.deriveLink[dst]?.octaveShift, 3)
        XCTAssertEqual(pitches(dst), base.map { $0 + 21 })
        app.setDeriveOctave(-9, track: dst); XCTAssertEqual(app.deriveLink[dst]?.octaveShift, -3)
        XCTAssertEqual(pitches(dst), base.map { $0 - 21 })
    }

    func testTheShiftedVoiceIsWhatSounds() {
        let dst = derived(kind: 4)                                            // SWIRL
        let len = app.seqLength[dst]
        let at0 = app.trackPhrase(dst).line.map { $0.pitch }
        app.setDeriveOctave(-2, track: dst)
        rig.start(); rig.run(len * 3)
        let heard = rig.played(dst, loop: 1, length: len).line.map { $0.pitch }
        XCTAssertFalse(heard.isEmpty)
        XCTAssertEqual(heard, app.trackPhrase(dst).line.map { $0.pitch }, "what plays is what the derived track holds")
        XCTAssertEqual(heard, at0.map { $0 - 14 }, "and it is the OCTAVE 0 voice, two octaves down")
        let srcLen = app.seqLength[1]
        XCTAssertEqual(rig.played(1, loop: 1, length: srcLen).line.map { $0.pitch }, app.trackPhrase(1).line.map { $0.pitch }, "the source plays unchanged")
        rig.stop()
    }

    func testSourceEditsKeepUpdatingAnOctaveShiftedDescendant() {
        let dst = derived(kind: 4)
        app.setDeriveOctave(-2, track: dst)
        // the source is rewritten (authored edit): the derived voice follows, still two octaves down
        let newTune = GenPhrase(length: 16, isDrum: false, role: .melody,
                                notes: zip([0, 3, 6, 9, 12], [2, 4, 1, 3, 0]).map { GenNote.melodic(step: $0, pitch: $1) })
        app.writePhrase(1, newTune); app.touchAuthored(1)
        XCTAssertEqual(app.deriveLink[dst]?.octaveShift, -2, "the relationship keeps its register")
        guard let fresh = app.deriveResult(src: 1, kind: 4, phase: 0, dst: dst, octave: 0) else { return XCTFail("no derive result") }
        XCTAssertEqual(pitches(dst), fresh.0.notes.sorted { $0.step < $1.step }.map { $0.pitch - 14 },
                       "the new source, derived, two octaves down — nothing was shifted twice")
        // and again, after the octave is changed
        app.setDeriveOctave(1, track: dst)
        app.writePhrase(1, tune()); app.touchAuthored(1)
        guard let fresh2 = app.deriveResult(src: 1, kind: 4, phase: 0, dst: dst, octave: 0) else { return XCTFail("no derive result") }
        XCTAssertEqual(pitches(dst), fresh2.0.notes.sorted { $0.step < $1.step }.map { $0.pitch + 7 })
    }

    func testPressingDeriveAgainAndNudgingKeepTheRegister() {
        let dst = derived(kind: 0)
        app.setDeriveOctave(-3, track: dst)
        app.deriveVoice()                                                      // next relationship, from the derived voice
        XCTAssertEqual(app.deriveLink[dst]?.kind, 1)
        XCTAssertEqual(app.deriveLink[dst]?.octaveShift, -3)
        app.deriveNudge(1)
        XCTAssertEqual(app.deriveLink[dst]?.octaveShift, -3)
        guard let r = app.deriveResult(src: 1, kind: 1, phase: 1, dst: dst, octave: -3) else { return XCTFail("no derive result") }
        XCTAssertEqual(pitches(dst), r.0.notes.sorted { $0.step < $1.step }.map { $0.pitch })
    }

    func testEditingTheDerivedVoiceMakesItAuthoredAtTheRegisterThatWasHeard() {
        let dst = derived(kind: 4)
        app.setDeriveOctave(-2, track: dst)
        let heard = pitches(dst), heardSteps = steps(dst)
        // a hand edit: one new note on the derived track
        app.track = dst
        app.rollNoteSet(from: nil, step: 1, deg: 2, semi: 0, len: nil, nudge: nil, vel: nil)
        XCTAssertNil(app.deriveLink[dst], "an edited derived voice is authored: the relationship is broken")
        // what was heard stays exactly where it was heard (the register is part of the material now)
        let now = app.trackPhrase(dst).notes
        for (p, s) in zip(heard, heardSteps) { XCTAssertTrue(now.contains { $0.step == s && $0.pitch == p }, "step \(s) still sounds at pitch \(p)") }
        // ... and the source no longer drives it, and there is no OCTAVE left to set
        let frozen = app.trackPhrase(dst).fingerprint
        app.writePhrase(1, GenPhrase(length: 16, isDrum: false, role: .melody, notes: [GenNote.melodic(step: 0, pitch: 9)])); app.touchAuthored(1)
        XCTAssertEqual(app.trackPhrase(dst).fingerprint, frozen)
        app.setDeriveOctave(3, track: dst)
        XCTAssertEqual(app.trackPhrase(dst).fingerprint, frozen, "setting OCTAVE on an authored track changes nothing")
    }

    func testOctaveSurvivesSaveAndLoadAndKeepsFollowingAfterwards() {
        let dst = derived(kind: 4)
        app.setDeriveOctave(2, track: dst)
        let before = pitches(dst)
        app.projectSlot = 4
        XCTAssertTrue(app.saveProject())
        rig.reset()
        XCTAssertNil(app.deriveLink[dst])
        app.projectSlot = 4
        XCTAssertTrue(app.loadProject())
        XCTAssertEqual(app.deriveLink[dst]?.octave, 2)
        XCTAssertEqual(app.deriveLink[dst]?.src, 1)
        XCTAssertEqual(pitches(dst), before)
        // the loaded relationship still follows its source, at the saved register
        app.writePhrase(1, GenPhrase(length: 16, isDrum: false, role: .melody, notes: zip([0, 4, 8], [0, 3, 1]).map { GenNote.melodic(step: $0, pitch: $1) })); app.touchAuthored(1)
        guard let fresh = app.deriveResult(src: 1, kind: 4, phase: 0, dst: dst, octave: 2) else { return XCTFail("no derive result") }
        XCTAssertEqual(pitches(dst), fresh.0.notes.sorted { $0.step < $1.step }.map { $0.pitch })
    }

    func testProjectsSavedBeforeOctaveExistedLoadAtOctaveZero() throws {
        let dst = derived(kind: 4)
        let base = pitches(dst)
        app.projectSlot = 3
        XCTAssertTrue(app.saveProject())
        let url = appDocumentsDirectory().appendingPathComponent("Projects/project_4.json")
        var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        var links = obj["deriveLink"] as! [Any]
        var l = links[dst] as! [String: Any]
        XCTAssertNil(l["octave"], "a voice at OCTAVE 0 that was never moved writes nothing new")
        l["octave"] = nil; links[dst] = l; obj["deriveLink"] = links
        try JSONSerialization.data(withJSONObject: obj).write(to: url)
        rig.reset()
        app.projectSlot = 3
        XCTAssertTrue(app.loadProject())
        XCTAssertEqual(app.deriveLink[dst]?.octaveShift, 0)
        XCTAssertEqual(pitches(dst), base)
    }

    func testTheOctaveOfAnAccompanimentFromAChordTrackToo() {
        rig.reset()
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody), on: 3, chord: [(0, 0, 4), (6, 3, 4), (10, 4, 6)])
        app.track = 3
        app.deriveVoice()
        let dst = app.track
        let base = pitches(dst)
        XCTAssertFalse(base.isEmpty)
        app.setDeriveOctave(-1, track: dst)
        XCTAssertEqual(pitches(dst), base.map { $0 - 7 })
    }
}
