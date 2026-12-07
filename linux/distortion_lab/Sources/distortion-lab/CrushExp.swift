import Foundation
import PolyharmoniconCore

func runCrushMeasure(_ rep: Report) {
    rep.line("BIT CRUSH measurements (shipping engine, MIX 100, DRIVE 0 dB = knob 33.3, LEVEL 0 dB, TONE flat)")
    rep.line()
    rep.line("1. QUANTISER: SNR of a full-scale-ish sine (−1 dBFS, 997 Hz, no sample-rate reduction) vs bits; theory for a mid-tread rounding quantiser: 6.02·N + 1.76 dB for full scale")
    func crushOver(_ bits: Double, rate: Double = 100, extra: [String: Double] = [:]) -> [String: Double] {
        var o: [String: Double] = ["BITS": (bits - 1) / 15 * 100, "RATE": rate, "DRIVE": 100.0 / 3, "MIX": 100]
        for (k, v) in extra { o[k] = v }; return o
    }
    for bits in [2.0, 4, 6, 8, 10, 12, 16] {
        let x = sine(997, 8000 + 32768, amp: dbAmp(-1))
        let y = famProc("crush2", crushOver(bits))(x)
        var ns = 0.0, ss = 0.0
        for i in 8000..<(8000 + 32768) { let e = Double(y[i] - x[i]); ns += e * e; ss += Double(x[i] * x[i]) }
        let snr = 10 * log10(ss / ns)
        let steps = Set(y[8000...].map { Int(($0 * 1e7).rounded()) }).count
        rep.line("   \(fmt(bits, 4, 0)) bit: SNR \(fmt(snr, 6, 1)) dB (theory at −1 dBFS: \(fmt(6.02 * bits + 1.76 - 1, 6, 1)) dB)   distinct output levels \(steps) (≤ \(Int(pow(2.0, bits)) + 1))")
    }
    rep.line()
    rep.line("2. SAMPLE-RATE REDUCTION: hold structure at several RATE settings (sine 440 Hz, 16 bit); rate in Hz = 48000 · 2^(−8(1−r))")
    for r in [100.0, 87.5, 75, 62.5, 50, 25, 0] {
        let x = sine(440, 16000, amp: 0.5)
        let y = famProc("crush2", crushOver(16, rate: r))(x)
        var runs: [Int] = []; var run = 1
        for i in 5001..<16000 { if y[i] == y[i - 1] { run += 1 } else { runs.append(run); run = 1 } }
        let mean = Double(runs.reduce(0, +)) / Double(max(1, runs.count))
        rep.line("   RATE \(fmt(r, 5, 1)) → \(DSMap.crushRateHz(r, sr: 48000)) Hz: hold runs min \(runs.min() ?? 0) max \(runs.max() ?? 0) mean \(fmt(mean, 6, 2)) samples (48000/rate = \(fmt(48000 / DSMap.crushRateHz(r, sr: 48000), 6, 2)))")
    }
    rep.line()
    rep.line("3. FOLDOVER AND FILTER: tones ABOVE the new Nyquist (R = 8 kHz, Nyquist 4 kHz) fold down. Output level re input (dB) of the folded tone for FILTER 0 / 50 / 100, and where it lands")
    let rk = 100 - 100 * log2(48.0 / 8) / 8
    for f0 in [4500.0, 5500, 6500, 7500] {
        var line = "   \(Int(f0)) Hz (folds to \(Int(8000 - f0)) Hz):"
        for fl in [0.0, 50, 100] {
            let x = sine(f0, 8000 + 32768, amp: 0.4)
            let y = famProc("crush2", crushOver(16, rate: rk, extra: ["FILTER": fl]))(x)
            let a = amplitude(y, 8000 - f0, from: 8000, to: 8000 + 32768)
            line += "  FILTER \(Int(fl)): \(fmt(db(a / 0.4), 7, 1))"
        }
        rep.line(line)
    }
    rep.line()
    rep.line("4. DITHER: a −50 dBFS 997 Hz sine at 8 bits: harmonic distortion (H2…H9 energy re fundamental, dB) and noise floor (rms of y − x, dBFS)")
    for dth in [0.0, 50, 100] {
        let x = sine(997, 8000 + 32768, amp: dbAmp(-50))
        let y = famProc("crush2", crushOver(8, extra: ["DITHER": dth, "DRIVE": 100.0 / 3 + 20]))(x)     // +7 dB drive so the sine is not entirely below 1 LSB
        let r = sineMetrics({ famProc("crush2", crushOver(8, extra: ["DITHER": dth, "DRIVE": 100.0 / 3 + 20]))($0) }, f: 997, ampDB: -50)
        var ns = 0.0; for i in 8000..<(8000 + 32768) { let e = Double(y[i]) - Double(x[i]) * dbAmp(7.2); ns += e * e }
        rep.line("   DITHER \(fmt(dth, 4, 0)): THD \(fmt(r.thdPct, 7, 2)) %   error rms \(fmt(db((ns / 32768).squareRoot()), 7, 1)) dBFS")
    }
    rep.line()
    rep.line("5. SILENCE, DC and LOW LEVEL: silence in → exactly zero out? DC 0.01 at 4 bits → ?")
    let sil = famProc("crush2", crushOver(4))([Float](repeating: 0, count: 4000))
    let dc = famProc("crush2", crushOver(4))([Float](repeating: 0.01, count: 4000))
    rep.line("   silence → max |y| \(sil.map { abs($0) }.max() ?? 0)   DC 0.01 → y = \(dc[3999]) (step at 4 bits = \(pow(2.0, 1 - 4.0)))")
    rep.line()
    rep.line("6. STEREO: both channels hold on the same samples (coherent clock); independent dither streams")
    let n = 8000 + 4000
    let (l, r) = fxRun(fxSlot("distortion", "crush2", crushOver(8, rate: 60, extra: ["DITHER": 60])), sine(440, n, amp: 0.3), side: sine(660, n, amp: 0.2))
    var coincident = 0; for i in 8001..<n where (l[i] == l[i - 1]) == (r[i] == r[i - 1]) { coincident += 1 }
    rep.line("   hold instants coincide on \(String(format: "%.1f", Double(coincident) / Double(n - 8001) * 100)) % of samples; left/right correlation \(fmt(corr(l, r), 6, 3))")
}

func debugCrush(_ rep: Report) {
    for fl in [0.0, 100] {
        let o: [String: Double] = ["BITS": 100, "RATE": 67.7, "DRIVE": 33.33, "MIX": 100, "FILTER": fl]
        let s = fxSlot("distortion", "crush2", o)
        rep.line("FILTER param in slot: \(s.params["FILTER"] ?? -1) runtime idx \(FXParam.filter.rawValue) = \(s.runtimeParams[FXParam.filter.rawValue])")
        let y = fxRun(s, sine(6500, 20000, amp: 0.4)).l
        rep.line("  FILTER \(fl): rms \(rms(y, 8000, nil))")
    }
}
