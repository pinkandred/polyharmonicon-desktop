import Foundation

// ============================================================
//  Reverb family — shared building blocks (HALL · PLATE · SPRING · SHIMMER).
//  Research, sources and every number's reason: linux/REVERB_DSP_RESEARCH.md. Measurements: linux/reverb_lab.
//
//  Real-time contract: everything is allocated in init (raw pointers, freed in deinit); `tick`/`process` only do
//  arithmetic on that memory — no allocation, no locks, no Swift arrays in the sample loops. Recirculating state is
//  flushed below 1e-20 so a tail never decays into denormals; input is sanitised by the callers.
// ============================================================

/// Owns raw float memory for an engine (zeroed, freed in deinit).
final class RVMemory {
    private var blocks: [UnsafeMutableRawPointer] = []
    func floats(_ n: Int) -> UnsafeMutablePointer<Float> {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: max(1, n))
        p.initialize(repeating: 0, count: max(1, n))
        blocks.append(UnsafeMutableRawPointer(p)); return p
    }
    func ints(_ n: Int) -> UnsafeMutablePointer<Int> {
        let p = UnsafeMutablePointer<Int>.allocate(capacity: max(1, n))
        p.initialize(repeating: 0, count: max(1, n))
        blocks.append(UnsafeMutableRawPointer(p)); return p
    }
    func ptrs(_ n: Int) -> UnsafeMutablePointer<UnsafeMutablePointer<Float>> {
        let dummy = floats(1)
        let p = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: max(1, n))
        p.initialize(repeating: dummy, count: max(1, n))
        blocks.append(UnsafeMutableRawPointer(p)); return p
    }
    deinit { for b in blocks { b.deallocate() } }
}

@inline(__always) func rvFlush(_ x: Float) -> Float { abs(x) < 1e-20 ? 0 : x }
@inline(__always) func rvPow2(_ n: Int) -> Int { var p = 1; while p < n { p <<= 1 }; return p }
@inline(__always) func rvClamp(_ x: Float, _ a: Float, _ b: Float) -> Float { min(b, max(a, x)) }
@inline(__always) func rvClamp(_ x: Double, _ a: Double, _ b: Double) -> Double { min(b, max(a, x)) }

/// One-pole smoothing coefficient for a time constant in seconds at a given update rate.
@inline(__always) func rvSmoothK(_ seconds: Double, rate: Double) -> Float { Float(1 - exp(-1 / max(1e-6, seconds * rate))) }

/// Simple fractional delay line (power-of-two ring, linear interpolation) — pre-delay, ER taps, small diffusers.
struct RVDelay {
    let buf: UnsafeMutablePointer<Float>
    let mask: Int
    var w: Int = 0
    init(_ mem: RVMemory, capacity: Int) {
        let n = rvPow2(capacity + 4)
        buf = mem.floats(n); mask = n - 1
    }
    @inline(__always) mutating func push(_ x: Float) { buf[w] = x; w = (w + 1) & mask }
    /// Read `d` samples behind the most recent push (d ≥ 1 for the push just done to be d = 1... d = 1 → newest).
    @inline(__always) func read(_ d: Float) -> Float {
        let di = Int(d); let f = d - Float(di)
        let a = buf[(w - di) & mask], b = buf[(w - di - 1) & mask]
        return a + (b - a) * f
    }
    @inline(__always) func readInt(_ d: Int) -> Float { buf[(w - d) & mask] }
    func clear() { buf.update(repeating: 0, count: mask + 1) }
}

/// Schroeder allpass, integer delay: y = -g x + z, z' = x + g y   (all-pass: |H| = 1)
struct RVAllpass {
    let buf: UnsafeMutablePointer<Float>
    let len: Int
    var pos = 0
    init(_ mem: RVMemory, length: Int) { len = max(2, length); buf = mem.floats(len) }
    @inline(__always) mutating func run(_ x: Float, _ g: Float) -> Float {
        let z = buf[pos]
        let y = z - g * x
        buf[pos] = rvFlush(x + g * y)
        pos += 1; if pos >= len { pos = 0 }
        return y
    }
    func clear() { buf.update(repeating: 0, count: len) }
}

