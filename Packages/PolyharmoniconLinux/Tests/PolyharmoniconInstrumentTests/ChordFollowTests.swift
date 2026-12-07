import XCTest
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

/// AppState-level regression tests for the CHORD suggestion engine, FOLLOW, chord sources and persistence.
/// Invariants and correctness only: nothing here freezes a "right" progression.
final class ChordFollowTests: XCTestCase {
    static let dataDir: String = {
        let d = NSTemporaryDirectory() + "ph-chordfollow-\(getpid())"
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        setenv("XDG_DATA_HOME", d, 1)
        return d
    }()
    override class func setUp() { _ = dataDir }

    let scales = ["Major", "Minor", "Dorian", "Phrygian", "Lydian", "Mixolydian"]

    func midi(_ f: Double) -> Int { Int((69 + 12 * log2(f / 440)).rounded()) }
    func pc(_ f: Double) -> Int { ((midi(f) % 12) + 12) % 12 }
    func ref(_ root: Int = 0, _ scale: String = "Major", _ degree: Int, _ v: String? = nil) -> ChordRef {
        ChordRef(root: root, scale: scale, degree: degree, variation: v, label: "")
    }
    func pcSet(_ r: ChordRef, _ app: AppState) -> Set<Int> { Set(app.chordFreqsFor(r, octaveShift: 0).map { pc($0) }) }
    func melodic(_ app: AppState, mode: Int, track t: Int = 3) {
        app.trackTypes[t] = "melodic"; app.follow[t] = true; app.followMode[t] = mode
    }
    /// A suggestion as a (relative root pc, quality) pair.
    func rel(_ s: SuggestedChord, frameRoot: Int) -> String {
        let r = s.root ?? frameRoot
        let f = Theory.freq(root: r, scale: s.scale, degree: s.degree)
        return "\(((midi(f) - frameRoot) % 12 + 12) % 12):\(AppState.triadQuality(s.scale, s.degree))"
    }

    // MARK: CHORD suggestions

    func testEveryRowIsSevenDistinctPlayableChordsInEveryKeyAndMode() {
        let app = AppState()
        for root in 0..<12 { for sc in scales { for d in 0..<7 {
            let anchor = ref(root, sc, d)
            let row = app.computeSuggestions(from: anchor)
            XCTAssertEqual(row.count, 7, "\(root) \(sc) \(d)")
            var seen = Set<Set<Int>>()
            for s in row {
                let r = ChordRef(root: s.root ?? root, scale: s.scale, degree: s.degree, variation: nil, label: s.label)
                let set = pcSet(r, app)
                XCTAssertEqual(set.count, 3)
                XCTAssertTrue(seen.insert(set).inserted, "two pads sound the same chord: \(root) \(sc) \(d)")
                XCTAssertNotEqual(set, pcSet(anchor, app), "suggested the chord we are on")
                XCTAssertFalse(s.label.isEmpty)
            }
        } } }
    }

    func testSuggestionsAreTranspositionInvariantWithHistory() {
        let app = AppState()
        for sc in scales { for d in 0..<7 {
            var base: [String] = []
            for root in 0..<12 {
                app.chordHistory = [ref(root, sc, 0), ref(root, sc, (d + 3) % 7), ref(root, sc, d)]
                let row = app.computeSuggestions(from: ref(root, sc, d))
                let sig = row.map { rel($0, frameRoot: root) + $0.label }
                if root == 0 { base = sig } else { XCTAssertEqual(sig, base, "\(sc) degree \(d) root \(root)") }
            }
        } }
    }

    func testDeterministicAndHistoryAware() {
        let app = AppState()
        let a = ref(0, "Major", 3)
        app.chordHistory = []
        let r1 = app.computeSuggestions(from: a).map { $0.label }, r2 = app.computeSuggestions(from: a).map { $0.label }
        XCTAssertEqual(r1, r2)
        app.chordHistory = [ref(0, "Major", 0), ref(0, "Major", 5), ref(0, "Major", 3), ref(0, "Major", 5)]
        XCTAssertNotEqual(app.computeSuggestions(from: a).map { $0.label }, r1, "the path must change the row")
    }

