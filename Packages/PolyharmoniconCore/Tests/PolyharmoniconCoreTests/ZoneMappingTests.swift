import XCTest
@testable import PolyharmoniconCore

final class ZoneMappingTests: XCTestCase {
    func testSampledNotesIncludeHighAndSortOutOfOrderInput() {
        XCTAssertEqual(ZoneMapping.sampledNotes(low: 36, high: 60, step: 6), [36, 42, 48, 54, 60])
        XCTAssertEqual(ZoneMapping.sampledNotes(low: 36, high: 62, step: 6), [36, 42, 48, 54, 60, 62])
        XCTAssertEqual(ZoneMapping.sampledNotes(low: 60, high: 36, step: 12), [36, 48, 60])
        XCTAssertEqual(ZoneMapping.sampledNotes(low: 60, high: 60, step: 3), [60])
        XCTAssertEqual(ZoneMapping.sampledNotes(low: -5, high: 300, step: 0).first, 0)
    }
    func testVelocityLayersTileTheRangeExactly() {
        for c in 1...8 {
            let l = ZoneMapping.velocityLayers(c)
            XCTAssertEqual(l.first!.low, 1); XCTAssertEqual(l.last!.high, 127)
            for i in 1..<l.count { XCTAssertEqual(l[i].low, l[i - 1].high + 1) }
            for (i, r) in l.enumerated() { XCTAssertTrue(r.low <= ZoneMapping.layerVelocity(i, of: c) && ZoneMapping.layerVelocity(i, of: c) <= r.high) }
        }
    }
    func testKeyRangesTileTheKeyboardAndAgreeWithNearestRootSelection() {
        let roots = [36, 42, 48, 60, 61]
        let r = ZoneMapping.keyRanges(roots: roots)
        XCTAssertEqual(r.first!.low, 0); XCTAssertEqual(r.last!.high, 127)
        // tiling: every key in exactly one range, ranges ordered
        for k in 0...127 { XCTAssertEqual(r.filter { k >= $0.low && k <= $0.high }.count, 1, "key \(k)") }
        // the same answer as picking the nearest root (ties → lower root) through the engine's own selector
        let slices = roots.enumerated().map { i, root -> SampleSlice in
            var s = SampleSlice(slot: i, samples: [Float](repeating: 0.1, count: 256), sampleRate: 48000, rootMidi: root); s.lowKey = r[i].low; s.highKey = r[i].high; return s }
        let bank = SamplerBank(slices: slices, isDrum: false)
        for k in 0...127 {
            let nearest = roots.min { (abs(k - $0), $0) < (abs(k - $1), $1) }!
            XCTAssertEqual(bank.select(note: k, velocity: 100).first!.zone.rootMidi, nearest, "key \(k)")
        }
    }
    func testDuplicateRootsShareARangeForVelocityLayers() {
        let r = ZoneMapping.keyRanges(roots: [48, 48, 60, 60])
        XCTAssertEqual(r[0].low, r[1].low); XCTAssertEqual(r[0].high, r[1].high); XCTAssertEqual(r[2].low, 55)
    }
    func testSessionBudget() { XCTAssertEqual(ZoneMapping.sessionSeconds(notes: 10, layers: 3, noteLength: 2, tail: 1, preroll: 0.1), 93) }
}
