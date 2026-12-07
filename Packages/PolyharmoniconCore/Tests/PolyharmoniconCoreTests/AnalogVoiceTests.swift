import XCTest
@testable import PolyharmoniconCore

/// The SUB engine's ANALOG voice (AnalogVoice.swift). Measurements and listening material live in linux/synth_lab;
/// these are the invariants a change must not break.
final class AnalogVoiceTests: XCTestCase {
    private func pool() -> VoicePool {
        let p = VoicePool(); p.extras = PortableExtras(); p.sampleRate = 48000; return p
    }
    private func render(_ p: VoicePool, frames: Int, block: Int = 256) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = [Float](repeating: 0, count: frames)
        var pos = 0
        while pos < frames {
            let n = min(block, frames - pos)
            l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
                p.render(left: lp.baseAddress! + pos, right: rp.baseAddress! + pos, frames: n)
            } }
            pos += n
        }
        return l
    }
    private func analogReq(_ f: Double, gate: Int = 0) -> TriggerReq {
        var r = TriggerReq(freq: f, level: 0.8, track: 0, gateId: gate)
        for i in 0..<2 {
            var p = i == 0 ? r.p1 : r.p2
            p.voiceModel = 1; p.drive = 0.4; p.vcoDetune = 0.45; p.attack = 0.005; p.release = 0.2
            if i == 0 { r.p1 = p } else { r.p2 = p }
        }
        return r
    }

    /// Projects that never heard of the analog voice decode to voiceModel 0 (classic).
    func testDefaultParamsAreClassic() {
        XCTAssertEqual(SubOscParams().voiceModel, 0)
    }

    func testAnalogNoteSoundsFiniteAndEndsInExactSilence() {
        let p = pool()
        p.queue(analogReq(110, gate: 7))
        let a = render(p, frames: 24000)
        XCTAssertTrue(a.allSatisfy { $0.isFinite })
        XCTAssertGreaterThan(a.map { abs($0) }.max() ?? 0, 0.02)
        p.noteOff(7)
        _ = render(p, frames: 48000)                 // release 0.2 s × 1.15, then nothing
        XCTAssertEqual(p.labActiveVoices, 0)
        let tail = render(p, frames: 4096)
        XCTAssertEqual(tail.map { abs($0) }.max() ?? 1, 0)
    }

    func testExtremeSettingsStayFiniteAndBounded() {
        for cut in [0.0, 1.0] { for res in [0.0, 1.0] { for drive in [0.0, 1.0] { for f in [16.0, 4000.0] {
            let p = pool()
            var r = analogReq(f, gate: 3)
            r.p1.cutoff = cut; r.p2.cutoff = cut; r.p1.resonance = res; r.p2.resonance = res
            r.p1.drive = drive; r.p2.drive = drive; r.p1.vcoDetune = 1; r.p2.vcoDetune = 1
            p.queue(r)
            let o = render(p, frames: 12000)
            XCTAssertTrue(o.allSatisfy { $0.isFinite }, "cut \(cut) res \(res) drive \(drive) f \(f)")
            XCTAssertLessThanOrEqual(o.map { abs($0) }.max() ?? 0, 1.0)
        } } } }
    }

    /// The oscillators are in tune: a card with no calibration residue plays exactly the requested pitch.
    func testOscillatorTuning() {
        var card = VoiceCard(seed: 5)
        card.calCents = .init(); card.trackCents = .init(); card.thermalCommon = 0; card.thermalOwn = .init(); card.jitter = .init()
        var p = SubOscParams(); p.type = 3
        for f in [55.0, 440.0, 3520.0] {
            let x = AnalogVoice.labOscillator(p, freq: f, sr: 48000, frames: 96000, droop: false, card: card)
            var first = -1.0, last = -1.0, count = 0
            for i in 24000..<(x.count - 1) where x[i] < 0 && x[i + 1] >= 0 {
                let t = Double(i) + Double(-x[i] / (x[i + 1] - x[i]))
                if first < 0 { first = t } else { count += 1 }; last = t
            }
            let measured = Double(count) / ((last - first) / 48000)
            XCTAssertEqual(1200 * log2(measured / f), 0, accuracy: 0.05, "\(f) Hz")
        }
    }

    /// A NaN in a ladder state is caught at the end of the block and the voice recovers.
    func testNaNRecovery() {
        var a = SubState(), b = SubState()
        var q = SubOscParams(); q.voiceModel = 1
        a.p = q; b.p = q
        var card = VoiceCard(seed: 9)
        AnalogVoice.noteOn(&a, &b, card: &card, noteFreq: 220, now: 0, sr: 48000, phases: SIMD4(0.1, 0.2, 0.3, 0.4))
        var buf = [Float](repeating: 0, count: 256)
        a.an.s2 = .nan
        let ok = buf.withUnsafeMutableBufferPointer {
            AnalogVoice.render(&a, &b, card: card, weightA: 0.5, weightB: 0.5, elapsed: 0, gated: true, releaseAt: -1,
                               level: 1, pan: 0, sr: 48000, frames: 256, mid: $0.baseAddress!, side: nil)
        }
        XCTAssertFalse(ok)
        buf = [Float](repeating: 0, count: 256)
        _ = buf.withUnsafeMutableBufferPointer {
            AnalogVoice.render(&a, &b, card: card, weightA: 0.5, weightB: 0.5, elapsed: 256.0 / 48000, gated: true, releaseAt: -1,
                               level: 1, pan: 0, sr: 48000, frames: 256, mid: $0.baseAddress!, side: nil)
        }
        XCTAssertTrue(buf.allSatisfy { $0.isFinite })
    }

    /// VOICE switching keeps the filter at the same frequency (at C3), both ways, within the classic knob's range.
    func testCutoffConversionRoundTrip() {
        for c in stride(from: 0.0, through: 1.0, by: 0.05) {
            let a = AnalogVoice.analogCutoff(fromClassic: c)
            XCTAssertEqual(AnalogVoice.classicCutoff(fromAnalog: a), c, accuracy: 1e-9)
        }
    }

    /// Resonance: regeneration begins at ¾ of the knob (Minimoog calibration) and never before.
    func testRegenerationThreshold() {
        XCTAssertLessThan(AnalogVoice.feedback(0.74), 4.0)
        XCTAssertGreaterThanOrEqual(AnalogVoice.feedback(0.75), 4.0)
    }
}
