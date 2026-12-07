import XCTest
#if canImport(Glibc)
import Glibc
#endif
@testable import PolyharmoniconCore

/// TAPE SAT · DISTORTION · FUZZ · BIT CRUSH through the REAL per-track processor (mono bus → chain → pan), 256-frame blocks.
final class DistortionFamilyTests: XCTestCase {
    static let ids = ["tapesat2", "dist2", "fuzz2", "crush2"]
    let sr = 48000.0

    // MARK: rig
    func slot(_ mode: String, _ over: [String: Double] = [:]) -> FXSlotConfig {
        var s = FXSlotConfig(type: "distortion", mode: mode, params: [:])
        for n in fxParams("distortion", mode) { s.params[n] = fxParamDefault(mode: mode, key: n) }
        for (k, v) in over { s.params[k] = v }
        for k in FXParam.allCases { s.runtimeParams[k.rawValue] = s.params[fxParamName(k)] ?? 50 }
        return s
    }
    func run(_ s: FXSlotConfig, _ bus: [Float], side: [Float]? = nil, rate: Double = 48000, block: Int = 256, g: Float = 1) -> ([Float], [Float]) {
        let slots = [s, FXSlotConfig(), FXSlotConfig(), FXSlotConfig()]
        let proc = TrackFXProcessor(); proc.sampleRate = rate; proc.prepare(slots: slots)
        var b = bus
        var sd = side ?? [Float](repeating: 0, count: bus.count)
        var l = [Float](repeating: 0, count: bus.count), r = l
        let lfos = [LFOConfig](repeating: LFOConfig(), count: 3)
        b.withUnsafeMutableBufferPointer { bp in sd.withUnsafeMutableBufferPointer { sp in l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            var pos = 0
            while pos < bus.count {
                let f = min(block, bus.count - pos)
                proc.process(bp.baseAddress! + pos, frames: f, outL: lp.baseAddress! + pos, outR: rp.baseAddress! + pos, slots: slots, lfos: lfos, track: 0,
                             panGainL: g, panGainR: g, bpm: 120, music: DLMusic(), side: side == nil ? nil : UnsafePointer(sp.baseAddress! + pos))
                pos += f
            } } } } }
        return (l, r)
    }
    func mono(_ mode: String, _ over: [String: Double] = [:], _ x: [Float], rate: Double = 48000) -> [Float] { run(slot(mode, over), x, rate: rate).0 }
    func sine(_ f: Double, _ n: Int, amp: Double = 0.5, rate: Double = 48000) -> [Float] { (0..<n).map { Float(amp * sin(2 * Double.pi * f * Double($0) / rate)) } }
    func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }
    func rms(_ x: [Float], _ a: Int = 0, _ b: Int? = nil) -> Double { var s = 0.0; let e = b ?? x.count; for i in a..<e { s += Double(x[i]) * Double(x[i]) }; return (s / Double(e - a)).squareRoot() }
    func amp(_ x: [Float], _ f: Double, _ a: Int, _ b: Int, rate: Double = 48000) -> Double {
        let n = b - a; var re = 0.0, im = 0.0, ws = 0.0; let w0 = 2 * Double.pi * f / rate
        for i in 0..<n { let p = 2 * Double.pi * Double(i) / Double(n - 1); let w = 0.35875 - 0.48829 * cos(p) + 0.14128 * cos(2 * p) - 0.01168 * cos(3 * p)
            let v = Double(x[a + i]) * w; re += v * cos(w0 * Double(i)); im -= v * sin(w0 * Double(i)); ws += w }
        return 2 * (re * re + im * im).squareRoot() / ws
    }
    /// gain (dB) of the fundamental and THD % (harmonics 2…9) of a sine through a mode.
    func sineTest(_ mode: String, _ over: [String: Double], f: Double, ampDB: Double, rate: Double = 48000) -> (gain: Double, thd: Double, h: [Double]) {
        let n = 8000 + 16384, a = pow(10, ampDB / 20)
        let y = mono(mode, over, sine(f, n, amp: a, rate: rate), rate: rate)
        let f1 = amp(y, f, 8000, n, rate: rate); var s = 0.0; var h: [Double] = []
        for k in 2...9 where Double(k) * f < rate / 2 { let v = amp(y, Double(k) * f, 8000, n, rate: rate); s += v * v; h.append(db(v / max(f1, 1e-12))) }
        return (db(f1 / a), 100 * s.squareRoot() / max(f1, 1e-12), h)
    }
    /// RMS after the BS.1770 K-weighting pre-filter and RLB high-pass (48 kHz coefficients).
    func kRMS(_ x: [Float], _ a: Int) -> Double {
        var s = (0.0, 0.0, 0.0, 0.0), h = (0.0, 0.0, 0.0, 0.0), acc = 0.0
        for i in a..<x.count {
            let u = Double(x[i])
            let y = 1.53512485958697 * u - 2.69169618940638 * s.0 + 1.19839281085285 * s.1 + 1.69065929318241 * s.2 - 0.73248077421585 * s.3
            s = (u, s.0, y, s.2)
            let z = y - 2 * h.0 + h.1 + 1.99004745483398 * h.2 - 0.99007225036621 * h.3
            h = (y, h.0, z, h.2)
            acc += z * z
        }
        return (acc / Double(x.count - a)).squareRoot()
    }
    func noise(_ n: Int, seed: UInt32 = 1, amp: Float = 0.3) -> [Float] { var s = seed; return (0..<n).map { _ in s = s &* 1664525 &+ 1013904223; return Float(Int32(bitPattern: s)) / 2147483648 * amp } }
    func chord(_ n: Int, amp: Double = 0.12, notes: [Double] = [130.81, 164.81, 196.0, 246.94]) -> [Float] {
        var out = [Float](repeating: 0, count: n)
        for f in notes { var k = 1; while Double(k) * f < 12000 { for i in 0..<n { out[i] += Float(amp / Double(k) * sin(2 * Double.pi * Double(k) * f * Double(i) / 48000)) }; k += 1 } }
        return out
    }
    func roughness(_ y: [Float], notes: [Double]) -> Double {
        let n = 16384; var acc = [Double](repeating: 0, count: n / 2); let a = 8000
        var re = (0..<n).map { i -> Double in let p = 2 * Double.pi * Double(i) / Double(n); return Double(y[a + i]) * (0.35875 - 0.48829 * cos(p) + 0.14128 * cos(2 * p) - 0.01168 * cos(3 * p)) }, im = [Double](repeating: 0, count: n)
        fftInPlace(&re, &im)
        for k in 0..<(n / 2) { acc[k] = re[k] * re[k] + im[k] * im[k] }
        var on = 0.0, off = 0.0
        for k in 1..<(n / 2) { let f = Double(k) * sr / Double(n); if f < 20 { continue }; if f > 6000 { break }
            var near = false; for nf in notes { let h = (f / nf).rounded(); if h >= 1 && abs(f - h * nf) <= 3 * sr / Double(n) { near = true; break } }
            if near { on += acc[k] } else { off += acc[k] } }
        return 10 * log10(max(off, 1e-30) / max(on + off, 1e-30))
    }
    func fftInPlace(_ re: inout [Double], _ im: inout [Double]) {
        let n = re.count; var j = 0
        for i in 1..<n { var bit = n >> 1; while j & bit != 0 { j ^= bit; bit >>= 1 }; j ^= bit; if i < j { re.swapAt(i, j); im.swapAt(i, j) } }
        var len = 2
        while len <= n { let ang = -2 * Double.pi / Double(len)
            for s in stride(from: 0, to: n, by: len) { for k in 0..<(len / 2) {
                let wr = cos(ang * Double(k)), wi = sin(ang * Double(k)); let ur = re[s + k], ui = im[s + k]
                let vr = re[s + k + len / 2] * wr - im[s + k + len / 2] * wi, vi = re[s + k + len / 2] * wi + im[s + k + len / 2] * wr
                re[s + k] = ur + vr; im[s + k] = ui + vi; re[s + k + len / 2] = ur - vr; im[s + k + len / 2] = ui - vi } }
            len <<= 1 }
    }

    // MARK: the oversampler
    func testOversamplerIsAPureDelayAtEveryFactorAndChunking() {
        for factor in [2, 4, 8] {
            for chunk in [256, 100, 37, 1] {
                let os = DSOversampler(factor: factor)
                let n = 6000
                let x = (0..<n).map { i -> Float in Float(0.3 * sin(2 * Double.pi * 1000 * Double(i) / 48000) + 0.2 * sin(2 * Double.pi * 9000 * Double(i) / 48000)) }
                var y = [Float](repeating: 0, count: n)
                var pos = 0
                while pos < n { let m = min(chunk, n - pos)
                    x.withUnsafeBufferPointer { xp in y.withUnsafeMutableBufferPointer { yp in _ = os.up(xp.baseAddress! + pos, m); os.down(m, yp.baseAddress! + pos) } }
                    pos += m }
                let lat = os.latency
                var e = 0.0, s = 0.0
                for i in 2000..<(n - 100) { let d = Double(y[i] - x[i - lat]); e += d * d; s += Double(x[i - lat]) * Double(x[i - lat]) }
                XCTAssertLessThan(10 * log10(e / s), -85, "factor \(factor) chunk \(chunk): identity error")
            }
        }
        XCTAssertEqual([2, 4, 8].map { DSOversampler(factor: $0).latency }, [39, 49, 59])
    }

    // MARK: MIX endpoints (the global rule)
    func testMixZeroIsExactlyTheLatencyMatchedDryAndMixHundredNeverTouchesIt() {
        let x = noise(24000, seed: 5)
        for id in Self.ids {
            let lat = DSOversampler(factor: id == "crush2" ? 1 : (id == "tapesat2" ? DSTuning.tapeFactor : DSTuning.distFactor)).latency
            let (l, _) = run(slot(id, ["MIX": 0]), x)
            for i in 6000..<24000 { XCTAssertEqual(l[i], x[i - lat], accuracy: 0, "\(id) MIX 0 @\(i)"); if l[i] != x[i - lat] { break } }
        }
        // MIX 100 is the wet signal and nothing else: where the wet output is KNOWN to be (almost) nothing, the dry signal must not show.
        let low = sine(300, 24000, amp: 0.2)
        XCTAssertEqual((mono("crush2", ["MIX": 100, "BITS": 0, "DRIVE": 100.0 / 3 - 30], low)[8000...]).map { abs($0) }.max()!, 0, "1-bit crusher, signal under half a step: wet = 0 exactly")
        let dc = [Float](repeating: 0.3, count: 48000)
        for id in ["dist2", "fuzz2"] { XCTAssertLessThan(mono(id, ["MIX": 100], dc)[40000...].map { abs($0) }.max()!, 2e-3, "\(id): the wet path blocks DC, the dry path would pass 0.3") }
        XCTAssertGreaterThan(mono("tapesat2", ["MIX": 0], dc)[40000], 0.29)
        let quiet = sine(1000, 24000, amp: 0.004)
        let wet = mono("tapesat2", ["MIX": 100, "BIAS": 0, "DRIVE": 0, "LEVEL": 50, "TONE": 50], quiet)
        XCTAssertLessThan(rms(wet, 8000) / rms(quiet, 8000), pow(10, -18.0 / 20), "starved tape, signal under the dead zone: the output is far below the dry input")
        // the law in between: out(m) = dry·(1−m) + wet·m, per sample, once the smoother has settled
        for id in Self.ids {
            let a = mono(id, ["MIX": 0], x), b = mono(id, ["MIX": 100], x), c = mono(id, ["MIX": 50], x)
            for i in 12000..<24000 { XCTAssertEqual(c[i], 0.5 * (a[i] + b[i]), accuracy: 2e-6, "\(id) MIX 50 @\(i)"); if abs(c[i] - 0.5 * (a[i] + b[i])) > 2e-6 { break } }
        }
    }
    func testMixEndpointsThroughTheStereoSideBus() {
        let mid = sine(220, 24000, amp: 0.2), side = sine(333, 24000, amp: 0.1)
        for id in Self.ids {
            let (l, r) = run(slot(id, ["MIX": 0]), mid, side: side)
            let lat = DSOversampler(factor: id == "crush2" ? 1 : (id == "tapesat2" ? DSTuning.tapeFactor : DSTuning.distFactor)).latency
            for i in 6000..<24000 { XCTAssertEqual(l[i], mid[i - lat] + side[i - lat], accuracy: 1e-6, id); XCTAssertEqual(r[i], mid[i - lat] - side[i - lat], accuracy: 1e-6, id); if abs(l[i] - (mid[i - lat] + side[i - lat])) > 1e-6 { break } }
        }
    }

    // MARK: safety
    func testSilenceImpulseAndDenormalsAreClean() {
        for id in Self.ids {
            XCTAssertEqual(mono(id, ["MIX": 100], [Float](repeating: 0, count: 8000)).map { abs($0) }.max()!, 0, "\(id) silence")
            var imp = [Float](repeating: 0, count: 96000); imp[2000] = 0.5
            let y = mono(id, ["MIX": 100], imp)
            XCTAssertTrue(y.allSatisfy { $0.isFinite })
            XCTAssertEqual(y[80000...].map { abs($0) }.max()!, 0, "\(id) the impulse response dies out to exactly zero")
            let tiny = mono(id, ["MIX": 100], [Float](repeating: 1e-39, count: 6000))
            XCTAssertEqual(tiny.filter { $0 != 0 && abs($0) < 1.2e-38 }.count, 0, "\(id) denormals in → none out")
        }
    }
    func testExtremeInputNaNAndInfinityNeverPoisonTheState() {
        for id in Self.ids {
            var x = sine(300, 12000, amp: 100); x[100] = .nan; x[200] = .infinity; x[300] = 1e30; x[400] = -.infinity
            let y = mono(id, ["MIX": 100], x)
            XCTAssertTrue(y.allSatisfy { $0.isFinite && abs($0) < 70 }, "\(id)")
            let after = mono(id, ["MIX": 100], x + sine(220, 12000, amp: 0.2))
            XCTAssertGreaterThan(rms(after, 16000), 0.01, "\(id) still sounds after the burst")
            XCTAssertTrue(after.allSatisfy { $0.isFinite })
        }
    }
    func testBoundedForRandomParametersAndRapidAutomation() {
        var s: UInt32 = 77
        func r() -> Double { s = s &* 1664525 &+ 1013904223; return Double(s >> 8) / 16777216 * 100 }
        for id in Self.ids {
            let x = noise(2048 * 8, seed: 9, amp: 0.8)
            var cfgs: [Int: FXSlotConfig] = [:]
            for b in 0..<64 { var o: [String: Double] = [:]; for k in fxParams("distortion", id) { o[k] = r() }; cfgs[b] = slot(id, o) }
            let slots0 = slot(id)
            let (l, rr) = fxRunAutomated(slots0, x) { cfgs[$0 % 64] }
            XCTAssertTrue(l.allSatisfy { $0.isFinite && abs($0) < 16 } && rr.allSatisfy { $0.isFinite }, "\(id)")
        }
    }
    func fxRunAutomated(_ s0: FXSlotConfig, _ bus: [Float], _ ctl: (Int) -> FXSlotConfig?) -> ([Float], [Float]) {
        var slots = [s0, FXSlotConfig(), FXSlotConfig(), FXSlotConfig()]
        let proc = TrackFXProcessor(); proc.prepare(slots: slots)
        var b = bus, sd = [Float](repeating: 0, count: bus.count), l = [Float](repeating: 0, count: bus.count), r = l
        let lfos = [LFOConfig](repeating: LFOConfig(), count: 3)
        var blk = 0
        b.withUnsafeMutableBufferPointer { bp in sd.withUnsafeMutableBufferPointer { sp in l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            var pos = 0
            while pos < bus.count { let f = min(256, bus.count - pos); if let c = ctl(blk) { slots[0] = c }
                proc.process(bp.baseAddress! + pos, frames: f, outL: lp.baseAddress! + pos, outR: rp.baseAddress! + pos, slots: slots, lfos: lfos, track: 0, panGainL: 1, panGainR: 1, bpm: 120, music: DLMusic(), side: UnsafePointer(sp.baseAddress! + pos))
                pos += f; blk += 1 } } } } }
        return (l, r)
    }
    func testModeSwitchingEveryBlockStaysFiniteAndContinuous() {
        let x = sine(220, 256 * 120, amp: 0.3)
        let (l, _) = fxRunAutomated(slot("tapesat2"), x) { slot(Self.ids[$0 % 4]) }
        XCTAssertTrue(l.allSatisfy { $0.isFinite && abs($0) < 4 })
        // a long run with a switch every 20 blocks: the 20 ms cross-fade keeps the step between samples small
        let (l2, _) = fxRunAutomated(slot("tapesat2"), x) { slot(Self.ids[($0 / 20) % 4]) }
        var worst: Float = 0; for i in 1..<l2.count { worst = max(worst, abs(l2[i] - l2[i - 1])) }
        XCTAssertLessThan(worst, 0.9)
    }
    // (zero heap allocations per block is measured with the LD_PRELOAD malloc counter: `distortion-lab noalloc`, run by check.sh)

    // MARK: TAPE SATURATION
    func testTapeIsLinearAtLowLevelCalibratedAtReferenceAndSaturatesSmoothly() {
        let lo = sineTest("tapesat2", [:], f: 1000, ampDB: -50), mid = sineTest("tapesat2", [:], f: 1000, ampDB: -30)
        XCTAssertEqual(lo.gain, mid.gain, accuracy: 0.05)
        XCTAssertLessThan(mid.thd, 0.02)
        let ref = sineTest("tapesat2", ["DRIVE": 40], f: 1000, ampDB: -20)          // DRIVE 40 = +6 dB over reference: peak at −14 dBFS tape level
        XCTAssertLessThan(ref.thd, 1.5); XCTAssertGreaterThan(ref.thd, 0.05)
        var last = 0.0
        for d in [0.0, 25, 50, 75, 100] { let t = sineTest("tapesat2", ["DRIVE": d], f: 1000, ampDB: -14).thd; XCTAssertGreaterThan(t, last - 1e-6, "THD grows with DRIVE"); last = t }
        // odd, memoryless: even harmonics ≈ nothing, no DC
        let r = sineTest("tapesat2", ["DRIVE": 70], f: 220, ampDB: -12)
        XCTAssertLessThan(r.h[0], -100); XCTAssertLessThan(r.h[2], -100)
    }
    func testTapeTrebleSaturatesBeforeMidrangeAndFocusMovesIt() {
        func comp(_ f: Double, _ ov: [String: Double]) -> Double { sineTest("tapesat2", ov, f: f, ampDB: -8).gain - sineTest("tapesat2", ov, f: f, ampDB: -50).gain }
        XCTAssertLessThan(comp(10000, [:]), comp(1000, [:]) - 2, "SOL-style: 10 kHz compresses ≥ 2 dB more than 1 kHz at the same level \(comp(10000, [:])) \(comp(1000, [:]))")
        XCTAssertLessThan(comp(60, ["FOCUS": 0]), comp(1000, ["FOCUS": 0]) - 1.5, "FOCUS bass-first: the low end compresses first")
        XCTAssertLessThan(comp(10000, ["FOCUS": 100]), comp(10000, ["FOCUS": 50]) - 1, "FOCUS treble-first squashes the top harder")
    }
    func testTapeBiasUnderAddsLowLevelCrossoverOverCleansUp() {
        let nominal = sineTest("tapesat2", ["BIAS": 50], f: 1000, ampDB: -26).thd
        let under = sineTest("tapesat2", ["BIAS": 0], f: 1000, ampDB: -26).thd
        XCTAssertLessThan(nominal, 0.2); XCTAssertGreaterThan(under, 3, "under-biased tape has a dead zone: crossover distortion at low level")
        let hotNominal = sineTest("tapesat2", ["BIAS": 50], f: 1000, ampDB: -8).thd
        let hotOver = sineTest("tapesat2", ["BIAS": 100], f: 1000, ampDB: -8).thd
        XCTAssertLessThan(hotOver, hotNominal, "over-bias lowers distortion at the same level")
        XCTAssertGreaterThan(sineTest("tapesat2", ["BIAS": 100], f: 10000, ampDB: -40).gain, -20)
        let flat = sineTest("tapesat2", ["BIAS": 100], f: 10000, ampDB: -40).gain - sineTest("tapesat2", ["BIAS": 100], f: 1000, ampDB: -40).gain
        XCTAssertLessThan(flat, -2.5, "over-bias costs treble sensitivity")
    }
    func testTapeIsPristineUnlikeSR1() {
        // no hiss, no wow / flutter, no head bump: the machine is not part of this effect
        XCTAssertEqual(mono("tapesat2", ["MIX": 100], [Float](repeating: 0, count: 48000)).map { abs($0) }.max()!, 0)
        let sine1 = sine(1000, 48000 + 8000, amp: 0.05)
        let y = mono("tapesat2", ["MIX": 100, "DRIVE": 20], sine1)
        XCTAssertLessThan(amp(y, 1000 + 4, 8000, 56000) / amp(y, 1000, 8000, 56000), 1e-3, "no flutter sidebands")
        let resp = (try? [50.0, 100, 1000, 8000, 12000].map { sineTest("tapesat2", ["DRIVE": 20], f: $0, ampDB: -45).gain }) ?? []
        XCTAssertLessThan((resp.max() ?? 0) - (resp.min() ?? 0), 0.1, "flat small-signal response: no head bump, no gap loss")
        let t = SR1Tape(); t.prepare(sampleRate: 48000)
        var l = [Float](repeating: 0, count: 48128), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            var p = 0; while p < 48128 { t.process(lp.baseAddress! + p, rp.baseAddress! + p, frames: 256, sampleRate: 48000, on: true, drive: 0.4, speed: .ips15); p += 256 } } }
        XCTAssertGreaterThan(rms(l, 24000), 1e-5, "SR-1 on silence = tape hiss; TAPE SAT on silence = exactly nothing")
    }
    func testTapeChannelsAreIndependentAndAntiPhaseSurvives() {
        let n = 16000
        let (l, r) = run(slot("tapesat2", ["MIX": 100, "DRIVE": 80]), [Float](repeating: 0, count: n), side: sine(300, n, amp: 0.2))
        var ab = 0.0, aa = 0.0, bb = 0.0; for i in 6000..<n { ab += Double(l[i] * r[i]); aa += Double(l[i] * l[i]); bb += Double(r[i] * r[i]) }
        XCTAssertEqual(ab / (aa * bb).squareRoot(), -1, accuracy: 1e-5)
        let (l2, r2) = run(slot("tapesat2", ["MIX": 100, "DRIVE": 80]), sine(300, n, amp: 0.2), side: sine(300, n, amp: 0.2))
        XCTAssertEqual(r2[6000...].map { abs($0) }.max()!, 0, accuracy: 1e-12); XCTAssertGreaterThan(l2[6000...].map { abs($0) }.max()!, 0.1)
    }

    // MARK: DISTORTION
    func testDistortionSymAddsEvenHarmonicsClipSharpensAndTightKeepsChordsClear() {
        let sym0 = sineTest("dist2", ["SYM": 0], f: 220, ampDB: -12), sym1 = sineTest("dist2", ["SYM": 100], f: 220, ampDB: -12)
        XCTAssertLessThan(sym0.h[0], -90); XCTAssertGreaterThan(sym1.h[0], -30, "SYM brings H2")
        let soft = sineTest("dist2", ["CLIP": 0, "DRIVE": 60], f: 220, ampDB: -12), hard = sineTest("dist2", ["CLIP": 100, "DRIVE": 60], f: 220, ampDB: -12)
        XCTAssertGreaterThan(hard.h[4], soft.h[4] + 3, "a harder knee has more high harmonics")
        let power = chord(48000, amp: 0.2, notes: [82.41, 123.47])
        let loose = roughness(mono("dist2", ["TIGHT": 0, "DRIVE": 60, "BODY": 0], power), notes: [82.41, 123.47])
        let tight = roughness(mono("dist2", ["TIGHT": 80, "DRIVE": 60, "BODY": 0], power), notes: [82.41, 123.47])
        XCTAssertLessThan(tight, loose - 3, "TIGHT keeps a power chord from turning to intermodulation sludge")
    }
    func testDistortionBodyKeepsTheLowEnd() {
        let bass = chord(48000, amp: 0.3, notes: [41.2])
        func low(_ ov: [String: Double]) -> Double { let y = mono("dist2", ov, bass); var s = 0.0; for i in 8000..<40000 { s += Double(y[i] * y[i]) }; return s }
        XCTAssertGreaterThan(db(low(["BODY": 100, "TIGHT": 70, "DRIVE": 70]).squareRoot()), db(low(["BODY": 0, "TIGHT": 70, "DRIVE": 70]).squareRoot()) + 3)
    }
    func testDistortionAliasingStaysLowEvenAtHighDriveAndHighNotes() {
        for f in [5011.0, 8009.0] {
            let n = 8000 + 32768; let y = mono("dist2", ["DRIVE": 75], sine(f, n, amp: 0.25))
            var re = (0..<16384).map { i -> Double in let p = 2 * Double.pi * Double(i) / 16384; return Double(y[8000 + i]) * (0.35875 - 0.48829 * cos(p) + 0.14128 * cos(2 * p) - 0.01168 * cos(3 * p)) }, im = [Double](repeating: 0, count: 16384)
            fftInPlace(&re, &im)
            var on = 0.0, off = 0.0; let bin = sr / 16384
            for k in 1..<8192 { let fr = Double(k) * bin; if fr > 20000 { break }; let e = re[k] * re[k] + im[k] * im[k]; let h = (fr / f).rounded(); if h >= 1 && abs(fr - h * f) <= 4 * bin { on += e } else { off += e } }
            XCTAssertLessThan(10 * log10(off / (on + off)), f < 6000 ? -55 : -35, "alias at \(f) Hz")
        }
    }
    func testDistortionLoudnessIsCompensatedAcrossDrive() {
        let c = chord(48000, amp: 0.075)
        let levels = [0.0, 25, 50, 75, 100].map { kRMS(mono("dist2", ["DRIVE": $0], c), 8000) }
        XCTAssertLessThan(db(levels.max()! / levels.min()!), 3.0, "DRIVE changes density, not volume (K-weighted) \(levels.map { db($0) })")
    }

    func testCrushDriveIsLoudnessCompensatedThroughTheConverter() {
        let c = chord(48000, amp: 0.075)
        let levels = [0.0, 25, 33.3, 50, 75, 100].map { kRMS(mono("crush2", ["BITS": 60, "RATE": 100, "DRIVE": $0], c), 8000) }
        XCTAssertLessThan(db(levels.max()! / levels.min()!), 3.0, "DRIVE into the converter changes the grit, not the volume \(levels.map { db($0) })")
    }

    // MARK: FUZZ
    func testFuzzHasEvenHarmonicsTouchSensitivityAndStarvationGates() {
        let r = sineTest("fuzz2", [:], f: 220, ampDB: -12)
        XCTAssertGreaterThan(r.h[0], -20, "asymmetric stages: strong second harmonic (the octave-ish fuzz)")
        let g1 = sineTest("fuzz2", [:], f: 220, ampDB: -40).gain - 40, g2 = sineTest("fuzz2", [:], f: 220, ampDB: -10).gain - 10
        XCTAssertGreaterThan(g2 - g1, 10, "the fuzz answers how hard you play (not a square-wave machine)")
        let pluck = (0..<96000).map { i -> Float in Float(0.35 * sin(2 * Double.pi * 220 * Double(i) / 48000) * exp(-Double(i) / 48000 / 0.22)) }
        func gateTime(_ ov: [String: Double]) -> Double {
            let y = mono("fuzz2", ov, pluck); let pk = y.map { abs($0) }.max()!
            for i in stride(from: 4800, to: y.count - 480, by: 480) { if y[i..<(i + 480)].map({ abs($0) }).max()! < pk * 0.00316 { return Double(i) / 48000 } }
            return 2
        }
        XCTAssertLessThan(gateTime(["STARVE": 100, "BIAS": 20]), gateTime(["STARVE": 0, "BIAS": 50]) - 0.1, "a starved fuzz gates its decay earlier")
    }
    func testFuzzCleansUpWithLowGainAndIsBoundedAtTheTop() {
        let clean = sineTest("fuzz2", ["GAIN": 0], f: 220, ampDB: -30).thd, hot = sineTest("fuzz2", ["GAIN": 100], f: 220, ampDB: -30).thd
        XCTAssertLessThan(clean, hot / 3)
        XCTAssertLessThan(mono("fuzz2", ["GAIN": 100, "LEVEL": 100], sine(110, 24000, amp: 1))[4000...].map { abs($0) }.max()!, 2.5)
    }

    // MARK: BIT CRUSH
    func crushKnobs(bits: Double, rate: Double = 100, extra: [String: Double] = [:]) -> [String: Double] {
        var o: [String: Double] = ["BITS": (bits - 1) / 15 * 100, "RATE": rate, "DRIVE": 100.0 / 3, "MIX": 100]; for (k, v) in extra { o[k] = v }; return o
    }
    func testCrushQuantisesToExactlyTheRequestedBitDepth() {
        for bits in [2.0, 4, 6, 8, 12] {
            let step = pow(2.0, 1 - bits)
            let y = mono("crush2", crushKnobs(bits: bits), sine(441, 20000, amp: 0.9))
            for v in y[2000...] { XCTAssertEqual(Double(v) / step, (Double(v) / step).rounded(), accuracy: 1e-3, "\(bits) bit: every output is a multiple of \(step)") }
            XCTAssertLessThanOrEqual(Set(y[2000...].map { Int(($0 * 1e7).rounded()) }).count, Int(pow(2.0, bits)) + 1)
        }
        // SNR of the quantiser itself: 6.02·N + 1.76 dB for a full-scale sine
        for bits in [6.0, 8, 10] {
            let x = sine(997, 8000 + 32768, amp: pow(10, -1.0 / 20)); let y = mono("crush2", crushKnobs(bits: bits), x)
            var ns = 0.0, ss = 0.0; for i in 8000..<(8000 + 32768) { let e = Double(y[i] - x[i]); ns += e * e; ss += Double(x[i] * x[i]) }
            XCTAssertEqual(10 * log10(ss / ns), 6.02 * bits + 1.76 - 1, accuracy: 1.5)
        }
    }
    func testCrushHoldsForExactlyTheRequestedNumberOfSamples() {
        let y = mono("crush2", crushKnobs(bits: 16, rate: 75), sine(440, 16000, amp: 0.5))         // 12 kHz = every 4th sample
        var i = 4001; while y[i] == y[i - 1] { i += 1 }                     // first hold boundary after settling
        while i + 4 < 15000 { XCTAssertEqual(y[i], y[i + 1]); XCTAssertEqual(y[i], y[i + 2]); XCTAssertEqual(y[i], y[i + 3]); i += 4 }
        var changes = 0; for k in 4001..<15000 where y[k] != y[k - 1] { changes += 1 }
        XCTAssertEqual(Double(changes), 11000.0 / 4, accuracy: 3)
        // a fractional ratio is exact on average: 48000 / 5000 Hz = 9.6 samples per hold
        let rate5k = 100 - 100 * log2(48000.0 / 5000) / 8
        let z = mono("crush2", crushKnobs(bits: 16, rate: rate5k), sine(110, 48000, amp: 0.5))
        var holds = 0; for k in 4001..<48000 where z[k] != z[k - 1] { holds += 1 }
        XCTAssertEqual(Double(holds), 43999 / 9.6, accuracy: 120)
    }
    func testCrushIsDeterministicStereoCoherentAndDitherDecorrelates() {
        let x = sine(330, 12000, amp: 0.4), s = sine(550, 12000, amp: 0.2)
        let a = run(slot("crush2", crushKnobs(bits: 6, rate: 60)), x, side: s), b = run(slot("crush2", crushKnobs(bits: 6, rate: 60)), x, side: s)
        XCTAssertEqual(a.0, b.0); XCTAssertEqual(a.1, b.1)
        // coherent clock: at RATE 75 (12 kHz) both channels change value only on every 4th sample, on the same samples
        let (l4, r4) = run(slot("crush2", crushKnobs(bits: 10, rate: 75)), x, side: s)
        var first = 4001; while l4[first] == l4[first - 1] && r4[first] == r4[first - 1] { first += 1 }
        for i in 4001..<11000 { if (i - first) % 4 != 0 { XCTAssertEqual(l4[i], l4[i - 1]); XCTAssertEqual(r4[i], r4[i - 1]) } }
        let d = sineTest("crush2", crushKnobs(bits: 8, extra: ["DITHER": 100, "DRIVE": 100.0 / 3 + 20]), f: 997, ampDB: -50).thd
        let nd = sineTest("crush2", crushKnobs(bits: 8, extra: ["DITHER": 0, "DRIVE": 100.0 / 3 + 20]), f: 997, ampDB: -50).thd
        XCTAssertLessThan(d, nd / 3, "TPDF dither turns signal-correlated quantisation distortion into noise")
    }
    func testCrushLowestResolutionIsSafeAndSilenceStaysSilent() {
        let y = mono("crush2", ["BITS": 0, "RATE": 0, "DRIVE": 100, "MIX": 100], sine(220, 20000, amp: 0.9))
        XCTAssertTrue(y.allSatisfy { $0.isFinite && abs($0) <= 1.0001 })
        XCTAssertEqual(mono("crush2", ["BITS": 0, "MIX": 100], [Float](repeating: 0, count: 5000)).map { abs($0) }.max()!, 0)
        XCTAssertEqual(mono("crush2", crushKnobs(bits: 4), [Float](repeating: 0.01, count: 5000))[4000], 0, "mid-tread: a DC offset below half a step vanishes")
    }
    func testCrushFilterRemovesFoldover() {
        let rk = 100 - 100 * log2(48.0 / 8) / 8
        func folded(_ fl: Double) -> Double { amp(mono("crush2", crushKnobs(bits: 16, rate: rk, extra: ["FILTER": fl]), sine(6500, 8000 + 32768, amp: 0.4)), 1500, 8000, 40768) }
        XCTAssertGreaterThan(folded(0), 0.3, "raw foldover: a 6.5 kHz tone sampled at 8 kHz comes back at 1.5 kHz")
        XCTAssertLessThan(folded(100), folded(0) * 0.1)
    }

    // MARK: sample rates, sweeps, compatibility
    func testBehaviourHoldsAcrossSampleRates() {
        for id in ["tapesat2", "dist2", "fuzz2"] {
            let a = sineTest(id, [:], f: 1000, ampDB: -12, rate: 44100).thd, b = sineTest(id, [:], f: 1000, ampDB: -12, rate: 48000).thd, c = sineTest(id, [:], f: 1000, ampDB: -12, rate: 96000).thd
            XCTAssertEqual(a, b, accuracy: max(0.5, b * 0.12), id); XCTAssertEqual(c, b, accuracy: max(1.0, b * 0.35), id)
        }
        let q44 = mono("crush2", crushKnobs(bits: 8), sine(440, 12000, amp: 0.5, rate: 44100), rate: 44100)
        XCTAssertTrue(q44.allSatisfy { $0.isFinite })
    }
    func testDriveSweepHasNoClicks() {
        for id in ["tapesat2", "dist2", "fuzz2"] {
            let n = 96000, x = sine(220, n, amp: 0.2)
            let (l, _) = fxRunAutomated(slot(id), x) { b in let d = Double(b) / 375 * 100; return self.slot(id, [id == "fuzz2" ? "GAIN" : "DRIVE": d]) }
            var worst: Float = 0; for i in 8001..<n { worst = max(worst, abs(l[i] - l[i - 1])) }
            // the steady outputs at the end points bound the natural slope
            let hi = mono(id, [id == "fuzz2" ? "GAIN" : "DRIVE": 100], x), lo = mono(id, [id == "fuzz2" ? "GAIN" : "DRIVE": 0], x)
            var nat: Float = 0; for i in 8001..<n { nat = max(nat, abs(hi[i] - hi[i - 1]), abs(lo[i] - lo[i - 1])) }
            XCTAssertLessThan(worst, nat * 1.6 + 0.01, id)
        }
    }
    func testOldProjectsKeepTheirModes() {
        let old = #"{"type":"distortion","params":{"DRIVE":60,"MIX":50}}"#.data(using: .utf8)!
        let c = try! JSONDecoder().decode(FXSlotConfig.self, from: old)
        XCTAssertEqual(c.mode, "soft"); XCTAssertEqual(fxMode("distortion", c.mode)?.id, "soft")
        XCTAssertEqual(fxMode("distortion", "")?.id, "soft")
        for id in ["soft", "tapesat", "waveshaper", "fuzz"] { XCTAssertEqual(fxMode("distortion", id)?.id, id); XCTAssertLessThan(dsFamilyCode(id), 0) }
        XCTAssertEqual(fxType("distortion")?.modes.first?.id, "tapesat2", "a fresh slot starts on the new family")
        XCTAssertNotNil(fxType("bit-crusher"))                                              // the first crusher type still decodes and plays
        let legacyParams = fxParams("distortion", "tapesat"); XCTAssertEqual(legacyParams, ["SAT", "BIAS", "TONE", "MIX"])
    }
    func testLegacyProcessorsAreUntouchedAndDeterministic() {
        let x = chord(24000)
        for m in ["soft", "tapesat", "waveshaper", "fuzz"] { XCTAssertEqual(mono(m, ["MIX": 100], x), mono(m, ["MIX": 100], x), m) }
        for m in ["sampleonly", "bitonly", "both", "lofisat"] {
            var s = FXSlotConfig(type: "bit-crusher", mode: m, params: [:]); for n in fxParams("bit-crusher", m) { s.params[n] = 50 }
            for k in FXParam.allCases { s.runtimeParams[k.rawValue] = s.params[fxParamName(k)] ?? 50 }
            XCTAssertEqual(run(s, x).0, run(s, x).0, m)
        }
    }
}
