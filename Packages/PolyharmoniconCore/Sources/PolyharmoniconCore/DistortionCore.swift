import Foundation

// ------------------------------------------------------------
//  Shared parts of the distortion family (TAPE SATURATION · DISTORTION · FUZZ · BIT CRUSH): a polyphase half-band oversampler
//  (2× or 4×, linear phase, every zero tap skipped), a small float biquad, parameter smoothers and the knob → physical maps.
//  Research, measurements and the reasons for every number: linux/DISTORTION_DSP_RESEARCH.md.
//  Everything is allocated in init (main thread); process() only does arithmetic on preallocated memory.
// ------------------------------------------------------------

@inline(__always) public func dsFamilyCode(_ mode: String) -> Int {
    switch mode { case "tapesat2": return 0; case "dist2": return 1; case "fuzz2": return 2; case "crush2": return 3; default: return -1 }
}

public let dsFamilyModeIds = ["tapesat2", "dist2", "fuzz2", "crush2"]

@inline(__always) func dsFlush(_ x: Float) -> Float { abs(x) < 1e-20 ? 0 : x }
@inline(__always) func dsSafe(_ x: Float) -> Float { x.isFinite ? (abs(x) < 1e-25 ? 0 : max(-64, min(64, x))) : 0 }          // NaN/Inf → 0, denormals → 0

/// Kaiser-windowed half-band low-pass (cut-off fs/4) as causal taps hc[0...2M]; hc[M] = 0.5, every other tap on the even side is exactly zero.
func dsHalfbandTaps(M: Int, beta: Double) -> [Double] {
    func i0(_ z: Double) -> Double { var s = 1.0, t = 1.0; for k in 1..<60 { t *= (z / 2) / Double(k); s += t * t }; return s }
    var h = (0...(2 * M)).map { j -> Double in
        let n = Double(j - M)
        let sinc = j == M ? 0.5 : sin(Double.pi * n / 2) / (Double.pi * n)
        let w = i0(beta * (1 - pow(n / Double(M + 1), 2)).squareRoot()) / i0(beta)
        return abs(sinc) < 1e-12 ? 0 : sinc * w
    }
    let sum = h.reduce(0, +); h = h.map { $0 / sum }
    return h
}

/// One half-band stage (factor 2): `up` doubles the rate (gain 2 restored), `down` halves it. Both are causal: a round trip delays the signal by M samples
/// of the HIGH rate in each direction.
final class DSHalfband {
    let M: Int
    private var upEven: [(Int, Float)] = [], upOdd: [(Int, Float)] = [], downAll: [(Int, Float)] = []
    private let xh: UnsafeMutablePointer<Float>, zh: UnsafeMutablePointer<Float>
    private let maxN: Int
    private var xhLen: Int, zhLen: Int
    init(M: Int, beta: Double, maxChunk: Int) {
        self.M = M; maxN = maxChunk
        let hc = dsHalfbandTaps(M: M, beta: beta)
        for (j, v) in hc.enumerated() where v != 0 {
            if j % 2 == 0 { upEven.append((j / 2, Float(2 * v))) } else { upOdd.append(((j - 1) / 2, Float(2 * v))) }
            downAll.append((j, Float(v)))
        }
        xhLen = M + 1 + maxChunk; zhLen = 2 * M + 2 * maxChunk + 2
        xh = .allocate(capacity: xhLen); xh.initialize(repeating: 0, count: xhLen)
        zh = .allocate(capacity: zhLen); zh.initialize(repeating: 0, count: zhLen)
    }
    deinit { xh.deallocate(); zh.deallocate() }
    func reset() { xh.update(repeating: 0, count: xhLen); zh.update(repeating: 0, count: zhLen) }

    /// x[0..<n] → out[0..<2n]
    func up(_ x: UnsafePointer<Float>, _ n: Int, _ out: UnsafeMutablePointer<Float>) {
        let base = M + 1
        for i in 0..<n { xh[base + i] = x[i] }
        for i in 0..<n {
            var a: Float = 0, b: Float = 0
            for (k, h) in upEven { a += h * xh[base + i - k] }
            for (k, h) in upOdd { b += h * xh[base + i - k] }
            out[2 * i] = a; out[2 * i + 1] = b
        }
        for i in 0..<(M + 1) { xh[i] = xh[n + i] }                 // keep the last M+1 inputs
    }
    /// z[0..<2n] → out[0..<n]
    func down(_ z: UnsafePointer<Float>, _ n: Int, _ out: UnsafeMutablePointer<Float>) {
        let base = 2 * M
        for i in 0..<(2 * n) { zh[base + i] = z[i] }
        for i in 0..<n {
            var a: Float = 0
            for (j, h) in downAll { a += h * zh[base + 2 * i - j] }
            out[i] = a
        }
        for i in 0..<(2 * M) { zh[i] = zh[2 * n + i] }
    }
}

