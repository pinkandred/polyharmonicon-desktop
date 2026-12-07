import Foundation

// ------------------------------------------------------------
//  The four engines of the distortion family. Each writes the WET signal only (the wrapper in DistortionFamily.swift does MIX, the latency-matched
//  dry path and engine switching). All engines process a chunk (≤ 256 frames) of ONE channel at a time and carry per-channel state for two channels;
//  controls are smoothed every 32 frames (no zipper) and snap exactly onto their targets.
// ------------------------------------------------------------

class DSEngine {
    let sr: Double
    init(sr: Double) { self.sr = sr }
    var latency: Int { 0 }
    func control(_ P: (FXParam) -> Double) {}
    func process(_ c: Int, _ x: UnsafePointer<Float>, _ y: UnsafeMutablePointer<Float>, _ n: Int) {}
    func reset() {}
    func rearm() {}
    static let sub = 32
}

/// TONE (bipolar tilt, 50 = flat): a high shelf at 3 kHz, −9 dB … 0 … +6 dB.
struct DSTilt {
    var bq = DSBiquad(); var sm = DSSmooth(); var applied: Float = 99
    mutating func apply(_ tone: Float, _ fs: Double) {
        let t = sm.step(tone, 0.3)
        if abs(t - applied) > 1e-4 {
            let db = t < 50 ? Double(t - 50) / 50 * 9 : Double(t - 50) / 50 * 6
            bq.highShelf(3000, db, fs); applied = t
        }
    }
    @inline(__always) mutating func run(_ x: Float) -> Float { bq.run(x) }
    mutating func reset() { bq.reset(); sm.rearm(); applied = 99 }
}

// =====================================================================================================================
//  TAPE SATURATION — the recording medium, deliberately overdriven (no machine: no transport, hiss, head response).
//  record emphasis (FOCUS) → [dead zone: under-bias] → saturating medium curve (KNEE, over-bias hardens it) → exact inverse emphasis → over-bias HF loss.
//  2× oversampled. Channels are processed independently (an odd, memoryless curve keeps anti-phase content anti-phase).
// =====================================================================================================================
final class DSTapeEngine: DSEngine {
    private struct Ch {
        var os = DSOversampler(factor: DSTuning.tapeFactor)
        var preLF = DSBiquad(), preHF = DSBiquad(), postLF = DSBiquad(), postHF = DSBiquad(), cut = DSBiquad()
        var tilt = DSTilt()
        var drive = DSSmooth(), knee = DSSmooth(), bias = DSSmooth(), focus = DSSmooth(), level = DSSmooth()
        var lastLF: Float = 99, lastHF: Float = 99, lastCut: Float = 99
    }
    private var ch = [Ch(), Ch()]
    private var tDrive: Float = 0, tKnee: Float = 2.4, tBias: Float = 0, tFocus: Float = 0, tTone: Float = 50, tLevel: Float = 0
    private let out: UnsafeMutablePointer<Float>
    private let mem = RVMemory()
    private static let ref: Float = 0.125          // reference tape level: −18 dBFS peak
    private static let satS: Float = 7             // saturation at 7× reference (+17 dB, the 456-class figure)
    override var latency: Int { ch[0].os.latency }
    override init(sr: Double) { out = mem.floats(DSOversampler.chunk); super.init(sr: sr) }
    override func control(_ P: (FXParam) -> Double) {
        tDrive = Float(DSMap.tapeDriveDB(P(.drive))); tKnee = Float(DSMap.tapeKneeP(P(.knee))); tBias = Float(DSMap.tapeBias(P(.bias)))
        tFocus = Float(DSMap.tapeFocus(P(.focus))); tTone = Float(rvClamp(P(.tone), 0, 100)); tLevel = Float(DSMap.levelDB(P(.level)))
    }
    override func reset() { for c in 0..<2 { ch[c].os.reset(); ch[c].preLF.reset(); ch[c].preHF.reset(); ch[c].postLF.reset(); ch[c].postHF.reset(); ch[c].cut.reset(); ch[c].tilt.reset()
        ch[c].lastLF = 99; ch[c].lastHF = 99; ch[c].lastCut = 99 } }
    override func rearm() { for c in 0..<2 { ch[c].drive.rearm(); ch[c].knee.rearm(); ch[c].bias.rearm(); ch[c].focus.rearm(); ch[c].level.rearm() } }

