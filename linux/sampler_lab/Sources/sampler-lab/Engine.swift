import Foundation
import PolyharmoniconCore

// Measurements of the shipping SamplerEngine against the sampler it replaced (linear interpolation, the same code path as `legacyInterpolation`).

func sineBuf(_ f: Double, _ n: Int, rate: Double = 48000, amp: Float = 0.5) -> [Float] { (0..<n).map { amp * Float(sin(2 * Double.pi * f * Double($0) / rate)) } }

func slice(_ s: [Float], root: Int = 60, rate: Double = 48000) -> SampleSlice { SampleSlice(slot: 0, samples: s, sampleRate: rate, rootMidi: root) }

func makeEngine(_ slices: [SampleSlice], legacy: Bool, rate: Double = 48000, fade: Int = 0) -> SamplerEngine {
    let e = SamplerEngine(sampleRate: rate)
    e.setBank(track: 0, SamplerBank(slices: slices, isDrum: false, velocityFade: fade, legacyInterpolation: legacy))
    return e
}

func renderMid(_ e: SamplerEngine, _ frames: Int, block: Int = 256) -> [Float] {
    var out = [Float](); out.reserveCapacity(frames)
    var buses = (0..<8).map { _ in [Float](repeating: 0, count: block) }, sides = buses
    var done = 0
    while done < frames {
        let n = min(block, frames - done)
        for t in 0..<8 { for i in 0..<n { buses[t][i] = 0; sides[t][i] = 0 } }
        e.render(frames: n, buses: &buses, sides: &sides)
        out += buses[0][0..<n]; done += n
    }
    return out
}

func zeroCrossFreq(_ x: [Float], rate: Double, from a: Int) -> Double {
    var first = -1.0, last = -1.0, c = 0
    for i in max(1, a)..<x.count where x[i - 1] < 0 && x[i] >= 0 {
        let t = Double(i - 1) + Double(-x[i - 1]) / Double(x[i] - x[i - 1])
        if first < 0 { first = t }; last = t; c += 1
    }
    return c > 1 ? Double(c - 1) * rate / (last - first) : 0
}

// MARK: A — aliasing

func runAlias(_ rep: Report) {
    rep.line("A. ALIASING ON UPWARD TRANSPOSITION")
    rep.line("   A sine of f_src is played `up` semitones; its true result is f_src · 2^(up/12). If that is above 24 kHz it must vanish; if it is below, it must arrive at 0 dB.")
    rep.line("   Numbers: level of the output relative to the source, dB (0 = unchanged). `fold` = the true result is beyond Nyquist (anything left is alias).")
    rep.line(String(format: "   %8@  %5@  %9@  %10@  %10@", "f_src", "up", "true f", "legacy", "new" as NSString))
    var worstLegacy = -300.0, worstNew = -300.0
    var rows: [[Double]] = []
    for fsrc in [1000.0, 4000, 8000, 12000, 15000, 18000, 20000] {
        for up in [7, 12, 19, 24] {
            let src = sineBuf(fsrc, 48000)
            let tf = fsrc * pow(2, Double(up) / 12)
            var lv: [Double] = []
            for legacy in [true, false] {
                let e = makeEngine([slice(src)], legacy: legacy)
                e.noteOn(track: 0, note: 60 + up, velocity: 1, level: 1, gateId: 1)
                let y = renderMid(e, 20000)
                let r = rms(y, 4000, 20000) / rms(src, 0, 16000)
                lv.append(db(r))
            }
            let fold = tf >= 24000
            if fold { worstLegacy = max(worstLegacy, lv[0]); worstNew = max(worstNew, lv[1]) }
            rep.line(String(format: "   %8.0f  %+5d  %9.0f  %+8.1f dB  %+8.1f dB  %@", fsrc, up, tf, lv[0], lv[1], fold ? "fold" : (tf > 21000 ? "(transition band)" : "")))
            rows.append([fsrc, Double(up), tf, lv[0], lv[1]])
        }
    }
    rep.line(String(format: "   WORST fold-back: legacy %+.1f dB, new %+.1f dB", worstLegacy, worstNew))
    rep.csv("alias.csv", ["f_src", "up", "true_f", "legacy_db", "new_db"], rows)
    rep.line()
}

