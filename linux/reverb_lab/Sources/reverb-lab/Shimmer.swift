import Foundation
import PolyharmoniconCore

/// Strongest component within ±45 cents of f0 over x[a..<b]: (frequency, amplitude).
func peakNear(_ x: [Float], _ f0: Double, from a: Int, to b: Int) -> (f: Double, amp: Double) {
    var bestF = f0, bestA = 0.0
    var c = -45.0
    while c <= 45 {
        let f = f0 * pow(2, c / 1200)
        let amp = amplitude(x, f, from: a, to: b)
        if amp > bestA { bestA = amp; bestF = f }
        c += 3
    }
    // refine ±3 cents at 0.5-cent steps
    let f1 = bestF; c = -3
    while c <= 3 { let f = f1 * pow(2, c / 1200); let amp = amplitude(x, f, from: a, to: b); if amp > bestA { bestA = amp; bestF = f }; c += 0.5 }
    return (bestF, bestA)
}

/// Band power (dB) of x[a..<b] within ±`pct` of f (FFT, Blackman–Harris), and the exact peak frequency inside it (parabolic interpolation).
func bandPeak(_ x: [Float], _ f: Double, from a: Int, to b: Int, pct: Double = 0.03, sr: Double = 48000) -> (powerDB: Double, peakHz: Double, widthHz: Double) {
    let n = 1 << Int(floor(log2(Double(b - a))))
    var re = [Double](repeating: 0, count: n), im = re
    var ws = 0.0
    for i in 0..<n { let p = 2 * Double.pi * Double(i) / Double(n); let w = 0.35875 - 0.48829 * cos(p) + 0.14128 * cos(2 * p) - 0.01168 * cos(3 * p); re[i] = Double(x[a + i]) * w; ws += w }
    fft(&re, &im)
    let bin = sr / Double(n)
    let k0 = max(1, Int(f * (1 - pct) / bin)), k1 = Int(f * (1 + pct) / bin)
    var pw = 0.0, best = k0, bv = 0.0
    var mags = [Double](repeating: 0, count: n / 2)
    for k in 0..<(n / 2) { mags[k] = re[k] * re[k] + im[k] * im[k] }
    for k in k0...k1 { pw += mags[k]; if mags[k] > bv { bv = mags[k]; best = k } }
    let l = log(max(mags[best - 1], 1e-30)), c = log(max(mags[best], 1e-30)), r = log(max(mags[best + 1], 1e-30))
    let d = 0.5 * (l - r) / (l - 2 * c + r)
    // −6 dB width around the peak
    var w0 = best, w1 = best
    while w0 > 1 && mags[w0] > bv * 0.25 { w0 -= 1 }; while w1 < n / 2 - 2 && mags[w1] > bv * 0.25 { w1 += 1 }
    return (10 * log10(max(pw, 1e-30) / (ws * ws / 2)), (Double(best) + d) * bin, Double(w1 - w0) * bin)
}