    override func process(_ c: Int, _ x: UnsafePointer<Float>, _ y: UnsafeMutablePointer<Float>, _ n: Int) {
        let F = ch[c].os.factor, fs2 = sr * Double(F)
        let w = ch[c].os.up(x, n)
        var base = 0
        while base < n {
            let len = min(DSEngine.sub, n - base)
            let drv = ch[c].drive.step(tDrive, 0.3), kn = ch[c].knee.step(tKnee, 0.3), bs = ch[c].bias.step(tBias, 0.3), fc = ch[c].focus.step(tFocus, 0.3)
            // controls → physics
            let under = max(0, -bs), over = max(0, bs)
            let p = kn + 1.2 * over
            let dz = 0.25 * under
            let hfDB = 6 + 12 * max(0, fc) - 6 * max(0, -fc), lfDB = 9 * max(0, -fc), cutDB = -6 * over
            if abs(hfDB - ch[c].lastHF) > 1e-3 { ch[c].preHF.highShelf(6500, Double(hfDB), fs2); ch[c].postHF.highShelf(6500, Double(-hfDB), fs2); ch[c].lastHF = hfDB }
            if abs(lfDB - ch[c].lastLF) > 1e-3 { ch[c].preLF.lowShelf(90, Double(lfDB), fs2); ch[c].postLF.lowShelf(90, Double(-lfDB), fs2); ch[c].lastLF = lfDB }
            if abs(cutDB - ch[c].lastCut) > 1e-3 { ch[c].cut.highShelf(9000, Double(cutDB), fs2); ch[c].lastCut = cutDB }
            let dr = powf(10, drv / 20), invP = 1 / p, ref = DSTapeEngine.ref, s = DSTapeEngine.satS
            let invRef = 1 / ref
            for i in (F * base)..<(F * (base + len)) {
                var v = w[i]
                v = ch[c].preHF.run(ch[c].preLF.run(v)) * invRef                  // emphasis, in reference units
                if dz > 0 { let a = v * v; v *= a / (a + dz * dz) }                // dead zone (absolute: DRIVE shrinks it)
                let u = v * dr
                let a = abs(u) / s
                var o: Float
                if a < 1e-3 { o = u } else { o = u / powf(1 + powf(a, p), invP) }
                o = o / dr * ref
                o = ch[c].postLF.run(ch[c].postHF.run(o))                          // exact inverse emphasis
                if over > 0 { o = ch[c].cut.run(o) }
                w[i] = o
            }
            base += len
        }
        ch[c].os.down(n, out)
        let lv = powf(10, (ch[c].level.step(tLevel, 0.3) + DSLoud.tape(tDrive)) / 20)
        ch[c].tilt.apply(tTone, sr)
        for i in 0..<n { y[i] = dsSafe(ch[c].tilt.run(out[i]) * lv) }
    }
}

