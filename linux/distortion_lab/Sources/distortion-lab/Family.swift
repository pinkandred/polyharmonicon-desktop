import Foundation
import PolyharmoniconCore

// Measurements of the SHIPPING family (through the real TrackFXProcessor).
let famModes: [(id: String, name: String, drive: String)] = [("tapesat2", "TAPE SAT", "DRIVE"), ("dist2", "DISTORTION", "DRIVE"), ("fuzz2", "FUZZ", "GAIN"), ("crush2", "BIT CRUSH", "BITS")]

func famProc(_ id: String, _ over: [String: Double] = [:], rate: Double = 48000) -> Proc {
    { x in fxRun(fxSlot("distortion", id, over), x, rate: rate).l }
}

func runSanity(_ rep: Report) {
    rep.line("SANITY of the shipping family")
    let x = noiseSig(30000, seed: 3, amp: 0.2)
    for m in famModes {
        let (l, _) = fxRun(fxSlot("distortion", m.id, ["MIX": 0]), x)
        var best = 0, bv = Double.infinity
        for lag in 0...80 { var e = 0.0; for i in 6000..<12000 { let d = Double(l[i] - x[i - lag]); e += d * d }; if e < bv { bv = e; best = lag } }
        let y = famProc(m.id, ["MIX": 100])(x)
        rep.line("  \(m.name): MIX 0 = dry at lag \(best) resid \(String(format: "%.2e", bv)); MIX 100 rms \(fmt(rms(y, 6000, nil), 7, 4)) peak \(fmt(peak(y), 7, 3)) finite \(y.allSatisfy { $0.isFinite })")
    }
    let (l0, _) = fxRun(fxSlot("distortion", "crush2", ["MIX": 0]), x)
    rep.line("  crush MIX0 first samples out: \(l0[6000..<6004].map { String(format: "%.4f", $0) }) in: \(x[6000..<6004].map { String(format: "%.4f", $0) }) pan gain 1")
    do {
        let fam = PHDistortionFamily(sampleRate: 48000); fam.prepare(mode: "crush2")
        var buf = Array(x[0..<600]); let orig = buf
        buf.withUnsafeMutableBufferPointer { bp in fam.process(mode: "crush2", P: { $0 == .mix ? 0 : 50 }, l: bp.baseAddress!, r: nil, frames: 600) }
        rep.line("  direct family crush MIX0: out \(buf[300..<303].map { String(format: "%.4f", $0) }) in \(orig[300..<303].map { String(format: "%.4f", $0) })")
    }
    // oversampler identity: a linear passage
    let s = sine(1000, 20000, amp: 0.3)
    let y = famProc("dist2", ["MIX": 100, "DRIVE": 0, "CLIP": 0, "TIGHT": 0, "BODY": 0])(s)
    rep.line("  DISTORTION at DRIVE 0 / CLIP 0 gain at 1 kHz: \(fmt(db(rms(y, 8000, nil) / rms(s, 8000, nil)), 7, 2)) dB")
}

/// Loudness (K-weighted) change of a three-programme mix through a mode, dB, for a given parameter set (compensation tables off).
func loudDelta(_ id: String, _ over: [String: Double]) -> Double {
    let progs: [[Float]] = [chordSig(96000, amp: 0.12), scale(drumSig(96000), 0.35), pluckSig(82.4, 96000, amp: 0.35)]
    var acc = 0.0
    for p in progs { let y = famProc(id, over.merging(["MIX": 100], uniquingKeysWith: { a, _ in a }))(p); acc += lufs(y, y) - lufs(p, p) }
    return acc / Double(progs.count)
}

func runGain(_ rep: Report) {
    rep.line("GAIN STAGING of the shipping family (K-weighted loudness change of chord + drums + bass pluck, dB, current compensation tables)")
    rep.line("  columns: primary control 0 / 17 / 33 / 50 / 67 / 83 / 100")
    for m in famModes where m.id != "crush2" {
        var line = "   \(m.name.padding(toLength: 12, withPad: " ", startingAt: 0))"
        for k in [0.0, 100.0 / 6, 100.0 / 3, 50, 200.0 / 3, 500.0 / 6, 100] { line += fmt(loudDelta(m.id, [m.drive: k]), 7, 2) }
        rep.line(line)
    }
    rep.line("  DISTORTION vs CLIP (DRIVE 45): CLIP 0 / 40 / 100 → " + [0.0, 40, 100].map { fmt(loudDelta("dist2", ["CLIP": $0]), 6, 2) }.joined())
    rep.line("  DISTORTION vs BODY (DRIVE 45): BODY 0 / 30 / 100 → " + [0.0, 30, 100].map { fmt(loudDelta("dist2", ["BODY": $0]), 6, 2) }.joined())
    rep.line("  TAPE SAT vs KNEE (DRIVE 70): 0 / 35 / 100 → " + [0.0, 35, 100].map { fmt(loudDelta("tapesat2", ["DRIVE": 70, "KNEE": $0]), 6, 2) }.joined())
    rep.line("  FUZZ vs STARVE (GAIN 60): 0 / 25 / 100 → " + [0.0, 25, 100].map { fmt(loudDelta("fuzz2", ["STARVE": $0]), 6, 2) }.joined())
    rep.line("  BIT CRUSH vs BITS (RATE 100, DRIVE 33): 0 / 30 / 47 / 70 / 100 → " + [0.0, 30, 47, 70, 100].map { fmt(loudDelta("crush2", ["BITS": $0, "RATE": 100]), 6, 2) }.joined())
    rep.line("  BIT CRUSH vs RATE (BITS 100): 0 / 30 / 70 / 100 → " + [0.0, 30, 70, 100].map { fmt(loudDelta("crush2", ["BITS": 100, "RATE": $0]), 6, 2) }.joined())
    runCrushDriveLoud(rep)
}

