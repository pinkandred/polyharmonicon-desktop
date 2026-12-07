import XCTest
@testable import PolyharmoniconCore

/// FM voice model tests: CLASSIC is bit-identical to the pre-PRISM engine (invariant 7), both voices obey Bessel theory,
/// PRISM has the punch / velocity / feedback / bandwidth behaviour it was built for, and nothing ever goes non-finite.
final class FMPrismTests: XCTestCase {
    private let sr = 48000.0

    private func steady(algo: Int, ratioA: Double = 1, levA: Double = 0, levB: Double = 0, feedback: Double = 0, model: Int) -> FMRuntimeConfig {
        var c = FMRuntimeConfig(); c.active = true; c.voiceModel = model
        c.algo = algo; c.ratioA = ratioA; c.levA = levA; c.levB = levB; c.feedback = feedback
        c.aAtk = 0.001; c.aDec = 1; c.aEnd = 1; c.bAtk = 0.001; c.bDec = 1; c.bEnd = 1
        c.attack = 0.001; c.decay = 0.05; c.sustain = 1; c.release = 0.3; c.carrierLevel = 0.5
        return c
    }

    @discardableResult
    private func render(_ cfg: FMRuntimeConfig, notes: [(hz: Double, vel: Double, at: Double, dur: Double)], seconds: Double,
                        rate: Double = 48000) -> [Float] {
        let b = M2DXVoiceBank(); b.announceModel(cfg.voiceModel)
        var bus = [Float](repeating: 0, count: 256), sd = bus
        for _ in 0..<Int(0.3 * rate / 256) { for k in 0..<256 { bus[k] = 0; sd[k] = 0 }; b.renderTrack(cfg: cfg, frames: 256, sampleRate: rate, bus: &bus, side: &sd) }
        var out = [Float](), f = 0
        let total = Int(seconds * rate)
        var on = [Bool](repeating: false, count: notes.count), off = on
        while f < total {
            for (i, n) in notes.enumerated() {
                if !on[i] && Int(n.at * rate) <= f { b.noteOn(freq: n.hz, level: n.vel, track: 0, gateId: 100 + i); on[i] = true }
                if on[i] && !off[i] && n.dur >= 0 && Int((n.at + n.dur) * rate) <= f { b.noteOff(gateId: 100 + i); off[i] = true }
            }
            for k in 0..<256 { bus[k] = 0; sd[k] = 0 }
            b.renderTrack(cfg: cfg, frames: 256, sampleRate: rate, bus: &bus, side: &sd)
            out += bus; f += 256
        }
        return out
    }

    private func amp(_ x: [Float], _ f: Double, _ a: Int, _ b: Int) -> Double {
        var re = 0.0, im = 0.0, ws = 0.0
        for i in 0..<(b - a) {
            let p = 2 * Double.pi * Double(i) / Double(b - a - 1)
            let w = 0.35875 - 0.48829 * cos(p) + 0.14128 * cos(2 * p) - 0.01168 * cos(3 * p)
            let th = 2 * Double.pi * f * Double(i) / sr
            re += Double(x[a + i]) * w * cos(th); im -= Double(x[a + i]) * w * sin(th); ws += w
        }
        return 2 * (re * re + im * im).squareRoot() / ws
    }