// =====================================================================================================================
//  DISTORTION — the general-purpose aggressive processor. A conditioning high-pass (TIGHT) in front of a smooth clipper whose knee runs from a
//  rounded diode-like corner to a near-hard op-amp clip (CLIP), asymmetry (SYM), the low band of the dry signal blended back after clipping (BODY).
//  Filter → memoryless nonlinearity → filter, as in the analysed pedal circuits (Yeh, Abel & Smith, DAFx-07). 4× oversampled.
// =====================================================================================================================
final class DSDistEngine: DSEngine {
    private struct Ch {
        var os = DSOversampler(factor: DSTuning.distFactor)
        var hp = DSBiquad(), hp2 = DSBiquad(), bodyLP = DSBiquad(), bodyLP2 = DSBiquad()
        var tilt = DSTilt()
        var drive = DSSmooth(), clip = DSSmooth(), tight = DSSmooth(), body = DSSmooth(), sym = DSSmooth(), level = DSSmooth()
        var lastTight: Float = -1
        var dcZ: Float = 0
        var bodyRing = [Float](repeating: 0, count: 64); var bw = 0
    }
    private var ch = [Ch(), Ch()]
    private var tDrive: Float = 0, tClip: Float = 2, tTight: Float = 40, tBody: Float = 0, tTone: Float = 50, tSym: Float = 0, tLevel: Float = 0
    private let pre: UnsafeMutablePointer<Float>, out: UnsafeMutablePointer<Float>, trk: UnsafeMutablePointer<Float>
    private let mem = RVMemory()
    override var latency: Int { ch[0].os.latency }
    override init(sr: Double) { pre = mem.floats(DSOversampler.chunk); out = mem.floats(DSOversampler.chunk); trk = mem.floats(64); super.init(sr: sr) }
    override func control(_ P: (FXParam) -> Double) {
        tDrive = Float(DSMap.distDriveDB(P(.drive))); tClip = Float(DSMap.distClipP(P(.clip))); tTight = Float(DSMap.distTightHz(P(.tight)))
        tBody = Float(rvClamp(P(.body), 0, 100) / 100); tTone = Float(rvClamp(P(.tone), 0, 100)); tSym = Float(rvClamp(P(.sym), 0, 100) / 100)
        tLevel = Float(DSMap.levelDB(P(.level)))
    }
    override func reset() { for c in 0..<2 { ch[c].os.reset(); ch[c].hp.reset(); ch[c].hp2.reset(); ch[c].bodyLP.reset(); ch[c].bodyLP2.reset(); ch[c].tilt.reset(); ch[c].lastTight = -1
        ch[c].dcZ = 0; for i in 0..<64 { ch[c].bodyRing[i] = 0 } } }
    override func rearm() { for c in 0..<2 { ch[c].drive.rearm(); ch[c].clip.rearm(); ch[c].tight.rearm(); ch[c].body.rearm(); ch[c].sym.rearm(); ch[c].level.rearm() } }

