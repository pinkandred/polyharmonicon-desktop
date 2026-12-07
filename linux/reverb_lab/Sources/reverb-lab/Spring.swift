import Foundation
import PolyharmoniconCore

/// Analytic group delay (samples) of the stretched allpass cascade used by SPRING, for comparison with the measured arrivals.
func springModelDelay(f: Double, a1: Double, m: Int, kReal: Double, sr: Double) -> Double {
    // one section: H = (a1 + T)/(1 + a1 T), T = Afd(z)·z^−kInt ; group delay computed numerically from the phase
    let kInt = max(2, Int(kReal.rounded(.down)) - 1), dFrac = kReal - Double(kInt)
    let a2 = (1 - dFrac) / (1 + dFrac)
    func phase(_ w: Double) -> Double {
        // T(e^{jw}) = (a2 + e^{-jw})/(1 + a2 e^{-jw}) · e^{-j kInt w}
        let zr = cos(-w), zi = sin(-w)
        var nr = a2 + zr, ni = zi, dr = 1 + a2 * zr, di = a2 * zi
        let q = dr * dr + di * di
        var tr = (nr * dr + ni * di) / q, ti = (ni * dr - nr * di) / q
        let kr = cos(-Double(kInt) * w), ki = sin(-Double(kInt) * w)
        (tr, ti) = (tr * kr - ti * ki, tr * ki + ti * kr)
        nr = a1 + tr; ni = ti; dr = 1 + a1 * tr; di = a1 * ti
        return atan2(ni, nr) - atan2(di, dr)
    }
    let w = 2 * Double.pi * f / sr, h = 1e-4
    var d = phase(w + h) - phase(w - h)
    while d > Double.pi { d -= 2 * Double.pi }; while d < -Double.pi { d += 2 * Double.pi }
    return -Double(m) * d / (2 * h)
}

/// Dispersion made visible: arrival time of the first pulse per 1/3-octave band, pulse spacing, spectrogram data.
func runSpring(_ rep: Report) {
    rep.line("== SPRING dispersion (the thing RT60 cannot show) ==")
    let e = Eng.family("spring2")
    for (label, p) in [("defaults", defaultParams(e)), ("CHIRP 20", { var q = defaultParams(e); q[.chirp] = 20; return q }()),
                       ("CHIRP 90", { var q = defaultParams(e); q[.chirp] = 90; return q }()), ("LENGTH 10", { var q = defaultParams(e); q[.length] = 10; return q }())] {
        let ir = impulseResponse(e, p, seconds: 3)
        let mono = ir.l
        let td = RVMap.springTd(p[.length] ?? 45), a1 = RVMap.springA1(p[.chirp] ?? 55)
        rep.line("-- spring (left spring), \(label): Td = \(f1(td * 1000)) ms, a1 = \(f2(a1)) --")
        rep.line("  f(Hz)   first-pulse arrival (ms)   model: Td + group delay(f) − DC delay (ms)")
        var rows: [[Double]] = []
        var f = 125.0
        let kReal = 48000 / (2 * 4300.0)
        let dc = springModelDelay(f: 1, a1: a1, m: 96, kReal: kReal, sr: 48000)
        while f <= 6300 {
            let b = octaveBandNarrow(mono, f)
            // envelope: squared, 1.5 ms moving average
            let w = 72; var env = [Float](repeating: 0, count: b.count)
            var acc: Float = 0
            for i in 0..<b.count { acc += b[i] * b[i]; if i >= w { acc -= b[i - w] * b[i - w] }; env[i] = acc }
            var best = 0, bv: Float = 0
            for i in Int(0.004 * 48000)..<min(env.count, Int(0.25 * 48000)) where env[i] > bv { bv = env[i]; best = i }
            let arr = Double(best - w / 2) / 48 
            let mod = td * 1000 + (springModelDelay(f: f, a1: a1, m: 96, kReal: kReal, sr: 48000) - dc) / 48
            rep.line(String(format: "  %6.0f   %8.1f                    %8.1f", f, arr, mod))
            rows.append([f, arr, mod]); f *= pow(2, 1.0 / 3)
        }
        rep.csv("spring_dispersion_\(label.replacingOccurrences(of: " ", with: "_")).csv", ["f", "arrival_ms", "model_ms"], rows)
        // pulse train of the 250–600 Hz band: successive recirculations of the low-frequency chirp
        let lo = octaveBandNarrow(mono, 400, q: 1.2)
        let pulses = pulseTimes(lo, count: 8)
        rep.line("  low-band (400 Hz) pulses at (ms, dB re first): " + pulses.map { String(format: "%.1f(%.1f)", $0.t * 1000, $0.db) }.joined(separator: "  "))
        if pulses.count > 2 { rep.line("  mean spacing \(f1((pulses.last!.t - pulses[0].t) / Double(pulses.count - 1) * 1000)) ms; mean loss per pass \(f1((pulses.last!.db - pulses[0].db) / Double(pulses.count - 1))) dB") }
        writeWav("results/audio/ir_spring2_\(label.replacingOccurrences(of: " ", with: "_")).wav", Array(ir.l[0..<(3 * 48000)]), Array(ir.r[0..<(3 * 48000)]))
    }
    // legacy spring for the same measurement
    let le = Eng.legacy("spring")
    let ir = impulseResponse(le, nil, seconds: 3)
    let lo = octaveBandNarrow(ir.l, 400, q: 1.2); let pl = pulseTimes(lo, count: 8)
    rep.line("-- SPRING v1: 400 Hz band pulses (ms, dB): " + pl.map { String(format: "%.1f(%.1f)", $0.t * 1000, $0.db) }.joined(separator: " ") + " — no regular pulse train, no dispersion structure --")
    writeWav("results/audio/ir_spring_v1.wav", Array(ir.l[0..<(3 * 48000)]), Array(ir.r[0..<(3 * 48000)]))
}

func octaveBandNarrow(_ x: [Float], _ f: Double, q: Double = 6, sr: Double = 48000) -> [Float] {
    var y = x.map { Double($0) }
    for _ in 0..<2 {
        var a = Biquad.bandpass(f, q: q, sr: sr), b = Biquad.bandpass(f, q: q, sr: sr)
        for i in 0..<y.count { y[i] = b.run(a.run(y[i])) }
        y.reverse()
    }
    return y.map { Float($0) }
}

/// Envelope peaks (≥ 20 ms apart, within 12 dB of the strongest) of a band-limited IR.
func pulseTimes(_ b: [Float], count: Int, sr: Double = 48000) -> [(t: Double, db: Double)] {
    let w = 144; var env = [Double](repeating: 0, count: b.count); var acc = 0.0
    for i in 0..<b.count { acc += Double(b[i] * b[i]); if i >= w { acc -= Double(b[i - w] * b[i - w]) }; env[i] = acc }
    let top = env.max() ?? 1
    var out: [(Double, Double)] = []
    var i = 200
    while i < min(b.count - 1, Int(2.0 * sr)) && out.count < count {
        if env[i] > top * 0.0625 && env[i] >= env[i - 1] && env[i] > env[i + 1] {
            var best = i; for j in i..<min(env.count, i + Int(0.02 * sr)) where env[j] > env[best] { best = j }
            out.append((Double(best - w / 2) / sr, 10 * log10(env[best] / (out.isEmpty ? env[best] : 1))))
            i = best + Int(0.02 * sr)
        } else { i += 1 }
    }
    guard let first = out.first else { return [] }
    return out.map { ($0.0, 10 * log10(max(env[Int($0.0 * sr) + w / 2], 1e-30) / max(env[Int(first.0 * sr) + w / 2], 1e-30))) }
}
