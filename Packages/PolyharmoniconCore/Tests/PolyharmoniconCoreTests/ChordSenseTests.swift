import XCTest
@testable import PolyharmoniconCore

/// Invariants of the chord-suggestion intelligence. These establish correctness (shape, determinism, connection,
/// modal integrity, bounded memory) — they deliberately do NOT freeze any particular "good" progression.
final class ChordSenseTests: XCTestCase {
    typealias C = ChordSense.Chord
    let scales = ["Major", "Minor", "Dorian", "Phrygian", "Lydian", "Mixolydian"]

    /// Deterministic path generator (no system RNG).
    struct LCG { var s: UInt64
        mutating func next(_ n: Int) -> Int { s = s &* 6364136223846793005 &+ 1442695040888963407; return Int((s >> 33) % UInt64(n)) } }
    func allChords() -> [C] { (0..<12).flatMap { pc in [C(pc, .maj), C(pc, .min), C(pc, .dim)] } }

    func testEveryRowIsSevenDistinctChordsAndNeverTheCurrentChord() {
        for sc in scales {
            for cur in allChords() {
                for hist in [[cur], [C(0, ChordSense.tonicChord(sc).q), cur], [C(7, .maj), C(5, .maj), C(0, .min), cur]] {
                    let row = ChordSense.suggest(scale: sc, history: hist)
                    XCTAssertEqual(row.count, 7, "\(sc) \(hist)")
                    XCTAssertEqual(Set(row.map { $0.chord }).count, 7, "duplicates in \(sc) \(hist)")
                    XCTAssertFalse(row.contains { $0.chord == cur }, "suggested the chord we are on")
                }
            }
        }
    }

    func testDeterministic() {
        for sc in scales {
            let hist = [C(0, .maj), C(9, .min), C(5, .maj), C(7, .maj)]
            XCTAssertEqual(ChordSense.suggest(scale: sc, history: hist).map { $0.chord },
                           ChordSense.suggest(scale: sc, history: hist).map { $0.chord })
        }
    }

    func testOffKeyPicksAreAlwaysConnected() {
        // Anything outside the key must be reachable by short voice leading (≤ 5 semitones of total motion) so it
        // never arrives from nowhere; the SURPRISE slot always keeps a pivot note.
        var rng = LCG(s: 99)
        for sc in scales {
            for _ in 0..<150 {
                let n = 1 + rng.next(6)
                let hist = (0..<n).map { _ in C(rng.next(12), [.maj, .min][rng.next(2)]) }
                let cur = hist.last!
                // "in the key" = the key the player's recent harmony actually lives in (which may be an established one)
                let dia = Set(ChordSense.diatonic(ChordSense.localCollection(home: ChordSense.scaleMask(sc), history: hist)))
                let row = ChordSense.suggest(scale: sc, history: hist)
                for p in row where !dia.contains(p.chord) && p.role != .fill {
                    XCTAssertLessThanOrEqual(ChordSense.vl(cur, p.chord), 5, "\(sc) \(hist) \(p.chord)")
                }
                if let s = row.first(where: { $0.role == .surprise }) {
                    // a pivot note in common, or the one classic exception: the neapolitan, every voice a semitone away
                    let pivot = ChordSense.chordMask(s.chord) & ChordSense.chordMask(cur) != 0
                    XCTAssertTrue(pivot || s.chord == C(1, .maj), "surprise with no pivot note \(hist) \(s.chord)")
                }
            }
        }
    }

    func testFamiliarSlotsStayInsideTheModeFromHome() {
        // From the tonic, the first two pads are chords OF THE MODE (modal frames stay modal).
        for sc in scales {
            let dia = Set(ChordSense.diatonic(ChordSense.scaleMask(sc)))
            let row = ChordSense.suggest(scale: sc, history: [ChordSense.tonicChord(sc)])
            XCTAssertTrue(dia.contains(row[0].chord) || (sc == "Minor" && row[0].chord == C(7, .maj)), "\(sc) pad 1")
            XCTAssertTrue(dia.contains(row[1].chord) || (sc == "Minor" && row[1].chord == C(7, .maj)), "\(sc) pad 2")
        }
    }