    override func process(_ c: Int, _ x: UnsafePointer<Float>, _ y: UnsafeMutablePointer<Float>, _ n: Int) {
        let kdc = Float(1 - exp(-2 * Double.pi * 12 / sr))
        // pass 1 (1×): smoothed controls per sub-block, TIGHT high-pass, the low band kept for BODY
        var base = 0, sb = 0
        while base < n {
            let len = min(DSEngine.sub, n - base)
            trk[sb] = ch[c].drive.step(tDrive, 0.3); trk[8 + sb] = ch[c].clip.step(tClip, 0.3); trk[16 + sb] = ch[c].sym.step(tSym, 0.3)
            _ = ch[c].body.step(tBody, 0.3)
            let th = ch[c].tight.step(tTight, 0.3)
            if abs(th - ch[c].lastTight) > 0.01 {
                ch[c].hp.highpass(Double(th), 0.6, sr); ch[c].hp2.highpass(Double(th), 0.9, sr)
                if ch[c].lastTight < 0 { ch[c].bodyLP.lowpass(160, 0.6, sr); ch[c].bodyLP2.lowpass(160, 0.9, sr) }
                ch[c].lastTight = th
            }
            for i in base..<(base + len) {
                let v = dsSafe(x[i])
                pre[i] = ch[c].hp2.run(ch[c].hp.run(v))
                ch[c].bodyRing[ch[c].bw & 63] = ch[c].bodyLP2.run(ch[c].bodyLP.run(v))        // low band of the dry signal
                ch[c].bw += 1
            }
            base += len; sb += 1
        }
        // pass 2 (oversampled): drive → smooth clipper
        let F = ch[c].os.factor, lat = ch[c].os.latency
        let w = ch[c].os.up(pre, n)
        base = 0; sb = 0
        while base < n {
            let len = min(DSEngine.sub, n - base)
            let g = powf(10, trk[sb] / 20), p = trk[8 + sb], sym = trk[16 + sb], invP = 1 / p
            let off = 0.55 * sym                                    // asymmetry: shifts the operating point on the curve
            let fOff: Float = off == 0 ? 0 : off / powf(1 + powf(off, p), invP)
            for i in (F * base)..<(F * (base + len)) {
                let u = w[i] * g + off
                let a = abs(u)
                let s = a < 1e-4 ? u : u / powf(1 + powf(a, p), invP)
                w[i] = (s - fOff) * 0.5
            }
            base += len; sb += 1
        }
        ch[c].os.down(n, out)
        // BODY (delayed to match the oversampler), DC blocker, TONE, makeup
        let lv = powf(10, (ch[c].level.step(tLevel, 0.3) + DSLoud.dist(tDrive, tClip)) / 20)
        let bodyG = ch[c].body.v * 0.9
        ch[c].tilt.apply(tTone, sr)
        for i in 0..<n {
            let idx = (ch[c].bw - n + i - lat + 1024) & 63
            var o = out[i] + bodyG * ch[c].bodyRing[idx]
            ch[c].dcZ += kdc * (o - ch[c].dcZ); o -= ch[c].dcZ
            y[i] = dsSafe(ch[c].tilt.run(o) * lv)
        }
    }
}

// =====================================================================================================================
//  FUZZ — two cascaded asymmetric conduction stages: the positive side rounds into saturation, the negative side cuts off at −m (CUT). BIAS moves the
//  operating point, STARVE lets loudness pull it toward cut-off (supply sag: gating, sputter, dynamic compression), an input coupling high-pass (TIGHT)
//  and an inter-stage high-pass keep it from turning to mud, OCT blends in the rectified signal. Low GAIN is the cleanup region (the stages are not
//  saturating), high GAIN is a square-ish rip. 4× oversampled.
// =====================================================================================================================
final class DSFuzzEngine: DSEngine {
    private struct Ch {
        var os = DSOversampler(factor: DSTuning.fuzzFactor)
        var hp = DSBiquad(), lp = DSBiquad(), hpOut = DSBiquad(), lpOut = DSBiquad()
        var tilt = DSTilt()
        var gain = DSSmooth(), bias = DSSmooth(), starve = DSSmooth(), cut = DSSmooth(), tight = DSSmooth(), oct = DSSmooth(), level = DSSmooth()
        var lastTight: Float = -1
        var env: Float = 0, midZ: Float = 0
    }
    private var ch = [Ch(), Ch()]
    private var tGain: Float = 30, tBias: Float = 0, tStarve: Float = 0, tCut: Float = 0.5, tTone: Float = 50, tTight: Float = 120, tOct: Float = 0, tLevel: Float = 0
    private let pre: UnsafeMutablePointer<Float>, out: UnsafeMutablePointer<Float>, trk: UnsafeMutablePointer<Float>
    private let mem = RVMemory()
    override var latency: Int { ch[0].os.latency }
    override init(sr: Double) {
        pre = mem.floats(DSOversampler.chunk); out = mem.floats(DSOversampler.chunk); trk = mem.floats(64)
        super.init(sr: sr)
        for c in 0..<2 { ch[c].lp.lowpass(7000, 0.7, sr); ch[c].lpOut.lowpass(9000, 0.7, sr); ch[c].hpOut.highpass(25, 0.7, sr) }
    }
    override func control(_ P: (FXParam) -> Double) {
        tGain = Float(DSMap.fuzzGainDB(P(.gain))); let b = rvClamp(P(.bias), 0, 100); tBias = Float((b - 50) / 50 * (b < 50 ? 0.5 : 0.35))
        tStarve = Float(rvClamp(P(.starve), 0, 100) / 100); tCut = Float(0.9 - rvClamp(P(.cut), 0, 100) / 100 * 0.78)
        tTone = Float(rvClamp(P(.tone), 0, 100)); tTight = Float(DSMap.fuzzTightHz(P(.tight))); tOct = Float(rvClamp(P(.oct), 0, 100) / 100)
        tLevel = Float(DSMap.levelDB(P(.level)))
    }
    override func reset() { for c in 0..<2 { ch[c].os.reset(); ch[c].hp.reset(); ch[c].lp.reset(); ch[c].hpOut.reset(); ch[c].lpOut.reset(); ch[c].tilt.reset()
        ch[c].lastTight = -1; ch[c].env = 0; ch[c].midZ = 0 } }
    override func rearm() { for c in 0..<2 { ch[c].gain.rearm(); ch[c].bias.rearm(); ch[c].starve.rearm(); ch[c].cut.rearm(); ch[c].tight.rearm(); ch[c].oct.rearm(); ch[c].level.rearm() } }
    @inline(__always) private static func stage(_ u: Float, _ m: Float) -> Float { u >= 0 ? tanhf(u) : -m * tanhf(-u / m) }

