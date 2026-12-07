import Foundation
import PolyharmoniconCore

func lowBandRetention(_ x: [Float], _ y: [Float]) -> Double {
    // energy below 200 Hz in y relative to x, dB (a bass-handling metric: does the low end collapse or explode?)
    func band(_ s: [Float]) -> Double { let ps = powerSpectrum(s, from: 8000, to: min(s.count, 8000 + 32768 * 2), n: 32768); var e = 0.0; for k in 1..<ps.count where Double(k) * 48000 / 32768 < 200 { e += ps[k] }; return e }
    return 10 * log10(max(band(y), 1e-30) / max(band(x), 1e-30))
}

func runDistExperiment(_ rep: Report) {
    rep.line("EXPERIMENT 3 — DISTORTION mechanisms (all 4× oversampled; same input material)")
    rep.line("  chord = Cmaj7 (130.8 / 164.8 / 196 / 246.9 Hz, sawtooth-rich); power chord = E2 + B2 (82.4 / 123.5 Hz); bass = a sawtooth E1 (41.2 Hz)")
    rep.line("  'rough' = power off the notes' harmonic series, dB (lower = cleaner chord: intermodulation 'sludge' shows as a high number). 'low' = energy < 200 Hz out/in, dB.")
    rep.line("  every row is LEVEL-MATCHED to the input by its own RMS gain before 'rough' is read, so loudness does not decide the ranking")
    let chord = chordSig(96000, amp: 0.12), power = chordSig(96000, amp: 0.2, notes: [82.41, 123.47])
    let bass = chordSig(96000, amp: 0.3, notes: [41.2])
    rep.line("  input roughness: chord \(fmt(chordRoughness(chord, notes: [130.81, 164.81, 196.0, 246.94]))), power \(fmt(chordRoughness(power, notes: [82.41, 123.47])))")
    var rows: [(String, (Double) -> Proc)] = []
    rows.append(("D1 tanh (the old SOFT CLIP)", { dB in candProc(factor: 4, make: makeDist(1, DistParams(driveDB: dB))) }))
    rows.append(("D2 TS-like: hp'd clip path + dry, tone LP", { dB in candProc(factor: 4, make: makeDist(2, DistParams(driveDB: dB))) }))
    rows.append(("D3 op-amp hard clip (symmetric), hp 150", { dB in candProc(factor: 4, make: makeDist(3, DistParams(driveDB: dB))) }))
    rows.append(("D3b op-amp hard clip, asym +0.5", { dB in candProc(factor: 4, make: makeDist(3, DistParams(driveDB: dB, asym: 0.5))) }))
    rows.append(("D3c op-amp hard clip, tight (hp 400)", { dB in candProc(factor: 4, make: makeDist(3, DistParams(driveDB: dB, tightHz: 250))) }))
    rows.append(("D4 two cascaded soft stages + interstage hp", { dB in candProc(factor: 4, make: makeDist(4, DistParams(driveDB: dB))) }))
    rows.append(("D5 split-band: low band 0.35× drive", { dB in candProc(factor: 4, make: makeDist(5, DistParams(driveDB: dB))) }))
    for dB in [12.0, 24, 36] {
        rep.line()
        rep.line("  DRIVE \(Int(dB)) dB into the clipper")
        for (name, mk) in rows {
            let p = mk(dB)
            func matched(_ x: [Float]) -> [Float] { let y = p(x); let g = rms(x, 8000, nil) / max(rms(y, 8000, nil), 1e-9); return y.map { $0 * Float(g) } }
            let yc = matched(chord), yp = matched(power), yb = matched(bass)
            let r = sineMetrics(p, f: 1000, ampDB: -12)
            let r5 = sineMetrics(p, f: 5011, ampDB: -12)
            rep.line("   \(name.padding(toLength: 46, withPad: " ", startingAt: 0)) THD \(fmt(r.thdPct, 6, 1))%  odd/even \(fmt(r.oddEvenDB, 6, 0))  alias@5k \(fmt(r5.aliasDB, 6, 1))  SMPTE \(fmt(imdSMPTE(p, ampDB: -12), 6, 1))%  chord rough \(fmt(chordRoughness(yc, notes: [130.81, 164.81, 196.0, 246.94]), 6, 1))  power rough \(fmt(chordRoughness(yp, notes: [82.41, 123.47]), 6, 1))  bass low \(fmt(lowBandRetention(bass, yb), 6, 1))")
        }
    }
}
