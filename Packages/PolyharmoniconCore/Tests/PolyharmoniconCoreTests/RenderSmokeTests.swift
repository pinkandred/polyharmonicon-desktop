import XCTest
@testable import PolyharmoniconCore

final class RenderSmokeTests: XCTestCase {
    func testDrumResolveDefaults() {
        let p = DrumSynth.resolve(DrumRawParams())
        XCTAssertEqual(p.pitch, 1.0, accuracy: 1e-12)
        XCTAssertEqual(p.decay, 1.1, accuracy: 1e-12)
        XCTAssertEqual(p.punch, 0.5, accuracy: 1e-12)
        XCTAssertEqual(p.noise, 0.5, accuracy: 1e-12)
    }

    func testEveryDrumPadRendersFiniteNonSilentAudio() {
        let p = DrumSynth.resolve(DrumRawParams())
        for pad in -1...17 {   // also exercises the modulo-16 wrap
            let buf = DrumSynth.render(dt: pad, p: p, sr: 44100)
            XCTAssertFalse(buf.isEmpty, "pad \(pad)")
            XCTAssertTrue(buf.allSatisfy { $0.isFinite }, "pad \(pad)")
            XCTAssertGreaterThan(buf.map { abs($0) }.max() ?? 0, 0.01, "pad \(pad)")
        }
    }

    func testDeterministicPadsAreStableAcrossCache() {   // cached voices must return identical audio
        let p = DrumSynth.resolve(DrumRawParams())
        for pad in [0, 5, 6, 7, 8, 10, 14, 15] {
            XCTAssertEqual(DrumSynth.render(dt: pad, p: p, sr: 44100), DrumSynth.render(dt: pad, p: p, sr: 44100), "pad \(pad)")
        }
    }

    func testKickIsDeterministic() {   // kick uses no noise source
        let p = DrumSynth.resolve(DrumRawParams())
        XCTAssertEqual(DrumSynth.render(dt: 0, p: p, sr: 48000), DrumSynth.render(dt: 0, p: p, sr: 48000))
    }

    func testDrumParamsCodableRoundTrip() throws {
        var r = DrumRawParams(); r.pitch = 12; r.noise = 99
        let d = try JSONDecoder().decode(DrumRawParams.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(d.pitch, 12); XCTAssertEqual(d.noise, 99)
    }

    func testFMVoiceRendersFiniteNonSilentAudio() {
        var cfg = FMRuntimeConfig()
        cfg.active = true
        let bank = M2DXVoiceBank()
        bank.noteOn(freq: 220, level: 0.8, track: 0, gateId: 1)
        var bus = [Float](repeating: 0, count: 2048)
        var side = [Float](repeating: 0, count: 2048)
        bank.renderTrack(cfg: cfg, frames: 2048, sampleRate: 44100, bus: &bus, side: &side)
        XCTAssertTrue(bus.allSatisfy { $0.isFinite })
        XCTAssertGreaterThan(bus.map { abs($0) }.max() ?? 0, 0.001)
        // WIDTH 0 and SPREAD 0 must stay exactly mono (legacy sound).
        XCTAssertTrue(side.allSatisfy { $0 == 0 })
    }

    func testFMVoiceSpreadFeedsSideBus() {
        var cfg = FMRuntimeConfig()
        cfg.active = true
        let bank = M2DXVoiceBank()
        bank.noteOn(freq: 220, level: 0.8, track: 0, gateId: 1, spread: 1)
        var bus = [Float](repeating: 0, count: 2048)
        var side = [Float](repeating: 0, count: 2048)
        bank.renderTrack(cfg: cfg, frames: 2048, sampleRate: 44100, bus: &bus, side: &side)
        XCTAssertTrue(side.allSatisfy { $0.isFinite })
        XCTAssertGreaterThan(side.map { abs($0) }.max() ?? 0, 0.001)
    }
}
