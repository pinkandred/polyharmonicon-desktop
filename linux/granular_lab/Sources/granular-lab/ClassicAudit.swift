import Foundation
import PolyharmoniconCore

// Measurements of the existing granular engine (Grainer, synth mode). Everything here runs the shipped code unchanged.

func runClassicAudit(_ rep: Report) {
    rep.line("== CLASSIC GRAN audit (Grainer.renderTrack, synthMode, 48 kHz) ==")
    auditClock(rep); auditLatency(rep); auditInterference(rep); auditThinning(rep); auditAlias(rep)
    auditEndClick(rep); auditSteal(rep); auditLevel(rep); auditBench(rep)
}

private func peakSpacing(_ x: [Float], from a: Int, to b: Int) -> Double {
    var m: Float = 0; for i in a..<b { m = max(m, x[i]) }
    var peaks: [Int] = []; var i = a + 1
    while i < b - 1 {
        if x[i] > 0.8 * m && x[i] >= x[i - 1] && x[i] > x[i + 1] { peaks.append(i); i += 8 } else { i += 1 }
    }
    guard peaks.count > 3 else { return 0 }
    return Double(peaks.last! - peaks.first!) / Double(peaks.count - 1)
}

/// 1. How exactly does the spawn clock keep the requested density?  (DC source, non-overlapping grains, jitter 0)
private func auditClock(_ rep: Report) {
    rep.line("\n-- 1. spawn-clock accuracy (jitter 0): requested vs measured grains per second --")
    rep.line("   density  interval(smp)  measured(smp)  rate error  cents")
    var rows: [[Double]] = []
    let rig = ClassicRig(Materials.dc(0.5, seconds: 4))
    for d in [20.0, 47, 100, 163.5, 261.63, 440, 523.25, 659.26, 800, 987.77] {
        var c = synthCfg(); c.density = d; c.grainSize = max(0.001, 0.4 / d); c.attack = 0
        let out = rig.render(c, notes: [NoteEv(at: 0)], frames: 96000).mid
        let sp = peakSpacing(out, from: 24000, to: 90000), want = fs / d
        let cents = 1200 * log2(want / sp)
        rep.line(String(format: "   %7.2f  %12.2f  %13.2f  %9.3f%%  %+6.1f", d, want, sp, (want / sp - 1) * 100, cents))
        rows.append([d, want, sp, cents])
    }
    rep.csv("classic_clock.csv", ["density", "interval_requested", "interval_measured", "cents"], rows)
}

/// 2. Onset latency: time from note-on to the first audible grain, after the engine has been idle.
private func auditLatency(_ rep: Report) {
    rep.line("\n-- 2. note-on to first sound (ms): spawn clock free-runs, not reset by the note --")
    rep.line("   density   mean    max   (24 trials, DC source, 10 ms grains)")
    let rig = ClassicRig(Materials.dc(0.5, seconds: 4))
    var rnd = LCG(7)
    for d in [10.0, 30, 100, 300, 1000] {
        var lat: [Double] = []
        for _ in 0..<24 {
            var c = synthCfg(); c.density = d; c.grainSize = 0.01; c.attack = 0
            let hold = Int((0.05 + rnd.next() * 0.4) * fs), gap = Int(0.4 * fs)
            let n1 = NoteEv(at: 0, gate: 1, offAt: hold), n2 = NoteEv(at: hold + gap, gate: 2, offAt: hold + gap + 20000)
            let out = rig.render(c, notes: [n1, n2], frames: hold + gap + 20000).mid
            var pk: Float = 0; for i in (hold + gap)..<(hold + gap + 20000) { pk = max(pk, abs(out[i])) }
            var t = hold + gap; while t < out.count && abs(out[t]) < 0.1 * pk { t += 1 }
            lat.append(Double(t - hold - gap) / fs * 1000)
        }
        rep.line(String(format: "   %6.0f  %6.1f  %6.1f", d, lat.reduce(0, +) / Double(lat.count), lat.max()!))
    }
}

/// 3. Phase interference: a frozen playhead means every grain is the same slice. Level of a note vs grain density.
private func auditInterference(_ rep: Report) {
    rep.line("\n-- 3. level of a held 440 Hz note vs grain density (sine source, playhead frozen, 50 ms grains, jitter 0) --")
    var rows: [[Double]] = []; var lo = 1e9, hi = -1e9
    let rig = ClassicRig(Materials.sine(440))
    for d in stride(from: 150.0, through: 260.0, by: 2.5) {
        var c = synthCfg(); c.density = d; c.grainSize = 0.05; c.attack = 0
        let out = rig.render(c, notes: [NoteEv(at: 0)], frames: 48000).mid
        let a = amplitude(out, 440, from: 12000, to: 40000)
        rows.append([d, db(a)]); lo = min(lo, db(a)); hi = max(hi, db(a))
    }
    rep.line(String(format: "   440 Hz amplitude over density 150…260 Hz: min %.1f dB, max %.1f dB  -> swing %.1f dB with no knob that is 'loudness'", lo, hi, hi - lo))
    rep.csv("classic_interference.csv", ["density", "amp_db"], rows)
}

