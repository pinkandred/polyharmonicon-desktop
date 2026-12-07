import XCTest
@testable import PolyharmoniconCore

final class FollowLineTests: XCTestCase {
    let cMajor = FollowLine.mask(pitchClasses: [0, 4, 7])
    let fMajor = FollowLine.mask(pitchClasses: [5, 9, 0])

    func testChordTonesAreUntouched() {
        for m in 40..<90 where cMajor & (1 << UInt16(m % 12)) != 0 {
            XCTAssertEqual(FollowLine.snap(m, mask: cMajor, prevSrc: nil, prevOut: nil), m)
            XCTAssertEqual(FollowLine.line(m, mask: cMajor, strong: false, prevSrc: nil, prevOut: nil), m)
        }
    }

    func testSnapIsAlwaysTheNearestChordToneAndDeterministic() {
        let masks = [cMajor, fMajor, FollowLine.mask(pitchClasses: [7, 11, 2, 5]), FollowLine.mask(pitchClasses: [4, 8, 11])]
        for mask in masks {
            for m in 36..<96 {
                let a = FollowLine.snap(m, mask: mask, prevSrc: m - 2, prevOut: m - 1)
                let b = FollowLine.snap(m, mask: mask, prevSrc: m - 2, prevOut: m - 1)
                XCTAssertEqual(a, b)
                XCTAssertTrue(FollowLine.has(mask, a))
                let nearest = (0...12).first { FollowLine.has(mask, m + $0) || FollowLine.has(mask, m - $0) }!
                XCTAssertEqual(abs(a - m), nearest, "not the nearest chord tone for \(m)")
            }
        }
    }

    func testTiesAreMusicalNotRandom() {
        // D (62) sits exactly between C and E of a C chord.
        XCTAssertEqual(FollowLine.snap(62, mask: cMajor, prevSrc: nil, prevOut: nil), 60, "no context: resolve down")
        XCTAssertEqual(FollowLine.snap(62, mask: cMajor, prevSrc: 60, prevOut: nil), 64, "the line was travelling up: continue up")
        XCTAssertEqual(FollowLine.snap(62, mask: cMajor, prevSrc: 64, prevOut: nil), 60, "travelling down: continue down")
        XCTAssertEqual(FollowLine.snap(62, mask: cMajor, prevSrc: 60, prevOut: 64), 60, "do not stutter on the note just played")
        XCTAssertEqual(FollowLine.snap(62, mask: cMajor, prevSrc: 64, prevOut: 60), 64)
    }

    func testLinePassesWeakStepwiseToneAndSnapsStrongOrClashing() {
        // over C major: D (62) after E (64): weak + stepwise + no rub with a chord tone → passes
        XCTAssertEqual(FollowLine.line(62, mask: cMajor, strong: false, prevSrc: 64, prevOut: 64), 62)
        // the same note on a strong step is snapped
        XCTAssertNotEqual(FollowLine.line(62, mask: cMajor, strong: true, prevSrc: 64, prevOut: 64), 62)
        // F (65) rubs E (64) a semitone: never passes
        XCTAssertNotEqual(FollowLine.line(65, mask: cMajor, strong: false, prevSrc: 64, prevOut: 64), 65)
        // not stepwise from the previous output: snapped
        XCTAssertNotEqual(FollowLine.line(62, mask: cMajor, strong: false, prevSrc: 72, prevOut: 72), 62)
    }

    func testEmptyChordIsAPassThrough() {
        XCTAssertEqual(FollowLine.snap(61, mask: 0, prevSrc: nil, prevOut: nil), 61)
        XCTAssertEqual(FollowLine.line(61, mask: 0, strong: true, prevSrc: nil, prevOut: nil), 61)
    }

    func testFoldedRootShiftIsAlwaysNearest() {
        for shift in -23...23 {
            let k = FollowLine.foldOctaves(rootShift: shift)
            let folded = shift + 12 * k
            XCTAssertTrue((-5...6).contains(folded), "shift \(shift) → \(folded)")
            XCTAssertEqual(((folded - shift) % 12 + 12) % 12, 0, "only whole octaves are added")
        }
    }
}
