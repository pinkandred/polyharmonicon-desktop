import Foundation

// Candidate transistor-ladder models, all in the same normalised units: 1.0 = 2·Vt at the ladder's differential
// pairs (≈ 52 mV in the circuit). Each stage obeys the Ebers–Moll large-signal equation (Huovilainen 2004, eq. 10;
// Zavalishin, The Art of VA Filter Design §6.10):
//     dy_n/dt = ωc · ( tanh(y_{n−1}) − tanh(y_n) ),   input stage: tanh(x − k·y_4)
// Small-signal transfer: H(s) = 1 / ((1 + s/ωc)^4 + k); self-oscillation at k = 4.
// `rate` is the rate the model runs at (the caller oversamples).

protocol Ladder {
    init()
    mutating func set(fc: Double, k: Double, rate: Double)
    mutating func tick(_ x: Double) -> Double
    mutating func reset()
}

/// Accurate tanh surrogate: Lambert continued fraction (7/6), |error| < 2e-7 for |x| < 4.97, clamped (continuous
/// to 9e-5) beyond. Much cheaper than libm tanh and smooth — used by every candidate so the comparison is about the
/// integration schemes, not the curve.
@inline(__always) func ftanh(_ x0: Double) -> Double {
    let x = max(-4.97, min(4.97, x0))
    let x2 = x * x
    return x * (135135 + x2 * (17325 + x2 * (378 + x2))) / (135135 + x2 * (62370 + x2 * (3150 + x2 * 28)))
}

// MARK: A — Huovilainen (DAFx-04): forward Euler per stage, unit + half-sample delay in the feedback,
// scaled-impulse-invariant stage coefficient and the published polynomial tuning corrections. This is the model the
// legacy SUB voice runs (via Soundpipe's sp_moogladder port) — here with the thermal scaling put back.
struct HuovilainenLadder: Ladder {
    var y0 = 0.0, y1 = 0.0, y2 = 0.0, y3 = 0.0, w0 = 0.0, w1 = 0.0, w2 = 0.0
    var d5 = 0.0, d4 = 0.0
    var g = 0.0, k4 = 0.0
    init() {}
    mutating func set(fc: Double, k: Double, rate: Double) {
        // Tuning polynomials as used by Csound moogladder / Soundpipe (Lazzarini's implementation of Huovilainen),
        // defined for the 2x-oversampled filter: fc normalised to the *base* rate = rate / 2.
        let f = fc / (rate / 2)
        let f2 = f * f, f3 = f2 * f
        let fcr = 1.8730 * f3 + 0.4955 * f2 - 0.6490 * f + 0.9988
        let acr = -3.9364 * f2 + 1.8409 * f + 0.9968
        g = 1 - exp(-2 * Double.pi * (0.5 * f) * fcr)
        k4 = k * acr
    }
    mutating func tick(_ x: Double) -> Double {
        let inp = x - k4 * d5
        let s0 = y0 + g * (ftanh(inp) - w0); y0 = s0; w0 = ftanh(s0)
        let s1 = y1 + g * (w0 - w1); y1 = s1; w1 = ftanh(s1)
        let s2 = y2 + g * (w1 - w2); y2 = s2; w2 = ftanh(s2)
        let s3 = y3 + g * (w2 - ftanh(y3)); y3 = s3
        d5 = (s3 + d4) * 0.5; d4 = s3
        return d5
    }
    mutating func reset() { y0 = 0; y1 = 0; y2 = 0; y3 = 0; w0 = 0; w1 = 0; w2 = 0; d5 = 0; d4 = 0 }
}

