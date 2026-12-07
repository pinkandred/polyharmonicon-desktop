import Foundation

/// Offline sample analysis used by the capture workflow and AUTO SAMPLE (control thread only; allocates freely).
/// Every function is a suggestion computed from the audio: the sample's own buffer is never rewritten (non-destructive trim).
public enum SampleAnalysis {
    public static func peak(_ x: [Float]) -> Float { x.reduce(0) { max($0, abs($1)) } }
    public static func db(_ v: Double) -> Double { 20 * log10(max(1e-12, v)) }
    public static func rms(_ x: ArraySlice<Float>) -> Double {
        x.isEmpty ? 0 : sqrt(x.reduce(0.0) { $0 + Double($1 * $1) } / Double(x.count))
    }
    /// Fraction of frames at or beyond ±0.999 (digital clipping on the way in).
    public static func clippedFraction(_ x: [Float]) -> Double {
        x.isEmpty ? 0 : Double(x.reduce(0) { $0 + (abs($1) >= 0.999 ? 1 : 0) }) / Double(x.count)
    }
    /// Linear gain that brings the peak to `targetDB` (never boosts a silent buffer).
    public static func normalizeGain(_ x: [Float], targetDB: Double = -1) -> Double {
        let p = Double(peak(x))
        return p < 1e-5 ? 1 : pow(10, targetDB / 20) / p
    }

    /// 1 ms-hop peak envelope (linear).
    static func envelope(_ x: [Float], hop: Int) -> [Float] {
        var e = [Float](); e.reserveCapacity(x.count / hop + 1)
        var i = 0
        while i < x.count { var m: Float = 0; for j in i..<min(x.count, i + hop) { m = max(m, abs(x[j])) }; e.append(m); i += hop }
        return e
    }

    /// First / last audible frame. `thresholdDB` is relative to the sample's own peak (with an absolute floor), so quiet captures trim sensibly.
    /// `prerollMs` keeps a little room before the attack so a transient is never clipped; `tailMs` after the last audible frame.
    public static func trimSilence(_ x: [Float], sampleRate sr: Double, thresholdDB: Double = -50, prerollMs: Double = 3, tailMs: Double = 30) -> (start: Int, end: Int) {
        guard !x.isEmpty else { return (0, 0) }
        let p = Double(peak(x))
        guard p > 1e-5 else { return (0, x.count) }
        let thr = Float(max(p * pow(10, thresholdDB / 20), 1e-4))
        var a = 0; while a < x.count && abs(x[a]) < thr { a += 1 }
        var b = x.count; while b > a && abs(x[b - 1]) < thr { b -= 1 }
        let pre = Int(prerollMs * 0.001 * sr), tail = Int(tailMs * 0.001 * sr)
        return (max(0, a - pre), min(x.count, b + tail))
    }

    /// First attack: the first frame where the 1 ms envelope rises above `rel` of the peak (default −30 dB), refined backwards to where it left the noise floor.
    public static func firstOnset(_ x: [Float], sampleRate sr: Double, rel: Double = -30) -> Int? {
        let p = peak(x); guard p > 1e-5 else { return nil }
        let hop = max(1, Int(sr * 0.001))
        let env = envelope(x, hop: hop)
        let thr = p * Float(pow(10, rel / 20))
        guard let k = env.firstIndex(where: { $0 >= thr }) else { return nil }
        var f = k * hop
        let floorV = thr * 0.1
        while f > 0 && abs(x[f]) > floorV { f -= 1 }
        return f
    }

    public struct RootEstimate { public var midi: Int; public var cents: Double; public var frequency: Double; public var confidence: Double }