/// 4. Chords: the global grain clock is shared round-robin, so each note of a chord gets a fraction of the grains.
private func auditThinning(_ rep: Report) {
    rep.line("\n-- 4. chord thinning: level of the root note alone vs inside a 3-note chord (sine source) --")
    let rig = ClassicRig(Materials.sine(440))
    var c = synthCfg(); c.density = 200; c.grainSize = 0.12; c.jitter = 1; c.attack = 0; c.spray = 0.3
    let single = rig.render(c, notes: [NoteEv(at: 0, ratio: 1)], frames: 48000 * 2).mid
    let ch = rig.render(c, notes: [NoteEv(at: 0, ratio: 1, gate: 1), NoteEv(at: 0, ratio: pow(2, 4.0 / 12), gate: 2), NoteEv(at: 0, ratio: pow(2, 7.0 / 12), gate: 3)], frames: 48000 * 2).mid
    let a1 = amplitude(single, 440, from: 24000, to: 90000)
    let a3 = amplitude(ch, 440, from: 24000, to: 90000)
    rep.line(String(format: "   root alone %.1f dB, root in chord %.1f dB  (delta %+.1f dB), whole-signal RMS alone %.1f dB, chord %.1f dB",
                    db(a1), db(a3), db(a3) - db(a1), db(rms(single, 24000, 90000)), db(rms(ch, 24000, 90000))))
}

/// 5. Aliasing: a sine near the top of the band, transposed up so that it passes Nyquist.
private func auditAlias(_ rep: Report) {
    rep.line("\n-- 5. aliasing under transposition (sine source, ratio r; image = 48000 - f*r) --")
    rep.line("   source Hz  ratio  true Hz    alias Hz   alias level (dB re source level)")
    for (f, r) in [(12000.0, 2.2), (16000.0, 1.6), (18000.0, 1.5), (9000.0, 3.0), (6000.0, 5.0)] {
        let rig = ClassicRig(Materials.sine(f, seconds: 2))
        var c = synthCfg(); c.density = 100; c.grainSize = 0.05; c.attack = 0; c.jitter = 0
        let out = rig.render(c, notes: [NoteEv(at: 0, ratio: r)], frames: 48000).mid
        let tr = f * r, al = 48000 - tr
        let aliasHz = al > 0 && al < 24000 ? al : abs(tr - 48000 * (tr / 48000).rounded())
        let a = amplitude(out, aliasHz, from: 12000, to: 40000)
        rep.line(String(format: "   %8.0f  %5.2f  %8.0f  %9.0f   %6.1f", f, r, tr, aliasHz, db(a) - db(0.5 * pow(1.0, 1))))
    }
}

/// 6. Grains that run off the end of the sample are deleted mid-window.
private func auditEndClick(_ rep: Report) {
    rep.line("\n-- 6. grains reading past the end of the sample (DC 0.5, 1 s, playhead at 97 %) --")
    let rig = ClassicRig(Materials.dc(0.5, seconds: 1))
    var c = synthCfg(); c.density = 60; c.grainSize = 0.2; c.attack = 0; c.scrub = 0.97
    let out = rig.render(c, notes: [NoteEv(at: 0)], frames: 48000).mid
    let sc = clickScore(out, from: 4000)
    rep.line(String(format: "   largest sample-to-sample step %.2f x signal RMS (a smooth window gives < 0.05); discontinuities counted: %d",
                    sc.maxStepOverRMS, discontinuities(out, from: 4000)))
    let rig2 = ClassicRig(Materials.pad())
    var c2 = synthCfg(); c2.density = 120; c2.grainSize = 0.1; c2.attack = 0; c2.scrub = 0.95
    let out2 = rig2.render(c2, notes: [NoteEv(at: 0)], frames: 96000).mid
    rep.line(String(format: "   pad material, playhead 95 %%: discontinuities %d, max step %.2f x RMS", discontinuities(out2, from: 4000), clickScore(out2, from: 4000).maxStepOverRMS))
}