    override func process(_ c: Int, _ x: UnsafePointer<Float>, _ y: UnsafeMutablePointer<Float>, _ n: Int) {
        let F = ch[c].os.factor, fs4 = sr * Double(F)
        // pass 1 (1×): smoothed controls per sub-block, coupling high-pass and fizz-tamer low-pass
        var base = 0, sb = 0
        while base < n {
            let len = min(DSEngine.sub, n - base)
            trk[sb] = ch[c].gain.step(tGain, 0.3); trk[8 + sb] = ch[c].bias.step(tBias, 0.3); trk[16 + sb] = ch[c].starve.step(tStarve, 0.3)
            trk[24 + sb] = ch[c].cut.step(tCut, 0.3); trk[32 + sb] = ch[c].oct.step(tOct, 0.3)
            let th = ch[c].tight.step(tTight, 0.3)
            if abs(th - ch[c].lastTight) > 0.01 { ch[c].hp.highpass(Double(th), 0.7, sr); ch[c].lastTight = th }
            for i in base..<(base + len) { pre[i] = ch[c].lp.run(ch[c].hp.run(dsSafe(x[i]))) }
            base += len; sb += 1
        }
        // pass 2 (4×): two asymmetric stages with the supply-sag follower
        let w = ch[c].os.up(pre, n)
        let aK = Float(1 - exp(-1 / (0.005 * fs4))), rK = Float(1 - exp(-1 / (0.12 * fs4))), midK = Float(1 - exp(-2 * Double.pi * 160 / fs4))
        base = 0; sb = 0
        var env = ch[c].env, midZ = ch[c].midZ
        while base < n {
            let len = min(DSEngine.sub, n - base)
            let g = powf(10, trk[sb] / 20), gs = sqrtf(g), bs = trk[8 + sb], sv = trk[16 + sb], m = trk[24 + sb], oc = trk[32 + sb]
            for i in (F * base)..<(F * (base + len)) {
                let v = w[i]
                let a = abs(v) * g
                env += (a > env ? aK : rK) * (a - env)
                let sag = sv * min(1, env * 0.25)
                let o1 = bs - sag
                var s = DSFuzzEngine.stage(v * gs + o1, m) - DSFuzzEngine.stage(o1, m)
                midZ += midK * (s - midZ); s -= midZ                                  // inter-stage coupling high-pass
                let o2 = bs * 0.5 - sag * 0.5
                s = DSFuzzEngine.stage(s * gs * 0.6 + o2, m) - DSFuzzEngine.stage(o2, m)
                if oc > 0 { s = s * (1 - oc) + abs(s) * oc }
                w[i] = s * 0.5
            }
            base += len; sb += 1
        }
        ch[c].env = abs(env) < 1e-20 ? 0 : env; ch[c].midZ = abs(midZ) < 1e-20 ? 0 : midZ
        ch[c].os.down(n, out)
        let lv = powf(10, (ch[c].level.step(tLevel, 0.3) + DSLoud.fuzz(tGain)) / 20)
        ch[c].tilt.apply(tTone, sr)
        for i in 0..<n { y[i] = dsSafe(ch[c].tilt.run(ch[c].lpOut.run(ch[c].hpOut.run(out[i]))) * lv) }
    }
}

