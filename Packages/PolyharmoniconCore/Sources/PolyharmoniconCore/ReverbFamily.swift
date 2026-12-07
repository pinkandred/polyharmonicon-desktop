import Foundation

// ============================================================
//  Polyharmonicon reverb family — HALL · PLATE · SPRING · SHIMMER (mode ids "hall2" "plate2" "spring2" "shimmer2").
//  Four different mechanisms, not four presets of one algorithm (linux/REVERB_DSP_RESEARCH.md):
//    HALL     image-source early reflections + 16-line FDN late field (Jot), absorptive T60(f), in-loop allpass
//    PLATE    8-line FDN whose loops are dispersive allpass chains (bending-wave group-delay law), mono exciter, two pickups
//    SPRING   two springs: Välimäki–Parker–Abel parametric model — stretched-allpass chirp generator in a long delay loop
//    SHIMMER  hall-class tank with a pitch shifter INSIDE the feedback loop (per-channel), diffused, levelled
//  The old engine (`PHReverb`, ids hall/plate/spring/shimmer) is untouched and still serves every old project.
// ============================================================

/// Mode ids of the new family, in `PHReverbFamily` engine order.
public let rvFamilyModeIds = ["hall2", "plate2", "spring2", "shimmer2"]
@inline(__always) public func rvFamilyCode(_ mode: String) -> Int {
    switch mode { case "hall2": return 0; case "plate2": return 1; case "spring2": return 2; case "shimmer2": return 3; default: return -1 }
}

/// Knob (0…100) → physical quantity maps. Public so the lab and the tests quote the same numbers the engine uses.
public enum RVMap {
    public static func hallT60(_ d: Double) -> Double { 0.3 * pow(20.0 / 0.3, rvClamp(d, 0, 100) / 100) }          // 0.3 … 20 s
    public static func hallScale(_ s: Double) -> Double { 0.4 * pow(5.0, rvClamp(s, 0, 100) / 100) }                // 0.4 … 2 × the reference hall
    public static func plateT60(_ d: Double) -> Double { 0.25 * pow(32.0, rvClamp(d, 0, 100) / 100) }               // 0.25 … 8 s
    public static func shimmerT60(_ d: Double) -> Double { 1.2 * pow(25.0 / 1.2, rvClamp(d, 0, 100) / 100) }        // 1.2 … 25 s
    public static func predelay(_ v: Double) -> Double { 0.2 * pow(rvClamp(v, 0, 100) / 100, 2) }                   // 0 … 200 s
    /// DAMP → T60(6 kHz)/T60(mid) for a room (air + material): 0.85 … 0.10
    public static func hallHF(_ v: Double) -> Double { 0.85 * pow(0.10 / 0.85, rvClamp(v, 0, 100) / 100) }
    /// DAMP → T60(6 kHz)/T60(mid) for a steel plate (internal damping is far lower than a room's): 0.97 … 0.18
    public static func plateHF(_ v: Double) -> Double { 0.97 * pow(0.18 / 0.97, rvClamp(v, 0, 100) / 100) }
    public static func shimmerHF(_ v: Double) -> Double { 0.9 * pow(0.12 / 0.9, rvClamp(v, 0, 100) / 100) }
    public static let shimmerIntervals: [Double] = [-12, 5, 7, 12, 19, 24, 0]             // 0 = DUAL (+12 and −12)
    public static let shimmerNames = ["OCT-", "4TH+", "5TH+", "OCT+", "5+OCT", "2OCT+", "DUAL"]
    public static func shimmerIndex(_ v: Double) -> Int { min(6, max(0, Int((rvClamp(v, 0, 100) / 100 * 6).rounded()))) }
    /// SPRING: DECAY → |loop gain| per pass (0.45 … 0.93), LENGTH → pulse delay Td 28 … 100 ms, CHIRP → allpass a1 0.30 … 0.74
    public static func springGain(_ v: Double) -> Double { 0.45 + 0.48 * pow(rvClamp(v, 0, 100) / 100, 0.9) }
    public static func springTd(_ v: Double) -> Double { 0.028 + 0.072 * rvClamp(v, 0, 100) / 100 }
    public static func springA1(_ v: Double) -> Double { 0.30 + 0.44 * rvClamp(v, 0, 100) / 100 }
}

/// Musician-readable value for a reverb-family knob (nil = show the plain percentage): decay in seconds, pre-delay and spring
/// length in milliseconds, the shimmer interval by name.
public func rvValueLabel(mode: String, key: String, value: Double) -> String? {
    func secs(_ t: Double) -> String { t < 10 ? String(format: "%.1fs", t) : String(format: "%.0fs", t) }
    switch (mode, key) {
    case ("hall2", "DECAY"): return secs(RVMap.hallT60(value))
    case ("plate2", "DECAY"): return secs(RVMap.plateT60(value))
    case ("shimmer2", "DECAY"): return secs(RVMap.shimmerT60(value))
    case (_, "PREDLY"): return "\(Int((RVMap.predelay(value) * 1000).rounded()))ms"
    case ("spring2", "LENGTH"): return "\(Int((RVMap.springTd(value) * 1000).rounded()))ms"
    case ("shimmer2", "PITCH"): return RVMap.shimmerNames[RVMap.shimmerIndex(value)]
    default: return nil
    }
}

