import Foundation
import PolyharmoniconCore

func maxAbs(_ x: [Float], _ a: Int = 0, _ b: Int? = nil) -> Double { var m: Float = 0; for i in a..<(b ?? x.count) { m = max(m, abs(x[i])) }; return Double(m) }
func allFinite(_ r: Rendered) -> Bool { !r.l.contains { !$0.isFinite } && !r.r.contains { !$0.isFinite } }
func mean(_ x: [Float], _ a: Int, _ b: Int) -> Double { var s = 0.0; for i in a..<b { s += Double(x[i]) }; return s / Double(b - a) }

func runStability(_ rep: Report) {
    rep.line("== Stability, DC, silence, NaN, extremes (48 kHz, wet only) ==")
    for e in allEngines {
        var p = defaultParams(e)
        // DC: 0.5 constant for 4 s then silence
        let dcN = 4 * 48000, tailN = 3 * 48000
        var x = [Float](repeating: 0.5, count: dcN) + silence(tailN)
        var o = runReverb(e, p, x, x, warm: warmSamples)
        let dcGain = mean(o.l, dcN - 24000, dcN)
        // after the DC phase: how long until the output is back under 1e-4 (a DC offset stuck in a tank would ring for the whole T60)
        var back = tailN
        for i in stride(from: dcN, to: dcN + tailN, by: 48) where maxAbs(o.l, i, min(i + 48, o.l.count)) < 1e-4 { back = i - dcN; break }
        // silence: loud noise burst at max decay then 60 s of nothing
        for k in FXParam.allCases where p[k] != nil && k != .mix && k != .pitch && k != .predly { p[k] = 100 }
        if e.mode.hasPrefix("shimmer") { p[.pitch] = 50 }
        let nb = whiteNoise(48000 / 2, seed: 9, amp: 0.5)
        x = nb + silence(60 * 48000)
        o = runReverb(e, p, x, x, warm: warmSamples)
        let n = x.count
        let peakBurst = maxAbs(o.l, 0, 48000)
        let lastPk = max(maxAbs(o.l, n - 48000, n), maxAbs(o.r, n - 48000, n))
        var zeroAt = -1.0
        for i in stride(from: 0, to: n - 4800, by: 4800) where maxAbs(o.l, i, i + 4800) == 0 && maxAbs(o.r, i, i + 4800) == 0 { zeroAt = Double(i) / 48000; if i > 48000 { break } }
        // sustained full-scale noise at max settings: bounded?
        let nn = whiteNoise(60 * 48000, seed: 11, amp: 0.7)
        o = runReverb(e, p, nn, nn, warm: warmSamples)
        let pkSustained = max(maxAbs(o.l), maxAbs(o.r)), rmsSustained = rms(o.l, nn.count - 480000, nn.count)
        // NaN / Inf in the input must not poison the tank
        var bad = whiteNoise(48000, seed: 13, amp: 0.3); bad[1000] = .nan; bad[2000] = .infinity; bad[3000] = -.infinity
        o = runReverb(e, defaultParams(e), bad + silence(48000), bad + silence(48000), warm: warmSamples)
        let finite = allFinite(o), recovers = maxAbs(o.l, 90000, 96000) < 10
        rep.line("\(e.name.padding(toLength: 10, withPad: " ", startingAt: 0)) DC in→wet mean \(String(format: "%.3f", dcGain)) (input 0.5), back < 1e-4 after \(String(format: "%.2f", Double(back) / 48000)) s | max settings: burst peak \(String(format: "%.2f", peakBurst)), after 60 s peak \(String(format: "%.1e", lastPk)), exact zero from \(zeroAt) s | sustained noise 0.7: peak \(String(format: "%.2f", pkSustained)) rms(last 10 s) \(String(format: "%.3f", rmsSustained)) | NaN/Inf input → finite \(finite) recovers \(recovers)")
    }
}

