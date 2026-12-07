import Foundation
import PolyharmoniconCore

/// Normalised cross-correlation of two channels (stereo correlation, 0 = decorrelated, 1 = mono).
func correlation(_ a: [Float], _ b: [Float], from: Int, to: Int) -> Double {
    var s = 0.0, ea = 0.0, eb = 0.0
    for i in from..<to { s += Double(a[i]) * Double(b[i]); ea += Double(a[i] * a[i]); eb += Double(b[i] * b[i]) }
    return s / max((ea * eb).squareRoot(), 1e-12)
}

func runStability(_ r: Report) {
    let sr = 48000
    r.line("== STABILITY: silence, DC, NaN/Inf, denormals, extremes — every engine")
    for m in familyModes {
        // silence
        let z = silence(sr * 2)
        let s = runDelay(m, defaultParams(m), z, z)
        // DC
        let dc = [Float](repeating: 0.5, count: sr * 4)
        var pdc = defaultParams(m); pdc[.fback] = 60
        let d = runDelay(m, pdc, dc, dc)
        // NaN/Inf
        var nx = whiteNoise(sr, seed: 3, amp: 0.3); nx[5000] = .nan; nx[5001] = .infinity; nx[9000] = -.infinity
        let n = runDelay(m, defaultParams(m), nx, nx)
        let after = runDelay(m, defaultParams(m), whiteNoise(sr, seed: 4, amp: 0.3), whiteNoise(sr, seed: 4, amp: 0.3), warm: 0)
        // denormals in a 30 s tail
        var p = defaultParams(m); p[.fback] = 50
        if m == "gran2" { p = granParams(time: timeKnob(forSeconds: 0.3), fb: 50) }
        var x = silence(sr * 30); let nz = whiteNoise(24000, seed: 5, amp: 0.4); for i in 0..<24000 { x[i] = nz[i] }
        let t = runDelay(m, p, x, x)
        var sub = 0
        for i in (sr * 25)..<(sr * 30) { if t.l[i].isSubnormal || t.r[i].isSubnormal { sub += 1 } }
        // extreme parameters: every knob at 0 / 100 / alternating
        var worst: Float = 0
        for pat in 0..<3 {
            var q = defaultParams(m)
            for (j, nme) in fxParams("delay", m).enumerated() { if let k = FXParam.allCases.first(where: { fxParamName($0) == nme }) { q[k] = pat == 0 ? 0 : (pat == 1 ? 100 : (j % 2 == 0 ? 0 : 100)) } }
            q[.mix] = 100
            let y = runDelay(m, q, whiteNoise(sr * 3, seed: 7, amp: 0.4), whiteNoise(sr * 3, seed: 8, amp: 0.4))
            worst = max(worst, Float(peak(y.l)), Float(peak(y.r)))
            if !y.l.allSatisfy({ $0.isFinite }) { worst = .infinity }
        }
        r.line(String(format: "  %@ silence peak %.1e | DC 0.5 → peak %.2f finite %@ | NaN/Inf in: finite out %@, alive after %@ | 30 s tail: peak after 20 s %.1e, subnormal samples %d | extreme corners: peak %.2f",
                      niceName(m).padding(toLength: 11, withPad: " ", startingAt: 0) as NSString, peak(s.l), peak(Array(d.l[sr...])), d.l.allSatisfy { $0.isFinite } ? "yes" : "NO",
                      n.l.allSatisfy { $0.isFinite && $0.isFinite } ? "yes" : "NO", after.l.allSatisfy { $0.isFinite } ? "yes" : "NO", peak(Array(t.l[(sr * 20)...])), sub, worst))
    }
}