// =====================================================================================================================
//  BIT CRUSH — intentional digital destruction, two independent mechanisms: sample-rate reduction (zero-order hold on a fractional clock, shared by both
//  channels) and amplitude quantisation (mid-tread rounding, fractional bit depths, optional TPDF dither). DRIVE sets the level into the converter (past full
//  scale it clips hard, as a converter does); FILTER is the anti-alias filter before the sampler — 0 = none (raw foldover is part of the sound).
//  No oversampling: aliasing is the mechanism here. Deterministic (the dither generator is seeded).
// =====================================================================================================================
final class DSCrushEngine: DSEngine {
    private struct Ch {
        var aa1 = DSBiquad(), aa2 = DSBiquad(), tilt = DSTilt()
        var phase: Double = 1, held: Float = 0
        var rng: UInt32 = 0x1234ABCD
        var drive = DSSmooth(), bits = DSSmooth(), rate = DSSmooth(), filt = DSSmooth(), dither = DSSmooth(), level = DSSmooth()
        var lastAA: Float = -1
    }
    private var ch = [Ch(), Ch()]
    private var tBits: Float = 8, tRate: Float = 12000, tDriveDB: Float = 0, tFilter: Float = 0, tDither: Float = 0, tTone: Float = 50, tLevel: Float = 0
    override init(sr: Double) { super.init(sr: sr); ch[1].rng = 0x9E3779B9 }
    override func control(_ P: (FXParam) -> Double) {
        tBits = Float(DSMap.crushBits(P(.bits))); tRate = Float(DSMap.crushRateHz(P(.rate), sr: sr)); tDriveDB = Float(DSMap.crushDriveDB(P(.drive)))
        tFilter = Float(rvClamp(P(.filter), 0, 100) / 100); tDither = Float(rvClamp(P(.dither), 0, 100) / 100); tTone = Float(rvClamp(P(.tone), 0, 100))
        tLevel = Float(DSMap.levelDB(P(.level)))
    }
    override func reset() { for c in 0..<2 { ch[c].aa1.reset(); ch[c].aa2.reset(); ch[c].tilt.reset(); ch[c].phase = 1; ch[c].held = 0; ch[c].lastAA = -1 } }
    override func rearm() { for c in 0..<2 { ch[c].drive.rearm(); ch[c].bits.rearm(); ch[c].rate.rearm(); ch[c].filt.rearm(); ch[c].dither.rearm(); ch[c].level.rearm() } }
    @inline(__always) private static func uniform(_ s: inout UInt32) -> Float { s = s &* 1664525 &+ 1013904223; return Float(s >> 8) * (1.0 / 16777216.0) }