/// Deterministic xorshift for modulation seeds (no global state, reproducible renders).
struct RVRand {
    var s: UInt32
    init(_ seed: UInt32) { s = seed == 0 ? 0x9E3779B9 : seed }
    @inline(__always) mutating func next() -> Float {                 // −1…1
        s ^= s << 13; s ^= s >> 17; s ^= s << 5
        return Float(Int32(bitPattern: s)) * (1.0 / 2147483648.0)
    }
}

// ============================================================
//  RVFDN — feedback delay network (Jot & Chaigne 1991; Gerzon unitary matrices).
//  N lines, fast Walsh–Hadamard feedback matrix (orthogonal ⇒ lossless prototype), per-line absorptive filter
//  (gain + one-pole lowpass + low shelf — T60 as a function of frequency, equal decay rate for every mode in a band),
//  per-line modulated read position (4-point Hermite), in-loop Schroeder allpass (echo density, de-ringing), optional
//  per-line dispersive allpass chain (PLATE). Two injection / two output vectors give a decorrelated stereo pair.
// ============================================================
final class RVFDN {
    let n: Int
    let sr: Double
    let mem = RVMemory()
    let bufs: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    let masks: UnsafeMutablePointer<Int>
    let wp: UnsafeMutablePointer<Int>
    let baseLen: UnsafeMutablePointer<Float>       // samples at SIZE 1
    let lenSm: UnsafeMutablePointer<Float>         // smoothed (size) length
    let lenTgt: UnsafeMutablePointer<Float>        // target length (SIZE)
    let dCur: UnsafeMutablePointer<Float>          // current read delay (with modulation), per-sample ramp
    let dSlope: UnsafeMutablePointer<Float>
    let modPh1: UnsafeMutablePointer<Float>, modPh2: UnsafeMutablePointer<Float>
    let modInc1: UnsafeMutablePointer<Float>, modInc2: UnsafeMutablePointer<Float>
    // absorptive filter state / targets
    let lpS: UnsafeMutablePointer<Float>, lpS2: UnsafeMutablePointer<Float>, shS: UnsafeMutablePointer<Float>
    let gCur: UnsafeMutablePointer<Float>, gTgt: UnsafeMutablePointer<Float>
    let aCur: UnsafeMutablePointer<Float>, aTgt: UnsafeMutablePointer<Float>
    var shelfB: Float = 0, shelfBTgt: Float = 0, shelfA: Float = 0.03
    /// mean over lines of g²/(1−g²) (mid-band loop energy gain, first pass excluded); a stationary diffuse input of power σ² gives an output of power σ²·energyGain/N
    private(set) var energyGain: Double = 1
    /// wet gain that makes the late field's loudness independent of T60 and line lengths (unity for a diffuse unit-power input)
    var norm: Float { Float((Double(n) / energyGain).squareRoot()) }
    // in-loop allpass
    let apBuf: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    let apLen: UnsafeMutablePointer<Int>, apPos: UnsafeMutablePointer<Int>
    var apG: Float = 0.5
    // dispersion (optional)
    let dispM: Int
    let dispK: UnsafeMutablePointer<Int>
    let dispBuf: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    let dispPos: UnsafeMutablePointer<Int>
    var dispA: Float = 0
    // vectors
    let injL: UnsafeMutablePointer<Float>, injR: UnsafeMutablePointer<Float>
    let outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>
    let fbSign: UnsafeMutablePointer<Float>
    let y: UnsafeMutablePointer<Float>
    var counter = 0
    var modDepth: Float = 0                         // samples
    var rng: RVRand
    let hadamardScale: Float
    let lenSlew: Float                              // per control tick