// MARK: B — pitch accuracy

func runPitch(_ rep: Report) {
    rep.line("B. PITCH ACCURACY (zero-crossing, a 1 kHz sample with root C4 played on every key it can reach below 20 kHz)")
    var errsL: [Double] = [], errsN: [Double] = []
    for note in 12...120 {
        let want = 1000 * pow(2, Double(note - 60) / 12)
        guard want < 18000, want > 30 else { continue }
        let src = sineBuf(1000, 96000)
        for (k, legacy) in [true, false].enumerated() {
            let e = makeEngine([slice(src)], legacy: legacy)
            e.noteOn(track: 0, note: note, velocity: 1, level: 1, gateId: 1)
            let y = renderMid(e, 24000)
            let f = zeroCrossFreq(y, rate: 48000, from: 3000)
            let c = 1200 * log2(f / want)
            if k == 0 { errsL.append(abs(c)) } else { errsN.append(abs(c)) }
        }
    }
    rep.line(String(format: "   notes measured: %d   legacy: max %.3f ¢ mean %.3f ¢   new: max %.3f ¢ mean %.3f ¢", errsN.count, errsL.max()!, errsL.reduce(0, +) / Double(errsL.count), errsN.max()!, errsN.reduce(0, +) / Double(errsN.count)))
    rep.line()
}

// MARK: C — sample-rate conversion flatness

func runSRC(_ rep: Report) {
    rep.line("C. SAMPLE-RATE CONVERSION, FLATNESS (sample played at its root: only the rate differs from the engine's)")
    rep.line("   level of a tone after conversion, dB re 1 kHz; the ideal is 0 everywhere below the new Nyquist")
    for (srcRate, engRate) in [(44100.0, 48000.0), (48000.0, 44100.0), (96000.0, 48000.0), (48000.0, 96000.0), (22050.0, 48000.0)] {
        var line = String(format: "   %6.0f → %6.0f Hz:", srcRate, engRate)
        for f in [1000.0, 5000, 10000, 15000, 18000, 20000] {
            guard f < min(srcRate, engRate) * 0.5 * 0.98 else { line += String(format: "  %6.0f: %@", f, "—"); continue }
            var lv: [Double] = []
            for legacy in [true, false] {
                let src = sineBuf(f, Int(srcRate), rate: srcRate)
                let e = makeEngine([slice(src, root: 60, rate: srcRate)], legacy: legacy, rate: engRate)
                e.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
                let y = renderMid(e, Int(engRate * 0.3))
                lv.append(db(rms(y, 3000, y.count) / (0.5 / 2.0.squareRoot())))
            }
            line += String(format: "  %5.0f: %+.2f/%+.2f", f, lv[0], lv[1])
        }
        rep.line(line + "   (legacy/new)")
    }
    rep.line()
}

// MARK: D — velocity layers

func runVelocity(_ rep: Report) {
    rep.line("D. VELOCITY LAYERS: DISCRETE vs CROSS-FADED (two layers, soft below 64 / loud from 64; loudness step between neighbouring velocities)")
    func loud(_ fade: Int, _ v: Int) -> Double {
        var soft = slice(sineBuf(220, 48000, amp: 0.15)); soft.highVel = 63; soft.slot = 0
        var hard = slice(sineBuf(220, 48000, amp: 0.45)); hard.lowVel = 64; hard.slot = 1
        let e = makeEngine([soft, hard], legacy: false, fade: fade)
        e.noteOn(track: 0, note: 60, velocity: Double(v) / 127, level: 1, gateId: 1)
        return db(rms(renderMid(e, 12000), 3000, 12000))
    }
    rep.line("   (level here is the layer's own recorded loudness; real instruments have a velocity→level curve on top)")
    for fade in [0, 4, 8, 16] {
        var worstBoundary = 0.0, worstElsewhere = 0.0
        var prev = loud(fade, 20)
        for v in 21...110 { let l = loud(fade, v); let step = abs(l - prev); if abs(v - 64) <= max(2, fade + 1) { worstBoundary = max(worstBoundary, step) } else { worstElsewhere = max(worstElsewhere, step) }; prev = l }
        rep.line(String(format: "   fade %2d: biggest step across the boundary %.2f dB per velocity step, anywhere else %.2f dB", fade, worstBoundary, worstElsewhere))
    }
    rep.line("   (both layers are mono sines of equal pitch; with real timbre differences a cross-fade also blends the two timbres, a discrete switch jumps.)")
    rep.line()
}

