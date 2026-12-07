import Foundation
import PolyharmoniconCore

let allEngines: [Eng] = [.legacy("hall"), .legacy("plate"), .legacy("spring"), .legacy("shimmer"),
                         .family("hall2"), .family("plate2"), .family("spring2"), .family("shimmer2")]

func f1(_ v: Double) -> String { String(format: "%.1f", v) }
func f2(_ v: Double) -> String { String(format: "%.2f", v) }

/// Wet loudness for stationary pink noise: output rms / input rms in dB (both channels), after the tail has built up.
func wetLevel(_ e: Eng, _ p: Params, sr: Double = 48000) -> Double {
    let n = Int(12 * sr)
    let x = pinkNoise(n, seed: 3, rms: 0.1), y = pinkNoise(n, seed: 5, rms: 0.1)
    var q = p; q[.mix] = 100
    let o = runReverb(e, q, x, y, sr: sr, warm: warmSamples)
    let a = Int(8 * sr)
    let r = (rms(o.l, a, n) + rms(o.r, a, n)) / 2
    return 20 * log10(r / 0.1)
}

/// The headline table: every engine at its defaults.
func runIR(_ rep: Report, only: [Eng]? = nil) {
    rep.line("== Impulse-response measurements at default settings (MIX 100, 48 kHz, stereo impulse in) ==")
    rep.line("RT: T20-based decay time per octave band (s). EDT, C80 (dB), first arrival (ms), NED90 = ms until normalised echo density ≥ 0.9,")
    rep.line("ringStd = std of late-spectrum dB around its smooth (ideal diffuse = 5.6), peaks = narrow spectral peaks > 12 dB, loop = max late autocorr (lag ms),")
    rep.line("IACC early (0–80 ms) / late (80 ms+), decay resid = rms dB deviation of the EDC from a straight line (smoothness), level = wet rms re input (pink noise).")
    rep.line()
    var rows: [[Double]] = []
    for (ei, e) in (only ?? allEngines).enumerated() {
        let ir = impulseResponse(e, seconds: 10)
        let mono = zip(ir.l, ir.r).map { 0.5 * ($0 + $1) }
        let bands = bandRT(mono)
        let full = decayTimes(mono)
        let prof = echoDensityProfile(mono, until: 1.5)
        let ring = ringing(mono, from: 0.3)
        let loop = loopiness(mono, from: 0.3)
        let t80 = 0.080
        let ie = iacc(ir.l, ir.r, 0, t80), il = iacc(ir.l, ir.r, t80, min(1.2, full.t20 + 0.3))
        let lev = wetLevel(e, defaultParams(e))
        rep.line("\(e.name.padding(toLength: 10, withPad: " ", startingAt: 0))  RT[125…8k]: " + bands.map { f2($0.t20) }.joined(separator: " ")
                 + "  | EDT \(f2(full.edt)) T20 \(f2(full.t20)) T30 \(f2(full.t30)) curv \(f2(full.curvature)) resid \(f2(full.residualDB)) dB")
        let lateBands = octaveCentres.map { lateDecay(octaveBand(mono, $0), from: 0.15) }
        rep.line("            late RT[125…8k] (EDC from 150 ms): " + lateBands.map { f2($0) }.joined(separator: " "))
        rep.line("            C80 \(f1(clarity(mono, t: 0.08))) dB  first \(f1(firstArrival(mono))) ms  NED90 \(f1(timeToDensity(prof))) ms  ringStd \(f1(ring.stdDB)) peaks \(ring.peaks)  loop \(f2(loop.peak)) @\(f1(loop.lagMs)) ms  IACC \(f2(ie))/\(f2(il))  level \(f1(lev)) dB")
        rows.append([Double(ei), full.edt, full.t20, full.t30, full.residualDB, clarity(mono, t: 0.08), timeToDensity(prof), ring.stdDB, Double(ring.peaks), loop.peak, ie, il, lev])
        writeWav("\(rep.dir)/audio/ir_\(e.name.replacingOccurrences(of: " ", with: "_")).wav", Array(ir.l[0..<(5 * 48000)]), Array(ir.r[0..<(5 * 48000)]))
        rep.csv("ned_\(e.name.replacingOccurrences(of: " ", with: "_")).csv", ["t", "ned"], prof.map { [$0.t, $0.ned] })
        rep.csv("edc_\(e.name.replacingOccurrences(of: " ", with: "_")).csv", ["t", "edc_db"], stride(from: 0, to: min(mono.count, 480000), by: 480).map { [Double($0) / 48000, edc(mono)[$0]] })
        rep.csv("tf_\(e.name.replacingOccurrences(of: " ", with: "_")).csv", ["f", "db"], thirdOctave(mono, from: 0).map { [$0.f, $0.db] })
        rep.csv("rt_\(e.name.replacingOccurrences(of: " ", with: "_")).csv", ["f", "t20", "edt"], zip(octaveCentres, bands).map { [$0, $1.t20, $1.edt] })
    }
    rep.csv("ir_summary.csv", ["engine", "edt", "t20", "t30", "resid", "c80", "ned90", "ringStd", "peaks", "loop", "iaccE", "iaccL", "level"], rows)
}