    /// - Parameters:
    ///   - lengths48: line lengths (samples at 48 kHz, SIZE 1); scaled by sr/48000
    ///   - maxScale: largest SIZE multiplier the lines may reach (sets buffer capacity)
    ///   - apLengths48: in-loop allpass lengths (empty = none)
    ///   - dispSections / dispK48: PLATE dispersion chains (0 = none)
    init(sampleRate: Double, lengths48: [Double], maxScale: Double, apLengths48: [Double] = [],
         dispSections: Int = 0, dispK48: [Int] = [], seed: UInt32 = 1, modDepthMax: Double = 8) {
        n = lengths48.count
        sr = max(8000, sampleRate)
        let k = sr / 48000
        rng = RVRand(seed)
        hadamardScale = 1 / Float(Double(n).squareRoot())
        bufs = mem.ptrs(n); masks = mem.ints(n); wp = mem.ints(n)
        baseLen = mem.floats(n); lenSm = mem.floats(n); lenTgt = mem.floats(n); dCur = mem.floats(n); dSlope = mem.floats(n)
        modPh1 = mem.floats(n); modPh2 = mem.floats(n); modInc1 = mem.floats(n); modInc2 = mem.floats(n)
        lpS = mem.floats(n); lpS2 = mem.floats(n); shS = mem.floats(n); gCur = mem.floats(n); gTgt = mem.floats(n)
        aCur = mem.floats(n); aTgt = mem.floats(n)
        apBuf = mem.ptrs(n); apLen = mem.ints(n); apPos = mem.ints(n)
        dispM = dispSections
        dispK = mem.ints(n); dispBuf = mem.ptrs(n); dispPos = mem.ints(n)
        injL = mem.floats(n); injR = mem.floats(n); outL = mem.floats(n); outR = mem.floats(n)
        fbSign = mem.floats(n); y = mem.floats(n)
        lenSlew = rvSmoothK(0.20, rate: sr / 16)
        let hadamardCols = rvPow2(n)
        precondition(hadamardCols == n, "FDN size must be a power of two")
        for i in 0..<n {
            let l = lengths48[i] * k
            baseLen[i] = Float(l)
            let cap = rvPow2(Int(l * maxScale) + 16 + Int(modDepthMax * k) * 2)
            bufs[i] = mem.floats(cap); masks[i] = cap - 1
            lenSm[i] = Float(l); lenTgt[i] = Float(l); dCur[i] = Float(l)
            // slow, incommensurate modulation rates (0.07…0.9 Hz), random phases
            modInc1[i] = Float(2 * Double.pi * (0.07 + 0.83 * Double(i) / Double(max(1, n - 1))) / (sr / 16))
            modInc2[i] = Float(2 * Double.pi * (0.13 + 0.61 * Double((i * 7 + 3) % n) / Double(max(1, n - 1))) / (sr / 16))
            modPh1[i] = (rng.next() * 0.5 + 0.5) * 6.2831853
            modPh2[i] = (rng.next() * 0.5 + 0.5) * 6.2831853
            fbSign[i] = (i * 5 + 1) % 3 == 0 ? -1 : 1
            if i < apLengths48.count {
                let a = max(3, Int(apLengths48[i] * k)); apLen[i] = a; apBuf[i] = mem.floats(a)
            } else { apLen[i] = 0 }
            if dispSections > 0 {
                let kk = max(1, i < dispK48.count ? Int((Double(dispK48[i]) * k).rounded()) : 8)
                dispK[i] = kk; dispBuf[i] = mem.floats(kk * dispSections)
            }
            gCur[i] = 0.5; gTgt[i] = 0.5; aCur[i] = 0.5; aTgt[i] = 0.5
        }
        // injection / output vectors: four seeded random ±1 vectors, Gram–Schmidt orthonormalised, so the two inputs are
        // orthogonal to each other and the two outputs are orthogonal to each other (decorrelated stereo pair), and none is a
        // Hadamard row (a Hadamard row would excite a single line after the Hadamard feedback matrix).
        var vr = RVRand(seed &* 2654435761 &+ 17)
        var vecs: [[Double]] = (0..<4).map { _ in (0..<n).map { _ in Double(vr.next() >= 0 ? 1 : -1) } }
        for a in 0..<4 {
            for b in 0..<a {
                var d = 0.0; for i in 0..<n { d += vecs[a][i] * vecs[b][i] }
                for i in 0..<n { vecs[a][i] -= d * vecs[b][i] }
            }
            var nn = 0.0; for i in 0..<n { nn += vecs[a][i] * vecs[a][i] }
            nn = max(nn.squareRoot(), 1e-9)
            for i in 0..<n { vecs[a][i] /= nn }
        }
        for i in 0..<n { injL[i] = Float(vecs[0][i]); injR[i] = Float(vecs[1][i]); outL[i] = Float(vecs[2][i]); outR[i] = Float(vecs[3][i]) }
    }

