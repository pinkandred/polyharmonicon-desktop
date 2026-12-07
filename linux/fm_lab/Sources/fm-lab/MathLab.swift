import Foundation
import PolyharmoniconCore

// PURE OPERATORS and BASIC FM against theory. `model` 0 = CLASSIC, 1 = PRISM (same harness, same configs).

func runOps(_ rep: Report, model: Int) {
    rep.line("PURE OPERATOR (model \(model)): carrier only (ORGAN algo, C on X tap), 3 s")
    var rows: [[Double]] = []
    for midi in [24.0, 36, 48, 60, 72, 84, 96, 108] {
        let hz = noteHz(midi)
        var c = steadyCfg(algo: 4, model: model); c.carrierLevel = 0.5
        let r = renderFM(c, notes: [Note(hz: hz, vel: 1, at: 0, dur: -1)], seconds: 3).mid
        let a = Int(0.5 * fs), b = Int(2.9 * fs)
        let f0 = measureF0(r, from: a, to: b)
        let cents = 1200 * log2(f0 / hz)
        let h1 = amplitude(r, hz, from: a, to: b)
        // THD+N: subtract the least-squares fundamental over a whole number of cycles
        let cyc = Int(floor(Double(b - a) / fs * hz)); let len = Int(Double(cyc) / hz * fs)
        let (pr, pi_) = phasor(r, hz, from: a, to: a + len)
        var resid = 0.0, dc = 0.0
        for i in 0..<len {
            let th = 2 * Double.pi * hz * Double(i) / fs
            let fit = pr * cos(th) - pi_ * sin(th)
            dc += Double(r[a + i]); resid += pow(Double(r[a + i]) - fit - 0, 2)
        }
        dc /= Double(len); resid = (resid / Double(len)).squareRoot() * 2.0.squareRoot()
        let inh = inharmonicity(r, f0: hz, from: a, to: b)
        let thd = 20 * log10(max(1e-12, resid / h1))
        rep.line(String(format: "  %6.1f Hz: tuning %+7.4f ¢, amplitude %.4f, THD+N %7.1f dB, inharmonic %7.1f dB, DC %.2e",
                        hz, cents, h1, thd, inh.totalDB, dc))
        rows.append([hz, cents, h1, thd, inh.totalDB, dc])
    }
    rep.csv("ops_model\(model).csv", ["hz", "cents", "amp", "thdn_db", "inharm_db", "dc"], rows)
}

/// A→C (PAIRS): measured sideband amplitudes against |J_n(β)|, β = 2π·levA·maxIndex.
func runBessel(_ rep: Report, model: Int) {
    rep.line("BASIC FM vs BESSEL (model \(model)): C = 440 Hz carrier, A modulator, PAIRS algo, constant envelopes")
    let fc = 440.0
    var rows: [[Double]] = []
    var worstAll = 0.0
    for (ratio, lev) in [(1.0, 0.1), (1.0, 0.25), (1.0, 0.5), (1.0, 0.75), (2.0, 0.3), (3.0, 0.4), (0.5, 0.35), (1.5, 0.3), (2.5, 0.4), (3.5, 0.3), (1.414, 0.3)] {
        let c = steadyCfg(algo: 1, ratioA: ratio, levA: lev, model: model)
        let r = renderFM(c, notes: [Note(hz: fc, vel: 1, at: 0, dur: -1)], seconds: 1.2).mid
        let a = Int(0.4 * fs), b = Int(1.1 * fs)
        let fm = fc * ratio
        // amplitudes of the partials fc + n·fm (n = −6…6); negative frequencies fold (phase-irrelevant for |.|)
        var meas: [Double] = [], ns: [Int] = []
        for n in -6...6 {
            let f = fc + Double(n) * fm
            if f <= 20 || f >= fs / 2 - 100 { continue }
            // skip partials that coincide with another sideband (non-integer ratios don't; integer ratios overlap)
            meas.append(amplitude(r, f, from: a, to: b)); ns.append(n)
        }
        // For commensurate ratios several n land on the same frequency; combine by the exact complex sum is overkill — instead fit β
        // and compare total power in the fitted spectrum. Fit (β, k) by scanning β.
        func predicted(_ beta: Double, _ k: Double) -> [Double] {
            ns.map { n -> Double in
                var s = 0.0 // sum Jm over all m with fc + m fm == fc + n fm (mod overlaps and negative-frequency fold)
                let f = fc + Double(n) * fm
                var contrib: [Double] = []
                for m in -40...40 {
                    let g = fc + Double(m) * fm
                    if abs(g - f) < 0.5 { contrib.append(besselJ(m, beta)) }
                    if abs(-g - f) < 0.5 { contrib.append(-besselJ(m, beta)) }   // mirrored negative frequency (phase inversion)
                }
                s = contrib.reduce(0, +)
                return abs(s) * k
            }
        }
        var best = (beta: 0.0, k: 1.0, err: Double.greatestFiniteMagnitude)
        var beta = 0.0
        while beta <= 14 {
            let p0 = predicted(beta, 1)
            // k by least squares
            var num = 0.0, den = 0.0
            for i in 0..<meas.count { num += meas[i] * p0[i]; den += p0[i] * p0[i] }
            let k = den > 0 ? num / den : 0
            var e = 0.0
            for i in 0..<meas.count { e += pow(meas[i] - k * p0[i], 2) }
            if e < best.err { best = (beta, k, e) }
            beta += 0.002
        }
        let expect = 2 * Double.pi * lev * 1.3
        let p = predicted(best.beta, best.k)
        var worst = 0.0
        for i in 0..<meas.count where meas[i] > best.k * 0.02 {     // only sidebands ≥ −34 dB of the carrier level
            worst = max(worst, abs(db(meas[i]) - db(p[i])))
        }
        worstAll = max(worstAll, worst)
        rep.line(String(format: "  ratio %5.3f lev %.2f: predicted β %.3f rad, fitted β %.3f rad (%+.2f %%), carrier scale %.4f, worst sideband error %.2f dB",
                        ratio, lev, expect, best.beta, (best.beta / expect - 1) * 100, best.k, worst))
        rows.append([ratio, lev, expect, best.beta, best.k, worst])
    }
    rep.line(String(format: "  worst sideband error over all cases: %.2f dB", worstAll))
    rep.csv("bessel_model\(model).csv", ["ratio", "lev", "beta_pred", "beta_fit", "scale", "worst_db"], rows)
}

func debugRatio2() {
    let c = steadyCfg(algo: 1, ratioA: 2, levA: 0.3)
    let r = renderFM(c, notes: [Note(hz: 440, vel: 1, at: 0, dur: -1)], seconds: 1.2).mid
    let beta = 2 * Double.pi * 0.3 * 1.3
    for n in -3...4 { let f = 440 + 880.0 * Double(n); let ff = abs(f)
        print(n, ff, amplitude(r, ff, from: 19200, to: 52800), 0.54 * abs(besselJ(n, beta) + (f < 0 ? 0 : 0))) }
    print("J0+J1", 0.54 * abs(besselJ(0, beta) + besselJ(1, beta)), "J0-J1", 0.54 * abs(besselJ(0, beta) - besselJ(1, beta)))
}
