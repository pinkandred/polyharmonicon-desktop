import Foundation

// Lab-local oversampling / ADAA machinery for the ALIAS experiment (the shipping versions live in DistortionCore.swift).

func kaiserWin(_ x: Double, _ beta: Double) -> Double {
    func i0(_ z: Double) -> Double { var s = 1.0, t = 1.0; for k in 1..<60 { t *= (z / 2) / Double(k); s += t * t }; return s }
    return abs(x) >= 1 ? 0 : i0(beta * (1 - x * x).squareRoot()) / i0(beta)
}
/// Linear-phase half-band low-pass (cutoff fs/4), `taps` odd, taps ≡ 3 mod 4 → every second tap is zero.
func halfbandTaps(_ taps: Int, beta: Double) -> [Double] {
    let m = (taps - 1) / 2
    var h = (0...2 * m).map { i -> Double in
        let n = Double(i - m)
        let s = n == 0 ? 0.5 : sin(Double.pi * n / 2) / (Double.pi * n)
        return s * kaiserWin(n / Double(m + 1), beta)
    }
    let sum = h.reduce(0, +); h = h.map { $0 / sum }
    return h
}
final class FIR {
    let h: [Double]; var z: [Double]; var w = 0
    init(_ h: [Double]) { self.h = h; z = [Double](repeating: 0, count: h.count) }
    @inline(__always) func push(_ x: Double) -> Double {
        w -= 1; if w < 0 { w = h.count - 1 }
        z[w] = x
        var acc = 0.0, j = w
        for i in 0..<h.count { acc += h[i] * z[j]; j += 1; if j >= h.count { j = 0 } }
        return acc
    }
}
/// Process `x` through `f` at oversampling factor 1, 2 or 4 (zero-stuff → half-band → f → half-band → decimate). Returns output aligned (latency removed).
func oversampled(_ x: [Double], factor: Int, _ f: (Double) -> Double) -> [Double] {
    if factor == 1 { return x.map(f) }
    let h1 = halfbandTaps(79, beta: 9), h2 = halfbandTaps(23, beta: 7)
    var out = [Double](repeating: 0, count: x.count)
    if factor == 2 {
        let up = FIR(h1), dn = FIR(h1)
        var ys: [Double] = []
        for v in x { let a = up.push(v * 2), b = up.push(0); _ = dn.push(f(a)); ys.append(dn.push(f(b))) }
        let lat = 39
        for i in 0..<x.count { out[i] = i + lat < ys.count ? ys[i + lat] : 0 }
        return out
    }
    let u1 = FIR(h1), u2 = FIR(h2), d2 = FIR(h2), d1 = FIR(h1)
    var ys: [Double] = []
    for v in x {
        var o4 = [Double]()
        for s in [v * 2, 0.0] { let a = u1.push(s); o4.append(u2.push(a * 2)); o4.append(u2.push(0)) }   // 4 samples at 4×
        let p = o4.map(f)
        var mid = [Double]()
        for k in 0..<2 { _ = d2.push(p[2 * k]); mid.append(d2.push(p[2 * k + 1])) }                       // → 2× (decimate by 2)
        _ = d1.push(mid[0]); ys.append(d1.push(mid[1]))                                                   // → 1×
    }
    var best = 0, bv = Double.infinity
    for L in 30...70 { var e = 0.0; for i in 2000..<4000 where i + L < ys.count { let d = ys[i + L] - f(x[i]); e += d * d }; if e < bv { bv = e; best = L } }
    for i in 0..<x.count { out[i] = i + best < ys.count ? ys[i + best] : 0 }
    return out
}
/// First-order ADAA of a memoryless nonlinearity with antiderivative F1 (Parker, Zavalishin & Le Bivic, DAFx-16 eq. 9 + the ill-conditioned fallback eq. 10).
final class ADAA1 {
    let f: (Double) -> Double, F: (Double) -> Double
    var xPrev = 0.0, FPrev = 0.0
    init(f: @escaping (Double) -> Double, F: @escaping (Double) -> Double) { self.f = f; self.F = F }
    @inline(__always) func push(_ x: Double) -> Double {
        let Fx = F(x), d = x - xPrev
        let y = abs(d) < 1e-5 ? f(0.5 * (x + xPrev)) : (Fx - FPrev) / d
        xPrev = x; FPrev = Fx
        return y
    }
}