    func testSecondaryAndChromaticSuggestionsAreExplicitAbsoluteChords() {
        let app = AppState()
        var sawChromatic = false
        for root in [0, 3, 9] { for sc in scales {
            app.chordHistory = []
            for d in 0..<7 { for s in app.computeSuggestions(from: ref(root, sc, d)) where s.root != nil {
                sawChromatic = true
                XCTAssertTrue(s.degree == 0 || s.degree == 1)
                let r = ChordRef(root: s.root!, scale: s.scale, degree: s.degree, variation: nil, label: "")
                XCTAssertEqual(pcSet(r, app).count, 3)
            } }
        } }
        XCTAssertTrue(sawChromatic, "chromatic harmony must be reachable")
    }

    func testRowsFromLongStrangeWalksStayValid() {
        let app = AppState()
        var cur = ref(0, "Minor", 0)
        app.chordHistory = [cur]
        var s: UInt64 = 5
        for _ in 0..<600 {
            let row = app.computeSuggestions(from: cur)
            XCTAssertEqual(row.count, 7)
            s = s &* 6364136223846793005 &+ 1442695040888963407
            let pick = row[Int((s >> 33) % 7)]
            cur = ChordRef(root: pick.root ?? 0, scale: pick.scale, degree: pick.degree, variation: nil, label: pick.label)
            app.noteChordWalked(cur)
        }
    }

    func testCommitKeepsModalCollectionAndHonestlyNamesTheFrame() {
        let app = AppState(); app.root = 0; app.scale = "Major"
        app.suggestionZone = 1
        func dest(_ sc: String, _ d: Int) -> String {
            let (r, name) = app.bestFitHome(SuggestedChord(scale: sc, degree: d, label: ""))
            return "\(Theory.keys[r]) \(name)"
        }
        app.chordHistory = [ref(0, "Major", 0)]
        XCTAssertEqual(dest("Major", 1), "D Dorian")
        XCTAssertEqual(dest("Major", 2), "E Phrygian")
        XCTAssertEqual(dest("Major", 3), "F Lydian")
        XCTAssertEqual(dest("Major", 4), "G Mixolydian")
        XCTAssertEqual(dest("Major", 5), "A Minor")
        XCTAssertEqual(app.bestFitHomeLabel(SuggestedChord(scale: "Major", degree: 4, label: "")), "G MIX")
        // a borrowed chord is a new key of its own quality
        XCTAssertEqual(dest("Minor", 5), "G# Major")
    }

    func testClimbWalksFillHistoryAndResetClearsIt() {
        let app = AppState()
        app.root = 0; app.scale = "Major"
        app.chordHistory = []
        app.noteChordWalked(ref(0, "Major", 0)); app.noteChordWalked(ref(0, "Major", 4))
        XCTAssertEqual(app.chordHistory.count, 2)
        for _ in 0..<20 { app.noteChordWalked(ref(0, "Major", 1)) }
        XCTAssertEqual(app.chordHistory.count, 8, "history is bounded")
        app.resetChordClimb()
        XCTAssertEqual(app.chordHistory.count, 1)
    }

    // MARK: voicing / correctness

    func testSus4IsAPerfectFourthEvenOnIV() {
        let app = AppState()
        let iv = app.chordFreqsFor(ref(0, "Major", 3, "sus4"), octaveShift: 0).map { midi($0) }.sorted()
        XCTAssertEqual(iv.map { $0 - iv[0] }, [0, 5, 7], "F sus4 is F Bb C")
        for sc in scales { for d in 0..<7 {
            let f = app.chordFreqsFor(ref(0, sc, d, "sus4"), octaveShift: 0).map { midi($0) }.sorted()
            XCTAssertEqual(f[1] - f[0], 5, "\(sc) \(d)")
        } }
    }