/// Energy-gain normalisation of a decaying recirculating network: output power for unit-power diffuse input is
/// 1/(1−g²) with g² = 10^(−6·d/(sr·T60)) per round trip of mean length d samples. Returns its inverse square root.
@inline(__always) func rvLoopNorm(t60: Double, meanLoop d: Double, sr: Double) -> Float {
    Float((1 - pow(10.0, -6.0 * d / (sr * max(0.05, t60)))).squareRoot())
}

/// Base class of the four engines. `process` reads stereo input, writes the WET signal only (no dry), `frames` ≤ 512.
public class PHReverbEngine {
    public let sampleRate: Double
    init(sampleRate: Double) { self.sampleRate = max(8000, sampleRate) }
    public func process(P: (FXParam) -> Double, inL: UnsafePointer<Float>, inR: UnsafePointer<Float>,
                        wetL: UnsafeMutablePointer<Float>, wetR: UnsafeMutablePointer<Float>, frames: Int) {}
    public func reset() {}
    /// Reference loudness trim so MIX means about the same across algorithms (see lab: level table).
    var trim: Float { 1 }
}

// ------------------------------------------------------------
//  HALL
// ------------------------------------------------------------
public final class PHHallEngine: PHReverbEngine {
    private let mem = RVMemory()
    private let fdn: RVFDN
    private var pdL: RVDelay, pdR: RVDelay
    private var erLine: RVDelay
    private var lateL: RVDelay, lateR: RVDelay
    private var diffL: [RVAllpass], diffR: [RVAllpass]
    // early reflection pattern (image sources of a 22 × 34 × 14 m shoebox hall, source on stage, listener in the stalls 4 m off axis)
    private let nTaps: Int
    private let tapT: UnsafeMutablePointer<Float>       // seconds at SIZE 1, relative to the direct sound
    private let tapGL: UnsafeMutablePointer<Float>, tapGR: UnsafeMutablePointer<Float>
    private var erLP: Float = 0, erLP2: Float = 0
    private var pdSm: Float = 0, sizeSm: Float = 1
    private var dcL: Float = 0, dcR: Float = 0                   // input DC blocker (≈ 20 Hz): a DC offset must not charge a tank
    private var started = false
    static let lines48: [Double] = [1031, 1153, 1291, 1447, 1621, 1811, 2029, 2269, 2539, 2837, 3187, 3571, 3989, 4463, 4999, 5591]
    static let ap48: [Double] = [113, 151, 191, 233, 277, 331, 379, 433, 487, 541, 599, 653, 709, 769, 827, 883]
    override var trim: Float { 1 }

    public override init(sampleRate: Double) {
        let sr = max(8000, sampleRate)
        fdn = RVFDN(sampleRate: sr, lengths48: PHHallEngine.lines48, maxScale: 2.05, apLengths48: PHHallEngine.ap48,
                    seed: 11, modDepthMax: 12)
        pdL = RVDelay(mem, capacity: Int(0.21 * sr)); pdR = RVDelay(mem, capacity: Int(0.21 * sr))
        erLine = RVDelay(mem, capacity: Int(0.34 * 2.1 * sr))
        lateL = RVDelay(mem, capacity: Int(0.08 * sr)); lateR = RVDelay(mem, capacity: Int(0.08 * sr))
        let k = sr / 48000
        diffL = [RVAllpass(mem, length: Int(89 * k)), RVAllpass(mem, length: Int(131 * k))]
        diffR = [RVAllpass(mem, length: Int(97 * k)), RVAllpass(mem, length: Int(139 * k))]
        // ---- image sources ----
        let (lx, ly, lz) = (22.0, 34.0, 14.0)
        let src = (11.0, 4.0, 1.6), lis = (7.0, 16.0, 1.2)
        let beta = (side: 0.82, frontBack: 0.80, floor: 0.72, ceil: 0.86)
        let r0 = ((src.0 - lis.0) * (src.0 - lis.0) + (src.1 - lis.1) * (src.1 - lis.1) + (src.2 - lis.2) * (src.2 - lis.2)).squareRoot()
        var taps: [(t: Double, g: Double, lat: Double)] = []
        for mx in -2...2 { for qx in 0...1 { for my in -2...2 { for qy in 0...1 { for mz in -2...2 { for qz in 0...1 {
            let nx0 = abs(mx - qx), nx1 = abs(mx), ny0 = abs(my - qy), ny1 = abs(my), nz0 = abs(mz - qz), nz1 = abs(mz)
            let order = nx0 + nx1 + ny0 + ny1 + nz0 + nz1
            if order == 0 || order > 4 { continue }
            let px = (1 - 2.0 * Double(qx)) * src.0 + 2 * Double(mx) * lx
            let py = (1 - 2.0 * Double(qy)) * src.1 + 2 * Double(my) * ly
            let pz = (1 - 2.0 * Double(qz)) * src.2 + 2 * Double(mz) * lz
            let dx = px - lis.0, dy = py - lis.1, dz = pz - lis.2
            let r = (dx * dx + dy * dy + dz * dz).squareRoot()
            let amp = pow(beta.side, Double(nx0 + nx1)) * pow(beta.frontBack, Double(ny0 + ny1))
                    * pow(beta.floor, Double(nz0)) * pow(beta.ceil, Double(nz1)) * r0 / r
            let t = (r - r0) / 343.0
            if t > 0.002 && t < 0.30 { taps.append((t, amp, -dx / r)) }      // listener faces −y: its right is −x
        } } } } } }
        taps.sort { $0.t < $1.t }
        let keep = Array(taps.prefix(48))
        nTaps = keep.count
        tapT = mem.floats(max(1, nTaps)); tapGL = mem.floats(max(1, nTaps)); tapGR = mem.floats(max(1, nTaps))
        for (i, tp) in keep.enumerated() {
            tapT[i] = Float(tp.t)
            // lateral reflections go (mostly) to the side they come from; floor/ceiling ones alternate so the two ears stay decorrelated
            let spread = max(-1, min(1, tp.lat * 1.8 + (i % 2 == 0 ? 0.35 : -0.35)))
            let pr = 0.5 + 0.5 * spread, pl = 1 - pr
            tapGL[i] = Float(tp.g * pl.squareRoot()); tapGR[i] = Float(tp.g * pr.squareRoot())
        }
        super.init(sampleRate: sr)
    }

