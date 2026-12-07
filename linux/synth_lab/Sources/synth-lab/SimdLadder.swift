import Foundation

typealias D2 = SIMD2<Double>

@inline(__always) func ratio2(_ x: D2) -> D2 {
    let x2 = x * x
    let r = (135135 + x2 * (17325 + x2 * (378 + x2))) / (135135 + x2 * (62370 + x2 * (3150 + x2 * 28)))
    // beyond the clamp: clamped tanh over |x|
    let big = x2 .> 24.7009
    if any(big) {
        var o = r
        for i in 0..<2 where big[i] { o[i] = 0.99990920 / abs(x[i]) }
        return o
    }
    return r
}

/// B4 ladder, two independent filters in the two lanes (the voice's A and B chains).
struct ZDFLadder2 {
    var s0 = D2(), s1 = D2(), s2 = D2(), s3 = D2()
    var t0 = D2(1, 1), t1 = D2(1, 1), t2 = D2(1, 1), t3 = D2(1, 1), tu = D2(1, 1)
    var g = D2(), k = D2()
    mutating func set(fc: D2, k: D2, rate: Double) {
        g = D2(tan(Double.pi * min(fc[0], rate * 0.49) / rate), tan(Double.pi * min(fc[1], rate * 0.49) / rate)); self.k = k
    }
    @inline(__always) mutating func tick(_ x: D2) -> D2 {
        let e0 = 1 + g * t0, e1 = 1 + g * t1, e2 = 1 + g * t2, e3 = 1 + g * t3
        let e01 = e0 * e1, e23 = e2 * e3
        let inv = 1 / (e01 * e23)
        let d0 = inv * e1 * e23, d1 = inv * e0 * e23, d2 = inv * e01 * e3, d3 = inv * e01 * e2
        let G0 = g * tu * d0, G1 = g * t0 * d1, G2 = g * t1 * d2, G3 = g * t2 * d3
        let Gt = G3 * G2 * G1 * G0
        let St = G3 * (G2 * (G1 * s0 * d0 + s1 * d1) + s2 * d2) + s3 * d3
        let u = (x - k * St) / (1 + k * Gt)
        tu = ratio2(u)
        let y0 = (g * tu * u + s0) * d0; s0 = 2 * y0 - s0; t0 = ratio2(y0)
        let y1 = (g * t0 * y0 + s1) * d1; s1 = 2 * y1 - s1; t1 = ratio2(y1)
        let y2 = (g * t1 * y1 + s2) * d2; s2 = 2 * y2 - s2; t2 = ratio2(y2)
        let y3 = (g * t2 * y2 + s3) * d3; s3 = 2 * y3 - s3; t3 = ratio2(y3)
        return y3
    }
}

func simdCost() -> (pair: Double, scalarPair: Double) {
    var l = ZDFLadder2(); l.set(fc: D2(1200, 800), k: D2(3, 2), rate: 96000)
    let n = 2_000_000
    var acc = D2(), ph = 0.0
    var t0 = Date()
    for _ in 0..<n { ph += 0.003; if ph > 1 { ph -= 1 }; acc += l.tick(D2(3 * (2 * ph - 1), 2 * ph - 1)) }
    let pair = Date().timeIntervalSince(t0) / Double(n) * 1e9
    var a = ZDFLadderLean(), b = ZDFLadderLean()
    a.set(fc: 1200, k: 3, rate: 96000); b.set(fc: 800, k: 2, rate: 96000)
    var s = 0.0
    t0 = Date()
    for _ in 0..<n { ph += 0.003; if ph > 1 { ph -= 1 }; s += a.tick(3 * (2 * ph - 1)) + b.tick(2 * ph - 1) }
    let sp = Date().timeIntervalSince(t0) / Double(n) * 1e9
    if acc[0].isNaN || s.isNaN { print("nan") }
    // equivalence
    var l2 = ZDFLadder2(); l2.set(fc: D2(1200, 800), k: D2(3, 2), rate: 96000)
    var a2 = ZDFLadderLean(), b2 = ZDFLadderLean(); a2.set(fc: 1200, k: 3, rate: 96000); b2.set(fc: 800, k: 2, rate: 96000)
    var md = 0.0
    for i in 0..<10000 { let x = sin(Double(i) * 0.01) * 4; let y = l2.tick(D2(x, -x)); md = max(md, abs(y[0] - a2.tick(x)), abs(y[1] - b2.tick(-x))) }
    print("SIMD2 vs scalar max diff \(md)")
    return (pair, sp)
}
