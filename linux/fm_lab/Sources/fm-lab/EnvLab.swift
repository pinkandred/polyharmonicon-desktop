import Foundation
import PolyharmoniconCore

// ENVELOPES, VELOCITY, FEEDBACK progression.

/// Short-time RMS (dB) and spectral centroid (Hz) trajectory, hop `hop` s, window 1024.
func trajectory(_ x: [Float], hop: Double = 0.01, rate: Double = fs) -> [(t: Double, levelDB: Double, centroid: Double)] {
    var out: [(Double, Double, Double)] = []
    let n = 1024
    var s = 0
    while s + n <= x.count {
        var re = (0..<n).map { i -> Double in 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n)) }, im = [Double](repeating: 0, count: n)
        var e = 0.0
        for i in 0..<n { let v = Double(x[s + i]); re[i] *= v; e += v * v }
        fft(&re, &im)
        var num = 0.0, den = 0.0
        for k in 1..<(n / 2) { let m = re[k] * re[k] + im[k] * im[k]; num += m * Double(k) * rate / Double(n); den += m }
        out.append((Double(s + n / 2) / rate, 10 * log10(max(e / Double(n), 1e-14)), den > 1e-18 ? num / den : 0))
        s += Int(hop * rate)
    }
    return out
}

/// The reference patches (knob-space already mapped to engine config, like AppState.pushFM).
enum Ref {
    static func ep(_ model: Int) -> FMRuntimeConfig {       // PAIRS A→C (+B2→B1 second pair) electric piano
        var c = steadyCfg(algo: 1, ratioA: 1, ratioB1: 1, ratioB2: 4, levA: 0.30, levB: 0.25, model: model)
        c.attack = 0.002; c.decay = 1.2; c.sustain = 0.15; c.release = 0.5
        c.aAtk = 0.002; c.aDec = 0.35; c.aEnd = 0.05; c.bAtk = 0.002; c.bDec = 0.12; c.bEnd = 0.0
        c.carrierLevel = 0.8; c.strike = model == 1 ? 0.45 : 0; c.touch = model == 1 ? 0.6 : 0; c.modRelease = 0.3
        return c
    }
    static func bell(_ model: Int) -> FMRuntimeConfig {
        var c = steadyCfg(algo: 1, ratioA: 3.5, ratioB1: 1, ratioB2: 5.4, levA: 0.42, levB: 0.22, model: model)
        c.attack = 0.001; c.decay = 2.6; c.sustain = 0.0; c.release = 1.2
        c.aAtk = 0.001; c.aDec = 1.2; c.aEnd = 0.1; c.bAtk = 0.001; c.bDec = 0.5; c.bEnd = 0
        c.carrierLevel = 0.8; c.strike = model == 1 ? 0.5 : 0; c.touch = model == 1 ? 0.5 : 0; c.modRelease = 1.0
        return c
    }
    static func bass(_ model: Int) -> FMRuntimeConfig {
        var c = steadyCfg(algo: 0, ratioA: 1, ratioB1: 1, ratioB2: 2, levA: 0.3, levB: 0.25, feedback: 0.25, model: model)
        c.attack = 0.002; c.decay = 0.6; c.sustain = 0.7; c.release = 0.2
        c.aAtk = 0.002; c.aDec = 0.25; c.aEnd = 0.25; c.bAtk = 0.002; c.bDec = 0.18; c.bEnd = 0.15
        c.carrierLevel = 0.8; c.strike = model == 1 ? 0.35 : 0; c.touch = model == 1 ? 0.6 : 0; c.modRelease = 0.15
        return c
    }
}

