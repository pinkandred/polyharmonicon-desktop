import Foundation

// Ladder model comparison: small-signal accuracy, resonance, self-oscillation tracking, THD vs level against a
// converged Newton reference, stability under abuse, and cost.

/// Analog prototype |H(jω)| = 1/|(1 + jω/ωc)^4 + k|.
func analogMag(_ f: Double, fc: Double, k: Double) -> Double {
    let w = f / fc
    // (1 + jw)^4
    var re = 1.0, im = 0.0
    for _ in 0..<4 { let r = re - im * w, i = re * w + im; re = r; im = i }
    re += k
    return 1 / (re * re + im * im).squareRoot()
}

func runLadder<L: Ladder>(_ l: inout L, _ input: [Double]) -> [Float] {
    var out = [Float](repeating: 0, count: input.count)
    for i in 0..<input.count { out[i] = Float(l.tick(input[i])) }
    return out
}

func smallSignalMag<L: Ladder>(_ type: L.Type, f: Double, fc: Double, k: Double, rate: Double) -> Double {
    var l = L(); l.set(fc: fc, k: k, rate: rate)
    let amp = 1e-4
    let n = Int(rate * 0.25) + Int(rate / f * 8)
    let x = (0..<n).map { amp * sin(2 * Double.pi * f * Double($0) / rate) }
    let y = runLadder(&l, x)
    let a = n / 2
    return amplitude(y, f, from: a, to: n, rate: rate) / amp
}

func selfOsc<L: Ladder>(_ type: L.Type, fc: Double, k: Double, rate: Double) -> (hz: Double, amp: Double) {
    var l = L(); l.set(fc: fc, k: k, rate: rate)
    let n = Int(rate * 1.5)
    var x = [Double](repeating: 0, count: n); x[0] = 0.01
    let y = runLadder(&l, x)
    let a = Int(rate * 0.8)
    let f = measureF0(y, from: a, to: n, rate: rate)
    var pk = 0.0
    for i in a..<n { pk = max(pk, Double(abs(y[i]))) }
    return (f, pk)
}

func thd<L: Ladder>(_ type: L.Type, level: Double, f0: Double, fc: Double, k: Double, rate: Double) -> (thd: Double, h2: Double, h3: Double, gain: Double) {
    var l = L(); l.set(fc: fc, k: k, rate: rate)
    let n = Int(rate * 0.6)
    let x = (0..<n).map { level * sin(2 * Double.pi * f0 * Double($0) / rate) }
    let y = runLadder(&l, x)
    let a = Int(rate * 0.3)
    let h = harmonics(y, f0: f0, count: 9, from: a, to: n, rate: rate)
    var e = 0.0
    for i in 1..<9 { e += h[i] * h[i] }
    return (e.squareRoot() / h[0], h[1] / h[0], h[2] / h[0], h[0] / level)
}

func cost<L: Ladder>(_ type: L.Type, rate: Double) -> Double {
    var l = L(); l.set(fc: 1200, k: 3.0, rate: rate)
    let n = 2_000_000
    var acc = 0.0
    var ph = 0.0
    let t0 = Date()
    for _ in 0..<n {
        ph += 0.003; if ph > 1 { ph -= 1 }
        acc += l.tick(3 * (2 * ph - 1))
    }
    let dt = Date().timeIntervalSince(t0)
    if acc.isNaN { print("nan") }
    return dt / Double(n) * 1e9
}