    public override func reset() {
        fdn.reset(); pdL.clear(); pdR.clear(); erLine.clear(); lateL.clear(); lateR.clear()
        for i in 0..<diffL.count { diffL[i].clear(); diffR[i].clear() }
        erLP = 0; erLP2 = 0; dcL = 0; dcR = 0; started = false
    }

    public override func process(P: (FXParam) -> Double, inL: UnsafePointer<Float>, inR: UnsafePointer<Float>,
                                 wetL: UnsafeMutablePointer<Float>, wetR: UnsafeMutablePointer<Float>, frames: Int) {
        let sr = sampleRate
        let t60 = RVMap.hallT60(P(.decay))
        let s = RVMap.hallScale(P(.size))
        let pdTarget = Float(RVMap.predelay(P(.predly)) * sr)
        let hf = RVMap.hallHF(P(.damp))
        let lineScale = pow(s, 0.85)                                              // late-field lines grow a little slower than the geometry
        fdn.setBlock(t60Mid: t60, hfRatio: hf, hfHz: 6000, bassRatio: 1.0 + 0.18 * min(1, t60 / 2.5), bassHz: 250,
                     sizeScale: lineScale, modDepth: 7, apGain: 0.5, dispA: 0)
        if !started { fdn.snap(); pdSm = pdTarget; sizeSm = Float(s); started = true }
        // wet normalisation: equal loudness for a stationary signal across DECAY and SIZE (see lab level table)
        let lateNorm = fdn.norm * 0.27
        let erGain: Float = 0.085
        let dcK = Float(1 - exp(-2 * Double.pi * 20 / sr))
        let kSz: Float = rvSmoothK(0.25, rate: sr)
        let kPd: Float = rvSmoothK(0.08, rate: sr)
        let lowK = Float(1 - exp(-2 * Double.pi * 9000 / sr))
        let low2K = Float(1 - exp(-2 * Double.pi * 5500 / sr))
        let sf = Float(sr)
        let lateDelayBase = Float(0.010 * sr)
        let tL = tapGL, tR = tapGR, tT = tapT
        let nt = nTaps
        for n in 0..<frames {
            pdSm += (pdTarget - pdSm) * kPd
            sizeSm += (Float(s) - sizeSm) * kSz
            var xl = inL[n], xr = inR[n]
            if !xl.isFinite { xl = 0 }; if !xr.isFinite { xr = 0 }
            dcL = rvFlush(dcL + dcK * (xl - dcL)); xl -= dcL; dcR = rvFlush(dcR + dcK * (xr - dcR)); xr -= dcR
            pdL.push(xl); pdR.push(xr)
            let dl = pdSm < 1 ? 1 : pdSm
            xl = pdL.read(dl); xr = pdR.read(dl)
            let m = 0.5 * (xl + xr)
            erLine.push(m)
            var el: Float = 0, er: Float = 0
            let sz = sizeSm * sf
            for i in 0..<nt {
                let d = max(1, tT[i] * sz)
                let v = erLine.read(d)
                el += tL[i] * v; er += tR[i] * v
            }
            // air / wall absorption on the reflections
            erLP = rvFlush(erLP + lowK * (el - erLP)); erLP2 = rvFlush(erLP2 + low2K * (er - erLP2))
            // late field input: delayed by ~ the first-reflection gap, lightly diffused
            lateL.push(xl); lateR.push(xr)
            let ld = max(1, lateDelayBase * sizeSm)
            var ll = lateL.read(ld), lr = lateR.read(ld)
            ll = diffL[1].run(diffL[0].run(ll, 0.5), 0.5)
            lr = diffR[1].run(diffR[0].run(lr, 0.5), 0.5)
            var oL: Float = 0, oR: Float = 0
            fdn.tick(ll, lr, &oL, &oR)
            wetL[n] = erLP * erGain + oL * lateNorm
            wetR[n] = erLP2 * erGain + oR * lateNorm
        }
    }
}

// ------------------------------------------------------------
//  PLATE
// ------------------------------------------------------------
public final class PHPlateEngine: PHReverbEngine {
    private let mem = RVMemory()
    private let fdn: RVFDN
    private var pd: RVDelay
    private var diff: [RVAllpass]
    private var pdSm: Float = 0
    private var dc: Float = 0
    private var started = false
    static let lines48: [Double] = [821, 907, 1013, 1103, 1181, 1283, 1381, 1481, 1597, 1699, 1801, 1913, 2027, 2131, 2243, 2347]
    static let ap48: [Double] = [41, 59, 71, 97, 113, 131, 149, 173, 191, 211, 233, 257, 281, 307, 331, 359]
    static let dispK48: [Int] = [5, 6, 7, 8, 9, 10, 11, 12, 6, 7, 8, 9, 10, 11, 12, 13]
    static let dispSections = 6