func runFamilyMeasure(_ rep: Report) {
    rep.line("MEASUREMENTS of the shipping distortion family (real TrackFXProcessor, MIX 100, loudness compensation on)")
    rep.line()
    // 1. THD vs level at three controls
    rep.line("1. THD % and gain vs INPUT LEVEL (1 kHz sine). Rows: control at default / at 25 / at 75")
    for m in famModes where m.id != "crush2" {
        for (label, ov) in [("default", [String: Double]()), ("25", [m.drive: 25.0]), ("75", [m.drive: 75.0])] {
            var line = "   \(m.name.padding(toLength: 11, withPad: " ", startingAt: 0)) \(label.padding(toLength: 8, withPad: " ", startingAt: 0))"
            for lv in [-50.0, -30, -20, -12, -6, 0] {
                let r = sineMetrics(famProc(m.id, ov), f: 1000, ampDB: lv)
                line += "  \(Int(lv)): \(fmt(r.thdPct, 5, 1))% (\(fmt(r.gainDB, 5, 1)))"
            }
            rep.line(line)
        }
    }
    rep.line()
    rep.line("2. HARMONICS at 220 Hz, −12 dBFS (H2…H9 dB re fundamental), odd/even dB, DC, at default / 75")
    for m in famModes where m.id != "crush2" {
        for (label, ov) in [("default", [String: Double]()), ("75", [m.drive: 75.0])] {
            let r = sineMetrics(famProc(m.id, ov), f: 220, ampDB: -12)
            rep.line("   \(m.name.padding(toLength: 11, withPad: " ", startingAt: 0)) \(label.padding(toLength: 8, withPad: " ", startingAt: 0)) " + r.harmDB.prefix(8).map { fmt($0, 7, 1) }.joined() + "   odd/even \(fmt(r.oddEvenDB, 6, 0))  DC \(String(format: "%+.5f", r.dc))")
        }
    }
    rep.line()
    rep.line("3. ALIASING (inharmonic energy ≤ 20 kHz re total, dB; −12 dBFS; control 75): 1 / 3 / 5 / 8 / 12 kHz")
    for m in famModes where m.id != "crush2" {
        var line = "   \(m.name.padding(toLength: 11, withPad: " ", startingAt: 0))"
        for f in [1011.0, 3011, 5011, 8009, 12011] { line += fmt(sineMetrics(famProc(m.id, [m.drive: 75]), f: f, ampDB: -12).aliasDB, 8, 1) }
        rep.line(line)
    }
    rep.line()
    rep.line("4. INTERMODULATION (control 50 / 75): SMPTE % ; CCIF diff dB")
    for m in famModes where m.id != "crush2" {
        var line = "   \(m.name.padding(toLength: 11, withPad: " ", startingAt: 0))"
        for k in [50.0, 75] { let p = famProc(m.id, [m.drive: k]); let c = imdCCIF(p, ampDB: -12); line += "  [\(Int(k))] SMPTE \(fmt(imdSMPTE(p, ampDB: -12), 6, 1))%  CCIF \(fmt(c.diffDB, 6, 1))" }
        rep.line(line)
    }
    rep.line()
    rep.line("5. SMALL-SIGNAL RESPONSE (−40 dBFS; defaults): 50 / 200 / 1k / 5k / 12k Hz, dB")
    for m in famModes { let p = famProc(m.id); rep.line("   \(m.name.padding(toLength: 11, withPad: " ", startingAt: 0)) " + [50.0, 200, 1000, 5000, 12000].map { fmt(responseDB(p, f: $0), 7, 2) }.joined()) }
    rep.line()
    rep.line("6. CHORD ROUGHNESS (Cmaj7), POWER-CHORD roughness (E2+B2) and DRUM CREST at control 25 / 50 / 75 / 100 (level-matched; input chord −47, power −47, crest 17.2)")
    let chord = chordSig(96000, amp: 0.12), power = chordSig(96000, amp: 0.2, notes: [82.41, 123.47]), drums = scale(drumSig(96000), 0.35)
    for m in famModes where m.id != "crush2" {
        var line = "   \(m.name.padding(toLength: 11, withPad: " ", startingAt: 0))"
        for k in [25.0, 50, 75, 100] {
            let p = famProc(m.id, [m.drive: k])
            let yc = p(chord), yp = p(power), yd = p(drums)
            let gc = rms(chord, 8000, nil) / max(rms(yc, 8000, nil), 1e-9), gp = rms(power, 8000, nil) / max(rms(yp, 8000, nil), 1e-9)
            line += "  [\(Int(k))] \(fmt(chordRoughness(yc.map { $0 * Float(gc) }, notes: [130.81, 164.81, 196.0, 246.94]), 5, 0))/\(fmt(chordRoughness(yp.map { $0 * Float(gp) }, notes: [82.41, 123.47]), 5, 0))/\(fmt(crest(yd), 4, 0))"
        }
        rep.line(line)
    }
    rep.line()
    rep.line("7. STEREO (mid 300 Hz, side 500 Hz; control 75): L/R correlation, hard-left leak into R (dB), anti-phase correlation, and mono-compat (L+R energy vs input)")
    for m in famModes {
        let n = 8000 + 32768
        let o = m.id == "crush2" ? ["BITS": 40.0, "RATE": 40] : [m.drive: 75.0]
        let mid = sine(300, n, amp: 0.2), side = sine(500, n, amp: 0.2)
        let (l, r) = fxRun(fxSlot("distortion", m.id, o), mid, side: side)
        let (l2, r2) = fxRun(fxSlot("distortion", m.id, o), mid, side: mid)
        let (l3, r3) = fxRun(fxSlot("distortion", m.id, o), [Float](repeating: 0, count: n), side: side)
        rep.line("   \(m.name.padding(toLength: 11, withPad: " ", startingAt: 0)) L/R corr \(fmt(corr(l, r), 6, 3))   hard-left R leak \(fmt(db(rms(r2, 8000, n) / max(rms(l2, 8000, n), 1e-12)), 7, 1)) dB   antiphase corr \(fmt(corr(l3, r3), 6, 3))")
    }
    rep.line()
    rep.line("8. STABILITY: ±100, ±1e6, NaN, Inf, denormal input at control 100 → non-finite / peak / denormals out")
    for m in famModes {
        let o = m.id == "crush2" ? ["BITS": 0.0, "RATE": 0] : [m.drive: 100.0]
        var x = sine(300, 6000, amp: 100); x[100] = .nan; x[200] = .infinity; x[300] = 1e6; x[400] = -1e6
        let y = fxRun(fxSlot("distortion", m.id, o), x).l
        let tiny = fxRun(fxSlot("distortion", m.id, o), [Float](repeating: 1e-39, count: 6000)).l
        rep.line("   \(m.name.padding(toLength: 11, withPad: " ", startingAt: 0)) non-finite \(y.filter { !$0.isFinite }.count)  peak \(fmt(Double(y.map { abs($0) }.max() ?? 0), 7, 2))  denormals \(tiny.filter { $0 != 0 && abs($0) < 1.2e-38 }.count)")
    }
    rep.line()
    rep.line("9. SAMPLE-RATE DEPENDENCE (control 75, 1 kHz −12 dBFS): THD % and alias dB at 44.1 / 48 / 96 kHz")
    for m in famModes where m.id != "crush2" {
        var line = "   \(m.name.padding(toLength: 11, withPad: " ", startingAt: 0))"
        for rate in [44100.0, 48000, 96000] { let r = sineMetrics(famProc(m.id, [m.drive: 75], rate: rate), f: 5011, ampDB: -12, rate: rate); line += "  \(Int(rate)): THD \(fmt(r.thdPct, 5, 1)) alias \(fmt(r.aliasDB, 6, 1))" }
        rep.line(line)
    }
}