/// 7. Voice stealing: the 7th note kills the stolen voice's grains instantly.
private func auditSteal(_ rep: Report) {
    rep.line("\n-- 7. note stealing (6 voices, 8 notes 100 ms apart, DC source) --")
    let rig = ClassicRig(Materials.dc(0.5, seconds: 4))
    var c = synthCfg(); c.density = 300; c.grainSize = 0.05; c.attack = 0; c.synA = 0.001; c.synS = 1; c.synD = 0.05
    var notes: [NoteEv] = []
    for i in 0..<8 { notes.append(NoteEv(at: i * 4800, ratio: 1, gate: i + 1)) }
    let out = rig.render(c, notes: notes, frames: 48000).mid
    var worst = 0.0
    for k in 6..<8 { let a = k * 4800 - 8, b = k * 4800 + 64; worst = max(worst, clickScore(Array(out[a..<b])).maxStepOverRMS) }
    var base = 0.0; for i in stride(from: 2400, to: 4000, by: 1) { base = max(base, abs(Double(out[i] - out[i - 1]))) }
    var atSteal = 0.0; for k in 6..<8 { for i in (k * 4800 - 8)..<(k * 4800 + 64) { atSteal = max(atSteal, abs(Double(out[i] - out[i - 1]))) } }
    rep.line(String(format: "   max step at the two steals %.4f vs typical max step %.4f (ratio %.1fx)", atSteal, base, atSteal / max(base, 1e-9)))
}

/// 8. Level vs density and grain size.
private func auditLevel(_ rep: Report) {
    rep.line("\n-- 8. output level (dB re source RMS) vs density and grain size: noise source, jitter 1 | sine source, jitter 0 --")
    rep.line("   density \\ grain ms:     5      20      80     300")
    let rigN = ClassicRig(Materials.noise()), rigS = ClassicRig(Materials.sine(440, seconds: 4))
    let srcN = rms(Materials.noise().buf), srcS = rms(Materials.sine(440, seconds: 4).buf)
    var rows: [[Double]] = []
    for d in [10.0, 30, 100, 300, 1000] {
        var line = String(format: "   %5.0f Hz noise ", d), line2 = String(format: "   %5.0f Hz sine  ", d)
        for gms in [5.0, 20, 80, 300] {
            var c = synthCfg(); c.density = d; c.grainSize = gms / 1000; c.attack = 0; c.jitter = 1; c.spray = 0.5
            let o = rigN.render(c, notes: [NoteEv(at: 0)], frames: 48000 * 2).mid
            c.jitter = 0; c.spray = 0
            let o2 = rigS.render(c, notes: [NoteEv(at: 0)], frames: 48000 * 2).mid
            let a = db(rms(o, 30000, 90000) / srcN), b = db(rms(o2, 30000, 90000) / srcS)
            line += String(format: "%7.1f", a); line2 += String(format: "%7.1f", b); rows.append([d, gms, a, b])
        }
        rep.line(line); rep.line(line2)
    }
    rep.csv("classic_level.csv", ["density", "grain_ms", "noise_db", "sine_db"], rows)
}

/// 9. Cost of the shipped engine.
private func auditBench(_ rep: Report) {
    rep.line("\n-- 9. render cost, Grainer alone, 256-frame blocks at 48 kHz (budget 5333 us) --")
    let rig = ClassicRig(Materials.pad())
    func bench(_ name: String, _ c: GranularConfig, notes: Int) {
        var ns: [NoteEv] = []
        for i in 0..<notes { ns.append(NoteEv(at: 0, ratio: pow(2, Double(i) * 3 / 12), gate: i + 1)) }
        _ = rig.render(c, notes: ns, frames: 48000)
        var bus = [Float](repeating: 0, count: 256), side = bus
        var times: [Double] = []
        for _ in 0..<1500 {
            for i in 0..<256 { bus[i] = 0; side[i] = 0 }
            let t0 = DispatchTime.now().uptimeNanoseconds
            rig.g.renderTrack(cfg: c, frames: 256, sampleRate: fs, bus: &bus, side: &side)
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1000)
        }
        times.sort()
        rep.line(String(format: "   %-34s mean %6.0f us  p99 %6.0f us  max %6.0f us  (%.1f %% of budget at p99)", (name as NSString).utf8String!,
                        times.reduce(0, +) / Double(times.count), times[Int(Double(times.count) * 0.99)], times.last!, times[Int(Double(times.count) * 0.99)] / 53.33))
    }
    var c = synthCfg(); c.synS = 1; c.synA = 0.001
    c.density = 200; c.grainSize = 0.12; bench("1 note, 200 Hz x 120 ms", c, notes: 1)
    bench("6 notes, 200 Hz x 120 ms", c, notes: 6)
    c.density = 1000; c.grainSize = 0.5; bench("1 note, 1000 Hz x 500 ms (pool full)", c, notes: 1)
    c.density = 1000; c.grainSize = 0.005; bench("1 note, 1000 Hz x 5 ms", c, notes: 1)
    c.density = 200; c.grainSize = 0.12; c.width = 1; c.filterScatter = 0.5; c.pitchRand = 4; bench("6 notes + width/filter/pitch", c, notes: 6)
}