    // CLASSIC must render exactly what it always did. Hash of the raw sample bits of two fixed renders, taken from the
    // pre-PRISM M2DXCore.swift (see linux/fm_lab `fm-lab classichash`).
    func testClassicIsBitIdentical() {
        func hash(_ cfg: FMRuntimeConfig) -> UInt64 {
            let b = M2DXVoiceBank(); var h: UInt64 = 1469598103934665603
            var bus = [Float](repeating: 0, count: 256), sd = bus
            for blk in 0..<300 {
                if blk == 0 { b.noteOn(freq: 220, level: 0.8, track: 0, gateId: 1); b.noteOn(freq: 330.5, level: 0.5, track: 0, gateId: 2) }
                if blk == 60 { b.noteOff(gateId: 1); b.noteOn(freq: 880, level: 1, track: 0, gateId: 3) }
                if blk == 120 { b.noteOff(gateId: 2) }
                for k in 0..<256 { bus[k] = 0; sd[k] = 0 }
                b.renderTrack(cfg: cfg, frames: 256, sampleRate: 48000, bus: &bus, side: &sd)
                for k in 0..<256 { h = (h ^ UInt64(bus[k].bitPattern)) &* 1099511628211; h = (h ^ UInt64(sd[k].bitPattern)) &* 1099511628211 }
            }
            return h
        }
        var c1 = FMRuntimeConfig(); c1.active = true; c1.algo = 0; c1.levA = 0.5; c1.levB = 0.4; c1.feedback = 0.3; c1.ratioA = 2; c1.ratioB1 = 3
        var c2 = FMRuntimeConfig(); c2.active = true; c2.algo = 6; c2.levA = 0.7; c2.levB = 0.6; c2.growl = 0.5; c2.haunt = 0.4
        c2.cutoff = 0.6; c2.resonance = 0.4; c2.width = 0.5; c2.keyTrack = 0.5; c2.harm = 0.4
        for i in 0..<16 { c2.matrix[i] = 0.2 }
        XCTAssertEqual(String(hash(c1), radix: 16), "910063aaa797a904")
        XCTAssertEqual(String(hash(c2), radix: 16), "2d55afcdb6f082f6")
    }

    // Modulation index means what the knob says: β = 2π · lev · 1.3 rad, sidebands |J_n(β)| (Chowning), both voices.
    func testSidebandsFollowBessel() {
        func J(_ n: Int, _ x: Double) -> Double {
            if n < 0 { return (n % 2 == 0 ? 1.0 : -1.0) * J(-n, x) }
            var term = 1.0
            for k in stride(from: 1, through: max(1, n), by: 1) where n > 0 { term *= x / 2 / Double(k) }
            var sum = term
            for m in 1..<120 { term *= -(x * x / 4) / (Double(m) * Double(m + n)); sum += term }
            return sum
        }
        for model in [0, 1] {
            let lev = 0.4, ratio = 2.5, fc = 440.0, fm = fc * ratio
            let r = render(steady(algo: 1, ratioA: ratio, levA: lev, model: model), notes: [(fc, 1, 0, -1)], seconds: 1.2)
            let beta = 2 * Double.pi * lev * 1.3
            for n in -2...4 {
                let f = fc + Double(n) * fm
                guard f > 20 else { continue }
                let measured = amp(r, f, Int(0.4 * sr), Int(1.1 * sr))
                let expected = (model == 1 ? 0.43 : 0.54) * abs(J(n, beta))
                XCTAssertEqual(measured, expected, accuracy: 0.004, "model \(model) sideband \(n)")
            }
        }
    }

    func testTuningAndPurity() {
        for model in [0, 1] {
            for hz in [55.0, 440.0, 3520.0] {
                let r = render(steady(algo: 4, model: model), notes: [(hz, 1, 0, -1)], seconds: 1.5)
                let a = Int(0.5 * sr), b = Int(1.4 * sr)
                XCTAssertEqual(amp(r, hz, a, b), model == 1 ? 0.43 : 0.54, accuracy: 0.0005)
                XCTAssertLessThan(amp(r, 2 * hz, a, b), 1e-4)
                XCTAssertLessThan(amp(r, 3 * hz, a, b), 1e-4)
            }
        }
    }

    // PUNCH: a 0.5 ms attack is audible at full level within 2 ms on PRISM (CLASSIC needs ≈ 20 ms).
    func testPrismAttackIsImmediate() {
        func early(_ model: Int) -> Double {
            var c = steady(algo: 4, model: model); c.attack = 0.0005
            let r = render(c, notes: [(523.25, 1, 0, -1)], seconds: 0.3)
            var pk = 0.0; for i in 0..<4800 { pk = max(pk, Double(abs(r[i]))) }
            var m = 0.0; for i in 0..<Int(0.002 * sr) { m = max(m, Double(abs(r[i]))) }
            return m / pk
        }
        XCTAssertGreaterThan(early(1), 0.95)
        XCTAssertLessThan(early(0), 0.2)
    }

