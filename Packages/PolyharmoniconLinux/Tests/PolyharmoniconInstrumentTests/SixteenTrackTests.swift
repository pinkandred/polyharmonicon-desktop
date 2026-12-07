import XCTest
@testable import PolyharmoniconCore
@testable import PolyharmoniconInstrument

/// Sixteen tracks, eight at a time (PAGE 1 = tracks 1–8, PAGE 2 = tracks 9–16): the whole instrument below the panel sees all sixteen.
/// sequencing · mixer / mute / solo · engine routing · persistence and old eight-track projects · generative DERIVE across both pages ·
/// CHORD + FOLLOW with chord tracks and followers on either page · the track-page selector itself (view state, never music).
final class SixteenTrackTests: XCTestCase {
    var rig: GenRig { GenRig.shared }
    var app: AppState { rig.app }
    let n = AppState.trackCount

    override func setUp() { _ = GenRig.shared }

    func saved(slot: Int) throws -> [String: Any] {
        app.projectSlot = slot
        XCTAssertTrue(app.saveProject())
        let url = appDocumentsDirectory().appendingPathComponent("Projects/project_\(slot + 1).json")
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }
    func write(_ obj: [String: Any], slot: Int) throws {
        let url = appDocumentsDirectory().appendingPathComponent("Projects/project_\(slot + 1).json")
        try JSONSerialization.data(withJSONObject: obj).write(to: url)
    }

    // MARK: the audit: nothing is still eight wide

    func testTheInstrumentHasSixteenTracks() {
        XCTAssertEqual(AppState.trackCount, 16)
        XCTAssertEqual(AppState.tracksPerPage, 8)
        XCTAssertEqual(trackHex.count, 16, "colours exist for every track (page 2 repeats the eight accents)")
        XCTAssertEqual(Array(trackHex[0..<8]), Array(trackHex[8..<16]))
    }

    func testEveryPersistedPerTrackArrayIsSixteenWide() throws {
        rig.reset()
        let obj = try saved(slot: 2)
        XCTAssertEqual(obj["trackCount"] as? Int, 16)
        var checked = 0
        for (k, v) in obj {
            guard let a = v as? [Any] else { continue }
            XCTAssertNotEqual(a.count, 8, "\(k) is still eight wide")
            if a.count == 16 { checked += 1 }
        }
        XCTAssertGreaterThan(checked, 60, "the audit really looked at the per-track state")
        // the per-pattern copies of the grid are sixteen tracks wide too
        for k in ["patterns", "patternOcts", "patternVels", "patternNudges", "patternGates", "patternConds", "patternSemis"] {
            for slot in (obj[k] as? [Any] ?? []) { if let g = slot as? [Any] { XCTAssertEqual(g.count, 16, "\(k) holds sixteen tracks per pattern") } }
        }
        XCTAssertNil(obj["trackPage"], "the track page is view state: never saved")
    }

    func testEverySessionPerTrackArrayIsSixteenWide() {
        let widths: [(String, Int)] = [
            ("trackTypes", app.trackTypes.count), ("tracks", app.tracks.count), ("vol", app.vol.count), ("pan", app.pan.count), ("muted", app.muted.count),
            ("soloed", app.soloed.count), ("follow", app.follow.count), ("followMode", app.followMode.count), ("trackEngine", app.trackEngine.count),
            ("seqs", app.seqs.count), ("seqOct", app.seqOct.count), ("seqVel", app.seqVel.count), ("seqLength", app.seqLength.count), ("seqPage", app.seqPage.count),
            ("playCol", app.playCol.count), ("loopCount", app.loopCount.count), ("padOctave", app.padOctave.count), ("fxChains", app.fxChains.count),
            ("fxLFOs", app.fxLFOs.count), ("synthLFOs", app.synthLFOs.count), ("fmParams", app.fmParams.count), ("drumParams", app.drumParams.count),
            ("trackSampleIds", app.trackSampleIds.count), ("trackZones", app.trackZones.count), ("chordTrackProgression", app.chordTrackProgression.count),
            ("arpMode", app.arpMode.count), ("midiOutChannel", app.midiOutChannel.count), ("granSource", app.granSource.count), ("deriveLink", app.deriveLink.count),
            ("pitchLoop", app.pitchLoop.count), ("driftRun", app.driftRun.count), ("lastPlayed", app.lastPlayed.count), ("strumDest", app.strumDest.count),
            ("oscType", app.oscType.count), ("subVoice", app.subVoice.count), ("texAutoSteps", app.texAutoSteps.count), ("drumProb", app.drumProb.count),
            ("euclidHits", app.euclidHits.count), ("followPrevSrc", app.followPrevSrc.count), ("probTrig", app.probTrig.count), ("chromatic", app.chromatic.count),
        ]
        for (name, w) in widths { XCTAssertEqual(w, n, "\(name)") }
    }

