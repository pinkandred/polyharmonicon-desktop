import XCTest
@testable import PolyharmoniconCore

final class FMTablesTests: XCTestCase {
    func testRatioKnobEndpointsAndRoundTrip() {
        XCTAssertEqual(FMRatioTable.ratio(knob0to100: 0), 0.25)
        XCTAssertEqual(FMRatioTable.ratio(knob0to100: 100), 16.0)
        XCTAssertEqual(FMRatioTable.ratio(knob0to100: -50), 0.25)   // clamped
        XCTAssertEqual(FMRatioTable.ratio(knob0to100: 500), 16.0)
        for v in FMRatioTable.values {
            XCTAssertEqual(FMRatioTable.ratio(knob0to100: FMRatioTable.knobIndex(for: v)), v)
        }
        XCTAssertEqual(FMRatioTable.label(knob0to100: FMRatioTable.knobIndex(for: 1.0)), "1")
    }

    func testBPairRoundTrip() {
        for p in FMRatioBTable.pairs {
            let q = FMRatioBTable.pair(knob0to100: FMRatioBTable.knobIndex(forPair: p))
            XCTAssertEqual(q.b1, p.b1); XCTAssertEqual(q.b2, p.b2)
        }
    }

    func testAlgoNames() {
        XCTAssertEqual(FMAlgo.names, ["CHAIN", "PAIRS", "FORK", "DUAL", "ORGAN", "CROSS", "TRI", "ADD4"])
    }
}
