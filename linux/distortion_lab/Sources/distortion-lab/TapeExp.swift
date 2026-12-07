import Foundation
import PolyharmoniconCore

func sr1Proc(driveKnob: Double = 0.4, speed15: Bool = true) -> Proc {
    { xf in
        let t = SR1Tape(); t.prepare(sampleRate: 48000)
        var l = xf, r = xf
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            var pos = 0
            while pos < xf.count { let f = min(256, xf.count - pos); t.process(lp.baseAddress! + pos, rp.baseAddress! + pos, frames: f, sampleRate: 48000, on: true, drive: driveKnob, speed: speed15 ? .ips15 : .ips30); pos += f }
        } }
        return l
    }
}

func runTapeExperiment(_ rep: Report) {
    rep.line("EXPERIMENT 2 — TAPE SATURATION candidates (and SR-1 for comparison)")
    rep.line("  level is 'tape level': dB re the reference peak (0.1 = −20 dBFS). 'comp' = fundamental gain change vs small signal, dB.")
    rep.line()
    func ref(_ name: String, _ p: @escaping Proc) -> (String, Proc) { (name, p) }
    var cands: [(String, Proc)] = []
    cands.append(ref("legacy TAPE SAT v1 (biased tanh)", legacyProc("distortion", "tapesat", ["SAT": 50, "MIX": 100])))
    var P = TapeParams(); P.emphasis = false
    cands.append(ref("T1 static curve (no emphasis)", candProc(factor: 2, make: makeTape(P))))
    P = TapeParams(); P.focus = 0
    cands.append(ref("T2 emphasis → curve → inverse (SR-1-like record chain), HF-first", candProc(factor: 2, make: makeTape(P))))
    P.focus = -1
    cands.append(ref("T2b same, focus LF-first (NAB-like)", candProc(factor: 2, make: makeTape(P))))
    P.focus = 0; P.dynHF = true
    cands.append(ref("T3 T2 + level-dependent HF loss (self-erasure)", candProc(factor: 2, make: makeTape(P))))
    P = TapeParams(); P.bias = -0.7
    cands.append(ref("T4 under-bias −0.7 (dead zone)", candProc(factor: 2, make: makeTape(P))))
    P.bias = 0.8
    cands.append(ref("T4b over-bias +0.8", candProc(factor: 2, make: makeTape(P))))
    cands.append(ref("SR-1 (15 ips, DRIVE 0.4) — whole machine", sr1Proc()))
    rep.line("  A. HF and LF compression vs level: gain of the fundamental re its small-signal gain (dB), drive +12 dB tape level")
    for (name, p) in cands {
        var line = "   \(name.padding(toLength: 62, withPad: " ", startingAt: 0))"
        for f in [60.0, 1000, 5000, 10000] {
            let small = sineMetrics(p, f: f, ampDB: -50).gainDB
            let big = sineMetrics(p, f: f, ampDB: -20 + 12).gainDB
            line += "  \(Int(f))Hz: " + fmt(big - small, 6, 1)
        }
        rep.line(line)
    }
    rep.line()
    rep.line("  B. THD % at 1 kHz for input −26 / −20 / −14 / −8 dBFS (tape level −6 / 0 / +6 / +12 dB)")
    for (name, p) in cands {
        var line = "   \(name.padding(toLength: 62, withPad: " ", startingAt: 0))"
        for lv in [-26.0, -20, -14, -8] { line += "  " + fmt(sineMetrics(p, f: 1000, ampDB: lv).thdPct, 7, 2) }
        rep.line(line)
    }
    rep.line()
    rep.line("  C. HARMONICS at 1 kHz, −8 dBFS: H2…H7 dB; DC")
    for (name, p) in cands {
        let r = sineMetrics(p, f: 1000, ampDB: -8)
        rep.line("   \(name.padding(toLength: 62, withPad: " ", startingAt: 0)) " + r.harmDB.prefix(6).map { fmt($0, 7, 1) }.joined() + "  DC " + String(format: "%+.4f", r.dc))
    }
    rep.line()
    rep.line("  D. DRUMS and CHORD: crest of a drum loop (input 17.2 dB) and chord roughness (input −47) at tape level +12 dB")
    let drums = scale(drumSig(96000), 0.25), chord = scale(chordSig(96000), 1.4)
    for (name, p) in cands {
        let z = p(drums), y = p(chord)
        rep.line("   \(name.padding(toLength: 62, withPad: " ", startingAt: 0))  drum crest \(fmt(crest(z), 5, 1))   chord roughness \(fmt(chordRoughness(y, notes: [130.81, 164.81, 196.0, 246.94]), 6, 1))")
    }
    rep.line()
    rep.line("  E. LOW-LEVEL behaviour (the dead zone): gain at −50 / −40 / −30 dBFS re gain at −20 dBFS, 1 kHz")
    for (name, p) in cands {
        let g20 = sineMetrics(p, f: 1000, ampDB: -20).gainDB
        rep.line("   \(name.padding(toLength: 62, withPad: " ", startingAt: 0)) " + [-50.0, -40, -30].map { fmt(sineMetrics(p, f: 1000, ampDB: $0).gainDB - g20, 7, 2) }.joined())
    }
}