    func testFreshTracksNineToSixteenAreSafeEmptyMelodicTracks() {
        let a = AppState()
        for t in 8..<n {
            XCTAssertEqual(a.trackTypes[t], "melodic"); XCTAssertEqual(a.trackEngine[t], 0)
            XCTAssertFalse(a.muted[t]); XCTAssertFalse(a.soloed[t]); XCTAssertFalse(a.follow[t])
            XCTAssertEqual(a.pan[t], 50); XCTAssertGreaterThan(a.vol[t], 0); XCTAssertEqual(a.seqLength[t], 64)
            XCTAssertFalse(a.trackHasNotes(t)); XCTAssertNil(a.chordTrackProgression[t]); XCTAssertNil(a.deriveLink[t])
            XCTAssertEqual(a.subVoice[t], 1, "a new track starts on today's voice")
        }
        XCTAssertGreaterThan(a.effGain(15), 0)
    }

    // MARK: the track page (view state)

    func testTrackPageAddressesTheEightVisibleSelectors() {
        rig.reset()
        app.setTrackPage(0)
        XCTAssertEqual((0..<8).map { app.trackForSelector($0) }, Array(0..<8))
        app.setTrackPage(1)
        XCTAssertEqual((0..<8).map { app.trackForSelector($0) }, Array(8..<16))
        // the selectors behave exactly as before — only their targets change
        app.trackRailDown(2); app.trackRailUp(2)
        XCTAssertEqual(app.track, 10)
        app.trackRailDown(7); app.trackRailUp(7)
        XCTAssertEqual(app.track, 15)
        // selecting a track on the other page flips the page
        app.track = 3
        XCTAssertEqual(app.trackPage, 0)
        app.track = 12
        XCTAssertEqual(app.trackPage, 1)
        app.toggleTrackPage(); XCTAssertEqual(app.trackPage, 0)
        app.toggleTrackPage(); XCTAssertEqual(app.trackPage, 1)
        app.setTrackPage(7); XCTAssertEqual(app.trackPage, 1, "pages wrap, they never run off the end")
        app.track = 0
    }

    func testChangingThePageChangesNothingMusical() throws {
        rig.reset(); rig.put(tune(), on: 1); rig.put(tune(), on: 9)
        app.track = 1
        let before = try saved(slot: 1)
        app.setTrackPage(1); app.setTrackPage(0); app.toggleTrackPage(); app.toggleTrackPage()
        app.projectSlot = 1
        XCTAssertEqual(app.track, 1)
        let after = try saved(slot: 1)
        XCTAssertEqual(NSDictionary(dictionary: before), NSDictionary(dictionary: after), "paging is a view: the project is byte-for-byte the same data")
    }

    func testMixEncodersAddressTheCurrentPage() {
        rig.reset()
        app.mode = .MIX; app.page = 0
        app.setTrackPage(1)
        app.applyMixEncoder(2, 40)                                              // encoder 3 on page 2 = track 11
        XCTAssertEqual(app.vol[10], 40); XCTAssertNotEqual(app.vol[2], 40)
        XCTAssertEqual(app.mixValue(2), 40)
        XCTAssertEqual(app.mixReadout(2).name, "T11 VOL")
        XCTAssertEqual(app.encoderParamId(2), "sound-10-volume")
        app.setTrackPage(0)
        XCTAssertEqual(app.encoderParamId(2), "sound-2-volume")
        app.mode = .none; app.vol[10] = 80
    }

    // MARK: sequencing, mute / solo, engine routing on tracks 9–16