/// 1×, 2× (79-tap half-band, 39 samples of latency), 4× (plus a 41-tap stage: 49) or 8× (plus a 81-tap stage: 59) around a nonlinearity.
/// Usage per chunk (n ≤ chunk): `let w = os.up(x, n)`; process `w[0 ..< n·factor]` in place; `os.down(n, out)`.
final class DSOversampler {
    static let chunk = 256
    let factor: Int
    private let s1: DSHalfband?, s2: DSHalfband?, s3: DSHalfband?
    private let w1: UnsafeMutablePointer<Float>, w2: UnsafeMutablePointer<Float>, w3: UnsafeMutablePointer<Float>
    var latency: Int { factor == 1 ? 0 : (factor == 2 ? 39 : (factor == 4 ? 49 : 59)) }
    init(factor: Int) {
        self.factor = factor
        s1 = factor >= 2 ? DSHalfband(M: 39, beta: 9, maxChunk: DSOversampler.chunk) : nil
        s2 = factor >= 4 ? DSHalfband(M: 20, beta: 8, maxChunk: DSOversampler.chunk * 2) : nil
        s3 = factor >= 8 ? DSHalfband(M: 40, beta: 9, maxChunk: DSOversampler.chunk * 4) : nil
        w1 = .allocate(capacity: DSOversampler.chunk * 2 + 8); w1.initialize(repeating: 0, count: DSOversampler.chunk * 2 + 8)
        w2 = .allocate(capacity: DSOversampler.chunk * 4 + 8); w2.initialize(repeating: 0, count: DSOversampler.chunk * 4 + 8)
        w3 = .allocate(capacity: DSOversampler.chunk * 8 + 8); w3.initialize(repeating: 0, count: DSOversampler.chunk * 8 + 8)
    }
    deinit { w1.deallocate(); w2.deallocate(); w3.deallocate() }
    func reset() { s1?.reset(); s2?.reset(); s3?.reset() }
    func up(_ x: UnsafePointer<Float>, _ n: Int) -> UnsafeMutablePointer<Float> {
        switch factor {
        case 1: for i in 0..<n { w1[i] = x[i] }; return w1
        case 2: s1!.up(x, n, w1); return w1
        case 4: s1!.up(x, n, w1); s2!.up(w1, 2 * n, w2); return w2
        default: s1!.up(x, n, w1); s2!.up(w1, 2 * n, w2); s3!.up(w2, 4 * n, w3); return w3
        }
    }
    func down(_ n: Int, _ out: UnsafeMutablePointer<Float>) {
        switch factor {
        case 1: for i in 0..<n { out[i] = w1[i] }
        case 2: s1!.down(w1, n, out)
        case 4: s2!.down(w2, 2 * n, w1); s1!.down(w1, n, out)
        default: s3!.down(w3, 4 * n, w2); s2!.down(w2, 2 * n, w1); s1!.down(w1, n, out)
        }
    }
}

/// Lab/test switches (defaults are the shipping values). Read when an engine is created.
public enum DSTuning {
    public nonisolated(unsafe) static var distFactor = 8
    public nonisolated(unsafe) static var fuzzFactor = 8
    public nonisolated(unsafe) static var tapeFactor = 4
}

