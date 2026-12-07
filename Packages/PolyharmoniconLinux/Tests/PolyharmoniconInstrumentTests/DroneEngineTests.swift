import XCTest
@testable import PolyharmoniconCore
@testable import PolyharmoniconInstrument

/// DRONE as an engine of the instrument: it sits in the engine list of every pitched track, its SOUND pages are DRONE · SHAPE · PLAY,
/// FOLLOW hands it the chord the instrument is sounding (and a climb row move as a rise), KEYS plays the track's own notes on the
/// sample clock, and its knobs are saved with the project while projects without them load the defaults (no old project can be on DRONE).
final class DroneEngineTests: XCTestCase {
    var rig: GenRig { GenRig.shared }
    var app: AppState { rig.app }
    override func setUp() { _ = GenRig.shared }

    private func onDrone(_ t: Int) { app.setTrackEngine(t, 6) }
    private func off(_ t: Int) { app.setTrackEngine(t, 0); app.droneParams[t] = DroneTrackParams() }

    func testDroneIsInTheEngineListOfPitchedTracks() {
        rig.reset()
        XCTAssertTrue(AppState.melodicEngineOrder.contains(6))
        XCTAssertEqual(AppState.engineLabel(6), "DRONE")
        onDrone(3)
        XCTAssertTrue(app.droneTrack(3))
        app.track = 3
        XCTAssertEqual(app.soundPageNames, ["DRONE", "SHAPE", "PLAY"])
        XCTAssertEqual(PanelModel.soundLabel(app, 6), "DRONE")
        app.setTrackType(5, "drum"); app.trackEngine[5] = 6
        XCTAssertFalse(app.droneTrack(5), "a drum track is never a drone")
        app.setTrackType(5, "melodic"); app.trackEngine[5] = 0
        off(3); app.track = 0
    }

    func testKnobsReadAndTurnOnEveryPage() {
        rig.reset()
        onDrone(2); app.track = 2; app.mode = .SOUND
        let want: [[String]] = [["SPREAD", "DETUNE", "DRIFT", "GLIDE", "SWIRL", "STRINGS", "BUZZ", "AIR"],
                                ["CUT", "RESO", "MODE", "DRIVE", "RISE", "AIR RATE", "ATTACK", "RELEASE"],
                                ["PLAY", "OCTAVE", "LEVEL", "LEAD", "WAVE", "LD GLIDE", "SNARL"]]
        for (pg, names) in want.enumerated() {
            app.page = pg
            for (i, n) in names.enumerated() {
                XCTAssertEqual(app.knobReadout(i).name, n)
                app.applyEncoder(i, 100)
                XCTAssertEqual(app.encoderDisplayValue(i), 100, accuracy: 0.001, "\(n) turns")
                app.resetEncoderToDefault(i)
                XCTAssertEqual(app.encoderDisplayValue(i), DroneTrackParams.defaults[pg * 8 + i], accuracy: 0.001, "\(n) resets")
            }
        }
        app.page = 0
        app.applyEncoder(1, 0);   XCTAssertEqual(app.knobReadout(1).value, "PURE")
        app.applyEncoder(1, 60);  XCTAssertEqual(app.knobReadout(1).value, "1/BEAT")
        app.applyEncoder(3, 0);   XCTAssertEqual(app.knobReadout(3).value, "OFF", "GLIDE 0 = chords change at once")
        app.page = 2
        app.applyEncoder(0, 100); XCTAssertEqual(app.knobReadout(0).value, "KEYS")
        app.applyEncoder(0, 0);   XCTAssertEqual(app.knobReadout(0).value, "FOLLOW")
        app.applyEncoder(3, 0);   XCTAssertEqual(app.knobReadout(3).value, "OFF")
        app.applyEncoder(4, 0);   XCTAssertEqual(app.knobReadout(4).value, "SINE")
        app.applyEncoder(4, 50);  XCTAssertEqual(app.knobReadout(4).value, "SAW")
        app.applyEncoder(4, 100); XCTAssertEqual(app.knobReadout(4).value, "SQUARE")
        app.applyEncoder(5, 0);   XCTAssertEqual(app.knobReadout(5).value, "OFF")
        app.applyEncoder(6, 0);   XCTAssertEqual(app.knobReadout(6).value, "CLEAN")
        app.mode = .none; app.page = 0
        off(2); app.track = 0
    }