    func testEveryTrackOfBothPagesSequences() {
        rig.reset()
        for t in 0..<n { rig.put(tune(), on: t) }
        rig.start(); rig.run(16 * 2)
        for t in 0..<n { XCTAssertEqual(Set(rig.steps(t, loop: 1, length: 16)), [0, 2, 4, 6, 8, 10, 12], "track \(t + 1) plays its pattern") }
        XCTAssertTrue(rig.fires.allSatisfy { (0..<n).contains($0.track) })
        rig.stop()
    }

    func testMuteAndSoloOnUpperTracks() {
        rig.reset()
        for t in [2, 9, 14] { rig.put(tune(), on: t) }
        app.toggleMuteMix(9)
        XCTAssertEqual(app.effGain(9), 0)
        rig.start(); rig.run(16)
        XCTAssertTrue(rig.fires(9).isEmpty, "a muted track 10 sequences nothing")
        XCTAssertFalse(rig.fires(14).isEmpty); XCTAssertFalse(rig.fires(2).isEmpty)
        rig.stop(); app.toggleMuteMix(9)
        XCTAssertGreaterThan(app.effGain(9), 0)
        // solo track 15: everything else is silent at the mixer, it alone is not
        app.toggleSolo(14)
        XCTAssertGreaterThan(app.effGain(14), 0)
        for t in 0..<n where t != 14 { XCTAssertEqual(app.effGain(t), 0, "track \(t + 1) under a solo on 15") }
        app.toggleSolo(14)
        XCTAssertGreaterThan(app.effGain(2), 0)
        // the mix-encoder mute / solo page works on page 2
        app.mode = .MIX; app.page = 2; app.setTrackPage(1)
        app.applyMixEncoder(3, 50)                                              // MUTE on track 12
        XCTAssertTrue(app.muted[11]); XCTAssertFalse(app.muted[3])
        app.applyMixEncoder(3, 0)
        XCTAssertFalse(app.muted[11])
        app.mode = .none; app.page = 0; app.setTrackPage(0)
    }

    func testEngineRoutingOnUpperTracks() {
        rig.reset()
        app.setTrackEngine(10, 4)                                               // FM on track 11
        rig.put(tune(), on: 10); rig.put(tune(), on: 12)                        // track 13 stays SUB
        rig.start(); rig.run(16)
        XCTAssertFalse(rig.engineEvents.filter { $0.track == 10 && $0.engine == "fm" }.isEmpty, "track 11 reaches the FM engine")
        XCTAssertTrue(rig.engineEvents.filter { $0.track == 12 }.isEmpty, "track 13 does not")
        XCTAssertFalse(rig.fires(12).isEmpty, "track 13 reaches the subtractive voice")
        XCTAssertTrue(rig.fires(10).isEmpty, "and track 11 does not, as it is on FM")
        rig.stop(); app.setTrackEngine(10, 0)
    }

    func testDrumTracksOnTheSecondPage() {
        rig.reset()
        rig.put(groove(), on: 11)                                               // a drum kit on track 12
        XCTAssertEqual(app.trackTypes[11], "drum")
        rig.start(); rig.run(16)
        let h = rig.fires(11)
        XCTAssertFalse(h.isEmpty)
        XCTAssertEqual(Set(h.compactMap { $0.lane }), [0, 1, 2])
        rig.stop()
    }

    // MARK: persistence