    func reset() {
        for i in 0..<n {
            bufs[i].update(repeating: 0, count: masks[i] + 1)
            if apLen[i] > 0 { apBuf[i].update(repeating: 0, count: apLen[i]) }
            if dispM > 0 { dispBuf[i].update(repeating: 0, count: dispK[i] * dispM) }
            lpS[i] = 0; lpS2[i] = 0; shS[i] = 0; wp[i] = 0; apPos[i] = 0; dispPos[i] = 0
        }
    }

    /// Per-block setup. `t60Mid` seconds (at ~DC…500 Hz), `hfRatio` = T60(hfHz)/T60mid, `bassRatio` = T60(low)/T60mid.
    /// `sizeScale` multiplies every line length; `modDepth` in samples (at 48 k; scaled here).
    func setBlock(t60Mid: Double, hfRatio: Double, hfHz: Double, bassRatio: Double, bassHz: Double,
                  sizeScale: Double, modDepth md: Double, apGain: Double, dispA da: Double) {
        let k = sr / 48000
        modDepth = Float(md * k)
        apG = Float(apGain)
        dispA = Float(da)
        let wd = 2 * Double.pi * min(hfHz, sr * 0.45) / sr
        let cosw = cos(wd)
        let t = max(0.05, t60Mid)
        var eg = 0.0
        for i in 0..<n {
            let dLine = Double(baseLen[i]) * sizeScale
            lenTgt[i] = Float(dLine)       // smoothing happens per control tick toward this target
            // the loop is longer than the delay line: in-loop allpass (mean group delay = its length) and the dispersion chain
            // (group delay at 500 Hz) are part of every round trip, so T60 must be computed from the whole loop
            var d = dLine + Double(apLen[i])
            if dispM > 0 {
                let kk = Double(dispK[i]), a = Double(da)
                d += Double(dispM) * kk * (1 - a * a) / (1 + 2 * a * cos(kk * 2 * Double.pi * 500 / sr) + a * a)
            }
            // loop gain per pass for the mid band
            let g = pow(10.0, -3.0 * d / (t * sr))
            // HF extra loss relative to mid at hfHz, from TWO identical one-poles in series (each does half the dB, so the corner
            // stays high enough that the mid band is not dragged down — a single pole at max DAMP sagged below 500 Hz on the longest lines)
            let r = max(0.02, min(1.0, hfRatio))
            let rho = pow(10.0, -3.0 * (d / sr) * (1.0 / (t * r) - 1.0 / t))       // |H| wanted at hfHz for the pair
            let rh = rho.squareRoot()                                                // per pole
            var p = 0.0
            if rh < 0.99999 {
                let r2 = rh * rh
                let q = 1 - r2 * cosw
                let disc = max(0, q * q - (1 - r2) * (1 - r2))
                p = (q - disc.squareRoot()) / (1 - r2)
            }
            let wm = 2 * Double.pi * 500 / sr
            func hm500(_ pp: Double) -> Double { let h = (1 - pp) / (1 - 2 * pp * cos(wm) + pp * pp).squareRoot(); return h * h }
            // never let the filter pull the 500 Hz decay more than ~15 % below the mid band: back the pole off if it would
            if hm500(p) < 0.85 { var lo = 0.0, hi = p; for _ in 0..<24 { let mid = 0.5 * (lo + hi); if hm500(mid) < 0.85 { hi = mid } else { lo = mid } }; p = lo }
            let hm = hm500(p)
            gTgt[i] = Float(g / hm)
            aTgt[i] = Float(1 - p)
            eg += g * g / max(1e-6, 1 - g * g)         // the output vectors are orthogonal to the injection vectors: the first pass reads nothing
            aTgt[i] = Float(1 - p)
        }
        energyGain = eg / Double(n)
        // low shelf: DC gain = g(1+b), b ≈ (T60low/T60mid-dependent) — one global b from the mean line length
        var dm = 0.0; for i in 0..<n { dm += Double(baseLen[i]) * sizeScale + Double(apLen[i]) }; dm /= Double(n)
        let gm = pow(10.0, -3.0 * dm / (t * sr))
        let gl = pow(10.0, -3.0 * dm / (t * max(1.0, bassRatio) * sr))
        shelfBTgt = Float(max(0, min(0.2, gl / gm - 1)))
        shelfA = Float(1 - exp(-2 * Double.pi * bassHz / sr))
    }

