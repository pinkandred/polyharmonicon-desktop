import Foundation
import PolyharmoniconCore

func findPeaks(_ x: [Float], min thr: Float, gap: Int) -> [(Int, Float)] {
    var out: [(Int, Float)] = []
    var i = 0
    while i < x.count {
        if abs(x[i]) > thr {
            var bi = i, bv = abs(x[i]); var j = i
            while j < min(x.count, i + gap) { if abs(x[j]) > bv { bv = abs(x[j]); bi = j }; j += 1 }
            out.append((bi, bv)); i = bi + gap
        } else { i += 1 }
    }
    return out
}

func runTape(_ r: Report) {
    r.line("== TAPE ECHO: head timing (impulse, WOW 0, DRIVE 0, AGE 0, MIX 100)")
    var p = defaultParams("tape2"); p[.wow] = 0; p[.drive] = 0; p[.age] = 0; p[.fback] = 0; p[.heads] = 100; p[.width] = 0
    for t in [30.0, 65, 90] {
        p[.time] = t
        let want = DLMap.tapeT1(t)
        let ir = impulseResponse("tape2", p, seconds: 3.5)
        let pk = findPeaks(ir.l, min: 0.02, gap: 2000)
        r.line(String(format: "TIME %3.0f → T1 %.1f ms; peaks (ms): ", t, want * 1000) + pk.map { String(format: "%.2f(%.1fdB)", Double($0.0) / 48, 20 * log10(Double($0.1))) }.joined(separator: " "))
        for (i, q) in pk.enumerated() { r.line(String(format: "   head %d: %.3f ms  expected %.3f ms  error %+.2f samples", i + 1, Double(q.0) / 48, want * 1000 * Double(i + 1), (Double(q.0) / 48 - want * 1000 * Double(i + 1)) * 48)) }
    }
}

/// Instantaneous-frequency deviation (cents rms) of a steady tone, from Hilbert-free zero-crossing intervals.
func toneDeviationCents(_ x: [Float], f: Double, from a: Int, to b: Int, rate: Double = 48000) -> (rms: Double, peak: Double) {
    var crossings: [Double] = []
    var prev = Double(x[a])
    for i in (a + 1)..<b { let v = Double(x[i]); if prev < 0 && v >= 0 { crossings.append(Double(i - 1) + (-prev) / (v - prev)) }; prev = v }
    var devs: [Double] = []
    for i in 1..<crossings.count { let fr = rate / (crossings[i] - crossings[i - 1]); devs.append(1200 * log2(fr / f)) }
    let m = devs.reduce(0, +) / Double(max(1, devs.count))
    let rms = (devs.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(max(1, devs.count))).squareRoot()
    return (rms, devs.map { abs($0 - m) }.max() ?? 0)
}

func spectralCentroid(_ x: [Float], from a: Int, to b: Int, sr: Double = 48000) -> Double {
    let n = 8192
    guard b - a >= n else { return 0 }
    let ps = powerSpectrum(x, from: a, to: min(b, a + n * 4), n: n)
    var num = 0.0, den = 0.0
    for k in 1..<ps.count { let f = Double(k) * sr / Double(n); num += f * ps[k]; den += ps[k] }
    return num / max(den, 1e-30)
}