func runLadderLab(_ out: String) {
    let rep = Report(out)
    let base = 48000.0
    rep.line("LADDER MODEL COMPARISON  (A = Huovilainen/Soundpipe structure, B = cheap-nonlinear ZDF/TPT, C = Newton reference)")
    rep.line("Units: signal 1.0 = 2·Vt at the ladder differential pairs.  Rates: '2x' = 96 kHz internal, '1x' = 48 kHz.")
    rep.line()
    // 1. small-signal response error vs the analog prototype
    rep.line("1. Small-signal magnitude error vs analog prototype, max |dB| over 20 Hz–16 kHz (k = 0 / 2 / 3.6)")
    var respRows: [[Double]] = []
    for fc in [100.0, 1000, 4000, 8000, 12000, 16000] {
        var line = String(format: "   fc %6.0f Hz:", fc)
        for k in [0.0, 2.0, 3.6] {
            var eA = 0.0, eB2 = 0.0, eB1 = 0.0
            var f = 20.0
            while f <= 16000 {
                let an = db(analogMag(f, fc: fc, k: k))
                let a = db(smallSignalMag(HuovilainenLadder.self, f: f, fc: fc, k: k, rate: 2 * base))
                let b2 = db(smallSignalMag(ZDFLadder.self, f: f, fc: fc, k: k, rate: 2 * base))
                let b1 = db(smallSignalMag(ZDFLadder.self, f: f, fc: fc, k: k, rate: base))
                // only count where the response is within 40 dB of the passband (what one hears)
                if an > -40 { eA = max(eA, abs(a - an)); eB2 = max(eB2, abs(b2 - an)); eB1 = max(eB1, abs(b1 - an)) }
                if k == 3.6 && (fc == 1000 || fc == 8000) { respRows.append([fc, f, an, a, b2, b1]) }
                f *= pow(2, 1.0 / 6)
            }
            line += String(format: "  k=%.1f  A2x %5.2f  B2x %5.2f  B1x %5.2f dB |", k, eA, eB2, eB1)
        }
        rep.line(line)
    }
    rep.csv("ladder_response_k3.6.csv", ["fc", "f", "analog_db", "A2x_db", "B2x_db", "B1x_db"], respRows)
    rep.line()
    // 2. self-oscillation tracking
    rep.line("2. Self-oscillation (k = 4.4): frequency error re cutoff (cents) and amplitude (2Vt units)")
    var oscRows: [[Double]] = []
    for fc in [55.0, 110, 220, 440, 880, 1760, 3520, 7040, 12000, 16000] {
        let a = selfOsc(HuovilainenLadder.self, fc: fc, k: 4.4, rate: 2 * base)
        let b2 = selfOsc(ZDFLadder.self, fc: fc, k: 4.4, rate: 2 * base)
        let b1 = selfOsc(ZDFLadder.self, fc: fc, k: 4.4, rate: base)
        let c = selfOsc(NewtonLadder.self, fc: fc, k: 4.4, rate: 8 * base)
        let f2 = selfOsc(ZDFLadderFast.self, fc: fc, k: 4.4, rate: 2 * base)
        let f3 = selfOsc(ZDFLadderLean.self, fc: fc, k: 4.4, rate: 2 * base)
        func ce(_ h: Double) -> Double { h > 0 ? 1200 * log2(h / fc) : .nan }
        rep.line(String(format: "   fc %6.0f: A2x %+7.1f¢ (%.2f)  B2x %+7.1f¢ (%.2f)  B1x %+7.1f¢ (%.2f)  C8x %+7.1f¢ (%.2f)",
                        fc, ce(a.hz), a.amp, ce(b2.hz), b2.amp, ce(b1.hz), b1.amp, ce(c.hz), c.amp))
        rep.line(String(format: "              B2(fast) %+7.1f¢ (%.2f)  B4(lean) %+7.1f¢ (%.2f)", ce(f2.hz), f2.amp, ce(f3.hz), f3.amp))
        oscRows.append([fc, ce(a.hz), ce(b2.hz), ce(b1.hz), ce(c.hz), a.amp, b2.amp, b1.amp, c.amp])
    }
    rep.csv("ladder_selfosc.csv", ["fc", "A2x_cents", "B2x_cents", "B1x_cents", "C8x_cents", "A_amp", "B2_amp", "B1_amp", "C_amp"], oscRows)
    rep.line()
    // 3. THD vs level
    rep.line("3. THD vs input level: 110 Hz sine, fc = 1 kHz (k = 0) and fc = 500 Hz (k = 3): THD %  [H3 dB re H1]  gain")
    var thdRows: [[Double]] = []
    for (fc, k) in [(1000.0, 0.0), (500.0, 3.0)] {
        rep.line(String(format: "   fc %.0f k %.1f", fc, k))
        for level in [0.05, 0.1, 0.25, 0.5, 1, 2, 4, 8] {
            let a = thd(HuovilainenLadder.self, level: level, f0: 110, fc: fc, k: k, rate: 2 * base)
            let b = thd(ZDFLadder.self, level: level, f0: 110, fc: fc, k: k, rate: 2 * base)
            let c = thd(NewtonLadder.self, level: level, f0: 110, fc: fc, k: k, rate: 8 * base)
            let f2 = thd(ZDFLadderFast.self, level: level, f0: 110, fc: fc, k: k, rate: 2 * base)
            let f3 = thd(ZDFLadderLean.self, level: level, f0: 110, fc: fc, k: k, rate: 2 * base)
            rep.line(String(format: "     in %5.2f:  A %6.2f%% [%6.1f] g%.3f   B %6.2f%% [%6.1f] g%.3f   C %6.2f%% [%6.1f] g%.3f",
                            level, a.thd * 100, db(a.h3), a.gain, b.thd * 100, db(b.h3), b.gain, c.thd * 100, db(c.h3), c.gain))
            rep.line(String(format: "                    B2 %6.2f%% [%6.1f] g%.3f   B4 %6.2f%% [%6.1f] g%.3f", f2.thd * 100, db(f2.h3), f2.gain, f3.thd * 100, db(f3.h3), f3.gain))
            thdRows.append([fc, k, level, a.thd * 100, b.thd * 100, c.thd * 100, a.gain, b.gain, c.gain])
        }
    }
    rep.csv("ladder_thd.csv", ["fc", "k", "level", "A_thd", "B_thd", "C_thd", "A_gain", "B_gain", "C_gain"], thdRows)
    rep.line()
    // 4. abuse
    rep.line("4. Stability under abuse (96 kHz): audio-rate cutoff FM 30 Hz–20 kHz, k up to 6, input up to ±50, 10 s")
    for name in ["A", "B"] {
        var worst = 0.0, bad = false
        var la = HuovilainenLadder(), lb = ZDFLadder()
        var rng = SystemRandomNumberGenerator()
        for i in 0..<(96000 * 10) {
            let t = Double(i) / 96000
            let fc = 30 * pow(2, 9.4 * (0.5 + 0.5 * sin(2 * Double.pi * 330 * t)))
            let k = 6 * (0.5 + 0.5 * sin(2 * Double.pi * 0.7 * t))
            let x = 50 * (Double.random(in: -1...1, using: &rng))
            let y: Double
            if name == "A" { la.set(fc: fc, k: k, rate: 96000); y = la.tick(x) } else { lb.set(fc: fc, k: k, rate: 96000); y = lb.tick(x) }
            if !y.isFinite { bad = true; break }
            worst = max(worst, abs(y))
        }
        rep.line(String(format: "   %@: %@, peak |y| %.2f", name, bad ? "NON-FINITE" : "finite", worst))
    }
    rep.line()
    // 5. cost
    rep.line("5. Cost per internal sample (this machine, one core)")
    rep.line(String(format: "   A %.1f ns   B %.1f ns   B2 %.1f ns   B4 %.1f ns   C %.0f ns (reference only)",
                    cost(HuovilainenLadder.self, rate: 96000), cost(ZDFLadder.self, rate: 96000),
                    cost(ZDFLadderFast.self, rate: 96000), cost(ZDFLadderLean.self, rate: 96000), cost(NewtonLadder.self, rate: 96000)))
    rep.save("ladder_compare.txt")
}