    public override init(sampleRate: Double) {
        let sr = max(8000, sampleRate)
        fdn = RVFDN(sampleRate: sr, lengths48: PHPlateEngine.lines48, maxScale: 1.1, apLengths48: PHPlateEngine.ap48,
                    dispSections: PHPlateEngine.dispSections, dispK48: PHPlateEngine.dispK48, seed: 23, modDepthMax: 4)
        pd = RVDelay(mem, capacity: Int(0.21 * sr))
        let k = sr / 48000
        diff = [RVAllpass(mem, length: Int(53 * k)), RVAllpass(mem, length: Int(97 * k))]
        super.init(sampleRate: sr)
    }
    public override func reset() { fdn.reset(); pd.clear(); for i in 0..<diff.count { diff[i].clear() }; dc = 0; started = false }

    public override func process(P: (FXParam) -> Double, inL: UnsafePointer<Float>, inR: UnsafePointer<Float>,
                                 wetL: UnsafeMutablePointer<Float>, wetR: UnsafeMutablePointer<Float>, frames: Int) {
        let sr = sampleRate
        let t60 = RVMap.plateT60(P(.decay))
        let hf = RVMap.plateHF(P(.damp))
        let pdTarget = Float(RVMap.predelay(P(.predly)) * sr)
        let rho = Float(1 - rvClamp(P(.width), 0, 100) / 100)                       // pickup correlation
        let rhoC = (1 - rho * rho).squareRoot()
        fdn.setBlock(t60Mid: t60, hfRatio: hf, hfHz: 6000, bassRatio: 1.0, bassHz: 200, sizeScale: 1.0,
                     modDepth: 1.5, apGain: 0.55, dispA: -0.55)
        if !started { fdn.snap(); pdSm = pdTarget; started = true }
        let norm = fdn.norm * 0.415
        let kPd: Float = rvSmoothK(0.08, rate: sr)
        let dcK = Float(1 - exp(-2 * Double.pi * 20 / sr))
        for n in 0..<frames {
            pdSm += (pdTarget - pdSm) * kPd
            var xl = inL[n], xr = inR[n]
            if !xl.isFinite { xl = 0 }; if !xr.isFinite { xr = 0 }
            var xm = 0.5 * (xl + xr)
            dc = rvFlush(dc + dcK * (xm - dc)); xm -= dc                                       // input DC blocker
            pd.push(xm)                                                           // one exciter coil: mono drive
            var x = pd.read(pdSm < 1 ? 1 : pdSm)
            x = diff[1].run(diff[0].run(x, 0.5), 0.5)
            var oL: Float = 0, oR: Float = 0
            fdn.tick(x, x, &oL, &oR)
            wetL[n] = oL * norm
            wetR[n] = (rho * oL + rhoC * oR) * norm
        }
    }
}

// ------------------------------------------------------------
//  SPRING
// ------------------------------------------------------------
final class RVSpring {
    let mem = RVMemory()
    let sr: Double
    var line: RVDelay
    let m: Int                          // chirp sections
    let kInt: Int                       // integer delay inside each section's Schroeder loop
    let sbuf: UnsafeMutablePointer<Float>       // m × kInt
    let afdS: UnsafeMutablePointer<Float>       // fractional-delay allpass state per section
    var spos = 0
    var a2: Float = 0
    var lp: Float = 0, dcX: Float = 0, dcY: Float = 0
    var noise: Float = 0, noiseTgt: Float = 0
    var rng: RVRand
    var nz: Int = 0
    var diffA: RVAllpass, diffB: RVAllpass          // progressive blurring of the echoes (in the loop)
    var inLine: RVDelay                             // delays the input by the blurring allpasses' length so the FIRST pulse also lands at Td
    var inDelay = 0
    static let tapFrac: [Double] = [0.29, 0.53, 0.78]
    static let tapGain: [Float] = [0.18, 0.12, 0.08]

    /// Stage delay K = kInt + dFrac samples (dFrac ∈ [1, 2), realised by a first-order fractional-delay allpass).
    init(sampleRate: Double, sections: Int, kInt: Int, dFrac: Double, seed: UInt32, maxDelaySeconds: Double, diffusion: Bool) {
        sr = sampleRate
        self.kInt = kInt
        m = sections
        line = RVDelay(mem, capacity: Int(maxDelaySeconds * sampleRate))
        sbuf = mem.floats(m * kInt); afdS = mem.floats(m)
        a2 = Float((1 - dFrac) / (1 + dFrac))
        rng = RVRand(seed)
        let k = sampleRate / 48000
        inLine = RVDelay(mem, capacity: Int(0.02 * sampleRate))
        diffA = RVAllpass(mem, length: diffusion ? Int(151 * k) : 2)
        diffB = RVAllpass(mem, length: diffusion ? Int(227 * k) : 2)
    }
    func reset() {
        line.clear(); inLine.clear(); sbuf.update(repeating: 0, count: m * kInt); afdS.update(repeating: 0, count: m)
        lp = 0; dcX = 0; dcY = 0; spos = 0; diffA.clear(); diffB.clear()
    }
    /// group delay at DC of the whole chirp cascade (samples) — the loop's delay line is shortened by this much so Td is the true pulse spacing
    func dispersionDelayDC(a1: Double) -> Double {
        let a2d = Double(a2)
        return Double(m) * (Double(kInt) + (1 - a2d) / (1 + a2d)) * (1 - a1) / (1 + a1)
    }