    func testFollowHoldsTheSoundingChordAndKeysDoesNot() {
        rig.reset()
        onDrone(4)
        let c = [261.6255653005986, 329.6275569128699, 391.99543598174927]          // C E G
        app.registerChord(source: AppState.livePadSource, ref: ChordRef(root: 0, scale: "Major", degree: 0, variation: nil, label: "", hold: 1), freqs: c)
        XCTAssertEqual(app.droneLastChord[4].count, 3, "FOLLOW holds the chord")
        XCTAssertEqual(Double(app.droneLastChord[4][0]), 60, accuracy: 0.01)
        XCTAssertEqual(app.droneLastChord[4].root, 0)
        app.droneParams[4][17] = 70                                                    // OCTAVE +1
        app.pushDroneChords(force: true)
        XCTAssertEqual(Double(app.droneLastChord[4][0]), 72, accuracy: 0.01, "OCTAVE moves the held chord")
        app.droneParams[4][16] = 100; app.pushDroneChords(force: true)                // KEYS
        XCTAssertEqual(app.droneLastChord[4].count, 0, "KEYS ignores the instrument's chord")
        app.dropChordSource(AppState.livePadSource)
        off(4); app.pushDroneChords(force: true)
        XCTAssertEqual(app.droneLastChord[4].count, 0, "leaving DRONE releases it")
    }