// MARK: E — multisample vs one sample stretched

func formantInstrument(_ f0: Double, n: Int) -> [Float] {
    // a sawtooth-like harmonic series shaped by a fixed resonance at 1.1 kHz (a vocal-ish "formant"): the harmonic amplitudes depend on the pitch, which is
    // exactly what pitching one recording across the keyboard gets wrong
    var out = [Float](repeating: 0, count: n)
    var k = 1
    while Double(k) * f0 < 20000 {
        let f = Double(k) * f0
        let q = 5.0, x = f / 1100.0
        let g = 1 / (1 / Double(k) / 1 * 0 + 1) * (1 / Double(k)) * (1 / (1 + q * q * pow(x - 1 / x, 2)).squareRoot())
        for i in 0..<n { out[i] += Float(g * 0.6 * sin(2 * Double.pi * f * Double(i) / 48000)) }
        k += 1
    }
    return out
}
func harmonicLevels(_ x: [Float], f0: Double) -> [Double] {
    var out: [Double] = []
    var k = 1
    while Double(k) * f0 < 14000 && k <= 40 { out.append(amplitude(x, Double(k) * f0, from: 3000, to: min(x.count, 3000 + 16384))); k += 1 }
    return out
}
func spectralError(_ a: [Double], _ b: [Double]) -> Double {
    let n = min(a.count, b.count); guard n > 0 else { return 0 }
    let ma = a.max()!, mb = b.max()!
    var s = 0.0, c = 0
    for i in 0..<n where a[i] > ma * 0.003 || b[i] > mb * 0.003 { let d = db(a[i] / ma) - db(max(b[i], 1e-9) / mb); s += d * d; c += 1 }
    return c > 0 ? (s / Double(c)).squareRoot() : 0
}

func runMulti(_ rep: Report) {
    rep.line("E. MULTISAMPLE vs ONE SAMPLE PITCHED ACROSS THE KEYBOARD")
    rep.line("   Ground truth: a harmonic instrument with a FIXED resonance at 1.1 kHz, synthesised exactly at every pitch. One recording at C4 is varispeed-pitched (the resonance")
    rep.line("   moves with it); the multisample has a recording every octave / every 6 semitones. Error = RMS difference of the harmonic levels, dB (smaller is closer).")
    rep.line(String(format: "   %5@  %12@  %14@  %14@", "note", "one sample", "multi / 12 st", "multi / 6 st" as NSString))
    let n = 48000 * 2
    func bank(_ roots: [Int]) -> SamplerEngine {
        var sl: [SampleSlice] = []
        let ranges = ZoneMapping.keyRanges(roots: roots)
        for (i, r) in roots.enumerated() { var s = slice(formantInstrument(440 * pow(2, Double(r - 69) / 12), n: n), root: r); s.slot = i; s.lowKey = ranges[i].low; s.highKey = ranges[i].high; sl.append(s) }
        return makeEngine(sl, legacy: false)
    }
    var sums = [0.0, 0.0, 0.0], cnt = 0
    for note in stride(from: 36, through: 96, by: 3) {
        let f0 = 440 * pow(2, Double(note - 69) / 12)
        guard f0 > 40 && f0 < 2000 else { continue }
        let truth = harmonicLevels(formantInstrument(f0, n: 24000), f0: f0)
        var errs: [Double] = []
        for roots in [[60], [36, 48, 60, 72, 84, 96], Array(stride(from: 36, through: 96, by: 6))] {
            let e = bank(roots)
            e.noteOn(track: 0, note: note, velocity: 1, level: 1, gateId: 1)
            let y = renderMid(e, 24000)
            errs.append(spectralError(harmonicLevels(y, f0: f0), truth))
        }
        for i in 0..<3 { sums[i] += errs[i] }; cnt += 1
        rep.line(String(format: "   %5d  %9.2f dB  %11.2f dB  %11.2f dB", note, errs[0], errs[1], errs[2]))
    }
    rep.line(String(format: "   MEAN   %9.2f dB  %11.2f dB  %11.2f dB", sums[0] / Double(cnt), sums[1] / Double(cnt), sums[2] / Double(cnt)))
    rep.line()
}