    /// One sample of the Välimäki–Parker–Abel loop: delay (slowly wandering) → M stretched allpass sections → damping →
    /// signed gain → DC block → back into the delay line. Returns the dispersed signal (the chirp) and, via `pre`, faint un-dispersed pre-echoes.
    @inline(__always) func step(_ x: Float, a1: Float, g: Float, lpK: Float, dLoop: Float, modAmt: Float, diffG: Float, pre: inout Float) -> Float {
        if nz == 0 { noiseTgt = rng.next() }
        nz = (nz + 1) & 31
        noise += (noiseTgt - noise) * 0.004
        let u = line.read(max(4, dLoop + modAmt * noise))
        var v = u
        let kk = kInt, p = spos, bp = sbuf, a2 = a2
        var i = 0
        while i < m {
            let wk = bp[i * kk + p]
            let fv = a2 * wk + afdS[i]                  // fractional-delay allpass on the delayed w
            afdS[i] = rvFlush(wk - a2 * fv)
            let w = v - a1 * fv
            bp[i * kk + p] = rvFlush(w)
            v = a1 * w + fv
            i += 1
        }
        spos = p + 1 >= kk ? 0 : p + 1
        var pr: Float = 0
        for j in 0..<3 { pr += RVSpring.tapGain[j] * line.read(max(2, Float(Double(dLoop) * RVSpring.tapFrac[j]))) }
        pre = pr
        lp = rvFlush(lp + lpK * (v - lp))
        var fb = lp * g
        if diffG > 0 { fb = diffB.run(diffA.run(fb, diffG), diffG) }
        let dcOut = fb - dcX + 0.9948 * dcY               // one-pole DC blocker, fc ≈ 40 Hz @ 48 k
        dcX = rvFlush(fb); dcY = rvFlush(dcOut); fb = dcY
        var xd = x
        if inDelay > 0 { inLine.push(x); xd = inLine.readInt(inDelay) }
        line.push(rvFlush(xd + fb))
        return v
    }
}

public final class PHSpringEngine: PHReverbEngine {
    private let lf1: RVSpring, lf2: RVSpring            // low-frequency chirp structures (the two springs)
    private let hf1: RVSpring, hf2: RVSpring            // wide-band fast chirps above the transition frequency
    private var hpState: Float = 0
    private var hfHP1: Float = 0, hfHP2: Float = 0
    private var outL: Float = 0, outR: Float = 0, hfOutL: Float = 0, hfOutR: Float = 0
    private var started = false
    static let sections = 96
    static let hfSections = 40
    static let fc = 4300.0                              // transition frequency (Leem Pro KA-1210: 4216–4300 Hz)

    public override init(sampleRate: Double) {
        let sr = max(8000, sampleRate)
        let kReal = sr / (2 * PHSpringEngine.fc)
        let kInt = max(2, Int(kReal.rounded(.down)) - 1)
        lf1 = RVSpring(sampleRate: sr, sections: PHSpringEngine.sections, kInt: kInt, dFrac: kReal - Double(kInt), seed: 5, maxDelaySeconds: 0.16, diffusion: true)
        lf2 = RVSpring(sampleRate: sr, sections: PHSpringEngine.sections, kInt: kInt, dFrac: kReal - Double(kInt), seed: 9, maxDelaySeconds: 0.16, diffusion: true)
        hf1 = RVSpring(sampleRate: sr, sections: PHSpringEngine.hfSections, kInt: 1, dFrac: 1, seed: 21, maxDelaySeconds: 0.06, diffusion: false)
        hf2 = RVSpring(sampleRate: sr, sections: PHSpringEngine.hfSections, kInt: 1, dFrac: 1, seed: 27, maxDelaySeconds: 0.06, diffusion: false)
        let inD = Int(Double(151 + 227) * sr / 48000)
        lf1.inDelay = inD; lf2.inDelay = inD
        super.init(sampleRate: sr)
    }
    public override func reset() {
        lf1.reset(); lf2.reset(); hf1.reset(); hf2.reset()
        hpState = 0; hfHP1 = 0; hfHP2 = 0; outL = 0; outR = 0; hfOutL = 0; hfOutR = 0; started = false
    }

