import XCTest
@testable import PolyharmoniconCore

final class TheoryTests: XCTestCase {
    func testConcertPitches() {
        // root 9 (A), degree 0 → MIDI 57 = A3 = 220 Hz
        XCTAssertEqual(Theory.freq(root: 9, scale: "Major", degree: 0), 220.0, accuracy: 1e-9)
        // root 0 (C), degree 0 → MIDI 48 = C3
        XCTAssertEqual(Theory.freq(root: 0, scale: "Minor", degree: 0), 130.8127826503, accuracy: 1e-6)
    }

    func testOctaveWrapAndNegativeDegrees() {
        for scale in Theory.scales.keys {
            let n = Theory.scales[scale]!.count
            let base = Theory.freq(root: 3, scale: scale, degree: 2)
            XCTAssertEqual(Theory.freq(root: 3, scale: scale, degree: 2 + n), base * 2, accuracy: 1e-9)
            XCTAssertEqual(Theory.freq(root: 3, scale: scale, degree: 2 - n), base / 2, accuracy: 1e-9)
        }
    }

    func testUnknownScaleFallsBackToMinor() {
        XCTAssertEqual(Theory.freq(root: 2, scale: "Nope", degree: 4),
                       Theory.freq(root: 2, scale: "Minor", degree: 4))
    }

    func testChromaticAndOctaveShift() {
        XCTAssertEqual(Theory.freqChromatic(root: 0, semitone: 12), Theory.freqChromatic(root: 0, semitone: 0) * 2, accuracy: 1e-9)
        XCTAssertEqual(Theory.freq(root: 0, scale: "Major", degree: 0, octaveShift: 1),
                       Theory.freq(root: 0, scale: "Major", degree: 0) * 2, accuracy: 1e-9)
    }

    func testFreqFloatMatchesIntegerDegreesAndInterpolatesGeometrically() {
        let f0 = Theory.freq(root: 0, scale: "Dorian", degree: 3)
        let f1 = Theory.freq(root: 0, scale: "Dorian", degree: 4)
        XCTAssertEqual(Theory.freqFloat(root: 0, scale: "Dorian", degreeFloat: 3.0), f0, accuracy: 1e-9)
        XCTAssertEqual(Theory.freqFloat(root: 0, scale: "Dorian", degreeFloat: 3.5), (f0 * f1).squareRoot(), accuracy: 1e-9)
    }

    func testEveryScaleHasDisplayName() {
        for k in Theory.scales.keys { XCTAssertNotNil(Theory.scaleNames[k]) }
        XCTAssertEqual(Theory.keys.count, 12)
    }
}