// MARK: F — CPU and memory

func runBench(_ rep: Report) {
    rep.line("F. CPU (SamplerEngine.render, 256-frame blocks, one core, release build; budget per block = 256/rate)")
    rep.line("   mean / p99 / worst per block, µs and % of the block's real-time budget")
    struct Case { var name: String; var voices: Int; var semis: Double; var stereo = false; var loop = false; var legacy = false; var rate = 48000.0 }
    let cases: [Case] = [
        Case(name: "1 voice, root, mono", voices: 1, semis: 0),
        Case(name: "1 voice, root, mono, LEGACY read", voices: 1, semis: 0, legacy: true),
        Case(name: "1 voice, +7 st, mono", voices: 1, semis: 7),
        Case(name: "8 voices, +7 st, stereo", voices: 8, semis: 7, stereo: true),
        Case(name: "32 voices, root, mono", voices: 32, semis: 0),
        Case(name: "32 voices, -12 st, stereo", voices: 32, semis: -12, stereo: true),
        Case(name: "32 voices, +7 st, stereo", voices: 32, semis: 7, stereo: true),
        Case(name: "32 voices, +12 st, stereo (mip level 1)", voices: 32, semis: 12, stereo: true),
        Case(name: "32 voices, +24 st, stereo (mip level 2)", voices: 32, semis: 24, stereo: true),
        Case(name: "32 voices, +7 st, stereo, LOOPED", voices: 32, semis: 7, stereo: true, loop: true),
        Case(name: "32 voices, +19 st, stereo, LOOPED (wide kernel, no mips)", voices: 32, semis: 19, stereo: true, loop: true),
        Case(name: "32 voices, +7 st, stereo, 44.1 kHz engine", voices: 32, semis: 7, stereo: true, rate: 44100),
        Case(name: "32 voices, +7 st, stereo, 96 kHz engine", voices: 32, semis: 7, stereo: true, rate: 96000),
        Case(name: "32 voices, +7 st, stereo, LEGACY read", voices: 32, semis: 7, stereo: true, legacy: true),
    ]
    for c in cases {
        let n = Int(c.rate * 12)
        var s = slice(sineBuf(220, n, rate: c.rate), root: 60, rate: c.rate)
        if c.stereo { s.samplesR = sineBuf(330, n, rate: c.rate) }
        if c.loop { s.loopMode = 1; s.loopStart = 20000; s.loopEnd = n - 1000; s.crossfade = 2000 }
        let e = makeEngine([s], legacy: c.legacy, rate: c.rate)
        for v in 0..<c.voices { e.noteOn(track: 0, note: 60 + Int(c.semis.rounded()) + (c.voices > 1 ? v % 2 : 0), velocity: 1, level: 0.02, gateId: v + 1) }
        var buses = (0..<8).map { _ in [Float](repeating: 0, count: 256) }, sides = buses
        var times: [Double] = []
        for blk in 0..<1500 {
            for t in 0..<8 { for i in 0..<256 { buses[t][i] = 0; sides[t][i] = 0 } }
            let a = nowNs(); e.render(frames: 256, buses: &buses, sides: &sides); let b = nowNs()
            if blk > 50 { times.append(Double(b - a) / 1000) }
        }
        times.sort()
        let budget = 256 / c.rate * 1e6
        let mean = times.reduce(0, +) / Double(times.count), p99 = times[Int(Double(times.count) * 0.99)], worst = times.last!
        rep.line(String(format: "   %-58@  %7.1f / %7.1f / %7.1f µs   (%.1f %% / %.1f %% / %.1f %% of %.0f µs)", c.name as NSString, mean, p99, worst, mean / budget * 100, p99 / budget * 100, worst / budget * 100, budget))
    }
    rep.line()
    rep.line("G. MEMORY (prepared sample data held for playback; the source recording itself is separate)")
    for (name, secs, stereo, loop) in [("10 s mono, no loop", 10.0, false, false), ("10 s stereo, no loop", 10.0, true, false), ("10 s stereo, looped (no mips)", 10.0, true, true), ("60 s stereo, no loop", 60.0, true, false)] {
        let n = Int(secs * 48000)
        var s = slice(sineBuf(220, n)); if stereo { s.samplesR = sineBuf(330, n) }
        if loop { s.loopMode = 1; s.loopStart = 1000; s.loopEnd = n - 100 }
        let p = PreparedSample(s)
        let raw = Double(n * (stereo ? 2 : 1) * 4)
        rep.line(String(format: "   %-32@  raw %6.1f MB   prepared %6.1f MB  (×%.2f)  mip levels %d", name as NSString, raw / 1e6, Double(p.byteCount) / 1e6, Double(p.byteCount) / raw, p.levels.count))
    }
    rep.line()
}