    public override func process(P: (FXParam) -> Double, inL: UnsafePointer<Float>, inR: UnsafePointer<Float>,
                                 wetL: UnsafeMutablePointer<Float>, wetR: UnsafeMutablePointer<Float>, frames: Int) {
        let sr = sampleRate
        let gMag = Float(RVMap.springGain(P(.decay)))
        let td = RVMap.springTd(P(.length))
        let a1d = RVMap.springA1(P(.chirp))
        let a1 = Float(a1d)
        let dampHz = 2200 + (100 - rvClamp(P(.damp), 0, 100)) / 100 * 3400            // loop lowpass 2.2 … 5.6 kHz (around Fc)
        let lpK = Float(1 - exp(-2 * Double.pi * dampHz / sr))
        let outK = Float(1 - exp(-2 * Double.pi * 6000 / sr))
        let hpK = Float(1 - exp(-2 * Double.pi * 90 / sr))
        let hfHPK = Float(1 - exp(-2 * Double.pi * 3300 / sr))
        let hfLPK = Float(1 - exp(-2 * Double.pi * 14000 / sr))
        let modAmt = Float(1.4 * sr / 48000)
        // total loop delay: Td minus the cascade's DC group delay (so pulses really recur every Td at low frequencies)
        let diffDelay = Double(151 + 227) * sr / 48000                      // the in-loop blurring allpasses are part of the round trip too
        let d1 = Float(max(8, td * sr - lf1.dispersionDelayDC(a1: a1d) - diffDelay))
        let d2 = Float(max(8, td * 1.21 * sr - lf2.dispersionDelayDC(a1: a1d) - diffDelay))
        let tdh = td * 0.31
        let h1 = Float(max(8, tdh * sr - hf1.dispersionDelayDC(a1: -0.34)))
        let h2 = Float(max(8, tdh * 1.17 * sr - hf2.dispersionDelayDC(a1: -0.34)))
        let g = -gMag
        let gh = -min(0.86, gMag * 1.05)
        let springNorm = Float(0.55 * 0.87 / 0.78) * powf(1 - gMag * gMag, 0.3)       // exponent < ½: the chirp loop's own gain isn't a plain 1/(1−g²)
        let hfGain: Float = 0.45
        var preDummy: Float = 0
        for n in 0..<frames {
            var xl = inL[n], xr = inR[n]
            if !xl.isFinite { xl = 0 }; if !xr.isFinite { xr = 0 }
            var x = 0.5 * (xl + xr)
            hpState = rvFlush(hpState + hpK * (x - hpState)); x -= hpState                              // coil / mount: no subsonics
            x = x / (1 + 0.35 * abs(x))                                               // transducer headroom: gentle, unity small-signal
            x *= springNorm
            var pre1: Float = 0, pre2: Float = 0
            let v1 = lf1.step(x, a1: a1, g: g, lpK: lpK, dLoop: d1, modAmt: modAmt, diffG: 0.42, pre: &pre1)
            let v2 = lf2.step(x, a1: a1, g: g, lpK: lpK, dLoop: d2, modAmt: modAmt, diffG: 0.42, pre: &pre2)
            outL = rvFlush(outL + outK * (v1 + pre1 - outL)); outR = rvFlush(outR + outK * (v2 + pre2 - outR))
            // high band: the part of the input above the transition frequency runs a short, fast, wide-band chirp loop
            hfHP1 = rvFlush(hfHP1 + hfHPK * (x - hfHP1)); let xh = x - hfHP1
            hfHP2 = rvFlush(hfHP2 + hfHPK * (xh - hfHP2)); let xh2 = xh - hfHP2
            let w1 = hf1.step(xh2, a1: -0.34, g: gh, lpK: hfLPK, dLoop: h1, modAmt: modAmt, diffG: 0, pre: &preDummy)
            let w2 = hf2.step(xh2, a1: -0.34, g: gh, lpK: hfLPK, dLoop: h2, modAmt: modAmt, diffG: 0, pre: &preDummy)
            wetL[n] = outL + hfGain * w1
            wetR[n] = outR + hfGain * w2
        }
    }
}

// ------------------------------------------------------------
//  SHIMMER
// ------------------------------------------------------------
public final class PHShimmerEngine: PHReverbEngine {
    private let mem = RVMemory()
    private let fdn: RVFDN
    private let pvUp: RVStereoPV, pvDn: RVStereoPV                // phase-vocoder shifters (the second only runs in DUAL)
    private var diffL: [RVAllpass], diffR: [RVAllpass]
    private var inDiffL: [RVAllpass], inDiffR: [RVAllpass]
    private var hpL: Float = 0, hpR: Float = 0, lpL: Float = 0, lpR: Float = 0
    private var dcL: Float = 0, dcR: Float = 0
    private var amtSm: Float = 0
    private var env: Float = 0
    private var fbL: Float = 0, fbR: Float = 0
    private var started = false
    static let lines48: [Double] = [1301, 1459, 1637, 1831, 2053, 2297, 2579, 2887, 3229, 3617, 4049, 4549, 5087, 5693, 6367, 7129]
    static let ap48: [Double] = [127, 163, 199, 241, 283, 337, 389, 443, 499, 557, 613, 673, 733, 787, 839, 907]

    public override init(sampleRate: Double) {
        let sr = max(8000, sampleRate)
        fdn = RVFDN(sampleRate: sr, lengths48: PHShimmerEngine.lines48, maxScale: 1.3, apLengths48: PHShimmerEngine.ap48,
                    seed: 31, modDepthMax: 14)
        pvUp = RVStereoPV(sampleRate: sr)
        pvDn = RVStereoPV(sampleRate: sr)
        let k = sr / 48000
        diffL = [RVAllpass(mem, length: Int(313 * k)), RVAllpass(mem, length: Int(491 * k))]
        diffR = [RVAllpass(mem, length: Int(347 * k)), RVAllpass(mem, length: Int(523 * k))]
        inDiffL = [RVAllpass(mem, length: Int(71 * k)), RVAllpass(mem, length: Int(113 * k))]
        inDiffR = [RVAllpass(mem, length: Int(79 * k)), RVAllpass(mem, length: Int(127 * k))]
        super.init(sampleRate: sr)
    }
    public override func reset() {
        fdn.reset(); pvUp.reset(); pvDn.reset()
        for i in 0..<2 { diffL[i].clear(); diffR[i].clear(); inDiffL[i].clear(); inDiffR[i].clear() }
        hpL = 0; hpR = 0; lpL = 0; lpR = 0; dcL = 0; dcR = 0; amtSm = 0; env = 0; fbL = 0; fbR = 0; started = false
    }

