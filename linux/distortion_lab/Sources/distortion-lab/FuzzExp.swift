import Foundation
import PolyharmoniconCore

// FUZZ candidates. Family F2 = two cascaded asymmetric conduction stages (positive side rounds into saturation, negative side cuts off at −m) with a bias offset,
// an input/inter-stage coupling high-pass, and (optionally) a supply-sag envelope that moves the bias with loudness (starvation).
struct FuzzParams {
    var driveDB = 30.0, m = 0.5, bias = 0.0, starve = 0.0, hpIn = 120.0, hpMid = 160.0, lpIn = 7000.0, stages = 2, octave = 0.0
}
@inline(__always) func asymStage(_ u: Double, m: Double) -> Double { u >= 0 ? tanh(u) : -m * tanh(-u / m) }

func makeFuzz(_ P: FuzzParams) -> (Double) -> ((Double) -> Double) {
    { fs in
        let g = pow(10, P.driveDB / 20)
        var hp0 = BQ.hp(P.hpIn, 0.7, fs), lp0 = BQ.lp(P.lpIn, 0.7, fs), hp1 = BQ.hp(P.hpMid, 0.7, fs), hpOut = BQ.hp(25, 0.7, fs)
        var env = 0.0; let aK = 1 - exp(-1 / (0.005 * fs)), rK = 1 - exp(-1 / (0.12 * fs))
        var lpOut = BQ.lp(9000, 0.7, fs)
        let gs = pow(g, 1.0 / Double(P.stages))
        return { x in
            var v = lp0.run(hp0.run(x))
            // supply sag: loud input pulls the bias toward cutoff (a starved stage), slowly recovering
            let a = abs(v) * g; env += (a > env ? aK : rK) * (a - env)
            let sag = P.starve * min(1.0, env * 0.25)
            var y = asymStage(v * gs + P.bias - sag, m: P.m) - asymStage(P.bias - sag, m: P.m)
            if P.stages >= 2 { y = hp1.run(y); y = asymStage(y * gs * 0.6 + P.bias * 0.5 - sag * 0.5, m: P.m) - asymStage(P.bias * 0.5 - sag * 0.5, m: P.m) }
            if P.octave > 0 { y = y * (1 - P.octave) + abs(y) * P.octave }
            return lpOut.run(hpOut.run(y)) * 0.5
        }
    }
}

func runFuzzExperiment(_ rep: Report) {
    rep.line("EXPERIMENT 4 — FUZZ candidates vs the first FUZZ (hard clip + tanh + envelope 'sustain')")
    rep.line("  touch = output level at input −40 / −30 / −20 / −10 dBFS re at −10 (dB; a big spread = the fuzz responds to how hard you play, 0 = a square-wave machine)")
    rep.line("  gate = time for a decaying 220 Hz pluck to fall below −50 dB re its own peak (s) (input 1.9 s); H2 = second harmonic dB re fundamental at −12 dBFS 220 Hz")
    var rows: [(String, Proc)] = []
    rows.append(("legacy FUZZ v1 (GAIN 50, SUS 50)", legacyProc("distortion", "fuzz", ["GAIN": 50, "SUS": 50, "MIX": 100])))
    rows.append(("legacy FUZZ v1 (GAIN 50, SUS 0)", legacyProc("distortion", "fuzz", ["GAIN": 50, "SUS": 0, "MIX": 100])))
    var P = FuzzParams()
    for (name, mod) in [("F2 2-stage asym m0.5 bias 0", { (p: inout FuzzParams) in }),
                        ("F2 m0.25 (harder cutoff)", { (p: inout FuzzParams) in p.m = 0.25 }),
                        ("F2 m0.5 bias −0.25 (starved bias)", { (p: inout FuzzParams) in p.bias = -0.25 }),
                        ("F2 m0.5 starve 0.8 (supply sag)", { (p: inout FuzzParams) in p.starve = 0.8 }),
                        ("F2 m0.5 bias −0.25 + starve 0.8", { (p: inout FuzzParams) in p.bias = -0.25; p.starve = 0.8 }),
                        ("F2 1 stage m0.5", { (p: inout FuzzParams) in p.stages = 1 }),
                        ("F2 drive 18 dB (cleanup region)", { (p: inout FuzzParams) in p.driveDB = 18 }),
                        ("F2 + octave 0.5 (rectified)", { (p: inout FuzzParams) in p.octave = 0.5 })] {
        P = FuzzParams(); mod(&P)
        rows.append((name, candProc(factor: 4, make: makeFuzz(P))))
    }
    let pluck = (0..<(48000 * 2)).map { i -> Float in Float(0.35 * sin(2 * Double.pi * 220 * Double(i) / 48000) * exp(-Double(i) / 48000 / 0.22)) }
    let chord = chordSig(96000, amp: 0.12)
    for (name, p) in rows {
        let levels = [-40.0, -30, -20, -10].map { sineMetrics(p, f: 220, ampDB: $0, n: 16384).gainDB + $0 }
        let touch = levels.map { $0 - levels[3] }
        let y = p(pluck)
        let pk = Double(y.map { abs($0) }.max() ?? 0)
        var env = 0.0, gate = 1.9
        let k = 480
        for i in stride(from: 0, to: y.count - k, by: k) { let e = Double(y[i..<(i + k)].map { abs($0) }.max() ?? 0); env = e; if env < pk * 0.00316 && i > 4800 { gate = Double(i) / 48000; break } }
        let r = sineMetrics(p, f: 220, ampDB: -12)
        let yc = p(chord); let g = rms(chord, 8000, nil) / max(rms(yc, 8000, nil), 1e-9)
        rep.line("   \(name.padding(toLength: 36, withPad: " ", startingAt: 0)) touch " + touch.prefix(3).map { fmt($0, 6, 1) }.joined() + "   gate \(fmt(gate, 4, 2)) s   H2 \(fmt(r.harmDB.first ?? -200, 6, 1))   THD \(fmt(r.thdPct, 5, 1))%   alias@5k \(fmt(sineMetrics(p, f: 5011, ampDB: -12).aliasDB, 6, 1))   chord rough \(fmt(chordRoughness(yc.map { $0 * Float(g) }, notes: [130.81, 164.81, 196.0, 246.94]), 6, 1))   crest \(fmt(r.crestDB, 4, 1))")
    }
}