func riseTime(_ x: [Float], rate: Double = fs) -> (ms1090: Double, peakMs: Double) {
    let w = Int(0.001 * rate)   // 1 ms RMS windows
    var env: [Double] = []
    var i = 0
    while i + w <= min(x.count, Int(0.2 * rate)) { var e = 0.0; for k in 0..<w { e += Double(x[i + k]) * Double(x[i + k]) }; env.append((e / Double(w)).squareRoot()); i += w }
    let pk = env.max() ?? 0
    guard pk > 0 else { return (0, 0) }
    let i10 = env.firstIndex { $0 >= 0.1 * pk } ?? 0, i90 = env.firstIndex { $0 >= 0.9 * pk } ?? 0
    return (Double(i90 - i10), Double(env.firstIndex(of: pk) ?? 0))
}

func runEnvelopes(_ rep: Report, model: Int) {
    rep.line("ENVELOPES (model \(model)): attack, spectral evolution, release")
    for (name, cfg, midi) in [("EP", Ref.ep(model), 60.0), ("bell", Ref.bell(model), 72), ("bass", Ref.bass(model), 36)] {
        let hold = 1.0
        let r = renderFM(cfg, notes: [Note(hz: noteHz(midi), vel: 0.9, at: 0, dur: hold)], seconds: 3).mid
        let rt = riseTime(r)
        let tr = trajectory(r)
        var rows: [[Double]] = tr.map { [$0.t, $0.levelDB, $0.centroid] }
        rep.csv("env_\(name)_model\(model).csv", ["t", "level_db", "centroid_hz"], rows)
        func at(_ t: Double) -> (Double, Double) { let p = tr.min { abs($0.t - t) < abs($1.t - t) ? true : false }!; return (p.levelDB, p.centroid) }
        let a = at(0.03), b = at(0.3), c = at(0.9), d = at(1.3)
        rep.line(String(format: "  %-5@ rise 10→90 %%: %2.0f ms; level/centroid at 30 ms %.0f dB/%.0f Hz, 300 ms %.0f dB/%.0f Hz, 900 ms %.0f dB/%.0f Hz, 300 ms into release %.0f dB/%.0f Hz",
                        name as NSString, rt.ms1090, a.0, a.1, b.0, b.1, c.0, c.1, d.0, d.1))
        rows.removeAll()
    }
    // hard percussive attack: zero attack time, what does the first 20 ms look like?
    var p = Ref.bell(model); p.attack = 0.0005; p.aAtk = 0.0005
    let r = renderFM(p, notes: [Note(hz: noteHz(72), vel: 1, at: 0, dur: 0.5)], seconds: 0.5).mid
    var pk = 0.0; var t90 = 0
    for i in 0..<2400 { pk = max(pk, Double(abs(r[i]))) }
    for i in 0..<2400 where Double(abs(r[i])) >= 0.5 * pk { t90 = i; break }
    rep.line(String(format: "  percussive hit (attack 0.5 ms): first sample ≥ 50 %% of the 50-ms peak after %.2f ms", Double(t90) / fs * 1000))
    // amplitude-only ramp: first 8 ms of a pure sine at vel 1
    var q = steadyCfg(algo: 4, model: model); q.attack = 0.0005; q.carrierLevel = 0.8
    let s = renderFM(q, notes: [Note(hz: 523.25, vel: 1, at: 0, dur: -1)], seconds: 0.3).mid
    var pk2 = 0.0; for i in 0..<4800 { pk2 = max(pk2, Double(abs(s[i]))) }
    var h = [Double]()
    for ms in [1, 2, 5, 10, 20] { var m = 0.0; for i in 0..<Int(Double(ms) / 1000 * fs) { m = max(m, Double(abs(s[i]))) }; h.append(m / pk2) }
    rep.line(String(format: "  sine, vel 1, attack 0.5 ms: peak so far vs final peak at 1/2/5/10/20 ms: %.2f %.2f %.2f %.2f %.2f", h[0], h[1], h[2], h[3], h[4]))
}