    public override func process(P: (FXParam) -> Double, inL: UnsafePointer<Float>, inR: UnsafePointer<Float>,
                                 wetL: UnsafeMutablePointer<Float>, wetR: UnsafeMutablePointer<Float>, frames: Int) {
        let sr = sampleRate
        let t60 = RVMap.shimmerT60(P(.decay))
        let hf = RVMap.shimmerHF(P(.damp))
        let idx = RVMap.shimmerIndex(P(.pitch))
        let dual = idx == 6
        let ratioUp = Float(dual ? 2.0 : pow(2.0, RVMap.shimmerIntervals[idx] / 12))
        let ratioDn: Float = 0.5
        let amtTarget = Float(rvClamp(P(.amount), 0, 100) / 100) * 0.85
        fdn.setBlock(t60Mid: t60, hfRatio: hf, hfHz: 6000, bassRatio: 1.0 + 0.12 * min(1, t60 / 3), bassHz: 250,
                     sizeScale: 1.15, modDepth: 9, apGain: 0.5, dispA: 0)
        if !started { fdn.snap(); started = true }
        let unit = fdn.norm
        let trimOut: Float = 0.28
        // per-pass voicing of the recirculated signal: bass out (octaves stack — mud may not), top follows DAMP
        let hpK = Float(1 - exp(-2 * Double.pi * 160 / sr))
        let lpHz = 3500 + (100 - rvClamp(P(.damp), 0, 100)) / 100 * 8500
        let lpK = Float(1 - exp(-2 * Double.pi * min(lpHz, sr * 0.45) / sr))
        let dcK = Float(1 - exp(-2 * Double.pi * 20 / sr))
        let envK = rvSmoothK(0.12, rate: sr)
        let kAmt: Float = rvSmoothK(0.05, rate: sr)
        let thr: Float = 0.30
        let shGain: Float = dual ? 0.7 : 1
        for n in 0..<frames {
            amtSm += (amtTarget - amtSm) * kAmt
            var xl = inL[n], xr = inR[n]
            if !xl.isFinite { xl = 0 }; if !xr.isFinite { xr = 0 }
            dcL = rvFlush(dcL + dcK * (xl - dcL)); xl -= dcL; dcR = rvFlush(dcR + dcK * (xr - dcR)); xr -= dcR
            xl = inDiffL[1].run(inDiffL[0].run(xl, 0.5), 0.5)
            xr = inDiffR[1].run(inDiffR[0].run(xr, 0.5), 0.5)
            var oL: Float = 0, oR: Float = 0
            fdn.tick(xl + fbL, xr + fbR, &oL, &oR)
            oL = rvFlush(oL * unit); oR = rvFlush(oR * unit)                          // unit-power reference: what recirculates
            wetL[n] = oL * trimOut; wetR[n] = oR * trimOut
            // ---- pitch shifting INSIDE the feedback loop (shifts the tank's own output; next pass climbs again) ----
            var sL: Float = 0, sR: Float = 0
            pvUp.tick(oL, oR, ratio: ratioUp, &sL, &sR)
            if dual { var dL: Float = 0, dR: Float = 0; pvDn.tick(oL, oR, ratio: ratioDn, &dL, &dR); sL += dL; sR += dR }
            sL *= shGain; sR *= shGain
            hpL = rvFlush(hpL + hpK * (sL - hpL)); sL -= hpL; hpR = rvFlush(hpR + hpK * (sR - hpR)); sR -= hpR
            lpL = rvFlush(lpL + lpK * (sL - lpL)); sL = lpL; lpR = rvFlush(lpR + lpK * (sR - lpR)); sR = lpR
            sL = diffL[1].run(diffL[0].run(sL, 0.55), 0.55); sR = diffR[1].run(diffR[0].run(sR, 0.55), 0.55)
            // loop leveller: bounded, no distortion — gain only comes down when the recirculating level exceeds thr
            env = rvFlush(env + envK * (0.5 * (sL * sL + sR * sR) - env))
            let g = env > thr * thr ? thr / env.squareRoot() : 1
            fbL = rvFlush(sL * amtSm * g); fbR = rvFlush(sR * amtSm * g)
        }
    }
}

// ------------------------------------------------------------
//  Slot-level wrapper: dry/wet, engine switching with crossfade, chunked processing
// ------------------------------------------------------------
public final class PHReverbFamily {
    public let sampleRate: Double
    private var hall: PHHallEngine?
    private var plate: PHPlateEngine?
    private var spring: PHSpringEngine?
    private var shimmer: PHShimmerEngine?
    private let mem = RVMemory()
    private let chunk = 512
    private let inL: UnsafeMutablePointer<Float>, inR: UnsafeMutablePointer<Float>
    private let zero: UnsafeMutablePointer<Float>
    private let wL: UnsafeMutablePointer<Float>, wR: UnsafeMutablePointer<Float>
    private let aL: UnsafeMutablePointer<Float>, aR: UnsafeMutablePointer<Float>
    private var eg: (Float, Float, Float, Float) = (0, 0, 0, 0)       // per-engine output gain (crossfade state)
    private var mixSm: Float = 0
    private var primed = false
    /// The slot was (re)activated: start at the MIX it is set to instead of fading from a stale value.
    public func rearm() { primed = false }

