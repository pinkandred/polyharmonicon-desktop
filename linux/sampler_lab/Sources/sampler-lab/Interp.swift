import Foundation
import PolyharmoniconCore

// ---- INTERPOLATION / RESAMPLING EXPERIMENT: candidate read kernels on a long mono buffer, ratio r = source samples per output sample ----
enum Kind: Int, CaseIterable { case linear, hermite, lagrange6, sinc16, sinc32, sinc16mip
    var name: String { ["linear (old)", "Hermite 4-pt", "Lagrange 6-pt", "windowed sinc 16 tap, cutoff follows ratio", "windowed sinc 32 tap (×⌈r⌉), cutoff follows ratio", "mip pyramid (octaves) + sinc 32 tap"][rawValue] } }

func kaiser(_ x: Double, _ beta: Double) -> Double {   // x in [-1, 1]
    func i0(_ z: Double) -> Double { var s = 1.0, t = 1.0; for k in 1..<40 { t *= (z / 2) / Double(k); s += t * t }; return s }
    return abs(x) >= 1 ? 0 : i0(beta * (1 - x * x).squareRoot()) / i0(beta)
}

/// Table of windowed-sinc kernels: `phases` fractional positions × `taps` weights, cutoff `c` (1 = source Nyquist).
struct SincTable {
    let taps: Int, phases: Int
    var w: [Float]
    init(taps: Int, phases: Int, cutoff c: Double, beta: Double = 9) {
        self.taps = taps; self.phases = phases
        w = [Float](repeating: 0, count: (phases + 1) * taps)
        let half = Double(taps) / 2
        for p in 0...phases {
            let frac = Double(p) / Double(phases)
            var sum = 0.0
            var row = [Double](repeating: 0, count: taps)
            for k in 0..<taps {
                let x = Double(k) - (half - 1) - frac            // tap k sits at integer offset (k − (half−1)) from floor(position); x = distance to the output position
                let s = abs(x) < 1e-12 ? c : sin(Double.pi * c * x) / (Double.pi * x)
                row[k] = s * kaiser(x / half, beta); sum += row[k]
            }
            for k in 0..<taps { w[p * taps + k] = Float(row[k] / sum) }      // unity DC gain at every phase
        }
    }
}