    // VELOCITY opens the spectrum on PRISM (TOUCH), not only the level.
    func testVelocityChangesBrightness() {
        func brightness(_ vel: Double, touch: Double) -> Double {
            var c = steady(algo: 1, ratioA: 3, levA: 0.3, model: 1); c.touch = touch
            let r = render(c, notes: [(261.63, vel, 0, -1)], seconds: 0.8)
            let a = Int(0.3 * sr), b = Int(0.7 * sr)
            var num = 0.0, den = 0.0
            for n in 1...30 { let m = amp(r, 261.63 * Double(n), a, b); num += m * m * Double(n); den += m * m }
            return num / den
        }
        XCTAssertGreaterThan(brightness(1.0, touch: 1), brightness(0.3, touch: 1) * 1.4)
        XCTAssertEqual(brightness(1.0, touch: 0), brightness(0.3, touch: 0), accuracy: 0.05)
    }

    // FEEDBACK follows 2·J_n(nβ)/(nβ) at low β (same law as a continuous self-modulating oscillator).
    func testFeedbackHarmonicsFollowTheory() {
        func J(_ n: Int, _ x: Double) -> Double {
            var term = 1.0; for k in stride(from: 1, through: max(1, n), by: 1) { term *= x / 2 / Double(k) }
            var sum = term; for m in 1..<120 { term *= -(x * x / 4) / (Double(m) * Double(m + n)); sum += term }; return sum
        }
        var c = steady(algo: 6, model: 1); c.feedback = 0.3; c.mix = 1
        let beta = prismFeedbackBeta(0.3)
        let hz = 65.406
        let r = render(c, notes: [(hz, 1, 0, -1)], seconds: 1.5)
        for n in 1...3 {
            let th = 0.43 * 2 * abs(J(n, Double(n) * beta)) / (Double(n) * beta)
            XCTAssertEqual(amp(r, Double(n) * hz, Int(0.5 * sr), Int(1.4 * sr)), th, accuracy: 0.004, "harmonic \(n)")
        }
    }

    // BANDWIDTH: a bright cascade on a high note does not fold back on PRISM (an exactly 512-periodic note, rect FFT: any
    // energy off the harmonic grid is fold-back) while CLASSIC does.
    func testNoFoldBackOnPrism() {
        func fold(_ model: Int) -> Double {
            let p = 11, hz = 93.75 * Double(p)
            var c = steady(algo: 1, ratioA: 3, levA: 0.5, model: model)
            c.carrierLevel = 0.5
            let r = render(c, notes: [(hz, 1, 0, -1)], seconds: 1.3)
            let n = 32768, a = 16384
            var re = (0..<n).map { Double(r[a + $0]) }, im = [Double](repeating: 0, count: n)
            fft(&re, &im)
            var off = 0.0, tot = 0.0
            for k in 1..<(n / 2) where Double(k) * sr / Double(n) < 20000 {
                let m = re[k] * re[k] + im[k] * im[k]; tot += m
                if k % (64 * p) != 0 { off += m }
            }
            return 10 * log10(off / tot)
        }
        XCTAssertLessThan(fold(1), -90)
        XCTAssertGreaterThan(fold(0), -75)
    }