/// Same settings at 44.1 / 48 / 96 kHz: decay, density and level should not depend on the host sample rate.
func runSampleRates(_ rep: Report) {
    rep.line("== Sample-rate consistency (defaults, MIX 100): RT per octave band 250/1k/4k (s), EDT, C80, NED90 (ms), IACC late, level (dB) ==")
    for e in allEngines {
        var s = "\(e.name.padding(toLength: 10, withPad: " ", startingAt: 0))"
        var t20s: [Double] = [], levels: [Double] = []
        for sr in [44100.0, 48000, 96000] {
            let ir = impulseResponse(e, nil, seconds: 8, sr: sr)
            let mono = zip(ir.l, ir.r).map { 0.5 * ($0 + $1) }
            let d = decayTimes(mono, sr: sr)
            let b = [250.0, 1000, 4000].map { decayTimes(octaveBand(mono, $0, sr: sr), sr: sr).t20 }
            let prof = echoDensityProfile(mono, sr: sr, until: 1.5)
            let il = iacc(ir.l, ir.r, 0.08, 1.0, sr: sr)
            let lev = wetLevelAt(e, sr: sr)
            t20s.append(d.t20); levels.append(lev)
            s += String(format: " | %.0f: RT %.2f/%.2f/%.2f EDT %.2f C80 %.1f NED %.0f IACC %.2f lvl %.1f", sr / 1000, b[0], b[1], b[2], d.edt, clarity(mono, t: 0.08, sr: sr), timeToDensity(prof), il, lev)
        }
        let spread = (t20s.max()! - t20s.min()!) / t20s.reduce(0, +) * Double(t20s.count)
        rep.line(s + String(format: " | T20 spread %.1f%%, level spread %.1f dB", spread * 100, levels.max()! - levels.min()!))
    }
}
func wetLevelAt(_ e: Eng, sr: Double) -> Double {
    let n = Int(12 * sr)
    let x = pinkNoise(n, seed: 3, rms: 0.1), y = pinkNoise(n, seed: 5, rms: 0.1)
    var q = defaultParams(e); q[.mix] = 100
    let o = runReverb(e, q, x, y, sr: sr, warm: Int(sr))
    let a = Int(8 * sr)
    return 20 * log10((rms(o.l, a, n) + rms(o.r, a, n)) / 2 / 0.1)
}

/// Modulation side effects: a steady 1 kHz sine through the wet path. The level should hold still (a diffuse field's own beating aside),
/// the line should stay narrow (pitch wobble from the modulated delay lines widens it), and nothing should sit at the modulation rates.
func runModulation(_ rep: Report) {
    rep.line("== Modulation side effects: 1 kHz sine, 25 s, wet only; analysis of seconds 8–25 ==")
    rep.line("level fluct = std (dB) of the 50 ms rms; line width = −6 dB width (Hz) of the 1 kHz line; sidebands = strongest component within 0.05–20 Hz of the line, dB below it.")
    for e in allEngines {
        var p = defaultParams(e); p[.decay] = 40
        let x = sine(1000, 25 * 48000, amp: 0.1)
        let o = runReverb(e, p, x, x, warm: warmSamples)
        let a = 8 * 48000, b = 25 * 48000
        let fl = levelFluctuation(o.l, from: a, to: b)
        let bp = bandPeak(o.l, 1000, from: a, to: b, pct: 0.01)
        // sidebands: DFT of the amplitude envelope is overkill; scan the spectrum next to the line
        let n = 1 << 19; var re = [Double](repeating: 0, count: n), im = re
        for i in 0..<n { let w = 0.35875 - 0.48829 * cos(2 * Double.pi * Double(i) / Double(n)) + 0.14128 * cos(4 * Double.pi * Double(i) / Double(n)) - 0.01168 * cos(6 * Double.pi * Double(i) / Double(n)); re[i] = Double(o.l[a + i]) * w }
        fft(&re, &im)
        let bin = 48000.0 / Double(n); let kc = Int(bp.peakHz / bin)
        var side = 0.0; let pk = re[kc] * re[kc] + im[kc] * im[kc]
        for k in (kc - Int(20 / bin))...(kc + Int(20 / bin)) where abs(k - kc) > Int(0.3 / bin) + 3 { side = max(side, re[k] * re[k] + im[k] * im[k]) }
        rep.line(String(format: "%@ level fluct %.2f dB  line width %.2f Hz  sidebands %.1f dB below the line", e.name.padding(toLength: 10, withPad: " ", startingAt: 0) as NSString, fl, bp.widthHz, 10 * log10(max(side, 1e-30) / pk)))
    }
}