    /// Fast-forward all smoothed state to its targets (used when an engine is first used / reset).
    func snap() {
        for i in 0..<n {
            lenSm[i] = lenTgt[i]; gCur[i] = gTgt[i]; aCur[i] = aTgt[i]; dCur[i] = lenSm[i]
        }
        shelfB = shelfBTgt
    }

    @inline(__always) private func hermite(_ i: Int, _ d: Float) -> Float {
        let b = bufs[i], m = masks[i], w = wp[i]
        let di = Int(d); let f = d - Float(di)
        let a0 = b[(w - di + 1) & m], b0 = b[(w - di) & m], c0 = b[(w - di - 1) & m], d0 = b[(w - di - 2) & m]
        let c1 = 0.5 * (c0 - a0)
        let c2 = a0 - 2.5 * b0 + 2 * c0 - 0.5 * d0
        let c3 = 0.5 * (d0 - a0) + 1.5 * (b0 - c0)
        return ((c3 * f + c2) * f + c1) * f + b0
    }

    @inline(__always) private func control() {
        // advance modulation and smoothed parameters every 16 samples
        shelfB += (shelfBTgt - shelfB) * 0.1
        for i in 0..<n {
            modPh1[i] += modInc1[i]; modPh2[i] += modInc2[i]
            if modPh1[i] > 6.2831853 { modPh1[i] -= 6.2831853 }
            if modPh2[i] > 6.2831853 { modPh2[i] -= 6.2831853 }
            lenSm[i] += (lenTgt[i] - lenSm[i]) * lenSlew
            let m = modDepth * (0.65 * sinf(modPh1[i]) + 0.35 * sinf(modPh2[i]))
            let next = rvClamp(lenSm[i] + m, 3, Float(masks[i] - 4))
            dSlope[i] = (next - dCur[i]) * (1.0 / 16.0)
            gCur[i] += (gTgt[i] - gCur[i]) * 0.15
            aCur[i] += (aTgt[i] - aCur[i]) * 0.15
        }
    }

    /// One sample. Returns the stereo late-field output (before any wet gain).
    @inline(__always) func tick(_ xl: Float, _ xr: Float, _ oL: inout Float, _ oR: inout Float) {
        if counter == 0 { control() }
        counter = (counter + 1) & 15
        var sl: Float = 0, sr_: Float = 0
        for i in 0..<n {
            dCur[i] += dSlope[i]
            let v = hermite(i, dCur[i])
            lpS[i] = rvFlush(lpS[i] + aCur[i] * (v - lpS[i]))        // (a one-pole fed zeros can stick at a denormal: flush its state)
            lpS2[i] = rvFlush(lpS2[i] + aCur[i] * (lpS[i] - lpS2[i]))
            let l = lpS2[i]
            shS[i] = rvFlush(shS[i] + shelfA * (l - shS[i]))
            let o = gCur[i] * (l + shelfB * shS[i])
            y[i] = o
            sl += outL[i] * o; sr_ += outR[i] * o
        }
        oL = sl; oR = sr_
        // fast Walsh–Hadamard (orthogonal) on y
        var h = 1
        while h < n {
            var s = 0
            while s < n {
                for j in s..<(s + h) { let a = y[j], b = y[j + h]; y[j] = a + b; y[j + h] = a - b }
                s += 2 * h
            }
            h <<= 1
        }
        for i in 0..<n {
            var x = y[i] * hadamardScale * fbSign[i] + injL[i] * xl + injR[i] * xr
            // in-loop allpass
            let la = apLen[i]
            if la > 0 {
                let p = apPos[i]
                let z = apBuf[i][p]
                let o = z - apG * x
                apBuf[i][p] = rvFlush(x + apG * o)
                apPos[i] = p + 1 >= la ? 0 : p + 1
                x = o
            }
            // dispersive chain (stretched allpass sections, K samples each): w = x − a·w[n−K]; y = a·w + w[n−K]
            if dispM > 0 {
                let kk = dispK[i], p = dispPos[i], bp = dispBuf[i]
                var s = 0
                var xx = x
                while s < dispM {
                    let idx = s * kk + p
                    let wk = bp[idx]
                    let w = xx - dispA * wk
                    bp[idx] = rvFlush(w)
                    xx = dispA * w + wk
                    s += 1
                }
                dispPos[i] = p + 1 >= kk ? 0 : p + 1
                x = xx
            }
            let wpi = wp[i]
            bufs[i][wpi] = rvFlush(x)
            wp[i] = (wpi + 1) & masks[i]
        }
    }
}