/// Transposed direct-form II biquad in Float with RBJ designs (coefficients are computed in Double).
struct DSBiquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var z1: Float = 0, z2: Float = 0
    @inline(__always) mutating func run(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
    mutating func flush() { z1 = dsFlush(z1); z2 = dsFlush(z2) }
    mutating func reset() { z1 = 0; z2 = 0 }
    mutating func set(_ b0: Double, _ b1: Double, _ b2: Double, _ a0: Double, _ a1: Double, _ a2: Double) {
        self.b0 = Float(b0 / a0); self.b1 = Float(b1 / a0); self.b2 = Float(b2 / a0); self.a1 = Float(a1 / a0); self.a2 = Float(a2 / a0)
    }
    mutating func lowpass(_ f: Double, _ q: Double, _ fs: Double) {
        let w = 2 * Double.pi * min(f, fs * 0.49) / fs, al = sin(w) / (2 * q), c = cos(w)
        set((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + al, -2 * c, 1 - al)
    }
    mutating func highpass(_ f: Double, _ q: Double, _ fs: Double) {
        let w = 2 * Double.pi * min(f, fs * 0.49) / fs, al = sin(w) / (2 * q), c = cos(w)
        set((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + al, -2 * c, 1 - al)
    }
    mutating func lowShelf(_ f: Double, _ dB: Double, _ fs: Double) {
        let A = pow(10, dB / 40), w = 2 * Double.pi * min(f, fs * 0.49) / fs, c = cos(w), al = sin(w) / 2 * 2.0.squareRoot(), t = 2 * A.squareRoot() * al
        set(A * ((A + 1) - (A - 1) * c + t), 2 * A * ((A - 1) - (A + 1) * c), A * ((A + 1) - (A - 1) * c - t),
            (A + 1) + (A - 1) * c + t, -2 * ((A - 1) + (A + 1) * c), (A + 1) + (A - 1) * c - t)
    }
    mutating func highShelf(_ f: Double, _ dB: Double, _ fs: Double) {
        let A = pow(10, dB / 40), w = 2 * Double.pi * min(f, fs * 0.49) / fs, c = cos(w), al = sin(w) / 2 * 2.0.squareRoot(), t = 2 * A.squareRoot() * al
        set(A * ((A + 1) + (A - 1) * c + t), -2 * A * ((A - 1) + (A + 1) * c), A * ((A + 1) + (A - 1) * c - t),
            (A + 1) - (A - 1) * c + t, 2 * ((A - 1) - (A + 1) * c), (A + 1) - (A - 1) * c - t)
    }
}

/// Control smoother used per sub-block: one-pole toward the target, snapping when within a hair (so parameters reach their values exactly).
struct DSSmooth {
    var v: Float = 0, set = false
    @inline(__always) mutating func step(_ target: Float, _ k: Float) -> Float {
        if !set { v = target; set = true }
        v += (target - v) * k
        if abs(target - v) < 1e-5 { v = target }
        return v
    }
    mutating func rearm() { set = false }
}

/// Knob (0…100) → physical maps, public so the lab, the tests and the readouts quote the numbers the engines use.
public enum DSMap {
    // TAPE SATURATION
    public static func tapeDriveDB(_ d: Double) -> Double { -6 + rvClamp(d, 0, 100) * 0.30 }                         // −6 … +24 dB of record level
    public static func tapeKneeP(_ k: Double) -> Double { 1.6 + rvClamp(k, 0, 100) / 100 * 2.6 }                  // 1.6 (gradual) … 4.2 (hard)
    public static func tapeBias(_ b: Double) -> Double { (rvClamp(b, 0, 100) - 50) / 50 }                           // −1 starved … +1 over-biased
    public static func tapeFocus(_ f: Double) -> Double { (rvClamp(f, 0, 100) - 50) / 50 }                         // −1 bass first … +1 treble first
    // DISTORTION
    public static func distDriveDB(_ d: Double) -> Double { rvClamp(d, 0, 100) * 0.42 }                              // 0 … +42 dB
    public static func distClipP(_ c: Double) -> Double { 1.5 * pow(8.0, rvClamp(c, 0, 100) / 100) }               // 1.5 (soft) … 12 (hard)
    public static func distTightHz(_ t: Double) -> Double { 20 * pow(35.0, rvClamp(t, 0, 100) / 100) }             // 20 … 700 Hz
    // FUZZ
    public static func fuzzGainDB(_ g: Double) -> Double { 6 + rvClamp(g, 0, 100) * 0.40 }                          // +6 … +46 dB
    public static func fuzzTightHz(_ t: Double) -> Double { 40 * pow(10.0, rvClamp(t, 0, 100) / 100) }             // 40 … 400 Hz
    // BIT CRUSH
    public static func crushBits(_ b: Double) -> Double { 1 + 15 * rvClamp(b, 0, 100) / 100 }                       // 1 … 16 bits
    public static func crushRateHz(_ r: Double, sr: Double) -> Double { sr * pow(2.0, -(1 - rvClamp(r, 0, 100) / 100) * 8) }   // sr … sr/256
    public static func crushDriveDB(_ d: Double) -> Double { -12 + rvClamp(d, 0, 100) * 0.36 }                      // −12 … +24 dB
    // common
    public static func levelDB(_ l: Double) -> Double { (rvClamp(l, 0, 100) - 50) * 0.24 }                          // −12 … +12 dB
}