final class Resampler {
    let kind: Kind
    var tables: [Int: SincTable] = [:]        // by quantised cutoff
    init(_ k: Kind) { kind = k }
    func table(taps: Int, cutoff: Double, stretch: Bool = false) -> SincTable {
        let q = Int((cutoff * 48).rounded(.up))        // 48 classes per unit cutoff (rounded UP in count → cutoff never above the need by more than 2 %)
        let key = taps * 1000 + q
        if let t = tables[key] { return t }
        let t = SincTable(taps: taps, phases: 512, cutoff: min(1, max(0.02, Double(q) / 48)) * 0.97, beta: 9)
        tables[key] = t; return t
    }
    /// Render `n` output samples from `x` starting at `start` (source samples), step `ratio`.
    func run(_ x: [Float], ratio: Double, n: Int, start: Double) -> [Float] {
        var out = [Float](repeating: 0, count: n)
        x.withUnsafeBufferPointer { b in
            switch kind {
            case .linear:
                var p = start
                for i in 0..<n { let ip = Int(p); let f = Float(p - Double(ip)); out[i] = b[ip] * (1 - f) + b[ip + 1] * f; p += ratio }
            case .hermite:
                var p = start
                for i in 0..<n { let ip = Int(p); let f = Float(p - Double(ip))
                    let ym1 = b[ip - 1], y0 = b[ip], y1 = b[ip + 1], y2 = b[ip + 2]
                    let c1 = 0.5 * (y1 - ym1), c2 = ym1 - 2.5 * y0 + 2 * y1 - 0.5 * y2, c3 = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1)
                    out[i] = ((c3 * f + c2) * f + c1) * f + y0; p += ratio }
            case .lagrange6:
                var p = start
                for i in 0..<n { let ip = Int(p); let f = Double(p - Double(ip))
                    var acc = 0.0
                    for k in -2...3 { var l = 1.0; for m in -2...3 where m != k { l *= (f - Double(m)) / Double(k - m) }; acc += l * Double(b[ip + k]) }
                    out[i] = Float(acc); p += ratio }
            case .sinc16, .sinc32:
                // table kernel; cutoff c = min(1, 1/ratio); support stretches to taps/c source samples (taps = base taps × ceil(1/c)), 512 phases, linear phase interpolation
                let base = kind == .sinc16 ? 16 : 32
                let c = min(1.0, 1 / max(ratio, 1e-9))
                let taps = base * Int((1 / c).rounded(.up)) / (c < 1 ? 1 : 1)
                let T = table(taps: taps, cutoff: c, stretch: true)
                var p = start
                var wv = [Float](repeating: 0, count: taps)
                for i in 0..<n { let ip = Int(p); let fr = (p - Double(ip)) * Double(T.phases); let pi0 = Int(fr); let a = Float(fr - Double(pi0))
                    let r0 = pi0 * taps, r1 = (pi0 + 1) * taps
                    for k in 0..<taps { wv[k] = T.w[r0 + k] * (1 - a) + T.w[r1 + k] * a }
                    var acc: Float = 0
                    let o = ip - (taps / 2 - 1)
                    for k in 0..<taps { acc += b[o + k] * wv[k] }
                    out[i] = acc; p += ratio }
            case .sinc16mip:
                // octave-decimated copies: pick level so that the remaining ratio is in (0.5, 1]·… then a 16-tap sinc at cutoff ≤ 1
                var level = 0; var rr = ratio
                while rr >= 2.0 { rr /= 2; level += 1 }
                var src = x
                for _ in 0..<level { src = Resampler.halfband(src) }
                let c = min(1.0, 1 / rr)
                let taps = 32 * Int((1 / c).rounded(.up))
                let T = table(taps: taps, cutoff: c, stretch: true)
                var p = start / Double(1 << level)
                var wv = [Float](repeating: 0, count: taps)
                src.withUnsafeBufferPointer { s in
                    for i in 0..<n { let ip = Int(p); let fr = (p - Double(ip)) * Double(T.phases); let pi0 = Int(fr); let a = Float(fr - Double(pi0))
                        let r0 = pi0 * taps, r1 = (pi0 + 1) * taps
                        for k in 0..<taps { wv[k] = T.w[r0 + k] * (1 - a) + T.w[r1 + k] * a }
                        var acc: Float = 0; let o = ip - (taps / 2 - 1)
                        for k in 0..<taps { acc += s[o + k] * wv[k] }
                        out[i] = acc; p += rr }
                }
            }
        }
        return out
    }
    /// Zero-phase lowpass at 0.45 × the rate (63-tap Kaiser) then ×½ decimation.
    static func halfband(_ x: [Float]) -> [Float] {
        let H = 31
        var h = [Double](repeating: 0, count: 2 * H + 1)
        for k in -H...H { let s = k == 0 ? 0.45 : sin(Double.pi * 0.45 * Double(k)) / (Double.pi * Double(k)); h[k + H] = s * kaiser(Double(k) / Double(H + 1), 9) }
        let sum = h.reduce(0, +); h = h.map { $0 / sum }
        var out = [Float](repeating: 0, count: x.count / 2)
        for i in 0..<out.count { let c = 2 * i; var acc = 0.0
            for k in -H...H { let j = c + k; if j >= 0 && j < x.count { acc += h[k + H] * Double(x[j]) } }
            out[i] = Float(acc) }
        return out
    }
}