// ============================================================
//  RVShifter — dual-tap Doppler pitch shifter (the H910 lineage): two read taps sweep a window at the transposition
//  rate, equal-power (sin/cos) crossfade. Exact interval by construction; designed for diffuse (reverb-tank) input.
// ============================================================
final class RVShifter {
    let mem = RVMemory()
    let buf: UnsafeMutablePointer<Float>
    let cap: Int
    let win: Double
    var w = 0
    var phase: Double
    init(sampleRate: Double, windowSeconds: Double, phase0: Double) {
        win = windowSeconds * sampleRate
        cap = rvPow2(Int(win) + 16)
        buf = mem.floats(cap)
        phase = phase0
    }
    func reset() { buf.update(repeating: 0, count: cap); w = 0 }
    @inline(__always) func tick(_ x: Float, ratio: Double) -> Float {
        buf[w] = x
        w = (w + 1) & (cap - 1)
        phase -= (ratio - 1) / win
        phase -= floor(phase)
        var p2 = phase + 0.5; p2 -= floor(p2)
        let m = cap - 1
        func tap(_ ph: Double) -> Float {
            let d = 2 + ph * (win - 4)
            let di = Int(d); let f = Float(d - Double(di))
            let a = buf[(w - di) & m], b = buf[(w - di - 1) & m]
            return a + (b - a) * f
        }
        let g1 = Float(sin(Double.pi * phase)), g2 = Float(sin(Double.pi * p2))
        return tap(phase) * g1 + tap(p2) * g2
    }
}

// ============================================================
//  RVStereoPV — stereo phase-vocoder pitch shifter with Laroche–Dolson identity phase locking (1999).
//  Exact intervals for sustained partials (the dual-tap Doppler shifter drifts ~14 cents per octave on a tone because the
//  two taps' phases slip every window — measured, linux/REVERB_DSP_RESEARCH.md §6). One complex FFT carries both channels
//  (L real, R imaginary); hop N/4, Hann analysis + synthesis. Latency N samples (≈ 43 ms at 48 kHz).
//  Real-time: all memory allocated in init.
// ============================================================
final class RVStereoPV {
    let mem = RVMemory()
    let n: Int, half: Int, hop: Int, mask: Int
    let sr: Double
    let win: UnsafeMutablePointer<Float>
    let inL: UnsafeMutablePointer<Float>, inR: UnsafeMutablePointer<Float>
    let outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>
    var iw = 0, ow = 0, count = 0
    // FFT tables / scratch
    let bitrev: UnsafeMutablePointer<Int>
    let twr: UnsafeMutablePointer<Float>, twi: UnsafeMutablePointer<Float>
    let zr: UnsafeMutablePointer<Float>, zi: UnsafeMutablePointer<Float>
    // per channel (0 = L, 1 = R) analysis / synthesis state
    let mag: UnsafeMutablePointer<Float>, ph: UnsafeMutablePointer<Float>, prevPh: UnsafeMutablePointer<Float>
    let psi: UnsafeMutablePointer<Float>, wasPeak: UnsafeMutablePointer<Float>
    let ymag: UnsafeMutablePointer<Float>, yph: UnsafeMutablePointer<Float>
    let peaks: UnsafeMutablePointer<Int>
    let omegaHat: UnsafeMutablePointer<Float>
    let yr: UnsafeMutablePointer<Float>, yi: UnsafeMutablePointer<Float>         // synthesised spectra (both channels, scratch)
    let scale: Float