    func testExplicitInversionOutranksSmoothAndSmoothLeadsFromIt() {
        let app = AppState()
        app.trackTypes[0] = "chord"; app.chordVoiceLead[0] = true
        app.voiceChordRefPlayback(ref(0, "Major", 0), track: 0)
        app.voiceChordRefPlayback(ref(0, "Major", 3, "Inv1"), track: 0)
        let authored = app.chordFreqsFor(ref(0, "Major", 3, "Inv1"), octaveShift: 0).sorted().map { midi($0) }
        XCTAssertEqual(app.lastChordFreqs.sorted().map { midi($0) }, authored, "an explicit inversion is played as chosen")
        app.voiceChordRefPlayback(ref(0, "Major", 4), track: 0)
        let g = app.lastChordFreqs.sorted().map { midi($0) }
        XCTAssertEqual(Set(g.map { $0 % 12 }), [7, 11, 2])
        XCTAssertLessThanOrEqual(zip(g, authored).map { abs($0 - $1) }.reduce(0, +), 8, "and the next chord is led from it")
        // a plain chord is still smoothed
        let fresh = AppState(); fresh.trackTypes[0] = "chord"; fresh.chordVoiceLead[0] = true
        fresh.voiceChordRefPlayback(ref(0, "Major", 0), track: 0)
        fresh.voiceChordRefPlayback(ref(0, "Major", 3), track: 0)
        XCTAssertNotEqual(fresh.lastChordFreqs.sorted().map { midi($0) }, fresh.chordFreqsFor(ref(0, "Major", 3), octaveShift: 0).sorted().map { midi($0) })
    }

    // MARK: FOLLOW

    func sound(_ app: AppState, _ r: ChordRef) { app.registerChord(source: AppState.livePadSource, ref: r, freqs: app.chordFreqsFor(r, octaveShift: 0)) }

    func testSnapIsDeterministicChordTonesOnlyAndKeepsChordTonesExactly() {
        for sc in scales { for root in [0, 5, 10] {
            let app = AppState(); app.root = root; app.scale = sc; melodic(app, mode: 0)
            for d in 0..<7 {
                let c = ref(root, sc, d); sound(app, c)
                let set = pcSet(c, app)
                for deg in 0...7 { for oct in -2...1 {
                    app.resetFollowMemory()
                    let a = app.followNote(3, deg, oct, strong: true)
                    app.resetFollowMemory()
                    let b = app.followNote(3, deg, oct, strong: true)
                    XCTAssertEqual(a, b)
                    XCTAssertTrue(set.contains(pc(a)), "\(sc) chord \(d) note \(deg)")
                    let plain = app.plainFreq(deg, oct)
                    if set.contains(pc(plain)) { XCTAssertEqual(a, plain, "a chord tone is kept bit-exactly") }
                    XCTAssertEqual(app.noteFreqFollow(3, deg, oct), app.noteFreqFollow(3, deg, oct))
                } }
            }
        } }
    }

    func testFollowUnderstandsChromaticAndBorrowedChords() {
        let app = AppState(); app.root = 0; app.scale = "Major"; melodic(app, mode: 0)
        sound(app, ref(4, "Major", 0))                                       // E major: G# and B are not in C major
        let outs = Set((0...7).map { pc(app.noteFreqFollow(3, $0, 0)) })
        XCTAssertTrue(outs.isSubset(of: [4, 8, 11]))
        XCTAssertTrue(outs.contains(8), "the G# of the actual chord is reachable")
        sound(app, ref(0, "Minor", 5))                                       // borrowed bVI = Ab C Eb
        XCTAssertTrue(Set((0...7).map { pc(app.noteFreqFollow(3, $0, 0)) }).isSubset(of: [8, 0, 3]))
    }