func cpuOfSlot(_ s: FXSlotConfig, stereo: Bool = true, blocks: Int = 3000, rate: Double = 48000) -> (mean: Double, p99: Double, worst: Double) {
    let slots = [s, FXSlotConfig(), FXSlotConfig(), FXSlotConfig()]
    let proc = TrackFXProcessor(); proc.sampleRate = rate; proc.prepare(slots: slots)
    var b = noiseSig(256, amp: 0.3), sd = noiseSig(256, seed: 3, amp: 0.1), l = [Float](repeating: 0, count: 256), r = l
    let lfos = [LFOConfig](repeating: LFOConfig(), count: 3)
    var times: [Double] = []
    for i in 0..<blocks {
        let a = nowNs()
        b.withUnsafeMutableBufferPointer { bp in sd.withUnsafeMutableBufferPointer { sp in l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            proc.process(bp.baseAddress!, frames: 256, outL: lp.baseAddress!, outR: rp.baseAddress!, slots: slots, lfos: lfos, track: 0, panGainL: 1, panGainR: 1, bpm: 120, music: DLMusic(), side: stereo ? UnsafePointer(sp.baseAddress!) : nil)
        } } } }
        if i > 100 { times.append(Double(nowNs() - a) / 1000) }
    }
    times.sort()
    return (times.reduce(0, +) / Double(times.count), times[Int(Double(times.count) * 0.99)], times.last!)
}