func runTape2(_ r: Report) {
    let sr = 48000
    r.line("\n== TAPE ECHO: steady-state level (1 kHz, 0.2 amp), heads → wet level re input, FBACK 0")
    var p = defaultParams("tape2"); p[.wow] = 0; p[.age] = 0; p[.fback] = 0
    for d in [0.0, 35, 70, 100] {
        for h in [0.0, 100] {
            p[.drive] = d; p[.heads] = h; p[.time] = 50
            let x = sine(1000, sr * 3, amp: 0.2)
            let y = runDelay("tape2", p, x, x, tail: 0)
            let a = amplitude(y.l, 1000, from: sr * 2, to: sr * 3)
            r.line(String(format: "  DRIVE %3.0f HEADS %@: wet %.4f (%.1f dB re input)  THD-ish: h3 %.1f dB", d, h == 0 ? "1    " : "1+2+3", a / 0.2, db(a / 0.2), db(amplitude(y.l, 3000, from: sr * 2, to: sr * 3) / max(a, 1e-9))))
        }
    }
    r.line("\n== TAPE ECHO: repeat evolution (1 kHz + 6 kHz burst 30 ms, HEADS 1, T1 = 200 ms): generation peak level and centroid")
    for fbk in [30.0, 60, 85, 95, 100] {
        var q = defaultParams("tape2"); q[.wow] = 0; q[.heads] = 0; q[.fback] = fbk; q[.drive] = 35; q[.age] = 25
        q[.time] = 100 * log(0.2 / 0.045) / log(0.7 / 0.045)
        var x = burst(1000, ms: 30, total: sr * 8, at: 0, amp: 0.3)
        let hi = burst(6000, ms: 30, total: sr * 8, at: 0, amp: 0.15)
        for i in 0..<x.count { x[i] += hi[i] }
        let y = runDelay("tape2", q, x, x, tail: 0, warm: warmSamples)
        var line = String(format: "  FBACK %3.0f:", fbk)
        var lv: [Double] = []
        for g in 1...12 {
            let a = Int(Double(sr) * 0.2 * Double(g)) - 400, b = a + Int(sr / 20) + 800
            if b > y.l.count { break }
            lv.append(db(rms(y.l, a, b) / 0.2))
        }
        line += lv.map { String(format: " %.1f", $0) }.joined(separator: " ")
        r.line(line + "  dB (rms re 0.2)")
        var cl = "      centroid Hz:"
        for g in [1, 2, 4, 8] { let a = Int(Double(sr) * 0.2 * Double(g)) - 400; if a + 8192 < y.l.count { cl += String(format: " g%d %.0f", g, spectralCentroid(y.l, from: a, to: a + 8192)) } }
        r.line(cl)
        let tailRms = rms(y.l, sr * 7, sr * 8)
        r.line(String(format: "      level at 7–8 s: %.1f dB, peak %.3f", db(tailRms), peak(Array(y.l[(sr * 7)...]))))
    }
    r.line("\n== TAPE ECHO: wow/flutter (1 kHz, HEADS 1, FBACK 0): rms / peak pitch deviation of the repeat")
    for w in [0.0, 25, 50, 100] {
        var q = defaultParams("tape2"); q[.wow] = w; q[.heads] = 0; q[.fback] = 0; q[.drive] = 0; q[.age] = 0; q[.time] = 65
        let x = sine(1000, sr * 12, amp: 0.2)
        let y = runDelay("tape2", q, x, x, warm: warmSamples)
        let dv = toneDeviationCents(y.l, f: 1000, from: sr * 4, to: sr * 12)
        r.line(String(format: "  WOW %3.0f: rms %.2f cents, peak %.2f cents", w, dv.rms, dv.peak))
    }
    r.line("\n== TAPE ECHO: ballistics — TIME knob 30 → 90 at t = 2 s (echo of a 1 kHz tone, WOW 0): instantaneous pitch of the repeat")
    do {
        var q = defaultParams("tape2"); q[.wow] = 0; q[.heads] = 0; q[.fback] = 0; q[.drive] = 0; q[.age] = 0; q[.time] = 30
        let x = sine(1000, sr * 12, amp: 0.2)
        let y = runDelay("tape2", q, x, x, warm: warmSamples, ctl: { b in b * 256 > sr * 2 ? { var z = q; z[.time] = 90; return z }() : nil })
        var line = "  pitch (cents) every 0.5 s from 2 s:"
        for s in stride(from: 2.0, to: 9.0, by: 0.5) {
            let a = Int(s * Double(sr)), b = a + 4800
            let f = measureF0(y.l, from: a, to: b)
            line += String(format: " %.0f", 1200 * log2(f / 1000))
        }
        r.line(line)
    }
}
