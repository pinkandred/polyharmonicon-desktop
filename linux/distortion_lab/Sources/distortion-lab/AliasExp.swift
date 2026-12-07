import Foundation

// EXPERIMENT 1 — aliasing strategy. Four memoryless nonlinearities × {1×, 2× half-band, 4× half-band, ADAA1, ADAA1+2×}.
// Alias = inharmonic energy below 20 kHz relative to the total (dB); lower is cleaner. Input amplitude 0.5 sine, fundamentals 2 / 5 / 8 / 12 kHz.

struct NL { var name: String; var f: (Double) -> Double; var F: (Double) -> Double }
func nonlinearities(_ g: Double) -> [NL] {
    func lncosh(_ x: Double) -> Double { let a = abs(x); return a + log1p(exp(-2 * a)) - log(2.0) }
    return [
        NL(name: "tanh", f: { tanh(g * $0) }, F: { lncosh(g * $0) / g }),
        NL(name: "hard clip", f: { max(-1, min(1, g * $0)) }, F: { let v = g * $0; return (abs(v) <= 1 ? 0.5 * v * v : abs(v) - 0.5) / g }),
        // asymmetric soft clip (one half rounded, the other hard): the fuzz/distortion workhorse family
        NL(name: "asym", f: { let v = g * $0; return v >= 0 ? tanh(v) : max(-1, v * 0.7) },
           F: { let v = g * $0; return (v >= 0 ? lncosh(v) : (v >= -1 / 0.7 ? 0.35 * v * v : -0.714285714 - v)) / g }),
        NL(name: "fold", f: { sin(max(-9.42, min(9.42, g * $0))) }, F: { -cos(max(-9.42, min(9.42, g * $0))) / g }),
    ]
}

func aliasOf(_ y: [Double], f0: Double, rate: Double = 48000) -> Double {
    let yf = y.map { Float($0) }
    return inharmonicity(yf, f0: f0, from: 4000, to: 4000 + 32768, n: 16384, maxHz: 20000).totalDB
}

func runAliasExperiment(_ rep: Report) {
    rep.line("EXPERIMENT 1 — ALIASING STRATEGY (alias = inharmonic energy ≤ 20 kHz re total, dB; 0.5-amplitude sine through the nonlinearity; DRIVE g)")
    rep.line("   strategies: 1× · 2× half-band (79 taps) · 4× (79 + 23 taps) · ADAA1 (first-order antiderivative, no oversampling) · ADAA1 inside 2×")
    rep.line("   (the half-band FIR is linear phase: latency 39 samples at 2×; ADAA1 adds half a sample)")
    let n = 4000 + 32768 + 500
    for g in [2.0, 8.0, 30.0] {
        rep.line()
        rep.line("   DRIVE gain \(Int(g))×:")
        for nl in nonlinearities(g) {
            for f0 in [2011.0, 5011, 8009, 12011] {
                let x = (0..<n).map { 0.5 * sin(2 * Double.pi * f0 * Double($0) / 48000) }
                let y1 = oversampled(x, factor: 1, nl.f)
                let y2 = oversampled(x, factor: 2, nl.f)
                let y4 = oversampled(x, factor: 4, nl.f)
                let ad = ADAA1(f: nl.f, F: nl.F); let ya = x.map { ad.push($0) }
                // ADAA inside 2×
                let ad2 = ADAA1(f: nl.f, F: nl.F)
                let ya2 = oversampled(x, factor: 2) { ad2.push($0) }
                rep.line("     \(nl.name.padding(toLength: 10, withPad: " ", startingAt: 0)) \(String(format: "%6.0f", f0)) Hz:  1× \(fmt(aliasOf(y1, f0: f0), 7, 1))   2× \(fmt(aliasOf(y2, f0: f0), 7, 1))   4× \(fmt(aliasOf(y4, f0: f0), 7, 1))   ADAA1 \(fmt(aliasOf(ya, f0: f0), 7, 1))   ADAA1+2× \(fmt(aliasOf(ya2, f0: f0), 7, 1))")
            }
        }
    }
}