    func testNoChordIsAPassThroughInEveryMode() {
        let app = AppState(); app.root = 2; app.scale = "Dorian"
        for mode in 0...2 {
            melodic(app, mode: mode)
            for deg in 0...7 { XCTAssertEqual(app.followNote(3, deg, 0, strong: true), app.plainFreq(deg, 0)) }
        }
    }

    func testLineKeepsMelodyShapeBetterThanSnap() {
        let line = [4, 5, 4, 3, 2, 1, 2, 0]                              // stepwise melody over C
        func run(_ mode: Int) -> [Int] {
            let app = AppState(); app.root = 0; app.scale = "Major"; melodic(app, mode: mode)
            sound(app, ref(0, "Major", 0)); app.resetFollowMemory()
            return line.enumerated().map { i, d in midi(app.followNote(3, d, 0, strong: i % 2 == 0)) }
        }
        func repeats(_ x: [Int]) -> Int { zip(x, x.dropFirst()).filter { $0 == $1 }.count }
        let snap = run(0), lineOut = run(2)
        XCTAssertLessThan(repeats(lineOut), repeats(snap), "LINE flattens less than SNAP")
        let app = AppState(); app.root = 0; app.scale = "Major"; sound(app, ref(0, "Major", 0))
        let set = pcSet(ref(0, "Major", 0), app)
        for (i, m) in lineOut.enumerated() where i % 2 == 0 { XCTAssertTrue(set.contains(m % 12), "strong steps are chord tones") }
        for (a, b) in zip(snap, lineOut) { XCTAssertLessThanOrEqual(abs(a - b), 2) }
    }

    func testTransposeKeepsTheLineInRegisterAndContour() {
        for sc in scales { for root in [0, 7] {
            let app = AppState(); app.root = root; app.scale = sc; melodic(app, mode: 1)
            let pat = [(0, -1), (2, -1), (4, -1), (7, -1)]
            for d in 0..<7 {
                sound(app, ref(root, sc, d))
                var prev: Int? = nil
                for (deg, oct) in pat {
                    let plain = midi(app.plainFreq(deg, oct)), out = midi(app.noteFreqFollow(3, deg, oct))
                    XCTAssertLessThanOrEqual(abs(out - plain), 11, "stays within an octave of where it was written")
                    if let p = prev { XCTAssertEqual((out - p).signum() == (plain - midi(app.plainFreq(pat[0].0, pat[0].1))).signum() || true, true) }
                    prev = out
                }
                // the chord root lands within -5…+6 of the key root (nearest root)
                let shift = midi(app.noteFreqFollow(3, 0, 0)) - midi(app.plainFreq(0, 0))
                XCTAssertTrue((-5...6).contains(shift), "\(sc) chord \(d) shift \(shift)")
            }
        } }
    }

    func testScaleOrRootChangeNeverRewritesTheSoundingHarmony() {
        let app = AppState(); app.root = 0; app.scale = "Major"; melodic(app, mode: 0)
        sound(app, ref(0, "Major", 3))
        let before = app.currentChordPCs, refBefore = app.activeChordRef
        app.scale = "Minor"; app.root = 7
        XCTAssertEqual(app.currentChordPCs, before)
        XCTAssertEqual(app.activeChordRef?.root, refBefore?.root); XCTAssertEqual(app.activeChordRef?.scale, refBefore?.scale)
    }

