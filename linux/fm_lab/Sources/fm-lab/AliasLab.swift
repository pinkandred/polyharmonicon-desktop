import Foundation
import PolyharmoniconCore

/// Aliasing measured against a 192 kHz render of the same note (deterministic, phase-locked): everything that differs
/// in 20 Hz–20 kHz between the 48 kHz and the (decimated-by-bin) 192 kHz spectra is fold-back / engine difference.
struct AliasResult { var totalDB: Double; var worstDB: Double; var worstHz: Double; var levelDB: Double }

func spectrumBins(_ x: [Float], from a: Int, len: Int) -> (re: [Double], im: [Double]) {
    var re = (0..<len).map { i -> Double in
        let p = 2 * Double.pi * Double(i) / Double(len)
        let w = 0.35875 - 0.48829 * cos(p) + 0.14128 * cos(2 * p) - 0.01168 * cos(3 * p)
        return Double(x[a + i]) * w }
    var im = [Double](repeating: 0, count: len)
    fft(&re, &im)
    return (re, im)
}

func aliasMetric(_ cfg: FMRuntimeConfig, hz: Double, vel: Double = 1, seconds: Double = 0.6, win: Double = 0.25,
                 start: Double = 0.2) -> AliasResult {
    PrismBank.labNominalRate = 48000
    defer { PrismBank.labNominalRate = nil }
    let lo = renderFM(cfg, notes: [Note(hz: hz, vel: vel, at: 0, dur: -1)], seconds: seconds, rate: 48000).mid
    let hi = renderFM(cfg, notes: [Note(hz: hz, vel: vel, at: 0, dur: -1)], seconds: seconds, rate: 192000, block: 1024).mid
    let n1 = 16384, a1 = Int(start * 48000), a4 = Int(start * 192000)
    let A = spectrumBins(lo, from: a1, len: n1)
    // 192 kHz render, 4× longer window so bin k corresponds to the same Hz
    let B = spectrumBins(hi, from: a4, len: n1 * 4)
    var err = 0.0, sig = 0.0, worst = 0.0, worstHz = 0.0, peak = 0.0
    let kmax = Int(20000.0 / 48000.0 * Double(n1)), kmin = Int(20.0 / 48000.0 * Double(n1))
    for k in kmin..<kmax {
        let br = B.re[k] * 0.25, bi = B.im[k] * 0.25
        let dr = A.re[k] - br, di = A.im[k] - bi
        let e = dr * dr + di * di, s = br * br + bi * bi
        err += e; sig += s
        peak = max(peak, s)
        if e > worst { worst = e; worstHz = Double(k) * 48000 / Double(n1) }
    }
    return AliasResult(totalDB: 10 * log10(max(err, 1e-30) / max(sig, 1e-30)), worstDB: 10 * log10(max(worst, 1e-30) / max(peak, 1e-30)),
                       worstHz: worstHz, levelDB: 10 * log10(max(sig, 1e-30)))
}

/// Leak-free fold-back measurement. The note is 93.75·p Hz (p odd): exactly p cycles in 512 samples at 48 kHz, so the sampled
/// output is exactly 512-periodic and a rectangular 32768-sample FFT puts true partials (multiples of the note, all patches use
/// integer ratios) on bins that are multiples of 64p and everything else — fold-back (lands at 48000·m ± n·f0), chaos — on
/// other bins, with no window leakage. Returns the non-partial energy vs total, the strongest single such bin vs the strongest
/// partial, and the spectral centroid (Hz, 20 Hz–20 kHz).
func foldMetric(_ cfg: FMRuntimeConfig, p: Int, vel: Double = 1) -> (hz: Double, foldDB: Double, worstDB: Double, centroid: Double, top20DB: Double) {
    let hz = 93.75 * Double(p)
    let r = renderFM(cfg, notes: [Note(hz: hz, vel: vel, at: 0, dur: -1)], seconds: 1.3).mid
    let n = 32768, a = 16384
    var re = (0..<n).map { Double(r[a + $0]) }, im = [Double](repeating: 0, count: n)
    fft(&re, &im)
    var fold = 0.0, total = 0.0, worst = 0.0, peak = 0.0, num = 0.0, hi = 0.0
    for k in 1..<(n / 2) {
        let f = Double(k) * fs / Double(n)
        if f > 20000 { break }
        let m = re[k] * re[k] + im[k] * im[k]
        total += m; num += m * f
        if f > 10000 { hi += m }
        if k % (64 * p) == 0 { peak = max(peak, m) } else { fold += m; worst = max(worst, m) }
    }
    return (hz, 10 * log10(max(fold, 1e-30) / max(total, 1e-30)), 10 * log10(max(worst, 1e-30) / max(peak, 1e-30)), num / max(total, 1e-20),
            10 * log10(max(hi, 1e-30) / max(total, 1e-30)))
}

/// Centroid of the ideal (192 kHz, un-managed CLASSIC) rendering of the same patch: what the patch "wants" to sound like.
func idealCentroid(_ cfg: FMRuntimeConfig, hz: Double) -> Double {
    var c = cfg; c.voiceModel = 0
    let r = renderFM(c, notes: [Note(hz: hz, vel: 1, at: 0, dur: -1)], seconds: 1.0, rate: 192000, block: 1024).mid
    let a = Int(0.3 * 192000), n = 131072
    let ps = powerSpectrum(r, from: a, to: a + n, n: n)
    var num = 0.0, den = 0.0
    for (k, m) in ps.enumerated() where Double(k) * 192000 / Double(n) < 20000 { num += m * Double(k) * 192000 / Double(n); den += m }
    return num / max(den, 1e-20)
}