/// Debug: list the largest samples of the first `ms` of an engine's IR.
func runPeek(_ name: String, ms: Double) {
    guard let e = allEngines.first(where: { $0.mode == name }) else { return }
    let ir = impulseResponse(e, seconds: 1)
    var items: [(Int, Float, Float)] = []
    for i in 0..<Int(ms * 48) where abs(ir.l[i]) > 0.003 || abs(ir.r[i]) > 0.003 { items.append((i, ir.l[i], ir.r[i])) }
    for it in items.prefix(80) { print(String(format: "%6.2f ms  L %+.4f  R %+.4f", Double(it.0) / 48, it.1, it.2)) }
}

/// Wet loudness (pink noise) across the DECAY (and SIZE) range: the normalisation should keep it within a few dB.
func runLevels(_ rep: Report) {
    rep.line("== Wet level vs DECAY / SIZE (pink noise, dB re input rms) ==")
    for e in [Eng.legacy("hall"), .family("hall2"), .legacy("plate"), .family("plate2"), .legacy("spring"), .family("spring2"), .legacy("shimmer"), .family("shimmer2")] {
        var line = "\(e.name.padding(toLength: 10, withPad: " ", startingAt: 0)) DECAY 0/25/50/75/100: "
        for d in [0.0, 25, 50, 75, 100] { var p = defaultParams(e); p[.decay] = d; line += f1(wetLevel(e, p)) + " " }
        if e.mode == "hall2" || e.mode == "hall" {
            line += " | SIZE 0/50/100: "
            for sz in [0.0, 50, 100] { var p = defaultParams(e); p[.size] = sz; line += f1(wetLevel(e, p)) + " " }
        }
        rep.line(line)
    }
}

/// Does high-frequency energy arrive before low-frequency energy (bending-wave dispersion) or not (room, FDN)?
/// Centre-of-gravity time of each octave band's energy in the first `win` seconds of the IR.
func runPlateDispersion(_ rep: Report) {
    rep.line("== Early-energy centroid time per octave band, 0–60 ms after the first arrival (ms): dispersion shows as a slope with frequency ==")
    for e in [Eng.legacy("hall"), .family("hall2"), .legacy("plate"), .family("plate2"), .legacy("spring"), .family("spring2")] {
        var p = defaultParams(e); p[.predly] = 0
        let ir = impulseResponse(e, p, seconds: 1)
        var first = 0; for i in 0..<ir.l.count where abs(ir.l[i]) > 0.002 || abs(ir.r[i]) > 0.002 { first = i; break }
        var s = "\(e.name.padding(toLength: 10, withPad: " ", startingAt: 0)) first sample \(f1(Double(first) / 48)) ms |"
        for f in octaveCentres {
            let b = octaveBand(ir.l, f)
            var num = 0.0, den = 0.0
            for i in first..<min(b.count, first + 2880) { let w = Double(b[i]) * Double(b[i]); num += w * Double(i - first) / 48; den += w }
            s += String(format: " %4.0f:%5.1f", f, den > 0 ? num / den : 0)
        }
        rep.line(s)
    }
}