/// Pitch-feedback reverb: does the TAIL itself climb?
func runShimmer(_ rep: Report) {
    rep.line("== SHIMMER A: harmonic accumulation across feedback passes (440 Hz burst 0.25 s, then silence; L channel) ==")
    rep.line("Each row: window of the tail; columns: band power (dB re the fundamental's band in 0.3–0.8 s) at f0·r^k, k = 0…4 (r = the interval ratio).")
    let burst = sine(440, 12000, amp: 0.3)
    let wins: [(Double, Double)] = [(0.3, 0.8), (1, 2), (2, 4), (4, 7), (7, 11), (11, 16)]
    let cases: [(String, Eng, Params, Double)] = [
        ("SHIM v1 (OCT+, AMOUNT 50)", .legacy("shimmer"), [.decay: 60, .pitch: 50, .amount: 50, .mix: 100], 2),
        ("SHIM v1 (OCT+, AMOUNT 90)", .legacy("shimmer"), [.decay: 60, .pitch: 50, .amount: 90, .mix: 100], 2),
        ("SHIMMER (OCT+, AMOUNT 50)", .family("shimmer2"), [.decay: 60, .pitch: 50, .amount: 50, .damp: 40, .mix: 100], 2),
        ("SHIMMER (OCT+, AMOUNT 90)", .family("shimmer2"), [.decay: 60, .pitch: 50, .amount: 90, .damp: 40, .mix: 100], 2),
        ("SHIMMER (5TH+, AMOUNT 70)", .family("shimmer2"), [.decay: 60, .pitch: 33, .amount: 70, .damp: 40, .mix: 100], pow(2, 7.0 / 12)),
        ("SHIMMER (OCT-, AMOUNT 70)", .family("shimmer2"), [.decay: 60, .pitch: 0, .amount: 70, .damp: 40, .mix: 100], 0.5),
    ]
    var rows: [[Double]] = []
    for (ci, c) in cases.enumerated() {
        let n = 17 * 48000
        let x = burst + silence(n - burst.count)
        let o = runReverb(c.1, c.2, x, x, warm: warmSamples)
        rep.line("-- \(c.0) --")
        var ref = 0.0
        for (wi, w) in wins.enumerated() {
            let a = Int(w.0 * 48000), b = Int(w.1 * 48000)
            var s = String(format: "  %4.1f–%4.1f s: ", w.0, w.1)
            var lv: [Double] = []
            for k in 0..<5 {
                let ff = 440 * pow(c.3, Double(k))
                if ff > 15000 || ff < 60 { s += "     —   "; lv.append(-120); continue }
                let p = bandPeak(o.l, ff, from: a, to: b, pct: 0.06)
                if wi == 0 && k == 0 { ref = p.powerDB }
                s += String(format: "%7.1f ", p.powerDB - ref); lv.append(p.powerDB - ref)
            }
            rep.line(s)
            rows.append([Double(ci), w.0, w.1] + lv)
        }
    }
    rep.csv("shimmer_accumulation.csv", ["case", "t0", "t1", "k0", "k1", "k2", "k3", "k4"], rows)

    rep.line()
    rep.line("== SHIMMER B: interval accuracy and peak width on a steady 440 Hz sine (8 s in, analysis of seconds 4–8) ==")
    rep.line("A shifter that is exact by construction should put its product at 440·ratio^k; width is the −6 dB width of the line (Hz) — it grows if the loop smears the pitch.")
    for c in cases {
        let x = sine(440, 8 * 48000, amp: 0.1)
        let o = runReverb(c.1, c.2, x, x, warm: warmSamples)
        var s = "  \(c.0.padding(toLength: 28, withPad: " ", startingAt: 0)) "
        for k in 1..<4 {
            let ff = 440 * pow(c.3, Double(k)); if ff > 15000 || ff < 60 { continue }
            let p = bandPeak(o.l, ff, from: 4 * 48000, to: 8 * 48000, pct: 0.03)
            s += String(format: " k=%d %+5.1f ¢ w %4.1f Hz %5.1f dB |", k, 1200 * log2(p.peakHz / ff), p.widthHz, p.powerDB)
        }
        rep.line(s)
    }

    rep.line()
    rep.line("== SHIMMER C: loop stability — AMOUNT 100, DECAY 100, sustained 0.1-rms pink noise for 60 s ==")
    for e in [Eng.legacy("shimmer"), .family("shimmer2")] {
        let x = pinkNoise(60 * 48000, seed: 4, rms: 0.1)
        var p = defaultParams(e); p[.decay] = 100; p[.amount] = 100
        let o = runReverb(e, p, x, x, warm: warmSamples)
        rep.line(String(format: "  %@: peak %.2f, rms 50–60 s %.3f (input 0.1), growth: rms 10–20 s %.3f, 20–30 s %.3f, 30–40 s %.3f",
                        e.name as NSString, peak(o.l), rms(o.l, 50 * 48000, 60 * 48000), rms(o.l, 10 * 48000, 20 * 48000), rms(o.l, 20 * 48000, 30 * 48000), rms(o.l, 30 * 48000, 40 * 48000)))
    }
}

/// The shifters by themselves (no tank): exactness of the interval for a pure tone.
func runShifterAlone(_ rep: Report) {
    rep.line("== SHIMMER D: the shifters alone, steady 440 Hz sine (seconds 1–3 analysed) ==")
    for pv in [false, true] {
        rep.line(pv ? "  phase vocoder (SHIMMER):" : "  dual-tap Doppler (SHIM v1 / the first reverb):")
        for (name, ratio) in [("OCT+ (2.0)", 2.0), ("5TH+ (1.4983)", pow(2, 7.0 / 12)), ("OCT- (0.5)", 0.5), ("2OCT+ (4.0)", 4.0)] {
            let sh = PHReverbShifterProbe(sampleRate: 48000, phaseVocoder: pv)
            let x = sine(440, 3 * 48000, amp: 0.3)
            let y = x.map { sh.process($0, ratio: ratio) }
            let f = 440 * ratio
            let p = bandPeak(y, f, from: 48000, to: 3 * 48000, pct: 0.02)
            rep.line(String(format: "    %@ expected %.2f Hz: peak %.3f Hz  (%+.2f ¢), −6 dB width %.2f Hz, band power %.1f dB", name as NSString, f, p.peakHz, 1200 * log2(p.peakHz / f), p.widthHz, p.powerDB))
        }
    }
}