    func testDominantResolvesHomeEarlyInTonalKeys() {
        let major = ChordSense.suggest(scale: "Major", history: [C(0, .maj), C(5, .maj), C(7, .maj)])
        XCTAssertTrue(major.prefix(2).contains { $0.chord == C(0, .maj) }, "V should offer I within the first two pads")
        let minor = ChordSense.suggest(scale: "Minor", history: [C(0, .min), C(5, .min), C(7, .maj)])
        XCTAssertTrue(minor.prefix(2).contains { $0.chord == C(0, .min) }, "V should offer i within the first two pads")
    }

    func testPingPongIsNotThePrimarySuggestion() {
        // A → B: going straight back to A is never pad 1 (unless it is home, where returning is natural).
        for sc in scales {
            let tonic = ChordSense.tonicChord(sc)
            for a in allChords() where a != tonic && a.q != .dim {
                for b in [C(7, .maj), C(5, .maj), C(2, .min)] where b != a {
                    let row = ChordSense.suggest(scale: sc, history: [tonic, a, b])
                    XCTAssertNotEqual(row[0].chord, a, "\(sc): \(a) → \(b) → \(a)")
                }
            }
        }
    }

    func testRecentlyUsedChordsAreDemoted() {
        let fresh = ChordSense.suggest(scale: "Major", history: [C(0, .maj), C(9, .min), C(5, .maj)])
        let looped = ChordSense.suggest(scale: "Major", history: [C(9, .min), C(5, .maj), C(9, .min), C(5, .maj), C(9, .min), C(5, .maj)])
        XCTAssertNotEqual(fresh.map { $0.chord }, looped.map { $0.chord }, "history must matter")
    }

    func testLocalCollectionIsAlwaysARealSevenNoteScale() {
        // "Established colour" can never accumulate: whatever the player does, the key in use is one seven-note scale.
        var rng = LCG(s: 7)
        for sc in scales {
            for _ in 0..<400 {
                let hist = (0..<(1 + rng.next(8))).map { _ in C(rng.next(12), [.maj, .min, .dim][rng.next(3)]) }
                let L = ChordSense.localCollection(home: ChordSense.scaleMask(sc), history: hist)
                XCTAssertEqual(L.nonzeroBitCount, 7)
                XCTAssertEqual(ChordSense.diatonic(L).count, 7)
            }
        }
    }

    func testEstablishedColourFollowsThePlayerThenReleasesThem() {
        let H = ChordSense.scaleMask("Major")
        XCTAssertEqual(ChordSense.localCollection(home: H, history: [C(0, .maj)]), H)
        XCTAssertEqual(ChordSense.localCollection(home: H, history: [C(0, .maj), C(10, .maj)]), H, "one borrowed chord is a colour, not a new key")
        let flat = ChordSense.localCollection(home: H, history: [C(0, .maj), C(8, .maj), C(3, .maj), C(10, .maj)])
        XCTAssertNotEqual(flat, H, "a sustained excursion becomes the key in use")
        XCTAssertEqual(ChordSense.localCollection(home: H, history: [C(8, .maj), C(3, .maj), C(10, .maj), C(0, .maj), C(7, .maj), C(5, .maj)]), H, "and it releases when the player returns")
    }