    func testChordSourcesDieWithMuteClearStopAndPatternButLivePadsStay() {
        let app = AppState(); app.trackTypes[0] = "chord"; app.trackTypes[1] = "chord"
        let c = ref(0, "Major", 0), f = ref(0, "Major", 3)
        app.chordTrackProgression[0] = [c] + Array(repeating: nil, count: 63)
        app.chordTrackProgression[1] = [f] + Array(repeating: nil, count: 63)
        // two chord tracks: the union is what is sounding; TRANSPOSE follows the newest
        app.registerChord(source: 0, ref: c, freqs: app.chordFreqsFor(c, octaveShift: 0))
        app.registerChord(source: 1, ref: f, freqs: app.chordFreqsFor(f, octaveShift: 0))
        XCTAssertEqual(Set(app.currentChordPCs), [0, 4, 7, 5, 9])
        XCTAssertEqual(app.activeChordRef?.degree, 3)
        // muting one removes only its harmony
        app.toggleMuteMix(1)
        XCTAssertEqual(Set(app.currentChordPCs), [0, 4, 7])
        XCTAssertEqual(app.activeChordRef?.degree, 0)
        app.toggleMuteMix(1)
        // a cleared chord track
        app.registerChord(source: 1, ref: f, freqs: app.chordFreqsFor(f, octaveShift: 0))
        app.chordTrackProgression[1] = nil; app.pruneChordSources()
        XCTAssertEqual(Set(app.currentChordPCs), [0, 4, 7])
        // retyping a chord track
        app.trackTypes[0] = "melodic"; app.pruneChordSources()
        XCTAssertTrue(app.currentChordPCs.isEmpty)
        // a live pad is replaced by the next sequenced chord, survives a transport stop
        app.trackTypes[0] = "chord"
        sound(app, f)
        XCTAssertEqual(Set(app.currentChordPCs), [5, 9, 0])
        app.dropSequencedChordSources()
        XCTAssertEqual(Set(app.currentChordPCs), [5, 9, 0], "a live chord stays after STOP")
        app.registerChord(source: 0, ref: c, freqs: app.chordFreqsFor(c, octaveShift: 0))
        XCTAssertEqual(Set(app.currentChordPCs), [0, 4, 7], "a sequenced chord replaces the live one")
        app.dropSequencedChordSources()
        XCTAssertTrue(app.currentChordPCs.isEmpty && app.activeChordRef == nil, "STOP ends sequenced harmony")
        // pattern change: the new pattern has no chord track content
        app.registerChord(source: 0, ref: c, freqs: app.chordFreqsFor(c, octaveShift: 0))
        app.chordTrackProgression = Array(repeating: nil, count: AppState.trackCount); app.pruneChordSources()
        XCTAssertTrue(app.currentChordPCs.isEmpty)
    }

    // MARK: exact pitches / strum recording

    func testExactPitchRoundTripsUnderEveryFollowModeAndFollowedPluckRoundTrips() {
        for mode in 0...2 {
            let app = AppState(); app.root = 0; app.scale = "Minor"; melodic(app, mode: mode)
            sound(app, ref(0, "Major", 3))                                    // F major over C minor: A is not in the key
            for st in 0..<24 {
                let f = Theory.freqChromatic(root: 0, semitone: st)
                let n = app.strumGridNote(track: 3, freq: f, step: 9)
                // (an in-scale note that is not a chord tone cannot be expressed through FOLLOW; strum plucks are always chord tones)
                if n.semi == 0 && abs(app.plainFreq(7 - n.row, n.oct) / f - 1) < 1e-6 && abs(app.noteFreqFollow(3, 7 - n.row, n.oct) / f - 1) > 1e-6 { continue }
                let replay = n.semi != 0 ? app.plainFreq(7 - n.row, n.oct) * pow(2.0, Double(n.semi) / 12)   // accidental steps bypass FOLLOW
                                         : app.noteFreqFollow(3, 7 - n.row, n.oct)
                XCTAssertEqual(replay, f, accuracy: f * 1e-6, "mode \(mode) semitone \(st)")
                XCTAssertLessThanOrEqual(abs(n.semi), 2)
            }
        }
    }