// MARK: B — zero-delay-feedback (TPT / trapezoidal) ladder with the cheap non-linear solution:
// each tanh is replaced for this sample by its secant through the origin at the previous operating point
// (Zavalishin §6.6 "linearisation by secant line"), the resulting linear ZDF loop is solved exactly, and the solved
// input is then sent through the true nonlinearities to update the states. One pass, no iteration, no delay in the
// feedback loop → cutoff and resonance are exact in the small-signal limit up to the prewarped frequency.
struct ZDFLadder: Ladder {
    var s0 = 0.0, s1 = 0.0, s2 = 0.0, s3 = 0.0          // TPT integrator states
    var p0 = 0.0, p1 = 0.0, p2 = 0.0, p3 = 0.0, pu = 0.0  // previous stage outputs / solved input
    var g = 0.0, k = 0.0
    init() {}
    mutating func set(fc: Double, k: Double, rate: Double) {
        g = tan(Double.pi * min(fc, rate * 0.49) / rate)
        self.k = k
    }
    @inline(__always) static func sec(_ v: Double) -> Double {   // tanh(v)/v, → 1 at 0
        abs(v) < 1e-6 ? 1 : ftanh(v) / v
    }
    mutating func tick(_ x: Double) -> Double {
        // Stage n, TPT form of dy/dt = ωc(tanh(a) − tanh(y)), with tanh(a) ≈ ta·a and tanh(y) ≈ ty·y:
        //   y = (g·ta·a + s) / (1 + g·ty)   → y = G·a + S
        let tu = ZDFLadder.sec(pu)
        let t0 = ZDFLadder.sec(p0), t1 = ZDFLadder.sec(p1), t2 = ZDFLadder.sec(p2), t3 = ZDFLadder.sec(p3)
        let d0 = 1 / (1 + g * t0), d1 = 1 / (1 + g * t1), d2 = 1 / (1 + g * t2), d3 = 1 / (1 + g * t3)
        let G0 = g * tu * d0, G1 = g * t0 * d1, G2 = g * t1 * d2, G3 = g * t2 * d3
        let Gt = G3 * G2 * G1 * G0
        let St = G3 * (G2 * (G1 * s0 * d0 + s1 * d1) + s2 * d2) + s3 * d3
        let u = (x - k * St) / (1 + k * Gt)                  // exact solution of the linearised loop
        // One pass through the true nonlinearities at the solved input.
        let y0 = (g * ftanh(u) + s0) * d0;  s0 = 2 * y0 - s0
        let y1 = (g * ftanh(y0) + s1) * d1; s1 = 2 * y1 - s1
        let y2 = (g * ftanh(y1) + s2) * d2; s2 = 2 * y2 - s2
        let y3 = (g * ftanh(y2) + s3) * d3; s3 = 2 * y3 - s3
        p0 = y0; p1 = y1; p2 = y2; p3 = y3; pu = u
        return y3
    }
    mutating func reset() { s0 = 0; s1 = 0; s2 = 0; s3 = 0; p0 = 0; p1 = 0; p2 = 0; p3 = 0; pu = 0 }
}

// MARK: C — reference: the same trapezoidal ZDF system solved to convergence with Newton–Raphson on the full
// 5-unknown nonlinear system (u, y0…y3). Used only as ground truth at a high internal rate.
struct NewtonLadder: Ladder {
    var s = [Double](repeating: 0, count: 4)
    var y = [Double](repeating: 0, count: 4), u = 0.0
    var g = 0.0, k = 0.0
    var iterations = 0, maxIter = 0
    init() {}
    mutating func set(fc: Double, k: Double, rate: Double) {
        g = tan(Double.pi * min(fc, rate * 0.49) / rate); self.k = k
    }
    mutating func tick(_ x: Double) -> Double {
        // Unknowns z = [y0, y1, y2, y3]; u = x − k y3.
        // F_n = y_n − s_n − g(tanh(in_n) − tanh(y_n)) = 0 ; in_0 = u, in_n = y_{n−1}
        var z = y
        for it in 0..<50 {
            let uu = x - k * z[3]
            let tin = [tanh(uu), tanh(z[0]), tanh(z[1]), tanh(z[2])]
            let ty = z.map { tanh($0) }
            var F = [Double](repeating: 0, count: 4)
            for n in 0..<4 { F[n] = z[n] - s[n] - g * (tin[n] - ty[n]) }
            // Jacobian (4×4)
            var J = [[Double]](repeating: [Double](repeating: 0, count: 4), count: 4)
            for n in 0..<4 { J[n][n] = 1 + g * (1 - ty[n] * ty[n]) }
            J[0][3] += g * (1 - tin[0] * tin[0]) * k              // ∂F0/∂y3 = −g·sech²(u)·(−k)
            for n in 1..<4 { J[n][n - 1] -= g * (1 - tin[n] * tin[n]) }
            let dz = solve4(J, F)
            var m = 0.0
            for n in 0..<4 { z[n] -= dz[n]; m = max(m, abs(dz[n])) }
            if m < 1e-13 { iterations += it + 1; maxIter = max(maxIter, it + 1); break }
        }
        y = z; u = x - k * z[3]
        for n in 0..<4 { s[n] = 2 * z[n] - s[n] }
        return z[3]
    }
    mutating func reset() { s = [0, 0, 0, 0]; y = [0, 0, 0, 0]; u = 0 }
}