func runSampleRates(_ r: Report) {
    r.line("== SAMPLE-RATE CONSISTENCY: the same setting at 44.1 / 48 / 96 kHz — arrival time of the first echo (ms) and its level")
    for (mode, p, label) in [("tape2", { () -> Params in var q = defaultParams("tape2"); q[.wow] = 0; q[.fback] = 0; q[.heads] = 0; return q }(), "TAPE head 1 (TIME 65)"),
                              ("multitap2", { () -> Params in var q = defaultParams("multitap2"); q[.fback] = 0; q[.width] = 0; return q }(), "MULTI-TAP first tap (TIME 75)"),
                              ("slap2", { () -> Params in var q = defaultParams("slap2"); q[.fback] = 0; q[.width] = 0; return q }(), "SLAPBACK primary (TIME 68)"),
                              ("pitch2", { () -> Params in var q = defaultParams("pitch2"); q[.fback] = 0; q[.damp] = 0; q[.width] = 0; return q }(), "PITCH SHIFT first echo (TIME 40)")] {
        var line = "  \(label): "
        var ts: [Double] = []
        for sr in [44100.0, 48000, 96000] {
            var pp = p; pp[.mix] = 100
            let n = Int(sr * 3)
            var x = [Float](repeating: 0, count: n); let at = Int(sr * 0.1)
            if mode == "pitch2" { for i in 0..<Int(sr * 0.05) { x[at + i] = 0.4 * Float(sin(2 * Double.pi * 440 * Double(i) / sr) * (0.5 - 0.5 * cos(2 * Double.pi * Double(i) / (sr * 0.05)))) } } else { x[at] = 0.5 }
            var rig = Rig(); rig.sr = sr
            let y = runDelay(mode, pp, x, x, rig: rig, warm: 0)
            var pk = at + 10, bv: Float = 0
            let lo = at + Int(sr * 0.02)
            for i in lo..<(n - 1) where abs(y.l[i]) > bv { bv = abs(y.l[i]); pk = i }
            if mode == "pitch2" { var num = 0.0, den = 0.0; for i in (at + Int(sr * 0.1))..<min(n, at + Int(sr * 0.7)) { let e = Double(y.l[i] * y.l[i]); num += Double(i) * e; den += e }; pk = Int(num / den) - Int(sr * 0.025) }
            ts.append(Double(pk - at) / sr * 1000)
            line += String(format: "%.0f Hz: %.2f ms (peak %.3f)   ", sr, ts.last!, bv)
        }
        r.line(line + String(format: "spread %.2f ms", (ts.max() ?? 0) - (ts.min() ?? 0)))
    }
}