/// Control sweeps: do the knobs do what their labels say, on the measured IR?
func runSweeps(_ rep: Report) {
    rep.line("== Control sweeps (measured on the IR, MIX 100) ==")
    func late(_ ir: Rendered, _ f: Double) -> Double { lateDecay(octaveBand(zip(ir.l, ir.r).map { 0.5 * ($0 + $1) }, f), from: 0.12) }
    for (e, target) in [(Eng.family("hall2"), RVMap.hallT60), (.family("plate2"), RVMap.plateT60), (.family("shimmer2"), RVMap.shimmerT60)] {
        rep.line("-- \(e.name) DECAY: target T60 (s, mid band) vs measured late T20-based decay at 500 Hz / 2 kHz / 4 kHz --")
        for d in [0.0, 20, 40, 60, 80, 100] {
            var p = defaultParams(e); p[.decay] = d
            let ir = impulseResponse(e, p, seconds: min(40, 2.5 * target(d) + 2))
            rep.line(String(format: "   DECAY %3.0f  target %5.2f   500 Hz %5.2f   2 kHz %5.2f   4 kHz %5.2f", d, target(d), late(ir, 500), late(ir, 2000), late(ir, 4000)))
        }
    }
    let hall = Eng.family("hall2")
    rep.line("-- HALL SIZE: first reflection, echo density, clarity, decay held --")
    for sz in [0.0, 25, 50, 75, 100] {
        var p = defaultParams(hall); p[.size] = sz; p[.predly] = 0
        let ir = impulseResponse(hall, p, seconds: 8)
        let mono = zip(ir.l, ir.r).map { 0.5 * ($0 + $1) }
        let prof = echoDensityProfile(mono, until: 1.5)
        rep.line(String(format: "   SIZE %3.0f  geometry ×%.2f  first %5.1f ms  NED90 %5.0f ms  C80 %5.1f dB  T20(500) %.2f s  level %.1f dB", sz, RVMap.hallScale(sz), firstArrival(mono), timeToDensity(prof), clarity(mono, t: 0.08), late(ir, 500), wetLevel(hall, p)))
    }
    for e in [Eng.family("hall2"), .family("plate2"), .family("shimmer2")] {
        rep.line("-- \(e.name) DAMP: T20 at 4 kHz relative to 500 Hz (1 = no extra high-frequency loss) --")
        for d in [0.0, 25, 50, 75, 100] {
            var p = defaultParams(e); p[.damp] = d
            let ir = impulseResponse(e, p, seconds: 12)
            rep.line(String(format: "   DAMP %3.0f  500 Hz %.2f s  4 kHz %.2f s  ratio %.2f   8 kHz %.2f s", d, late(ir, 500), late(ir, 4000), late(ir, 4000) / max(late(ir, 500), 1e-6), late(ir, 8000)))
        }
    }
    rep.line("-- PREDLY: first arrival shifts by the pre-delay (HALL / PLATE) --")
    for e in [Eng.family("hall2"), .family("plate2")] {
        var s = "   \(e.name): "
        for d in [0.0, 25, 50, 75, 100] { var p = defaultParams(e); p[.predly] = d; let ir = impulseResponse(e, p, seconds: 2); s += String(format: "PREDLY %.0f → %.1f ms (map %.1f) | ", d, firstArrival(zip(ir.l, ir.r).map { 0.5 * ($0 + $1) }), RVMap.predelay(d) * 1000) }
        rep.line(s)
    }
    rep.line("-- PLATE WIDTH: late interchannel correlation (0 = identical channels, 100 = independent pickups) --")
    for w in [0.0, 30, 60, 100] { var p = defaultParams(.family("plate2")); p[.width] = w; let ir = impulseResponse(.family("plate2"), p, seconds: 3); rep.line(String(format: "   WIDTH %3.0f  IACC late %.2f", w, iacc(ir.l, ir.r, 0.1, 1.2))) }
    rep.line("-- SPRING LENGTH / DECAY --")
    for l in [0.0, 25, 50, 75, 100] { var p = defaultParams(.family("spring2")); p[.length] = l; rep.line(String(format: "   LENGTH %3.0f → Td %.1f ms", l, RVMap.springTd(l) * 1000)) }
    for d in [0.0, 25, 50, 75, 100] {
        var p = defaultParams(.family("spring2")); p[.decay] = d; let ir = impulseResponse(.family("spring2"), p, seconds: 10)
        rep.line(String(format: "   DECAY %3.0f → loop gain %.2f, T20 %.2f s", d, RVMap.springGain(d), decayTimes(ir.l).t20))
    }
}

func runDebugDamp() {
    var p = defaultParams(.family("hall2")); p[.damp] = 100
    let ir = impulseResponse(.family("hall2"), p, seconds: 12)
    let mono = zip(ir.l, ir.r).map { 0.5 * ($0 + $1) }
    for f in [250.0, 500, 1000, 2000, 4000] {
        let b = octaveBand(mono, f); let e = edc(Array(b[Int(0.12 * 48000)...]))
        var mark: [Double] = []; for t in [0.1, 0.3, 0.6, 1, 2, 3, 5] { let i = Int(t * 48000); mark.append(i < e.count ? e[i] : 0) }
        print(Int(f), "EDC dB at 0.1 .3 .6 1 2 3 5 s:", mark.map { String(format: "%.1f", $0) }.joined(separator: " "), " peak", peak(b))
    }
}