func runVelocity(_ rep: Report, model: Int) {
    rep.line("VELOCITY (model \(model)): EP patch C4, hold 0.4 s; level and brightness (centroid, 'partials above 2 kHz') vs velocity")
    var rows: [[Double]] = []
    for v in [0.1, 0.25, 0.4, 0.55, 0.7, 0.85, 1.0] {
        let r = renderFM(Ref.ep(model), notes: [Note(hz: noteHz(60), vel: v, at: 0, dur: 0.5)], seconds: 0.6).mid
        let a = Int(0.02 * fs), b = Int(0.12 * fs)
        let lvl = 20 * log10(rms(r, a, b) + 1e-12)
        let tr = trajectory(Array(r[a..<b]))
        let cen = tr.map { $0.centroid }.reduce(0, +) / Double(tr.count)
        let ps = powerSpectrum(r, from: a, to: b, n: 4096)
        var hi = 0.0, all = 0.0
        for (k, m) in ps.enumerated() { all += m; if Double(k) * fs / 4096 > 2000 { hi += m } }
        rep.line(String(format: "  vel %.2f: level %6.1f dB, centroid %6.0f Hz, >2 kHz energy %5.1f dB below total", v, lvl, cen, 10 * log10(all / max(hi, 1e-20))))
        rows.append([v, lvl, cen, 10 * log10(all / max(hi, 1e-20))])
    }
    rep.csv("velocity_model\(model).csv", ["vel", "level_db", "centroid_hz", "hi_db_below_total"], rows)
}

/// Single-operator feedback vs theory. TRI algo, B2 feedback op on the Y tap (mix 1). Low pitch so the 1.5-sample
/// feedback delay is negligible: harmonics should follow 2·J_n(nβ)/(nβ) for y = sin(θ + β·y).
func runFeedback(_ rep: Report, model: Int) {
    rep.line("FEEDBACK (model \(model)): B2 self-feedback on the Y tap, 65.4 Hz")
    var rows: [[Double]] = []
    for fb in [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1.0] {
        var c = steadyCfg(algo: 6, ratioB2: 1, levA: 0, levB: 0, feedback: fb * (model == 1 ? 1 : 0.92), model: model); c.mix = 1
        let hz = 65.406
        let r = renderFM(c, notes: [Note(hz: hz, vel: 1, at: 0, dur: -1)], seconds: 1.5).mid
        let a = Int(0.5 * fs), b = Int(1.4 * fs)
        let h = harmonics(r, f0: hz, count: 12, from: a, to: b)
        let scale = model == 1 ? 0.4300 : 0.5400
        let inh = inharmonicity(r, f0: hz, from: a, to: b)
        let beta = model == 1 ? prismFeedbackBetaLab(fb) : 2 * Double.pi * min(0.40, fb * 0.92 * 0.30)
        var errDB = 0.0
        do {
            for n in 1...6 { let th = 2 * abs(besselJ(n, Double(n) * beta)) / (Double(n) * beta) * scale
                if th > 0.01 { errDB = max(errDB, abs(db(h[n - 1]) - db(th))) } }
        }
        // count partials within 30 dB of the strongest
        let top = h.max() ?? 1
        let nh = h.filter { $0 > top * 0.0316 }.count
        rep.line(String(format: "  FDBK %3.0f: β_fb %.2f rad; harmonics>−30dB: %2d of 12; H1..H4 %.3f %.3f %.3f %.3f; inharmonic %6.1f dB%@",
                        fb * 100, beta, nh, h[0] / scale, h[1] / scale, h[2] / scale, h[3] / scale, inh.totalDB,
                        String(format: "; vs 2J_n(nβ)/nβ: %.2f dB", errDB)))
        rows.append([fb * 100, beta, Double(nh), h[0] / scale, h[1] / scale, h[2] / scale, h[3] / scale, inh.totalDB, errDB])
    }
    rep.csv("feedback_model\(model).csv", ["fdbk", "beta", "nharm", "h1", "h2", "h3", "h4", "inharm_db", "err_db"], rows)
}