func runExtras(_ r: Report) {
    let sr = 48000
    r.line("== TAPE ECHO: wow/flutter modulation spectrum (1 kHz repeat, WOW 100): sideband levels re the carrier, dB")
    do {
        var p = defaultParams("tape2"); p[.wow] = 100; p[.heads] = 0; p[.fback] = 0; p[.drive] = 0; p[.age] = 0; p[.mix] = 100; p[.time] = 65
        let x = sine(1000, 12 * sr, amp: 0.2)
        let y = runDelay("tape2", p, x, x, warm: warmSamples)
        let ps = powerSpectrum(y.l, from: 2 * sr, to: 12 * sr, n: 1 << 17)
        let binHz = 48000.0 / Double(1 << 17)
        let carrier = ps[Int(1000 / binHz)-3...Int(1000 / binHz)+3].max() ?? 1
        var line = "  offset from carrier (Hz): level"
        for off in [0.5, 1, 2, 4, 8, 13, 17, 26, 40] {
            let k = Int((1000 + off) / binHz)
            let v = (ps[(k - 6)...(k + 6)].max() ?? 1e-30)
            line += String(format: "  %.1f: %.1f", off, 10 * log10(v / carrier))
        }
        r.line(line)
    }
    r.line("\n== TAPE ECHO: aliasing. Pure tone, DRIVE 100, WOW 0: energy that is not at a harmonic of the tone, re the total, and the strongest such component re the fundamental")
    for f in [3000.0, 5000, 8000, 15000] {
        var p = defaultParams("tape2"); p[.wow] = 0; p[.heads] = 0; p[.fback] = 0; p[.drive] = 100; p[.age] = 0; p[.mix] = 100
        let x = sine(f, 4 * sr, amp: 0.4)
        let y = runDelay("tape2", p, x, x, warm: warmSamples)
        let inh = inharmonicity(y.l, f0: f, from: 2 * sr, to: 4 * sr, maxHz: 22000)
        r.line(String(format: "  %5.0f Hz: inharmonic total %.1f dB, worst component %.1f dB at %.0f Hz (the tape band-limits before and after the nonlinearity; the curve runs 2× oversampled)", f, inh.totalDB, inh.worstDB, inh.worstHz))
    }
    r.line("\n== STEREO CORRELATION (IACC-like, mono noise in): wet L/R correlation — 1 = mono, 0 = decorrelated")
    do {
        let x = whiteNoise(6 * sr, seed: 2, amp: 0.2)
        for (m, p, nm) in [("tape2", { () -> Params in var q = defaultParams("tape2"); q[.heads] = 100; q[.width] = 0; q[.wow] = 0; q[.mix] = 100; return q }(), "TAPE HEADS 1+2+3 WIDTH 0"),
                           ("tape2", { () -> Params in var q = defaultParams("tape2"); q[.heads] = 100; q[.width] = 100; q[.wow] = 0; q[.mix] = 100; return q }(), "TAPE HEADS 1+2+3 WIDTH 100"),
                           ("multitap2", { () -> Params in var q = defaultParams("multitap2"); q[.width] = 0; q[.mix] = 100; return q }(), "MULTI-TAP WIDTH 0"),
                           ("multitap2", { () -> Params in var q = defaultParams("multitap2"); q[.width] = 100; q[.mix] = 100; return q }(), "MULTI-TAP WIDTH 100"),
                           ("slap2", { () -> Params in var q = defaultParams("slap2"); q[.width] = 0; q[.mix] = 100; return q }(), "SLAPBACK WIDTH 0"),
                           ("slap2", { () -> Params in var q = defaultParams("slap2"); q[.width] = 100; q[.mix] = 100; return q }(), "SLAPBACK WIDTH 100"),
                           ("reverse2", { () -> Params in var q = defaultParams("reverse2"); q[.width] = 0; q[.mix] = 100; return q }(), "REVERSE WIDTH 0"),
                           ("reverse2", { () -> Params in var q = defaultParams("reverse2"); q[.width] = 100; q[.mix] = 100; return q }(), "REVERSE WIDTH 100"),
                           ("pitch2", { () -> Params in var q = defaultParams("pitch2"); q[.width] = 0; q[.mix] = 100; return q }(), "PITCH SHIFT WIDTH 0"),
                           ("pitch2", { () -> Params in var q = defaultParams("pitch2"); q[.width] = 100; q[.mix] = 100; return q }(), "PITCH SHIFT WIDTH 100"),
                           ("gran2", granParams(time: timeKnob(forSeconds: 0.3), width: 0), "GRANULAR WIDTH 0"), ("gran2", granParams(time: timeKnob(forSeconds: 0.3), width: 100), "GRANULAR WIDTH 100")] {
            let y = runDelay(m, p, x, x, warm: warmSamples)
            r.line(String(format: "  %@ %.3f", nm.padding(toLength: 28, withPad: " ", startingAt: 0) as NSString, correlation(y.l, y.r, from: 3 * sr, to: 6 * sr)))
        }
    }
    r.line("\n== PITCH SHIFT: aliasing and pre-echo. +12 st on a 9 kHz sine (partials pushed past Nyquist must be dropped, not folded)")
    do {
        let p = DLShifterProbe(sampleRate: 48000, kind: 4)
        let x = sine(9000, 4 * sr, amp: 0.3)
        let y = x.map { p.process($0, ratio: 2) }
        let e = rms(y, 2 * sr, 4 * sr)
        let f = peakFreq(y, near: 18000, from: 2 * sr, to: 4 * sr)
        r.line(String(format: "  shifted 9 kHz → 18 kHz: peak at %.1f Hz, rms %.4f; 12 kHz → 24 kHz (past Nyquist): rms %.5f (must be ≈ 0, no fold-back)", f, e, { () -> Double in let x2 = sine(12000, 4 * sr, amp: 0.3); let p2 = DLShifterProbe(sampleRate: 48000, kind: 4); let y2 = x2.map { p2.process($0, ratio: 2) }; return rms(y2, 2 * sr, 4 * sr) }()))
    }
    r.line("   transient pre-echo of the shifted copy (snare-like burst, +7 st): energy in the 20 ms BEFORE the onset, re the burst energy")
    for kind in [0, 4] {
        let nz = whiteNoise(sr, seed: 11, amp: 0.4)
        var x = silence(sr); for i in 0..<480 { x[20000 + i] = nz[i] * Float(exp(-Double(i) / 120)) }
        let p = DLShifterProbe(sampleRate: 48000, kind: kind)
        let y = x.map { p.process($0, ratio: pow(2, 7.0 / 12)) }
        let lat = p.latencySamples
        var burst = 0.0, pre = 0.0
        for i in (20000 + lat - 4000)..<(20000 + lat + 6000) { let e = Double(y[i] * y[i]); if i < 20000 + lat - 120 { pre += e } else { burst += e } }
        r.line(String(format: "  %@: pre-onset energy %.1f dB re the burst (latency %.1f ms)", kindNames[kind] as NSString, 10 * log10(max(pre, 1e-30) / max(burst, 1e-30)), Double(lat) / 48))
    }
    r.line("\n== MULTI-TAP: whole-pattern feedback (shipping) vs per-tap feedback (rejected), TRESILLO taps at 3, 6, 8 steps, feedback 0.5, first 48 steps")
    do {
        // per-tap feedback: each tap i recirculates on itself with period t_i → echoes at k·t_i; whole-pattern: the pattern re-enters once per cycle (8): echoes at 8k + {3, 6, 8}
        func events(_ perTap: Bool) -> [Int: Double] {
            var e: [Int: Double] = [:]
            let taps = [3, 6, 8]
            if perTap { for t in taps { var k = 1; while k * t <= 48 { e[k * t, default: 0] += pow(0.5, Double(k - 1)); k += 1 } } }
            else { var k = 0; while 8 * k + 8 <= 48 { for t in taps { e[8 * k + t, default: 0] += pow(0.5, Double(k)) }; k += 1 } }
            return e
        }
        for perTap in [false, true] {
            let e = events(perTap)
            let pos = e.keys.sorted()
            var ioi = Set<Int>(); for i in 1..<pos.count { ioi.insert(pos[i] - pos[i - 1]) }
            let pile = e.filter { $0.value > 1.0 }.count
            r.line(String(format: "  %@: %d echo positions, %d where several echoes pile up (loudest %.2f × a first-pass tap), %d different inter-onset intervals %@", (perTap ? "per-tap feedback    " : "whole-pattern (ship)") as NSString, e.count, pile, e.values.max() ?? 0, ioi.count, "\(ioi.sorted())" as NSString))
        }
        r.line("  → the whole pattern repeating keeps the 3+3+2 figure intact (only the intervals 3 and 2 ever occur); per-tap feedback turns it into three independent pulse trains (3, 6, 8): a new 1-step interval appears, the figure is gone after the first cycle, and echoes pile up (1.5× a first-pass tap).")
    }
    r.line("\n== SLAPBACK: shaped primary + secondary vs a conventional recirculating delay of the same TIME: echo count above −30 dB and spectral comb depth (MIX 30)")
    do {
        var p = defaultParams("slap2", mix: 100); p[.fback] = 0
        let ir = impulseResponse("slap2", p, seconds: 2, keepMix: true)
        var q = defaultParams("slapback", mix: 100); q[.fback] = 50; q[.time] = (0.095 - 0.04) / 0.08 * 100
        let ir2 = impulseResponse("slapback", q, seconds: 2, keepMix: true)
        func echoes(_ l: [Float], _ r2: [Float]) -> Int { var m = [Float](repeating: 0, count: l.count); for i in 0..<l.count { m[i] = max(abs(l[i]), abs(r2[i])) }; let top = m.max() ?? 1; return findPeaks(m, min: top * 0.0316, gap: 400).count }
        r.line("  SLAPBACK (shaped single repeat + secondary, FBACK 0): \(echoes(ir.l, ir.r)) discrete arrivals above −30 dB;  conventional recirculating slap (SLAPBACK v1, FBACK 50): \(echoes(ir2.l, ir2.r)) arrivals — the conventional one is a delay line with a short time; the new one is one slap with a little room")
    }
    r.line("\n== GRANULAR: window continuity and reverse-grain continuity (no steps at grain edges)")
    do {
        // an isolated grain of a DC input: the output must start and end at 0 with a bounded slope
        for (nm, dirK) in [("forward", 0.0), ("reversed", 100.0)] {
            var p = granParams(time: timeKnob(forSeconds: 0.5), grainMs: 100, o: 0.2, pitch: 6, dir: dirK, shape: 40)
            p[.dens] = 0; p[.mix] = 100
            let x = [Float](repeating: 0.5, count: 6 * sr)
            let y = runDelay("gran2", p, x, x, warm: warmSamples)
            var maxStep: Float = 0, maxAmp: Float = 0
            for i in (2 * sr)..<y.l.count { maxStep = max(maxStep, abs(y.l[i] - y.l[i - 1])); maxAmp = max(maxAmp, abs(y.l[i])) }
            r.line(String(format: "  %@ OCT+ grain on a constant input: max sample-to-sample step %.4f (amplitude %.2f, grain length 100 ms → a smooth window has slope ≲ %.4f)", nm.padding(toLength: 9, withPad: " ", startingAt: 0) as NSString, maxStep, maxAmp, Double(maxAmp) * 3 / 4800 * 1.5))
        }
    }
}