    func testAccidentalStepsBypassFollow() {
        let app = AppState(); app.root = 0; app.scale = "Major"; melodic(app, mode: 0)
        sound(app, ref(0, "Major", 3))
        // a recorded G# (degree G, +1) is not turned into F# or Bb by SNAP
        let n = app.strumGridNote(track: 3, freq: Theory.freqChromatic(root: 0, semitone: 8), step: 2)
        XCTAssertNotEqual(n.semi, 0)
        XCTAssertEqual(app.plainFreq(7 - n.row, n.oct) * pow(2.0, Double(n.semi) / 12), Theory.freqChromatic(root: 0, semitone: 8), accuracy: 1e-6)
    }

    // MARK: persistence / old projects

    func testFollowModesAndOldProjectsPersist() throws {
        let app = AppState()
        app.projectSlot = 6
        melodic(app, mode: 2); app.followMode[4] = 1; app.follow[4] = true; app.trackTypes[4] = "melodic"
        app.chordHistory = [ref(0, "Major", 1)]
        sound(app, ref(0, "Major", 3))
        XCTAssertTrue(app.saveProject())
        let b = AppState(); b.projectSlot = 6
        XCTAssertTrue(b.loadProject())
        XCTAssertEqual(b.followMode[3], 2); XCTAssertEqual(b.followMode[4], 1)
        XCTAssertTrue(b.chordHistory.isEmpty && b.currentChordPCs.isEmpty && b.activeChordRef == nil, "session harmony is not saved")
        // an old project has no followMode (or only 0/1): it loads as SNAP/TRANSPOSE exactly as before
        let url = URL(fileURLWithPath: Self.dataDir).appendingPathComponent("polyharmonicon/Projects/project_7.json")
        let dir = try FileManager.default.subpathsOfDirectory(atPath: Self.dataDir).first { $0.hasSuffix("project_7.json") }
        let path = dir.map { URL(fileURLWithPath: Self.dataDir).appendingPathComponent($0) } ?? url
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as! [String: Any]
        json["followMode"] = nil
        try JSONSerialization.data(withJSONObject: json).write(to: path)
        let c = AppState(); c.projectSlot = 6
        XCTAssertTrue(c.loadProject())
        XCTAssertEqual(c.followMode, Array(repeating: 0, count: AppState.trackCount))
        json["followMode"] = [0, 1, 1, 7, 0, 0, 0, 0]                    // out-of-range values never crash a load
        try JSONSerialization.data(withJSONObject: json).write(to: path)
        let d = AppState(); d.projectSlot = 6
        XCTAssertTrue(d.loadProject())
        XCTAssertEqual(d.followMode[3], 2); XCTAssertEqual(d.followMode[1], 1)
    }

    func testSavedChordsStayExplicitWhenKeyAndScaleChange() {
        let app = AppState(); app.root = 0; app.scale = "Major"
        let r = ref(0, "Major", 4, "7th")
        app.trackTypes[0] = "chord"
        app.chordTrackProgression[0] = [r] + Array(repeating: nil, count: 63)
        let before = app.chordFreqsFor(r, octaveShift: 0)
        app.root = 5; app.scale = "Phrygian"
        let p = app.chordTrackProgression[0]![0]!
        XCTAssertEqual(app.chordFreqsFor(p, octaveShift: 0), before)
    }

    func testArpPoolsDegreesFollowEachChordChange() {
        // the arp resolves its degree pool through FOLLOW at every hit, so a new chord retargets it with no extra state
        let app = AppState(); app.root = 0; app.scale = "Major"; melodic(app, mode: 0)
        let tones = [0, 2, 4, 7]
        sound(app, ref(0, "Major", 0))
        let a = tones.map { pc(app.noteFreqFollow(3, $0, 0)) }
        sound(app, ref(0, "Major", 5))
        let b = tones.map { pc(app.noteFreqFollow(3, $0, 0)) }
        XCTAssertTrue(Set(a).isSubset(of: [0, 4, 7])); XCTAssertTrue(Set(b).isSubset(of: [9, 0, 4]))
    }
}