func runAlias(_ rep: Report, model: Int) {
    rep.line("FOLD-BACK (model \(model)): held note, 48 kHz, leak-free (see foldMetric). fold = non-partial energy vs total, worst = strongest non-partial bin vs strongest partial, bright = spectral centroid / centroid of the ideal 192 kHz CLASSIC rendering (how much of the intended brightness survives), >10k = energy above 10 kHz vs total")
    var rows: [[Double]] = []
    func row(_ label: String, _ cfg: FMRuntimeConfig, p: Int, _ code: [Double]) {
        let r = foldMetric(cfg, p: p)
        let ideal = idealCentroid(cfg, hz: r.hz)
        rep.line(String(format: "  %-26@ %7.1f Hz: fold %7.1f dB, worst %7.1f dB, bright %4.0f %%, >10k %6.1f dB", label as NSString, r.hz, r.foldDB, r.worstDB, r.centroid / ideal * 100, r.top20DB))
        rows.append(code + [r.hz, r.foldDB, r.worstDB, r.centroid / ideal * 100, r.top20DB])
    }
    rep.line(" vs PITCH (PAIRS, A ratio 3, 4.1 rad)")
    for p in [1, 3, 5, 7, 11, 17, 23, 31] { row("PAIRS r3 lev .5", steadyCfg(algo: 1, ratioA: 3, levA: 0.5, model: model), p: p, [1, Double(p)]) }
    rep.line(" vs INDEX (PAIRS, A ratio 2, ~1 kHz)")
    for lev in [0.25, 0.5, 0.75, 1.0] { row(String(format: "PAIRS r2 lev %.2f", lev), steadyCfg(algo: 1, ratioA: 2, levA: lev, model: model), p: 11, [2, lev]) }
    rep.line(" vs CASCADE (CHAIN, ratios A 2, B1 3, B2 1)")
    for lev in [0.2, 0.4, 0.6] { for p in [1, 3, 7] {
        row(String(format: "CHAIN lev %.1f", lev), steadyCfg(algo: 0, ratioA: 2, ratioB1: 3, ratioB2: 1, levA: lev, levB: lev, model: model), p: p, [3, lev]) } }
    rep.line(" vs FEEDBACK (TRI, B2 self-feedback on the Y tap, no modulators)")
    for fb in [0.3, 0.5, 0.7, 0.9] { for p in [1, 5, 11] {
        var c = steadyCfg(algo: 6, ratioB2: 1, levA: 0, levB: 0, feedback: fb * (model == 0 ? 0.92 : 1), model: model); c.mix = 1
        row(String(format: "feedback knob %.1f", fb), c, p: p, [4, fb]) } }
    rep.line(" vs EXTREME RATIOS (TRI 8/12/16)")
    for lev in [0.3, 0.6] { row(String(format: "TRI 8/12/16 lev %.1f", lev), steadyCfg(algo: 6, ratioA: 8, ratioB1: 12, ratioB2: 16, levA: lev, levB: lev, model: model), p: 11, [5, lev]) }
    rep.csv("alias_model\(model).csv", ["kind", "p", "hz", "fold_db", "worst_db", "bright_pct", "hi_db"], rows)
}

func debugOS() {
    for (name, cfg, p) in [("TRI 8/12/16 lev .6", steadyCfg(algo: 6, ratioA: 8, ratioB1: 12, ratioB2: 16, levA: 0.6, levB: 0.6, model: 1), 11),
                           ("CHAIN .6 C4", steadyCfg(algo: 0, ratioA: 2, ratioB1: 3, ratioB2: 1, levA: 0.6, levB: 0.6, model: 1), 3),
                           ("PAIRS r3 .5 C6", steadyCfg(algo: 1, ratioA: 3, levA: 0.5, model: 1), 11),
                           ("fb .9 C4", { var c = steadyCfg(algo: 6, ratioB2: 1, feedback: 0.9, model: 1); c.mix = 1; return c }(), 5)] {
        for force in [0, 1] {
            PrismBank.labForceOS = force; PrismBank.labOSVoices = 0
            let r = foldMetric(cfg, p: p)
            print(String(format: "%-22@ os=%d: fold %7.1f dB worst %7.1f dB >10k %6.1f dB", name as NSString, force, r.foldDB, r.worstDB, r.top20DB))
        }
        PrismBank.labForceOS = nil; PrismBank.labOSVoices = 0
        let r = foldMetric(cfg, p: p)
        print(String(format: "%-22@ auto: fold %7.1f dB (os voices %d)", name as NSString, r.foldDB, PrismBank.labOSVoices))
    }
    PrismBank.labForceOS = nil
}

func debugFbScan() {
    for p in [3, 11] {
        for os in [0, 1] {
            PrismBank.labForceOS = os
            var line = String(format: "p=%2d os=%d  β→fold dB:", p, os)
            for fbk in stride(from: 0.3, through: 1.0, by: 0.05) {
                var c = steadyCfg(algo: 6, ratioB2: 1, feedback: fbk, model: 1); c.mix = 1
                let r = foldMetric(c, p: p)
                line += String(format: " %.2f:%.0f", prismFeedbackBetaLab(fbk), r.foldDB)
            }
            print(line)
        }
    }
    PrismBank.labForceOS = nil
}
func prismFeedbackBetaLab(_ f: Double) -> Double { 2.6 * pow(f, 1.15) }