    override func process(_ c: Int, _ x: UnsafePointer<Float>, _ y: UnsafeMutablePointer<Float>, _ n: Int) {
        var base = 0
        while base < n {
            let len = min(DSEngine.sub, n - base)
            let bits = ch[c].bits.step(tBits, 0.3), rate = ch[c].rate.step(tRate, 0.3), dr = powf(10, ch[c].drive.step(tDriveDB, 0.3) / 20)
            let fa = ch[c].filt.step(tFilter, 0.3), dth = ch[c].dither.step(tDither, 0.3)
            let lv = powf(10, (ch[c].level.step(tLevel, 0.3) + DSLoud.crush(tDriveDB)) / 20)
            let step = powf(2, 1 - bits), inc = Double(rate) / sr
            // anti-alias filter: cut-off slides from 2 × the new rate (barely there) to 0.45 × the new rate; 4th order
            let fc = min(Float(sr * 0.49), 2 * rate * powf(0.225, fa))                  // 2× the new rate (a whisper of filtering) → 0.45× it (a proper anti-alias filter)
            ch[c].tilt.apply(tTone, sr)
            if fa <= 0.001 { ch[c].aa1.reset(); ch[c].aa2.reset() }
            if abs(fc - ch[c].lastAA) > 1 { ch[c].aa1.lowpass(Double(fc), 0.54, sr); ch[c].aa2.lowpass(Double(fc), 1.31, sr); ch[c].lastAA = fc }
            for i in base..<(base + len) {
                var v = dsSafe(x[i]) * dr
                v = max(-1, min(1, v))                                                // converter overload
                if fa > 0.001 { v = ch[c].aa2.run(ch[c].aa1.run(v)) }
                ch[c].phase += inc
                if ch[c].phase >= 1 {
                    ch[c].phase -= 1
                    if ch[c].phase >= 1 { ch[c].phase = 0 }
                    var d: Float = 0
                    if dth > 0 { d = (DSCrushEngine.uniform(&ch[c].rng) - DSCrushEngine.uniform(&ch[c].rng)) * step * dth }   // TPDF, up to ±1 LSB
                    let q = floorf((v + d) / step + 0.5) * step
                    ch[c].held = max(-1, min(1, q))
                }
                y[i] = dsSafe(ch[c].tilt.run(ch[c].held) * lv)
            }
            base += len
        }
    }
}

/// Loudness compensation (dB) per mode: DRIVE changes the density of the sound, not its volume. Tables are measured (distortion_lab `gain`): K-weighted loudness
/// of the same chord at every DRIVE, relative to the control at its default. Linear interpolation.
enum DSLoud {
    static func interp(_ t: [Float], _ x: Float, _ lo: Float, _ hi: Float) -> Float {
        let f = max(0, min(1, (x - lo) / (hi - lo))) * Float(t.count - 1)
        let i = min(t.count - 2, Int(f)); return t[i] + (t[i + 1] - t[i]) * (f - Float(i))
    }
    static func tape(_ driveDB: Float) -> Float { interp(tapeT, driveDB, -6, 24) }
    static func dist(_ driveDB: Float, _ p: Float) -> Float {
        let knob = max(0, min(100, logf(max(p, 1.5) / 1.5) / logf(8) * 100))                                    // CLIP knob back from the exponent
        let clipTerm: Float = knob < 40 ? 1.8 * (1 - knob / 40) : -0.7 * (knob - 40) / 60
        return interp(distT, driveDB, 0, 42) + clipTerm
    }
    static func fuzz(_ gainDB: Float) -> Float { interp(fuzzT, gainDB, 6, 46) }
    /// DRIVE into the converter: 1:1 in dB until the converter overloads, then the clipped (square-ish) output grows more slowly (distortion_lab `crushdrive`).
    static func crush(_ driveDB: Float) -> Float { interp(crushT, driveDB, -12, 24) }
    static var tapeT: [Float] = [0.07, 0.20, 0.71, 1.76, 3.79, 6.71, 10.11]
    static var distT: [Float] = [6.58, 0.20, -5.00, -8.21, -10.14, -11.32, -11.94]
    static var crushT: [Float] = [11.99, 6.00, 0.00, -5.97, -11.02, -14.16, -15.95]
    static var fuzzT: [Float] = [9.56, 4.03, -0.46, -3.67, -6.01, -7.76, -8.89]
}