func solve4(_ A0: [[Double]], _ b0: [Double]) -> [Double] {
    var A = A0, b = b0
    let n = 4
    for c in 0..<n {
        var p = c
        for r in (c + 1)..<n where abs(A[r][c]) > abs(A[p][c]) { p = r }
        A.swapAt(c, p); b.swapAt(c, p)
        for r in (c + 1)..<n {
            let f = A[r][c] / A[c][c]
            for j in c..<n { A[r][j] -= f * A[c][j] }
            b[r] -= f * b[c]
        }
    }
    var x = [Double](repeating: 0, count: n)
    for r in stride(from: n - 1, through: 0, by: -1) {
        var acc = b[r]
        for j in (r + 1)..<n { acc -= A[r][j] * x[j] }
        x[r] = acc / A[r][r]
    }
    return x
}

// MARK: B2 — B with the secant slopes taken from the tanh values the previous sample already computed
// (tanh(y_n) is the next stage's input drive): 5 tanh per sample instead of 10. Same maths as B.
struct ZDFLadderFast: Ladder {
    var s0 = 0.0, s1 = 0.0, s2 = 0.0, s3 = 0.0
    var t0 = 1.0, t1 = 1.0, t2 = 1.0, t3 = 1.0, tu = 1.0    // secant slopes tanh(v)/v from the previous sample
    var g = 0.0, k = 0.0
    init() {}
    mutating func set(fc: Double, k: Double, rate: Double) { g = tan(Double.pi * min(fc, rate * 0.49) / rate); self.k = k }
    @inline(__always) static func slope(_ th: Double, _ v: Double) -> Double { abs(v) < 1e-9 ? 1 : th / v }
    mutating func tick(_ x: Double) -> Double {
        let d0 = 1 / (1 + g * t0), d1 = 1 / (1 + g * t1), d2 = 1 / (1 + g * t2), d3 = 1 / (1 + g * t3)
        let G0 = g * tu * d0, G1 = g * t0 * d1, G2 = g * t1 * d2, G3 = g * t2 * d3
        let Gt = G3 * G2 * G1 * G0
        let St = G3 * (G2 * (G1 * s0 * d0 + s1 * d1) + s2 * d2) + s3 * d3
        let u = (x - k * St) / (1 + k * Gt)
        let hu = ftanh(u)
        let y0 = (g * hu + s0) * d0; s0 = 2 * y0 - s0; let h0 = ftanh(y0)
        let y1 = (g * h0 + s1) * d1; s1 = 2 * y1 - s1; let h1 = ftanh(y1)
        let y2 = (g * h1 + s2) * d2; s2 = 2 * y2 - s2; let h2 = ftanh(y2)
        let y3 = (g * h2 + s3) * d3; s3 = 2 * y3 - s3; let h3 = ftanh(y3)
        tu = ZDFLadderFast.slope(hu, u); t0 = ZDFLadderFast.slope(h0, y0); t1 = ZDFLadderFast.slope(h1, y1)
        t2 = ZDFLadderFast.slope(h2, y2); t3 = ZDFLadderFast.slope(h3, y3)
        return y3
    }
    mutating func reset() { s0 = 0; s1 = 0; s2 = 0; s3 = 0; t0 = 1; t1 = 1; t2 = 1; t3 = 1; tu = 1 }
}