    public init(sampleRate: Double) {
        self.sampleRate = max(8000, sampleRate)
        inL = mem.floats(chunk); inR = mem.floats(chunk); zero = mem.floats(chunk)
        wL = mem.floats(chunk); wR = mem.floats(chunk); aL = mem.floats(chunk); aR = mem.floats(chunk)
    }

    /// Main-thread only: allocate the engine for `mode` (an id of `rvFamilyModeIds`) if it does not exist yet.
    public func prepare(mode: String) {
        switch rvFamilyCode(mode) {
        case 0: if hall == nil { hall = PHHallEngine(sampleRate: sampleRate) }
        case 1: if plate == nil { plate = PHPlateEngine(sampleRate: sampleRate) }
        case 2: if spring == nil { spring = PHSpringEngine(sampleRate: sampleRate) }
        case 3: if shimmer == nil { shimmer = PHShimmerEngine(sampleRate: sampleRate) }
        default: break
        }
    }

    private func engine(_ c: Int) -> PHReverbEngine? {
        switch c { case 0: return hall; case 1: return plate; case 2: return spring; default: return shimmer }
    }
    @inline(__always) private func gainOf(_ c: Int) -> Float { switch c { case 0: return eg.0; case 1: return eg.1; case 2: return eg.2; default: return eg.3 } }
    @inline(__always) private func setGain(_ c: Int, _ v: Float) { switch c { case 0: eg.0 = v; case 1: eg.1 = v; case 2: eg.2 = v; default: eg.3 = v } }

    /// In place on the stereo pair: out = dry·(1−mix) + wet·mix.
    public func process(mode: String, P: (FXParam) -> Double,
                        outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>, frames: Int) {
        let active = rvFamilyCode(mode)
        let mixTarget = Float(rvClamp(P(.mix), 0, 100) / 100)
        if !primed { mixSm = mixTarget; primed = true }
        let fadeK = Float(1.0 / (0.040 * sampleRate))
        let mixK: Float = 0.0015
        var done = 0
        while done < frames {
            let f = min(chunk, frames - done)
            for i in 0..<f {
                aL[i] = 0; aR[i] = 0
                let a = outL[done + i], b = outR[done + i]
                inL[i] = a.isFinite ? a : 0; inR[i] = b.isFinite ? b : 0       // a NaN/Inf may never reach a tank (or the dry path)
            }
            for c in 0..<4 {
                let target: Float = c == active ? 1 : 0
                var g = gainOf(c)
                if g == 0 && target == 0 { continue }
                guard let e = engine(c) else { continue }
                let src: UnsafePointer<Float> = c == active ? UnsafePointer(inL) : UnsafePointer(zero)
                let srcR: UnsafePointer<Float> = c == active ? UnsafePointer(inR) : UnsafePointer(zero)
                e.process(P: P, inL: src, inR: srcR, wetL: wL, wetR: wR, frames: f)
                for i in 0..<f {
                    if g < target { g = min(target, g + fadeK) } else if g > target { g = max(target, g - fadeK) }
                    aL[i] += wL[i] * g * e.trim; aR[i] += wR[i] * g * e.trim
                }
                setGain(c, g)
                if g == 0 && target == 0 { e.reset() }                       // fully faded out: next visit starts silent
            }
            for i in 0..<f {
                mixSm += (mixTarget - mixSm) * mixK
                if abs(mixTarget - mixSm) < 1e-3 { mixSm = mixTarget }          // endpoints are EXACT: MIX 100 never keeps a trace of dry
                var wl = aL[i], wr = aR[i]
                if !wl.isFinite { wl = 0 }; if !wr.isFinite { wr = 0 }
                let dl = inL[i], dr = inR[i]
                outL[done + i] = dl * (1 - mixSm) + wl * mixSm
                outR[done + i] = dr * (1 - mixSm) + wr * mixSm
            }
            done += f
        }
    }
}

/// Lab/test access to the pitch shifters on their own (so interval accuracy can be measured without the tank).
public final class PHReverbShifterProbe {
    private let dual: RVShifter?
    private let pv: RVStereoPV?
    /// `phaseVocoder: false` = the dual-tap Doppler shifter of the first reverb (and of SHIM v1); true = the SHIMMER engine's shifter.
    public init(sampleRate: Double, phaseVocoder: Bool) {
        dual = phaseVocoder ? nil : RVShifter(sampleRate: sampleRate, windowSeconds: 0.085, phase0: 0)
        pv = phaseVocoder ? RVStereoPV(sampleRate: sampleRate) : nil
    }
    public func process(_ x: Float, ratio: Double) -> Float {
        if let d = dual { return d.tick(x, ratio: ratio) }
        var l: Float = 0, r: Float = 0
        pv!.tick(x, x, ratio: Float(ratio), &l, &r)
        return l
    }
    public var latencySamples: Int { pv?.n ?? 0 }
}