    func testSixteenTracksSaveAndLoadRoundTrip() throws {
        rig.reset()
        rig.put(tune(), on: 9); rig.put(bassLine(), on: 15); rig.put(groove(), on: 12)
        app.vol[9] = 33; app.pan[15] = 12; app.muted[13] = true; app.soloed[10] = false; app.follow[14] = true; app.followMode[14] = 2
        app.trackEngine[8] = 4; app.arpMode[11] = 3; app.padOctave[15] = 1; app.seqLength[15] = 24; app.midiOutChannel[9] = 5
        app.fxChains[15][1] = FXSlotConfig(type: "delay", mode: "tape2", params: ["MIX": 40])
        app.trackSampleIds[9][2] = UUID()
        let was9 = app.trackPhrase(9).fingerprint, was15 = app.trackPhrase(15).fingerprint, was12 = app.trackPhrase(12).fingerprint
        _ = try saved(slot: 6)
        rig.reset()
        app.vol[9] = 1; app.pan[15] = 99; app.muted[13] = false; app.follow[14] = false; app.followMode[14] = 0; app.trackEngine[8] = 0; app.arpMode[11] = 0
        app.padOctave[15] = 0; app.seqLength[15] = 16; app.midiOutChannel[9] = 0; app.fxChains[15][1] = FXSlotConfig(); app.trackSampleIds[9][2] = nil
        app.projectSlot = 6
        XCTAssertTrue(app.loadProject())
        XCTAssertEqual(app.vol[9], 33); XCTAssertEqual(app.pan[15], 12); XCTAssertTrue(app.muted[13]); XCTAssertTrue(app.follow[14]); XCTAssertEqual(app.followMode[14], 2)
        XCTAssertEqual(app.trackEngine[8], 4); XCTAssertEqual(app.arpMode[11], 3); XCTAssertEqual(app.padOctave[15], 1); XCTAssertEqual(app.seqLength[15], 24)
        XCTAssertEqual(app.midiOutChannel[9], 5); XCTAssertEqual(app.fxChains[15][1].type, "delay"); XCTAssertEqual(app.fxChains[15][1].mode, "tape2")
        XCTAssertNotNil(app.trackSampleIds[9][2])
        XCTAssertEqual(app.trackPhrase(9).fingerprint, was9); XCTAssertEqual(app.trackPhrase(15).fingerprint, was15); XCTAssertEqual(app.trackPhrase(12).fingerprint, was12)
        XCTAssertEqual(app.trackTypes[12], "drum")
        app.muted[13] = false; app.follow[14] = false
    }

    func testTheOtherPatternsKeepTheirUpperTracks() throws {
        rig.reset()
        rig.put(tune(), on: 11)
        app.selectPattern(3); rig.put(bassLine(), on: 13)
        app.selectPattern(0)
        _ = try saved(slot: 7)
        rig.reset(); app.patterns = Array(repeating: nil, count: 16)
        app.projectSlot = 7
        XCTAssertTrue(app.loadProject())
        XCTAssertTrue(app.trackHasNotes(11)); XCTAssertFalse(app.trackHasNotes(13))
        app.selectPattern(3)
        XCTAssertTrue(app.trackHasNotes(13)); XCTAssertFalse(app.trackHasNotes(11))
        app.selectPattern(0)
    }

    /// Strip a freshly saved project back to what the eight-track build wrote: every per-track array eight wide, no `trackCount`.
    func eightTrackFile(from obj: [String: Any]) -> [String: Any] {
        var o = obj
        o["trackCount"] = nil
        let slotKeys: Set<String> = ["patterns", "patternOcts", "patternVels", "patternNudges", "patternGates", "patternConds", "patternChords", "patternSemis"]
        for (k, v) in obj {
            guard let a = v as? [Any] else { continue }
            if slotKeys.contains(k) { o[k] = a.map { ($0 as? [Any]).map { Array($0.prefix(8)) } ?? $0 } }
            else if a.count == 16 { o[k] = Array(a.prefix(8)) }
        }
        return o
    }