// MARK: B3 — only the input differential pair is linearised in the solve; the four stage "−tanh(y)" terms are
// treated as linear (t = 1) inside the solve but evaluated with the real tanh afterwards. Cheapest ZDF option.
struct ZDFLadderInputOnly: Ladder {
    var s0 = 0.0, s1 = 0.0, s2 = 0.0, s3 = 0.0, tu = 1.0
    var g = 0.0, k = 0.0, d = 1.0
    init() {}
    mutating func set(fc: Double, k: Double, rate: Double) { g = tan(Double.pi * min(fc, rate * 0.49) / rate); self.k = k; d = 1 / (1 + g) }
    mutating func tick(_ x: Double) -> Double {
        let G = g * d
        let Gt = G * G * G * G * tu
        let St = G * (G * (G * s0 * d + s1 * d) + s2 * d) + s3 * d
        let u = (x - k * St) / (1 + k * Gt)
        let hu = ftanh(u)
        // stage: y = (g(tanh(in) − tanh(y)) + s): solved with tanh(y) ≈ y (linear), true tanh on the inputs
        let y0 = (g * hu + s0) * d; s0 = 2 * y0 - s0
        let y1 = (g * ftanh(y0) + s1 + g * (y0 - ftanh(y0)) * 0) * d; s1 = 2 * y1 - s1
        let y2 = (g * ftanh(y1) + s2) * d; s2 = 2 * y2 - s2
        let y3 = (g * ftanh(y2) + s3) * d; s3 = 2 * y3 - s3
        tu = abs(u) < 1e-9 ? 1 : hu / u
        return y3
    }
    mutating func reset() { s0 = 0; s1 = 0; s2 = 0; s3 = 0; tu = 1 }
}

/// tanh(x)/x from the same continued fraction (no extra divide); beyond the clamp, the clamped tanh over x.
@inline(__always) func ftanhRatio(_ x: Double) -> Double {
    let x2 = x * x
    if x2 > 24.7009 { return 0.99990920 / abs(x) }
    return (135135 + x2 * (17325 + x2 * (378 + x2))) / (135135 + x2 * (62370 + x2 * (3150 + x2 * 28)))
}

// MARK: B4 — B2 with one divide per nonlinearity (tanh and its secant share the rational) and the four stage
// reciprocals from a single divide. Same maths as B.
struct ZDFLadderLean: Ladder {
    var s0 = 0.0, s1 = 0.0, s2 = 0.0, s3 = 0.0
    var t0 = 1.0, t1 = 1.0, t2 = 1.0, t3 = 1.0, tu = 1.0
    var g = 0.0, k = 0.0
    init() {}
    mutating func set(fc: Double, k: Double, rate: Double) { g = tan(Double.pi * min(fc, rate * 0.49) / rate); self.k = k }
    mutating func tick(_ x: Double) -> Double {
        let e0 = 1 + g * t0, e1 = 1 + g * t1, e2 = 1 + g * t2, e3 = 1 + g * t3
        let e01 = e0 * e1, e23 = e2 * e3
        let inv = 1 / (e01 * e23)
        let d0 = inv * e1 * e23, d1 = inv * e0 * e23, d2 = inv * e01 * e3, d3 = inv * e01 * e2
        let G0 = g * tu * d0, G1 = g * t0 * d1, G2 = g * t1 * d2, G3 = g * t2 * d3
        let Gt = G3 * G2 * G1 * G0
        let St = G3 * (G2 * (G1 * s0 * d0 + s1 * d1) + s2 * d2) + s3 * d3
        let u = (x - k * St) / (1 + k * Gt)
        tu = ftanhRatio(u)
        let y0 = (g * tu * u + s0) * d0; s0 = 2 * y0 - s0; t0 = ftanhRatio(y0)
        let y1 = (g * t0 * y0 + s1) * d1; s1 = 2 * y1 - s1; t1 = ftanhRatio(y1)
        let y2 = (g * t1 * y1 + s2) * d2; s2 = 2 * y2 - s2; t2 = ftanhRatio(y2)
        let y3 = (g * t2 * y2 + s3) * d3; s3 = 2 * y3 - s3; t3 = ftanhRatio(y3)
        return y3
    }
    mutating func reset() { s0 = 0; s1 = 0; s2 = 0; s3 = 0; t0 = 1; t1 = 1; t2 = 1; t3 = 1; tu = 1 }
}