    private func fft(_ re: inout [Double], _ im: inout [Double]) {
        let n = re.count; var j = 0
        for i in 1..<n { var bit = n >> 1; while j & bit != 0 { j ^= bit; bit >>= 1 }; j |= bit; if i < j { re.swapAt(i, j); im.swapAt(i, j) } }
        var len = 2
        while len <= n {
            let ang = -2 * Double.pi / Double(len), half = len / 2
            for s in stride(from: 0, to: n, by: len) { for k in 0..<half {
                let wr = cos(ang * Double(k)), wi = sin(ang * Double(k))
                let ur = re[s + k], ui = im[s + k], vr = re[s + k + half] * wr - im[s + k + half] * wi, vi = re[s + k + half] * wi + im[s + k + half] * wr
                re[s + k] = ur + vr; im[s + k] = ui + vi; re[s + k + half] = ur - vr; im[s + k + half] = ui - vi } }
            len <<= 1
        }
    }

    // Everything stays finite and silent when nothing plays, under extreme settings, parameter slams and steals.
    func testExtremesStayFiniteAndSilenceIsSilent() {
        var seed: UInt64 = 0xC0FFEE
        func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
        var quiet = steady(algo: 0, levA: 1, levB: 1, model: 1)
        XCTAssertEqual(render(quiet, notes: [], seconds: 0.5).map { abs($0) }.max(), 0)
        for _ in 0..<16 {
            var c = FMRuntimeConfig(); c.active = true; c.voiceModel = 1
            c.algo = Int(rnd() * 8); c.ratioA = FMRatioTable.values[Int(rnd() * 25)]; c.ratioB1 = FMRatioTable.values[Int(rnd() * 25)]
            c.ratioB2 = FMRatioTable.values[Int(rnd() * 25)]; c.levA = rnd(); c.levB = rnd(); c.feedback = rnd(); c.growl = rnd()
            c.harm = rnd() * 2 - 1; c.haunt = rnd(); c.cutoff = rnd(); c.resonance = rnd(); c.filterEnv = rnd()
            c.strike = rnd(); c.touch = rnd(); c.offsetHz = (rnd() * 2 - 1) * 8; c.detune = rnd() * 2 - 1
            for i in 0..<16 { c.matrix[i] = Float(rnd()) }
            var notes: [(hz: Double, vel: Double, at: Double, dur: Double)] = []
            for k in 0..<24 { notes.append((noteHz(rnd() * 100 + 12), rnd(), Double(k) * 0.03, 0.2 + rnd() * 0.3)) }   // > 16 voices: steals
            let r = render(c, notes: notes, seconds: 1.2)
            XCTAssertTrue(r.allSatisfy { $0.isFinite })
            XCTAssertLessThan(r.map { abs($0) }.max() ?? 0, 6)
        }
        quiet.active = false
        XCTAssertEqual(render(quiet, notes: [(440, 1, 0, -1)], seconds: 0.3).map { abs($0) }.max(), 0)
    }

    private func noteHz(_ m: Double) -> Double { 440 * pow(2, (m - 69) / 12) }

    // Switching voice model while notes sound: no crash, finite, the new model takes the next note.
    func testModelSwitchMidNote() {
        let b = M2DXVoiceBank()
        var bus = [Float](repeating: 0, count: 256), sd = bus
        var c = steady(algo: 1, ratioA: 2, levA: 0.4, model: 0)
        b.announceModel(0); b.noteOn(freq: 220, level: 0.8, track: 0, gateId: 1)
        var peakOld: Float = 0, peakNew: Float = 0
        for blk in 0..<80 {
            if blk == 40 { c.voiceModel = 1; b.announceModel(1); b.noteOn(freq: 330, level: 0.8, track: 0, gateId: 2) }
            for k in 0..<256 { bus[k] = 0; sd[k] = 0 }
            b.renderTrack(cfg: c, frames: 256, sampleRate: sr, bus: &bus, side: &sd)
            XCTAssertTrue(bus.allSatisfy { $0.isFinite })
            if blk < 40 { peakOld = max(peakOld, bus.map { abs($0) }.max() ?? 0) } else { peakNew = max(peakNew, bus.map { abs($0) }.max() ?? 0) }
        }
        XCTAssertGreaterThan(peakOld, 0.1); XCTAssertGreaterThan(peakNew, 0.1)
    }
}