    func testAnEightTrackProjectLoadsAsTracksOneToEightWithASafeTail() throws {
        rig.reset()
        rig.put(tune(), on: 1); rig.put(bassLine(), on: 2); rig.put(groove(), on: 4)
        app.vol[1] = 55; app.pan[2] = 70; app.muted[6] = true; app.trackEngine[0] = 4; app.subVoice[1] = 0; app.wtVoice[2] = 0
        app.selectPattern(2); rig.put(tune(), on: 5); app.selectPattern(0)
        app.deriveLink[0] = DeriveLink(src: 1, kind: 2, phase: 1, pattern: 0)
        app.pins[0 * 16 + 5] = [3]; app.pins[2 * 16 + 5] = [9]
        let obj = try saved(slot: 4)
        let old = eightTrackFile(from: obj)
        XCTAssertEqual((old["vol"] as? [Any])?.count, 8)
        let slotKeys: Set<String> = ["patterns", "patternOcts", "patternVels", "patternNudges", "patternGates", "patternConds", "patternChords", "patternSemis"]
        old.forEach { k, v in if let a = v as? [Any], !slotKeys.contains(k), k != "songChain", k != "sampleLibrary", k != "lockedScaleRows" { XCTAssertNotEqual(a.count, 16, "\(k) was not stripped") } }
        var legacyPins: [String: [Int]] = [:]
        for (k, v) in (obj["pins"] as? [String: [Int]] ?? [:]) { let key = Int(k)!; legacyPins[String((key / 16) * 8 + key % 16)] = v }
        var o = old; o["pins"] = legacyPins
        let want1 = app.trackPhrase(1).fingerprint, want2 = app.trackPhrase(2).fingerprint, want4 = app.trackPhrase(4).fingerprint
        rig.reset(); app.patterns = Array(repeating: nil, count: 16)
        try write(o, slot: 4)
        app.projectSlot = 4
        XCTAssertTrue(app.loadProject(), "an eight-track project loads")

        // every array is sixteen wide after the load
        XCTAssertEqual(app.vol.count, 16); XCTAssertEqual(app.seqs.count, 16); XCTAssertEqual(app.fxChains.count, 16); XCTAssertEqual(app.fmParams.count, 16)
        XCTAssertEqual(app.tracks.count, 16); XCTAssertEqual(app.drumParams.count, 16); XCTAssertEqual(app.trackSampleIds.count, 16)
        XCTAssertEqual(app.patterns.compactMap { $0 }.map { $0.count }, app.patterns.compactMap { $0 }.map { _ in 16 })
        // tracks 1–8 are exactly what was saved
        XCTAssertEqual(app.vol[1], 55); XCTAssertEqual(app.pan[2], 70); XCTAssertTrue(app.muted[6]); XCTAssertEqual(app.trackEngine[0], 4)
        XCTAssertEqual(app.trackPhrase(1).fingerprint, want1); XCTAssertEqual(app.trackPhrase(2).fingerprint, want2); XCTAssertEqual(app.trackPhrase(4).fingerprint, want4)
        XCTAssertEqual(app.trackTypes[4], "drum")
        XCTAssertEqual(app.deriveLink[0]?.src, 1)
        XCTAssertEqual(app.subVoice[1], 0, "an eight-track project keeps its saved voices")
        XCTAssertEqual(app.wtVoice[2], 0)
        // tracks 9–16 start as safe, empty, current-era tracks
        for t in 8..<16 {
            XCTAssertEqual(app.trackTypes[t], "melodic"); XCTAssertFalse(app.trackHasNotes(t)); XCTAssertFalse(app.muted[t])
            XCTAssertEqual(app.vol[t], AppState.defaultVol[t]); XCTAssertEqual(app.pan[t], 50)
            XCTAssertEqual(app.subVoice[t], 1, "a track the old project never had gets the new voice"); XCTAssertEqual(app.trackEngine[t], 0)
            XCTAssertNil(app.deriveLink[t]); XCTAssertEqual(app.fxChains[t].count, 6)
        }
        // other patterns of the old project open with all sixteen tracks and play
        app.selectPattern(2)
        XCTAssertEqual(app.seqs.count, 16); XCTAssertTrue(app.trackHasNotes(5)); XCTAssertFalse(app.trackHasNotes(12))
        app.selectPattern(0)
        // pins moved to the new key scheme with their track
        XCTAssertEqual(app.pins[0 * 16 + 5], [3]); XCTAssertEqual(app.pins[2 * 16 + 5], [9])
        // and the whole thing plays, on every track, without a crash
        rig.put(tune(), on: 13)
        rig.start(); rig.run(16 * 2)
        XCTAssertFalse(rig.fires(1).isEmpty); XCTAssertFalse(rig.fires(13).isEmpty)
        rig.stop()
    }