// MARK: H — loops, envelope clicks

func runLoops(_ rep: Report) {
    rep.line("H. LOOP SEAM (a 437 Hz tone whose period does not divide the loop; largest sample-to-sample step over 2 s of sustain, relative to the tone's own largest step)")
    let src = sineBuf(437, 24000)
    let own = Double(2 * Double.pi * 437 / 48000 * 0.5)
    for (name, mode, xf) in [("plain loop", 1, 0), ("cross-fade 25 ms", 1, 1200), ("cross-fade 100 ms", 1, 4800), ("ping-pong", 2, 0)] {
        var s = slice(src); s.loopMode = mode; s.loopStart = 3000; s.loopEnd = 15000; s.crossfade = xf
        let e = makeEngine([s], legacy: false); e.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        let y = renderMid(e, 96000)
        var w = 0.0; for i in 5000..<95999 { w = max(w, Double(abs(y[i + 1] - y[i]))) }
        rep.line(String(format: "   %-22@  worst step %.3f  (%.2f × the tone's own %.3f)", name as NSString, w, w / own, own))
    }
    rep.line()
    rep.line("I. VOICE STEALING (32 voices held, one more arrives and takes the oldest; worst second difference of the summed output around the steal)")
    let e = makeEngine([slice(sineBuf(220, 96000))], legacy: false)
    for i in 0..<32 { e.noteOn(track: 0, note: 60, velocity: 1, level: 0.01, gateId: i + 1) }
    _ = renderMid(e, 2000)
    e.noteOn(track: 0, note: 60, velocity: 1, level: 0.01, gateId: 99)
    let y = renderMid(e, 600)
    var w = 0.0; for i in 1..<y.count - 1 { w = max(w, Double(abs(y[i + 1] - 2 * y[i] + y[i - 1]))) }
    let natural = 32 * 0.005 * pow(2 * Double.pi * 220 / 48000, 2)
    rep.line(String(format: "   worst |second difference| %.2e  (the steady tone's own curvature is %.2e; one voice cut dead would add a step of %.4f, i.e. ~%.0f× more)", w, natural, 0.005, 0.005 / natural))
    rep.line()
}

func runEngine(_ rep: Report) {
    rep.line("SAMPLER ENGINE MEASUREMENTS  (SamplerEngine from PolyharmoniconCore; legacy = the first sampler's linear read)")
    rep.line()
    runAlias(rep); runPitch(rep); runSRC(rep); runVelocity(rep); runMulti(rep); runLoops(rep); runBench(rep)
}
