import Foundation
import PolyharmoniconCore

/// Random integer-ratio patches (all algorithms, cascades, feedback) at leak-free pitches: how do the spectral-management
/// constants trade fold-back, brightness and the share of notes that need 2×?
func randomIntegerPatch(_ g: inout SplitMix) -> (FMRuntimeConfig, Int) {
    var c = FMRuntimeConfig(); c.active = true; c.voiceModel = 1
    c.algo = Int(g.next() * 8) % 8
    let r: [Double] = [1, 1, 2, 2, 3, 3, 4, 5, 6, 7, 8]
    c.ratioC = 1
    c.ratioA = r[Int(g.next() * Double(r.count)) % r.count]
    c.ratioB1 = r[Int(g.next() * Double(r.count)) % r.count]
    c.ratioB2 = r[Int(g.next() * Double(r.count)) % r.count]
    c.levA = 0.1 + g.next() * 0.9; c.levB = 0.1 + g.next() * 0.9
    c.feedback = g.next() < 0.3 ? g.next() * 0.8 : 0
    c.aAtk = 0.001; c.aDec = 1; c.aEnd = 1; c.bAtk = 0.001; c.bDec = 1; c.bEnd = 1
    c.attack = 0.001; c.decay = 0.05; c.sustain = 1; c.release = 0.3; c.carrierLevel = 0.5
    c.mix = g.next() < 0.3 ? 1 : 0
    let ps = [3, 5, 7, 9, 11, 13, 17, 23, 31]
    return (c, ps[Int(g.next() * Double(ps.count)) % ps.count])
}

func runTune(_ rep: Report) {
    var g0 = SplitMix(s: 99)
    var patches: [(FMRuntimeConfig, Int)] = []
    for _ in 0..<90 { patches.append(randomIntegerPatch(&g0)) }
    // the ideal brightness of each patch (192 kHz classic) — computed once
    let ideals = patches.map { idealCentroid($0.0, hz: 93.75 * Double($0.1)) }
    let sets: [(Double, Double, Double, Double)] = [
        (2.8, 0.30, 1.0, 0.46), (2.8, 0.15, 1.0, 0.46), (3.5, 0.15, 1.0, 0.46), (3.5, 0.15, 0.8, 0.40), (4.5, 0.15, 0.8, 0.40),
        (4.5, 0.10, 0.7, 0.40), (3.5, 0.10, 0.7, 0.40), (5.5, 0.10, 0.7, 0.35), (2.8, 0.0, 1.0, 0.46)]
    rep.line("TUNING spectral management on 90 random integer-ratio patches (margin, 2× threshold, 2× limit, 1× limit → fold-back, brightness, share at 2×)")
    for s in sets {
        PrismBank.labTune(margin: s.0, osThresh: s.1, osLimit: s.2, limit1x: s.3)
        var folds: [Double] = [], brights: [Double] = []
        PrismBank.labOSVoices = 0
        for (i, p) in patches.enumerated() {
            let r = foldMetric(p.0, p: p.1)
            folds.append(r.foldDB); brights.append(r.centroid / ideals[i] * 100)
        }
        // feedback-chaos patches are excluded from the fold statistic (chaos is not aliasing): feedback < 0.8 knob ≈ β < 2
        folds.sort(); brights.sort()
        let n = folds.count
        let bad = folds.filter { $0 > -60 }.count
        let dark = brights.filter { $0 < 90 }.count
        rep.line(String(format: "  margin %.1f os>%.2f lim2x %.2f lim1x %.2f: fold median %6.1f dB, 90th pct %6.1f dB, worst %6.1f dB, >−60 dB: %2d/%d; brightness median %3.0f %%, 10th pct %3.0f %%, <90 %%: %2d/%d; 2× share %2.0f %%",
                        s.0, s.1, s.2, s.3, folds[n / 2], folds[n * 9 / 10], folds[n - 1], bad, n, brights[n / 2], brights[n / 10], dark, n, Double(PrismBank.labOSVoices) / Double(n) * 100))
    }
    PrismBank.labTune(margin: 4.5, osThresh: 0.15, osLimit: 0.8, limit1x: 0.40)
}

func debugFails() {
    var g0 = SplitMix(s: 99)
    PrismBank.labTune(margin: 4.5, osThresh: 0.10, osLimit: 0.7, limit1x: 0.40)
    var shown = 0
    for _ in 0..<90 {
        let (c, p) = randomIntegerPatch(&g0)
        let r = foldMetric(c, p: p)
        if r.foldDB > -60 && shown < 14 {
            shown += 1
            print(String(format: "algo %d ratios %.1f/%.1f/%.1f lev %.2f/%.2f fb %.2f mix %.0f %6.1f Hz: fold %6.1f dB bright>10k %5.1f",
                         c.algo, c.ratioA, c.ratioB1, c.ratioB2, c.levA, c.levB, c.feedback, c.mix, r.hz, r.foldDB, r.top20DB))
        }
    }
}