    func testAnEightTrackProjectWithoutNewerFieldsStillLoads() throws {
        // the oldest shape this build accepts: only the original per-track arrays, everything optional missing
        rig.reset(); rig.put(tune(), on: 0)
        var o = eightTrackFile(from: try saved(slot: 5))
        for k in ["subVoice", "wtVoice", "granVoice", "followMode", "trackEngine", "fmParams", "pan", "arpMode", "strumDest", "oscType", "chordStrum", "deriveLink", "driftTether"] { o[k] = nil }
        rig.reset()
        try write(o, slot: 5)
        app.projectSlot = 5
        XCTAssertTrue(app.loadProject())
        XCTAssertEqual(app.followMode.count, 16); XCTAssertEqual(app.fmParams.count, 16); XCTAssertEqual(app.trackEngine.count, 16); XCTAssertEqual(app.driftTether.count, 16)
        XCTAssertEqual(Array(app.subVoice.prefix(8)), Array(repeating: 0, count: 8), "tracks that existed load CLASSIC (invariant 7)")
        XCTAssertEqual(Array(app.subVoice.suffix(8)), Array(repeating: 1, count: 8), "tracks the old project never had are new")
        XCTAssertEqual(app.fmParams[0].voice, nil, "an old FM track stays CLASSIC")
        XCTAssertEqual(app.fmParams[12].voice, 100, "a new one starts on PRISM")
        rig.start(); rig.run(32); rig.stop()
    }

    // MARK: generative derivation across both pages

    func testDeriveFromPageOneLandsOnPageTwoWhenPageOneIsFull() {
        rig.reset(); rig.put(tune(), on: 1); app.track = 1
        for t in [0, 2, 3, 4, 5, 6, 7] { rig.put(tune(), on: t) }
        app.deriveVoice()
        XCTAssertEqual(app.track, 8, "the first free melodic track of all sixteen")
        XCTAssertEqual(app.deriveLink[8]?.src, 1)
        XCTAssertEqual(app.trackPage, 1)
        XCTAssertTrue(app.trackHasNotes(8))
        // the source (page 1) keeps driving it
        app.writePhrase(1, GenPhrase(length: 16, isDrum: false, role: .melody, notes: zip([0, 4, 8], [0, 2, 4]).map { GenNote.melodic(step: $0, pitch: $1) })); app.touchAuthored(1)
        let fresh = app.deriveResult(src: 1, kind: app.deriveLink[8]!.kind, phase: 0, dst: 8)!.0
        XCTAssertEqual(app.trackPhrase(8).notes.sorted { $0.step < $1.step }.map { $0.pitch }, fresh.notes.sorted { $0.step < $1.step }.map { $0.pitch })
        app.setDeriveOctave(-2, track: 8)
        XCTAssertEqual(app.deriveLink[8]?.octaveShift, -2)
    }

    func testDeriveFromPageTwoAndBackToPageOne() {
        rig.reset(); rig.put(tune(), on: 12); app.track = 12
        app.deriveVoice()
        XCTAssertEqual(app.track, 0, "a source on page 2 derives onto the first free track, which is on page 1")
        XCTAssertEqual(app.deriveLink[0]?.src, 12)
        XCTAssertEqual(app.trackPage, 0)
        // and a voice derived on page 2 from a page-2 source, then a descendant of that one
        rig.reset(); rig.put(tune(), on: 9); app.track = 9
        for t in 0..<8 { rig.put(tune(), on: t) }
        app.deriveVoice()
        XCTAssertEqual(app.track, 8)
        XCTAssertEqual(app.deriveLink[8]?.src, 9)
        app.deriveVoice(kind: 2)
        XCTAssertEqual(app.deriveLink[8]?.kind, 2)
    }

    func testDeriveSaysNoFreeTrackOnlyWhenAllSixteenAreTaken() {
        rig.reset()
        for t in 0..<16 { rig.put(tune(), on: t) }
        app.track = 1
        let depth = app.undoDepth
        app.deriveVoice()
        XCTAssertEqual(app.undoDepth, depth); XCTAssertEqual(app.track, 1)
        rig.reset(); rig.put(tune(), on: 1)
        for t in 0..<16 where t != 1 && t != 15 { rig.put(tune(), on: t) }
        app.track = 1
        app.deriveVoice()
        XCTAssertEqual(app.track, 15, "the last free track is the sixteenth")
    }

    func testDerivedVoicesSoundOnUpperTracks() {
        rig.reset(); rig.put(tune(), on: 1); app.track = 1
        for t in [0, 2, 3, 4, 5, 6, 7] { rig.put(tune(), on: t) }
        app.deriveVoice(); let dst = app.track
        XCTAssertEqual(dst, 8)
        rig.start(); rig.run(16 * 3)
        XCTAssertFalse(rig.fires(dst, from: 16).isEmpty, "the derived voice on track 9 plays")
        XCTAssertTrue(rig.fires(dst).allSatisfy { $0.track == dst })
        rig.stop()
    }