func runInterp(_ r: Report) {
    let sr = 48000.0
    let n = 1 << 15
    r.line("== INTERPOLATION EXPERIMENT: sine source (96 k samples), read at ratio r (source samples per output sample); output 48 kHz")
    r.line("   in-band: tone whose OUTPUT lands at 0.30 · fs (14.4 kHz; lower when the source Nyquist limits it): level vs ideal and strongest spurious component (dB re the tone)")
    r.line("   edge:    tone whose OUTPUT lands at 0.45 · fs (21.6 kHz; lower when the source Nyquist limits it): level vs ideal (passband flatness)")
    r.line("   alias:   tone whose OUTPUT would land at 0.62 · fs (beyond Nyquist): energy that appears anyway (dB re a full-scale tone) — must be ≪ −80 dB")
    r.line("   ratios 0.5 / 0.75 / 1.0 / 1.2599 (+4 st) / 1.5 / 2 / 3 / 4 — 'fractional' ratios exercise every interpolation phase")
    for kind in Kind.allCases {
        let rs = Resampler(kind)
        r.line("\n  \(kind.name)")
        for ratio in [0.5, 0.75, 1.0, 1.2599, 1.5, 2.0, 3.0, 4.0] {
            let srcLen = Int(Double(n) * ratio) + 4096
            func tone(_ fOut: Double) -> [Float] {          // source tone whose output frequency is fOut
                let fIn = fOut / ratio; return (0..<srcLen).map { Float(0.5 * sin(2 * Double.pi * fIn * Double($0) / sr)) } }
            func ana(_ fOut: Double, in fIn: Double, _ y: [Float]) -> (Double, Double, Double) {
                let a = n / 4, b = n - 256
                let lvl = amplitude(y, fOut, from: a, to: b) / 0.5
                let inh = inharmonicity(y, f0: fOut, from: a, to: b, n: 8192, maxHz: 23500)
                return (lvl, inh.worstDB, inh.totalDB)
            }
            let start = 2048.37
            let fMid = min(0.30 * sr, 0.40 * sr * ratio), fEdge = min(0.45 * sr, 0.46 * sr * ratio)
            let yIn = rs.run(tone(fMid), ratio: ratio, n: n, start: start)
            let (l1, s1, _) = ana(fMid, in: fMid / ratio, yIn)
            let yEdge = rs.run(tone(fEdge), ratio: ratio, n: n, start: start)
            let (l2, _, _) = ana(fEdge, in: fEdge / ratio, yEdge)
            // alias test: source tone below source Nyquist but output beyond ours
            let fAliasIn = 0.62 * sr / ratio
            var aliasDB = -300.0
            if fAliasIn < 0.48 * sr {
                let src = (0..<srcLen).map { Float(0.5 * sin(2 * Double.pi * fAliasIn * Double($0) / sr)) }
                let y = rs.run(src, ratio: ratio, n: n, start: start)
                aliasDB = db(rms(y, n / 4, n - 256) / (0.5 / 2.0.squareRoot()))
            }
            r.line(String(format: "    r %.4f: in-band level %+.2f dB, spurious %.1f dB | edge level %+.2f dB | beyond-Nyquist alias %@", ratio, db(l1), s1, db(l2), (aliasDB < -250 ? "n/a (source tone beyond source Nyquist)" : String(format: "%.1f dB", aliasDB)) as NSString))
        }
        // cost
        let src = (0..<(1 << 19)).map { Float(0.3 * sin(Double($0) * 0.05)) }
        var best = Double.infinity
        for ratio in [1.0, 1.26, 2.0, 3.0] {
            let t0 = nowNs(); let y = rs.run(src, ratio: ratio, n: 1 << 16, start: 4096.3); let dt = Double(nowNs() - t0) / Double(1 << 16)
            if y[100].isNaN { print("nan") }
            best = min(best, dt)
            r.line(String(format: "    cost at r %.2f: %.1f ns/sample (mono; a mip level is built once per sample, not per note)", ratio, dt))
        }
    }
}
@inline(__always) func nowNs() -> UInt64 { var t = timespec(); clock_gettime(CLOCK_MONOTONIC, &t); return UInt64(t.tv_sec) * 1_000_000_000 + UInt64(t.tv_nsec) }
