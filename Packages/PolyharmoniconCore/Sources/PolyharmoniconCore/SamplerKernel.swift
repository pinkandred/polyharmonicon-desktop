import Foundation

/// Windowed-sinc read kernels for the sampler (see linux/SAMPLER_DSP_RESEARCH.md).
/// A voice reads its sample at `ratio` source frames per output frame. Playing UP (ratio > 1) must remove everything
/// above the new Nyquist or it folds back as aliasing, so the kernel's cutoff follows the ratio and its support
/// stretches with it. 64 taps cover ratio 1…2 (ratio > 2 steps down an octave mip level first). All kernels have unity
/// DC gain at every phase and are indexed by 256 fractional phases + linear phase interpolation (≈ −90 dB error).
/// Tables are built once, off the audio thread (`SamplerKernels.shared` is touched by `SamplerEngine.init`).
public final class SamplerKernels {
    public static let shared = SamplerKernels()
    public static let wideTaps = 64, narrowTaps = 32
    public static let wideSteps = 16                 // cutoff classes per octave of ratio
    public static let maxClass = 48                  // ratio up to 2^(48/16) = 8
    public static let narrowPhases = 512, widePhases = 256

    /// ratio ≤ 1 (down-pitch / unity): 32 taps, no aliasing possible, cutoff just under Nyquist.
    public let narrow: [Float]
    /// class k = ceil(16·log2 ratio): cutoff = 0.97 / 2^(k/16) (rounded so the cutoff is never above what the ratio needs).
    public let wide: [[Float]]

    static func kaiser(_ x: Double, _ beta: Double) -> Double {
        func i0(_ z: Double) -> Double { var s = 1.0, t = 1.0; for k in 1..<40 { t *= (z / 2) / Double(k); s += t * t }; return s }
        return abs(x) >= 1 ? 0 : i0(beta * (1 - x * x).squareRoot()) / i0(beta)
    }
    static func build(taps: Int, phases: Int, cutoff c: Double, beta: Double = 9) -> [Float] {
        var w = [Float](repeating: 0, count: (phases + 1) * taps)
        let half = Double(taps) / 2
        var row = [Double](repeating: 0, count: taps)
        for p in 0...phases {
            let frac = Double(p) / Double(phases)
            var sum = 0.0
            for k in 0..<taps {
                let x = Double(k) - (half - 1) - frac
                let s = abs(x) < 1e-12 ? c : sin(Double.pi * c * x) / (Double.pi * x)
                row[k] = s * kaiser(x / half, beta); sum += row[k]
            }
            for k in 0..<taps { w[p * taps + k] = Float(row[k] / sum) }
        }
        return w
    }
    private init() {
        narrow = SamplerKernels.build(taps: SamplerKernels.narrowTaps, phases: SamplerKernels.narrowPhases, cutoff: 0.97)
        var t: [[Float]] = [narrow]   // class 0 = ratio 1: never read as "wide"; placeholder keeps indexing simple
        for k in 1...SamplerKernels.maxClass {
            let c = 0.97 / pow(2.0, Double(k) / Double(SamplerKernels.wideSteps))
            // 64 taps stretched: the kernel is defined in SOURCE samples; at cutoff c its main lobe is 1/c wide, so
            // class k > 16 (ratio > 2, only used by looped samples that have no mips) loses stop-band depth (measured).
            t.append(SamplerKernels.build(taps: SamplerKernels.wideTaps, phases: SamplerKernels.widePhases, cutoff: c))
        }
        wide = t
    }
    public static func classFor(ratio r: Double) -> Int { min(maxClass, max(1, Int((16 * log2(r)).rounded(.up)))) }

    /// One output sample from an UNPADDED mono buffer at fractional source position `pos` with `ratio` source frames per output frame (band-limited when
    /// ratio > 1). Out-of-range taps read as silence. Used by the one-shot drum player; the SMPL voices have their own padded, SIMD loops.
    public func read(_ b: UnsafePointer<Float>, count: Int, pos: Double, ratio: Double) -> Float {
        let ip = Int(pos), fr = pos - Double(ip)
        let narrowRow = ratio <= 1.0000001
        let taps = narrowRow ? SamplerKernels.narrowTaps : SamplerKernels.wideTaps
        let phases = Double(narrowRow ? SamplerKernels.narrowPhases : SamplerKernels.widePhases)
        let table = narrowRow ? narrow : wide[SamplerKernels.classFor(ratio: min(8, ratio))]
        let f = fr * phases, p0 = Int(f), a = Float(f - Double(p0))
        var acc: Float = 0
        let o = ip - (taps / 2 - 1)
        table.withUnsafeBufferPointer { t in
            let r0 = p0 * taps, r1 = r0 + taps
            for k in 0..<taps {
                let i = o + k
                if i < 0 || i >= count { continue }
                acc += b[i] * (t[r0 + k] + a * (t[r1 + k] - t[r0 + k]))
            }
        }
        return acc
    }
}