    // MARK: CHORD + FOLLOW with tracks 9–16

    func chordPCs(_ degree: Int) -> Set<Int> {
        let r = ChordRef(root: 0, scale: "Major", degree: degree, variation: nil, label: "")
        return Set(app.chordFreqsFor(r, octaveShift: 0).map { ((Int((69 + 12 * log2($0 / 440)).rounded()) % 12) + 12) % 12 })
    }

    func testAChordTrackOnPageTwoDrivesAFollowerOnPageTwo() {
        rig.reset(); app.scale = "Major"; app.root = 0
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody), on: 10, chord: [(0, 4, 16)])      // V on track 11
        rig.put(tune(), on: 13)
        app.follow[13] = true; app.followMode[13] = 0                                                  // SNAP on track 14
        rig.start(); rig.run(16 * 2)
        XCTAssertNotNil(app.chordSources[10], "the chord track 11 is a chord source")
        let pcs = Set(rig.fires(13, from: 1).compactMap { $0.pitch }.map { (($0 % 12) + 12) % 12 })
        XCTAssertFalse(pcs.isEmpty)
        XCTAssertTrue(pcs.isSubset(of: chordPCs(4)), "track 14 followed the V chord of track 11: \(pcs) ⊄ \(chordPCs(4))")
        rig.stop()
        XCTAssertNil(app.chordSources[10], "a transport stop ends a sequenced chord source on page 2")
        app.follow[13] = false
    }

    func testChordSourcesAcrossBothPagesAddUpAndDieTogetherWithTheirTracks() {
        rig.reset(); app.scale = "Major"; app.root = 0
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody), on: 3, chord: [(0, 0, 16)])       // I on track 4
        rig.put(GenPhrase(length: 16, isDrum: false, role: .melody), on: 15, chord: [(0, 4, 16)])      // V on track 16
        rig.start(); rig.run(2)
        XCTAssertEqual(Set(app.currentChordPCs), chordPCs(0).union(chordPCs(4)), "sources on both pages are heard together")
        app.toggleMuteMix(15)
        XCTAssertNil(app.chordSources[15], "muting the page-2 chord track removes its harmony")
        XCTAssertEqual(Set(app.currentChordPCs), chordPCs(0))
        app.toggleMuteMix(15)
        rig.stop()
        // a live pad is a different source from every track, including track 16
        app.registerChord(source: AppState.livePadSource, ref: ChordRef(root: 0, scale: "Major", degree: 3, variation: nil, label: ""), freqs: [349.23, 440, 523.25])
        XCTAssertNotNil(app.chordSources[AppState.livePadSource])
        app.registerChord(source: 15, ref: ChordRef(root: 0, scale: "Major", degree: 4, variation: nil, label: ""), freqs: [392, 493.88, 587.33])
        XCTAssertNil(app.chordSources[AppState.livePadSource], "a sequenced chord (track 16 too) replaces the live one")
        XCTAssertNotNil(app.chordSources[15])
        app.dropSequencedChordSources()
        app.registerChord(source: AppState.livePadSource, ref: nil, freqs: [349.23, 440, 523.25])
        app.dropSequencedChordSources()
        XCTAssertNotNil(app.chordSources[AppState.livePadSource], "a live pad survives STOP; tracks 9–16 do not take its place")
        app.chordSources = [:]; app.refreshActiveChord()
    }

    func testFollowStateOfUpperTracksIsIndependentAndPersists() throws {
        rig.reset()
        app.toggleFollow(9); XCTAssertTrue(app.follow[9]); XCTAssertEqual(app.followMode[9], 0)
        app.toggleFollow(9); XCTAssertEqual(app.followMode[9], 2)
        app.toggleFollow(9); XCTAssertEqual(app.followMode[9], 1)
        XCTAssertFalse(app.follow[1] || app.follow[8])
        _ = try saved(slot: 3)
        rig.reset()
        app.projectSlot = 3
        XCTAssertTrue(app.loadProject())
        XCTAssertTrue(app.follow[9]); XCTAssertEqual(app.followMode[9], 1)
        app.follow[9] = false; app.followMode[9] = 0
    }
}