    init(sampleRate: Double, frameSeconds: Double = 0.0427) {
        sr = sampleRate
        var nn = frameSeconds < 0.03 ? 256 : 2048; while Double(nn) < frameSeconds * sampleRate * 0.95 { nn <<= 1 }       // default (0.0427 s) is exactly the first reverb family's frame
        n = nn; half = nn / 2; hop = nn / 4; mask = nn - 1
        win = mem.floats(nn)
        inL = mem.floats(nn); inR = mem.floats(nn); outL = mem.floats(2 * nn); outR = mem.floats(2 * nn)
        bitrev = mem.ints(nn); twr = mem.floats(nn / 2); twi = mem.floats(nn / 2)
        zr = mem.floats(nn); zi = mem.floats(nn)
        mag = mem.floats(2 * (half + 1)); ph = mem.floats(2 * (half + 1)); prevPh = mem.floats(2 * (half + 1))
        psi = mem.floats(2 * (half + 1)); wasPeak = mem.floats(2 * (half + 1))
        ymag = mem.floats(2 * (half + 1)); yph = mem.floats(2 * (half + 1))
        peaks = mem.ints(half + 1); omegaHat = mem.floats(2 * (half + 1))
        yr = mem.floats(nn); yi = mem.floats(nn)
        for i in 0..<nn { win[i] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(nn))) }
        var bits = 0; while (1 << bits) < nn { bits += 1 }
        for i in 0..<nn { var r = 0; for b in 0..<bits where (i >> b) & 1 == 1 { r |= 1 << (bits - 1 - b) }; bitrev[i] = r }
        for i in 0..<(nn / 2) { twr[i] = Float(cos(2 * Double.pi * Double(i) / Double(nn))); twi[i] = Float(-sin(2 * Double.pi * Double(i) / Double(nn))) }
        // Hann² at 75 % overlap sums to 1.5; the unnormalised inverse FFT carries a factor N
        scale = Float(1.0 / (1.5 * Double(nn)))
    }

    func reset() {
        let m = mem
        _ = m
        for i in 0..<n { inL[i] = 0; inR[i] = 0 }
        for i in 0..<(2 * n) { outL[i] = 0; outR[i] = 0 }
        for i in 0..<(2 * (half + 1)) { prevPh[i] = 0; psi[i] = 0; wasPeak[i] = 0 }
        iw = 0; ow = 0; count = 0
    }

    /// In-place forward complex FFT. (The inverse is conj(FFT(conj z)); the 1/N is folded into `scale`.)
    private func fft(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>) {
        for i in 0..<n { let j = bitrev[i]; if j > i { let a = re[i]; re[i] = re[j]; re[j] = a; let b = im[i]; im[i] = im[j]; im[j] = b } }
        var len = 2
        while len <= n {
            let h = len / 2, step = n / len
            var s = 0
            while s < n {
                var k = 0
                for j in s..<(s + h) {
                    let wr = twr[k], wi = twi[k]
                    let xr = re[j + h], xi = im[j + h]
                    let tr = xr * wr - xi * wi, ti = xr * wi + xi * wr
                    re[j + h] = re[j] - tr; im[j + h] = im[j] - ti
                    re[j] += tr; im[j] += ti
                    k += step
                }
                s += len
            }
            len <<= 1
        }
    }
    private func wrap(_ x: Float) -> Float { x - 6.2831853 * floorf(x / 6.2831853 + 0.5) }

    @inline(__always) func tick(_ xl: Float, _ xr: Float, ratio: Float, _ l: inout Float, _ r: inout Float) {
        inL[iw] = xl; inR[iw] = xr
        iw = (iw + 1) & mask
        count += 1
        if count >= hop { count = 0; frame(ratio) }
        l = rvFlush(outL[ow]); r = rvFlush(outR[ow])
        outL[ow] = 0; outR[ow] = 0
        ow = (ow + 1) & (2 * n - 1)
    }

    private func frame(_ ratio: Float) {
        // windowed frame (oldest first) → z = L + iR
        var p = iw
        for i in 0..<n { zr[i] = inL[p] * win[i]; zi[i] = inR[p] * win[i]; p = (p + 1) & mask }
        fft(zr, zi)
        // split the two real signals' spectra: X_L = (Z[k] + conj Z[N−k])/2, X_R = (Z[k] − conj Z[N−k])/(2i)
        let w1 = 6.2831853 * Float(hop) / Float(n)
        for c in 0..<2 {
            let o = c * (half + 1)
            for k in 0...half {
                let k2 = (n - k) & mask
                let ar = zr[k], ai = zi[k], br = zr[k2], bi = -zi[k2]          // Z[k], conj Z[N−k]
                let re: Float, im: Float
                if c == 0 { re = 0.5 * (ar + br); im = 0.5 * (ai + bi) } else { re = 0.5 * (ai - bi); im = -0.5 * (ar - br) }
                mag[o + k] = (re * re + im * im).squareRoot()
                ph[o + k] = atan2f(im, re)
                // phase advance per hop of the sinusoid living in this bin
                let d = wrap(ph[o + k] - prevPh[o + k] - w1 * Float(k))
                omegaHat[o + k] = w1 * Float(k) + d
                prevPh[o + k] = ph[o + k]
            }
        }
        // synthesis spectra
        for i in 0..<n { yr[i] = 0; yi[i] = 0 }
        for c in 0..<2 {
            let o = c * (half + 1)
            for k in 0...half { ymag[o + k] = 0; yph[o + k] = 0 }
            // peaks
            var np = 0
            var k = 2
            var top: Float = 0
            for q in 1..<half where mag[o + q] > top { top = mag[o + q] }
            let floorMag = top * 1e-4
            while k < half - 1 {
                let m = mag[o + k]
                if m > floorMag && m >= mag[o + k - 1] && m >= mag[o + k + 1] && m >= mag[o + k - 2] && m >= mag[o + k + 2] { peaks[np] = k; np += 1; k += 2 } else { k += 1 }
            }
            for pi in 0..<np {
                let pk = peaks[pi]
                let lo = pi == 0 ? 1 : (peaks[pi - 1] + pk) / 2 + 1
                let hi = pi == np - 1 ? half - 1 : (pk + peaks[pi + 1]) / 2
                let tb = ratio * omegaHat[o + pk] / w1                              // shifted frequency in bins
                let pk2 = Int(tb.rounded())
                if pk2 < 1 || pk2 > half - 1 { continue }
                // phase of the shifted peak: continue from last frame if this bin was a peak, else start from the analysis phase
                let adv = ratio * omegaHat[o + pk]
                let base: Float = wasPeak[o + pk2] > 0 ? psi[o + pk2] + adv : ph[o + pk]
                psi[o + pk2] = wrap(base)
                wasPeak[o + pk2] = 2
                let shift = pk2 - pk
                for kk in lo...hi {
                    let k2 = kk + shift
                    if k2 < 1 || k2 > half - 1 { continue }
                    if mag[o + kk] >= ymag[o + k2] {
                        ymag[o + k2] = mag[o + kk]
                        yph[o + k2] = psi[o + pk2] + (ph[o + kk] - ph[o + pk])
                    }
                }
            }
            for k in 0...half { if wasPeak[o + k] > 0 { wasPeak[o + k] -= 1 } }        // a peak bin stays "alive" for one frame after it vanishes
        }
        // rebuild Z = Y_L + i·Y_R with Hermitian symmetry for each, inverse FFT
        for k in 1..<half {
            let aL = ymag[k], pL = yph[k], aR = ymag[half + 1 + k], pR = yph[half + 1 + k]
            let lr = aL * cosf(pL), li = aL * sinf(pL), rr = aR * cosf(pR), ri = aR * sinf(pR)
            // Z[k] = L[k] + i R[k];  Z[N−k] = conj L[k] + i conj R[k]
            zr[k] = lr - ri;  zi[k] = li + rr
            zr[n - k] = lr + ri; zi[n - k] = -li + rr
        }
        zr[0] = 0; zi[0] = 0; zr[half] = 0; zi[half] = 0
        for i in 0..<n { zi[i] = -zi[i] }
        fft(zr, zi)
        for i in 0..<n {
            let o = (ow + i) & (2 * n - 1)
            outL[o] += zr[i] * win[i] * scale
            outR[o] -= zi[i] * win[i] * scale                    // conj of the transform: R is minus the imaginary part
        }
    }
}