    func testASequencedChordTrackDrivesAFollowDroneAndTheClimbRises() {
        rig.reset()
        onDrone(6)
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody), on: 0, chord: [(0, 0, 8), (8, 4, 8)])   // I then V
        rig.start(); rig.run(16)
        let ev = rig.engineEvents.filter { $0.track == 6 }.map { $0.engine }
        XCTAssertGreaterThanOrEqual(ev.filter { $0 == "droneChord" }.count, 2, "each chord change reaches the drone on the sample clock")
        app.chordAnchorRow = 1                                                          // climb one row
        rig.run(16)                                                                     // it rides with the next sequenced chord
        rig.stop()
        XCTAssertFalse(rig.engineEvents.filter { $0.track == 6 && $0.engine == "droneClimbUp" }.isEmpty, "climbing up asks for the endless rise")
        app.chordAnchorRow = 0; app.droneClimbPending = 0
        off(6)
    }

    func testKeysPlaysTheTracksNotesOnTheSampleClock() {
        rig.reset()
        onDrone(9); app.droneParams[9][16] = 100; app.pushDrone()
        rig.put(tune(), on: 9)
        rig.start(); rig.run(15); rig.stop()          // start() plays step 0: one loop exactly
        XCTAssertEqual(rig.engineEvents.filter { $0.track == 9 && $0.engine == "drone" }.count, tune().notes.count, "every note reaches the drone")
        XCTAssertTrue(rig.fires(9).isEmpty, "and none reaches the subtractive voice")
        off(9)
    }

    func testFollowPlaysTheTracksOwnNotesAsTheLead() {
        rig.reset()
        onDrone(9)
        rig.put(tune(), on: 9)
        rig.start(); rig.run(15); rig.stop()
        let ev = rig.engineEvents.filter { $0.track == 9 }.map { $0.engine }
        XCTAssertEqual(ev.filter { $0 == "droneLead" }.count, tune().notes.count, "every note plays the lead")
        XCTAssertTrue(ev.filter { $0 == "drone" }.isEmpty, "none becomes part of the held chord")
        XCTAssertTrue(rig.fires(9).isEmpty, "and none reaches the subtractive voice")
        off(9)
    }

    func testTheLeadStaysInTheSoundingChordsScale() {
        rig.reset()                                                                    // the project is C major
        onDrone(10)
        let d = [146.8323839587038, 184.9972113558172, 220.0]                          // D F# A, from D major
        app.registerChord(source: AppState.livePadSource, ref: ChordRef(root: 2, scale: "Major", degree: 0, variation: nil, label: "", hold: 1), freqs: d)
        rig.put(tune(), on: 10)                                                        // C D E G C ... (a C is not in D major)
        rig.start(); rig.run(15); rig.stop()
        let leads = rig.droneLeads.filter { $0.track == 10 }.map { $0.midi }
        XCTAssertEqual(leads.count, tune().notes.count)
        let dMajor: Set<Int> = [2, 4, 6, 7, 9, 11, 1]
        for m in leads { XCTAssertTrue(dMajor.contains(((Int(m.rounded()) % 12) + 12) % 12), "\(m) is in D major") }
        XCTAssertTrue(leads.contains { ((Int($0.rounded()) % 12) + 12) % 12 == 4 }, "notes already in the scale (E) are untouched")
        app.dropChordSource(AppState.livePadSource)
        rig.droneLeads.removeAll()
        rig.start(); rig.run(15); rig.stop()
        XCTAssertTrue(rig.droneLeads.filter { $0.track == 10 }.contains { ((Int($0.midi.rounded()) % 12) + 12) % 12 == 0 }, "with no chord the tune plays as written (its C)")
        off(10)
    }

    func testKeysPlaysNoLead() {
        rig.reset()
        onDrone(11); app.droneParams[11][16] = 100; app.pushDrone()
        rig.put(tune(), on: 11)
        rig.start(); rig.run(16); rig.stop()
        XCTAssertTrue(rig.droneLeads.filter { $0.track == 11 }.isEmpty, "in KEYS the notes are the chord")
        off(11)
    }

    func testDroneKnobsSaveAndOldProjectsLoadDefaults() throws {
        rig.reset()
        onDrone(12); app.droneParams[12][1] = 80; app.droneParams[12][5] = 90; app.droneParams[12][16] = 100
        app.projectSlot = 5
        XCTAssertTrue(app.saveProject())
        let url = appDocumentsDirectory().appendingPathComponent("Projects/project_6.json")
        var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        XCTAssertNotNil(obj["droneParams"])
        app.droneParams[12] = DroneTrackParams(); app.setTrackEngine(12, 0)
        XCTAssertTrue(app.loadProject())
        XCTAssertEqual(app.trackEngine[12], 6)
        XCTAssertEqual(app.droneParams[12][1], 80); XCTAssertEqual(app.droneParams[12][5], 90); XCTAssertTrue(app.droneParams[12].keys)
        obj["droneParams"] = nil                                                        // a project from before DRONE
        try JSONSerialization.data(withJSONObject: obj).write(to: url)
        XCTAssertTrue(app.loadProject())
        XCTAssertEqual(app.droneParams[12], DroneTrackParams(), "no saved knobs = defaults")
        off(12)
    }

    func testStopIsTheDronesOffSwitch() {
        rig.reset()
        onDrone(7)
        let c = [220.0, 261.6255653005986, 329.6275569128699]                             // A C E
        app.registerChord(source: AppState.livePadSource, ref: ChordRef(root: 0, scale: "Major", degree: 5, variation: nil, label: "", hold: 1), freqs: c)
        XCTAssertEqual(app.droneLastChord[7].count, 3)
        app.stop()
        XCTAssertEqual(app.droneLastChord[7].count, 0, "STOP releases a held live chord")
        app.registerChord(source: AppState.livePadSource, ref: ChordRef(root: 0, scale: "Major", degree: 5, variation: nil, label: "", hold: 1), freqs: c)
        XCTAssertEqual(app.droneLastChord[7].count, 3, "the next chord brings it back")
        app.dropChordSource(AppState.livePadSource)
        off(7)
    }

    func testRetypingADroneTrackToDrumsReleasesIt() {
        rig.reset()
        onDrone(8)
        app.registerChord(source: AppState.livePadSource, ref: nil, freqs: [261.6255653005986, 391.99543598174927])
        XCTAssertEqual(app.droneLastChord[8].count, 2)
        app.setTrackType(8, "drum")
        XCTAssertEqual(app.droneLastChord[8].count, 0, "a drum track never drones")
        app.setTrackType(8, "melodic")
        app.dropChordSource(AppState.livePadSource)
        off(8)
    }

    func testCorruptKnobValuesAreClampedOnLoad() throws {
        let bad = try JSONDecoder().decode(DroneTrackParams.self, from: Data("[500, -3, 50]".utf8))
        XCTAssertEqual(bad[0], 100); XCTAssertEqual(bad[1], 0); XCTAssertEqual(bad[2], 50)
        XCTAssertEqual(bad[18], DroneTrackParams.defaults[18], "missing values take the default")
        let before = try JSONDecoder().decode(DroneTrackParams.self, from: Data(("[" + (0..<19).map { _ in "50" }.joined(separator: ",") + "]").utf8))
        for k in 19...22 { XCTAssertEqual(before[k], DroneTrackParams.defaults[k], "a save from before the lead loads its defaults") }
        XCTAssertEqual(before.settings.snarl, 0, "and SNARL starts clean")
    }
}