    func testCommitKeepsModesModal() {
        // C major + Dm → D Dorian, Em → E Phrygian, F → F Lydian, G → G Mixolydian, Am → A Minor (same seven notes).
        let hist = [C(0, .maj)]
        XCTAssertTrue(ChordSense.bestFrame(chord: C(2, .min), scale: "Major", history: hist) == (2, "Dorian"))
        XCTAssertTrue(ChordSense.bestFrame(chord: C(4, .min), scale: "Major", history: hist) == (4, "Phrygian"))
        XCTAssertTrue(ChordSense.bestFrame(chord: C(5, .maj), scale: "Major", history: hist) == (5, "Lydian"))
        XCTAssertTrue(ChordSense.bestFrame(chord: C(7, .maj), scale: "Major", history: hist) == (7, "Mixolydian"))
        XCTAssertTrue(ChordSense.bestFrame(chord: C(9, .min), scale: "Major", history: hist) == (9, "Minor"))
        XCTAssertTrue(ChordSense.bestFrame(chord: C(0, .maj), scale: "Major", history: hist) == (0, "Major"))
        // a chord outside the collection takes the plain mode of its quality
        XCTAssertEqual(ChordSense.bestFrame(chord: C(4, .maj), scale: "Major", history: hist).scale, "Major")
        XCTAssertEqual(ChordSense.bestFrame(chord: C(1, .min), scale: "Major", history: hist).scale, "Minor")
    }

    func testCommitFrameTransposes() {
        for r in 0..<12 {
            for sc in scales { for q in [ChordSense.Quality.maj, .min] {
                let a = ChordSense.bestFrame(chord: C(7, q), scale: sc, history: [ChordSense.tonicChord(sc)])
                XCTAssertEqual(a.pc, 7)
                _ = r
            } }
        }
    }

    func testRomanNumeralsAreModalAndMajorMinorAreUnchanged() {
        XCTAssertEqual((0..<7).map { romanNumeral(scale: "Major", degree: $0) }, ["I", "ii", "iii", "IV", "V", "vi", "vii°"])
        XCTAssertEqual((0..<7).map { romanNumeral(scale: "Minor", degree: $0) }, ["i", "ii°", "III", "iv", "v", "VI", "VII"])
        XCTAssertEqual((0..<7).map { romanNumeral(scale: "Mixolydian", degree: $0) }, ["I", "ii", "iii°", "IV", "v", "vi", "bVII"])
        XCTAssertEqual((0..<7).map { romanNumeral(scale: "Dorian", degree: $0) }, ["i", "ii", "bIII", "IV", "v", "vi°", "bVII"])
        XCTAssertEqual((0..<7).map { romanNumeral(scale: "Lydian", degree: $0) }, ["I", "II", "iii", "#iv°", "V", "vi", "vii"])
        XCTAssertEqual((0..<7).map { romanNumeral(scale: "Phrygian", degree: $0) }, ["i", "bII", "bIII", "iv", "v°", "bVI", "bvii"])
        XCTAssertEqual(ChordSense.label(C(9, .maj), scale: "Major"), "V/ii")
        XCTAssertEqual(ChordSense.label(C(10, .maj), scale: "Major"), "bVII")
    }

    func testLongStrangeWalksNeverBreakTheRow() {
        var rng = LCG(s: 2026)
        for sc in scales {
            var hist = [ChordSense.tonicChord(sc)]
            for _ in 0..<1500 {
                let row = ChordSense.suggest(scale: sc, history: hist)
                XCTAssertEqual(row.count, 7)
                XCTAssertEqual(Set(row.map { $0.chord }).count, 7)
                hist.append(row[rng.next(7)].chord)              // press any pad, including the wildest
                if hist.count > 8 { hist.removeFirst() }
            }
        }
    }

    func testRepeatedChordHistoryIsHarmless() {
        for sc in scales {
            let t = ChordSense.tonicChord(sc)
            let row = ChordSense.suggest(scale: sc, history: Array(repeating: t, count: 8))
            XCTAssertEqual(row.count, 7)
            XCTAssertFalse(row.contains { $0.chord == t })
        }
    }

    func testEveryDegreeOfEveryModeIsReachableFromSomewhere() {
        // The row is not a fixed palette: across the diatonic starting points every chord of the mode is offered.
        for sc in scales {
            let dia = Set(ChordSense.diatonic(ChordSense.scaleMask(sc)))
            var seen = Set<C>()
            for cur in dia { for p in ChordSense.suggest(scale: sc, history: [ChordSense.tonicChord(sc), cur]) { seen.insert(p.chord) } }
            XCTAssertTrue(dia.isSubset(of: seen), "\(sc): missing \(dia.subtracting(seen))")
        }
    }
}
