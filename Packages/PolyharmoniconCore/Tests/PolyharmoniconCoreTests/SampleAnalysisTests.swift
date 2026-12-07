import XCTest
@testable import PolyharmoniconCore

final class SampleAnalysisTests: XCTestCase {
    let sr = 48000.0
    func tone(_ f: Double, _ n: Int, amp: Float = 0.5) -> [Float] { (0..<n).map { amp * Float(sin(2 * Double.pi * f * Double($0) / 48000)) } }

    func testTrimKeepsTheAttackAndDropsSilenceOnBothSides() {
        var x = [Float](repeating: 0, count: 24000) + tone(440, 12000) + [Float](repeating: 0, count: 24000)
        for i in 24000..<24100 { x[i] *= Float(i - 24000) / 100 }
        let (a, b) = SampleAnalysis.trimSilence(x, sampleRate: sr)
        XCTAssertLessThanOrEqual(a, 24000 + 100); XCTAssertGreaterThan(a, 24000 - 400)       // pre-roll room, not the whole silence
        XCTAssertGreaterThan(b, 36000 - 10); XCTAssertLessThan(b, 36000 + 2500)
        XCTAssertEqual(SampleAnalysis.trimSilence([Float](repeating: 0, count: 1000), sampleRate: sr).end, 1000)
    }
    func testQuietCaptureStillTrimsRelativeToItsOwnPeak() {
        let x = [Float](repeating: 0, count: 9600) + tone(300, 9600, amp: 0.004) + [Float](repeating: 0, count: 9600)
        let (a, b) = SampleAnalysis.trimSilence(x, sampleRate: sr)
        XCTAssertGreaterThan(a, 9000); XCTAssertLessThan(b, 9600 + 9600 + 2000)
    }
    func testOnsetOfAPluck() {
        var x = [Float](repeating: 0, count: 7200)
        x += (0..<24000).map { 0.8 * Float(exp(-Double($0) / 6000)) * Float(sin(2 * Double.pi * 220 * Double($0) / 48000)) }
        let o = SampleAnalysis.firstOnset(x, sampleRate: sr)!
        XCTAssertTrue(abs(o - 7200) < 120, "onset \(o)")
    }
    func testRootDetectionAcrossTheRangeWithCents() {
        for midi in [28, 40, 52, 60, 69, 76, 88] {
            let f = 440 * pow(2.0, Double(midi - 69) / 12)
            let x = tone(f, 48000 * 2)
            let r = SampleAnalysis.detectRoot(x, sampleRate: sr)
            XCTAssertEqual(r?.midi, midi, "midi \(midi)"); XCTAssertEqual(r?.cents ?? 99, 0, accuracy: 3)
        }
        let r = SampleAnalysis.detectRoot(tone(440 * pow(2, 0.3 / 12), 96000), sampleRate: sr)!       // 30 cents sharp
        XCTAssertEqual(r.cents, 30, accuracy: 3)
    }
    func testRootDetectionOnRichAndInharmonicTimbres() {
        let f = 110.0
        let saw = (0..<96000).map { i -> Float in var s = 0.0; for h in 1...20 { s += sin(2 * Double.pi * f * Double(h) * Double(i) / 48000) / Double(h) }; return Float(s * 0.3) }
        XCTAssertEqual(SampleAnalysis.detectRoot(saw, sampleRate: sr)?.midi, 45)
        // missing fundamental: harmonics 2…6 of 110 Hz still read as 110 Hz
        let mf = (0..<96000).map { i -> Float in var s = 0.0; for h in 2...6 { s += sin(2 * Double.pi * f * Double(h) * Double(i) / 48000) }; return Float(s * 0.1) }
        XCTAssertEqual(SampleAnalysis.detectRoot(mf, sampleRate: sr)?.midi, 45)
    }
    func testNoRootClaimedForNoiseAndDrums() {
        var g = SystemRandomNumberGenerator()
        let noise = (0..<96000).map { _ in Float.random(in: -0.5...0.5, using: &g) }
        XCTAssertNil(SampleAnalysis.detectRoot(noise, sampleRate: sr))
        XCTAssertNil(SampleAnalysis.detectRoot([Float](repeating: 0, count: 96000), sampleRate: sr))
        XCTAssertNil(SampleAnalysis.detectRoot(tone(440, 500), sampleRate: sr))
    }
    func testNormalizeAndClip() {
        XCTAssertEqual(SampleAnalysis.normalizeGain(tone(300, 1000, amp: 0.25), targetDB: -1), pow(10, -1.0 / 20) / 0.25, accuracy: 0.01)
        XCTAssertEqual(SampleAnalysis.normalizeGain([Float](repeating: 0, count: 100)), 1)
        XCTAssertEqual(SampleAnalysis.clippedFraction([1, 1, 0.2, -1]), 0.75)
    }
    func testLoopSuggestionIsSeamless() {
        let f = 233.0
        let x = (0..<96000).map { i -> Float in 0.4 * Float(sin(2 * Double.pi * f * Double(i) / 48000)) + 0.1 * Float(sin(2 * Double.pi * 2 * f * Double(i) / 48000)) }
        let l = SampleAnalysis.suggestLoop(x, sampleRate: sr, rootHz: f)
        XCTAssertNotNil(l)
        if let l { XCTAssertLessThan(abs(x[l.start] - x[l.end]), 0.03); XCTAssertGreaterThan(l.end - l.start, 4000) }
    }
}
