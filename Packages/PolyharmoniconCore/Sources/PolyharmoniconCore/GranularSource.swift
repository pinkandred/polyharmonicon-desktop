import Foundation

// ============================================================
//  GranularSource — the material a QUANTA voice plays.
//  Built on the control thread (never on the render thread) and handed over whole. It holds:
//    • the trimmed region of the sample, DC removed, with 4 guard samples either side (no branch in the Hermite read),
//    • a mip pyramid of zero-phase low-passed copies (cutoff 0.78·Nyquist/2^k) so transposing UP does not fold the top of the
//      spectrum back into the audible band (the old engine read the raw sample at any speed: measured aliasing 0 dB),
//    • a loudness gain, so a quiet field recording and a hot drum loop start at the same level.
//  All storage is one raw allocation owned by this object; the render thread only reads it.
// ============================================================
public final class GranularSource {
    public static let pad = 4
    public static let levelCount = 4            // 0 = full band, k = cutoff 0.78·Nyquist / 2^k (steps for speed ≤ 1, 2, 4, 8)
    public let rate: Double                     // sample rate of the material
    public let count: Int                       // samples in the playable region
    public let gain: Float                      // loudness normalisation (includes the sample's own gain trim)
    public let peak: Float
    private let storage: UnsafeMutablePointer<Float>
    private let stride: Int

    /// Pointer to element 0 of mip `k`'s region (valid to read from -pad … count+pad-1).
    @inline(__always) public func level(_ k: Int) -> UnsafePointer<Float> {
        UnsafePointer(storage + k * stride + GranularSource.pad)
    }

    /// - Parameters: `buffer` is the full untrimmed sample; `start`/`end` the non-destructive trim; `trim` the sample's own gain.
    public init(buffer: [Float], sampleRate: Double, start: Int, end: Int, trim: Double = 1) {
        let s = max(0, min(start, buffer.count)), e = max(s, min(end, buffer.count))
        var region = Array(buffer[s..<e])
        if region.count < 16 { region += [Float](repeating: 0, count: 16 - region.count) }
        for i in 0..<region.count where !region[i].isFinite { region[i] = 0 }
        rate = sampleRate > 0 ? sampleRate : 48000
        count = region.count
        let n = count, pad = GranularSource.pad
        stride = n + 2 * pad
        storage = .allocate(capacity: stride * GranularSource.levelCount)
        storage.initialize(repeating: 0, count: stride * GranularSource.levelCount)

        // DC removal: a constant offset through the grain windows would put a tone at the grain rate on every note.
        var mean = 0.0
        for v in region { mean += Double(v) }
        mean /= Double(n)
        let m = Float(mean)
        for i in 0..<n { region[i] -= m }

        // loudness: K-weighted RMS (ITU-R BS.1770 pre-filter + RLB high-pass) of the whole region, so a dull bass and a bright
        // vocal that sound equally loud start at the same level; the peak cap below keeps a very spiky sample from being over-driven
        let p90 = GranularSource.kWeightedRMS(region, rate: rate)
        var pk: Float = 0
        for v in region { pk = max(pk, abs(v)) }
        let target = 0.176   // -15 dBFS RMS (K-weighted): measured to sit within a few dB of the ANALOG / FLOW voices at a default patch
        var g = p90 > 1e-6 ? target / p90 : 1.0
        g = min(12, max(0.08, g))
        if Double(pk) * g > 1.2 { g = 1.2 / Double(max(pk, 1e-6)) }
        peak = pk
        gain = Float(g * max(0.0, min(2.0, trim)))

        // level 0 + mip pyramid
        for i in 0..<n { storage[pad + i] = region[i] }
        for k in 1..<GranularSource.levelCount {
            let fc = 0.78 * 0.5 * rate / Double(1 << k)
            let f = GranularSource.zeroPhaseLowpass(region, cutoff: fc, rate: rate)
            for i in 0..<n { storage[k * stride + pad + i] = f[i] }
        }
        // guard samples: mirror the first/last sample (the engine never reads them for audible output; they only make the
        // 4-point read branch-free at the extremes)
        for k in 0..<GranularSource.levelCount {
            let b = storage + k * stride
            for j in 0..<pad { b[j] = b[pad]; b[pad + n + j] = b[pad + n - 1] }
        }
    }
    deinit { storage.deallocate() }

    /// K-weighted RMS (48 kHz coefficients; the weighting is only used to equalise materials, so the rate error is immaterial).
    static func kWeightedRMS(_ x: [Float], rate: Double) -> Double {
        let sh: [Double] = [1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585]
        let hp: [Double] = [1, -2, 1, -1.99004745483398, 0.99007225036621]
        var a = (0.0, 0.0, 0.0, 0.0), b = (0.0, 0.0, 0.0, 0.0), acc = 0.0
        for v in x {
            let u = Double(v)
            let y = sh[0] * u + sh[1] * a.0 + sh[2] * a.1 - sh[3] * a.2 - sh[4] * a.3
            a = (u, a.0, y, a.2)
            let z = hp[0] * y + hp[1] * b.0 + hp[2] * b.1 - hp[3] * b.2 - hp[4] * b.3
            b = (y, b.0, z, b.2)
            acc += z * z
        }
        return (acc / Double(max(1, x.count))).squareRoot()
    }

    /// 4th-order Butterworth, run forward then backward (zero phase, 8th-order magnitude), on an even-reflected extension.
    static func zeroPhaseLowpass(_ x: [Float], cutoff: Double, rate: Double) -> [Float] {
        let n = x.count, ext = min(n - 1, 4096)
        var y = [Double](repeating: 0, count: n + 2 * ext)
        for i in 0..<ext { y[i] = Double(x[ext - i]) }
        for i in 0..<n { y[ext + i] = Double(x[i]) }
        for i in 0..<ext { y[ext + n + i] = Double(x[n - 2 - i]) }
        let w = 2 * Double.pi * min(cutoff, 0.49 * rate) / rate
        let cw = cos(w), sw = sin(w)
        // two cascaded biquads with Butterworth Qs for order 4
        for q in [0.5411961, 1.3065630] {
            let al = sw / (2 * q), a0 = 1 + al
            let b0 = (1 - cw) / 2 / a0, b1 = (1 - cw) / a0, b2 = b0
            let a1 = -2 * cw / a0, a2 = (1 - al) / a0
            for dir in 0..<2 {
                var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
                // prime the state with the first sample (DC-consistent) to avoid a start-up transient
                let first = dir == 0 ? y[0] : y[y.count - 1]
                x1 = first; x2 = first; y1 = first; y2 = first
                if dir == 0 {
                    for i in 0..<y.count { let o = b0 * y[i] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2; x2 = x1; x1 = y[i]; y2 = y1; y1 = o; y[i] = o }
                } else {
                    var i = y.count - 1
                    while i >= 0 { let o = b0 * y[i] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2; x2 = x1; x1 = y[i]; y2 = y1; y1 = o; y[i] = o; i -= 1 }
                }
            }
        }
        return (0..<n).map { Float(y[ext + $0]) }
    }
}