func runFamilyCPU(_ rep: Report) {
    rep.line("CPU of the shipping family, one slot, 256-frame blocks (µs mean / p99 / worst; % of the 5.33 ms budget at 48 kHz). Release build, one core.")
    for rate in [44100.0, 48000, 96000] {
        rep.line("  at \(Int(rate)) Hz, budget \(Int(256 / rate * 1e6)) µs")
        for m in famModes {
            for (label, ov) in [("default", [String: Double]()), ("worst", m.id == "crush2" ? ["BITS": 30.0, "RATE": 30, "FILTER": 100, "DITHER": 100] : [m.drive: 100.0])] {
                let st = cpuOfSlot(fxSlot("distortion", m.id, ov), rate: rate), mo = cpuOfSlot(fxSlot("distortion", m.id, ov), stereo: false, rate: rate)
                let bud = 256 / rate * 1e6
                rep.line("     \(m.name.padding(toLength: 11, withPad: " ", startingAt: 0)) \(label.padding(toLength: 8, withPad: " ", startingAt: 0)) stereo \(fmt(st.mean, 6, 1)) / \(fmt(st.p99, 6, 1)) / \(fmt(st.worst, 6, 1)) µs (\(fmt(st.mean / bud * 100, 4, 2)) %)   mono \(fmt(mo.mean, 6, 1)) µs")
            }
        }
    }
}

func runOversamplingExperiment(_ rep: Report) {
    rep.line("EXPERIMENT 5 — OVERSAMPLING FACTOR on the shipping engines (alias = inharmonic energy ≤ 20 kHz re total, dB; −12 dBFS sine; control 75)")
    rep.line("  columns: 3 / 5 / 8 / 12 kHz fundamental; CPU = stereo mean µs / 256-frame block at 48 kHz")
    for (name, id, setFactor) in [("TAPE SAT", "tapesat2", { (f: Int) in DSTuning.tapeFactor = f }), ("DISTORTION", "dist2", { (f: Int) in DSTuning.distFactor = f }), ("FUZZ", "fuzz2", { (f: Int) in DSTuning.fuzzFactor = f })] {
        for factor in [1, 2, 4, 8] {
            setFactor(factor)
            let drive = id == "fuzz2" ? "GAIN" : "DRIVE"
            var line = "   \(name.padding(toLength: 11, withPad: " ", startingAt: 0)) \(factor)×:"
            for f in [3011.0, 5011, 8009, 12011] { line += fmt(sineMetrics(famProc(id, [drive: 75]), f: f, ampDB: -12).aliasDB, 8, 1) }
            let c = cpuOfSlot(fxSlot("distortion", id, [drive: 75]), blocks: 1200)
            line += "    CPU \(fmt(c.mean, 6, 1)) µs"
            // an audible case: a 2.3 kHz sawtooth through the heavy setting
            rep.line(line)
        }
    }
    DSTuning.tapeFactor = 4; DSTuning.distFactor = 8; DSTuning.fuzzFactor = 8
}

/// BIT CRUSH DRIVE sweep (BITS 60 / RATE 100 so the quantiser is audible but the rate does not move): K-weighted loudness change vs DRIVE, compensation as shipped.
func runCrushDriveLoud(_ rep: Report) {
    rep.line("BIT CRUSH DRIVE → K-weighted loudness change (dB) of chord + drums + bass pluck, BITS 60, RATE 100; DRIVE knob 0 / 17 / 33 (0 dB) / 50 / 67 / 83 / 100 = -12 / -6 / 0 / +6 / +12 / +18 / +24 dB")
    var line = "  loudness change:"
    for k in [0.0, 100.0 / 6, 100.0 / 3, 50, 200.0 / 3, 500.0 / 6, 100] { line += fmt(loudDelta("crush2", ["BITS": 60, "RATE": 100, "DRIVE": k]), 8, 2) }
    rep.line(line)
}