    /// Pitch of the sustained part by YIN (de Cheveigné & Kawahara 2002), median over several windows after the attack.
    /// Returns nil when there is no clear pitch (noise, drums): confidence below 0.8 is never reported.
    public static func detectRoot(_ x: [Float], sampleRate sr: Double, minHz: Double = 27, maxHz: Double = 4200) -> RootEstimate? {
        let W = 2048
        let maxTau = min(W, Int(sr / minHz)), minTau = max(2, Int(sr / maxHz))
        guard x.count >= W + maxTau + 8 else { return nil }
        let start = firstOnset(x, sampleRate: sr) ?? 0
        var estimates = [(Double, Double)]()
        let span = x.count - (W + maxTau)
        let from = min(span, start + Int(0.04 * sr)), to = min(span, from + Int(0.5 * sr))
        let step = max(256, (to - from) / 8)
        var pos = from
        while pos <= to {
            if let (f, c) = yin(x, at: pos, W: W, minTau: minTau, maxTau: maxTau, sr: sr) { estimates.append((f, c)) }
            pos += step
        }
        guard estimates.count >= 2 else { return nil }
        let good = estimates.filter { $0.1 >= 0.8 }.map { $0.0 }.sorted()
        guard good.count >= max(2, estimates.count / 2) else { return nil }
        let f = good[good.count / 2]
        let m = 69 + 12 * log2(f / 440)
        let nearest = Int(m.rounded())
        return RootEstimate(midi: nearest, cents: (m - Double(nearest)) * 100, frequency: f,
                            confidence: Double(good.count) / Double(estimates.count))
    }

    static func yin(_ x: [Float], at p: Int, W: Int, minTau: Int, maxTau: Int, sr: Double) -> (Double, Double)? {
        var d = [Double](repeating: 0, count: maxTau + 1)
        x.withUnsafeBufferPointer { b in
            for tau in 1...maxTau {
                var s = 0.0
                for j in 0..<W { let v = Double(b[p + j] - b[p + j + tau]); s += v * v }
                d[tau] = s
            }
        }
        var cm = [Double](repeating: 1, count: maxTau + 1)
        var run = 0.0
        for tau in 1...maxTau { run += d[tau]; cm[tau] = run > 0 ? d[tau] * Double(tau) / run : 1 }
        var tau = minTau
        while tau < maxTau {
            if cm[tau] < 0.12 {
                while tau + 1 < maxTau && cm[tau + 1] < cm[tau] { tau += 1 }
                let a = cm[tau - 1], b = cm[tau], c = cm[tau + 1]
                let den = a - 2 * b + c
                let shift = abs(den) > 1e-12 ? 0.5 * (a - c) / den : 0
                return (sr / (Double(tau) + shift), 1 - b)
            }
            tau += 1
        }
        return nil
    }

    /// A seamless sustain loop: end near 85 % of the sample, start an integer number of periods earlier at the same rising zero-crossing phase,
    /// chosen to minimise the sample-to-sample mismatch across the seam. Returns nil for material with no stable period.
    public static func suggestLoop(_ x: [Float], sampleRate sr: Double, rootHz: Double) -> (start: Int, end: Int)? {
        let period = sr / rootHz
        guard period > 8, Double(x.count) > period * 24 else { return nil }
        let target = Int(Double(x.count) * 0.85)
        func zc(near t: Int) -> Int? {
            var i = max(1, t)
            while i < x.count - 1 { if x[i - 1] < 0 && x[i] >= 0 { return i }; i += 1 }
            return nil
        }
        guard let end = zc(near: target - Int(period)) else { return nil }
        let cycles = max(4, Int((Double(x.count) * 0.35) / period))
        var best: (Int, Double)? = nil
        for c in max(2, cycles - 3)...(cycles + 3) {
            let s = end - Int((Double(c) * period).rounded())
            guard s > Int(period), let s2 = zc(near: s - 2), abs(s2 - s) < Int(period / 2) else { continue }
            var err = 0.0
            for j in 0..<Int(period * 2) where s2 + j < end && end + j < x.count { let v = Double(x[s2 + j] - x[end + j]); err += v * v }
            if best == nil || err < best!.1 { best = (s2, err) }
        }
        guard let (s, _) = best, end - s >= 64 else { return nil }
        return (s, end)
    }
}
