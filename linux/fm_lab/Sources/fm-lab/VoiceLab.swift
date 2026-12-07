import Foundation
import PolyharmoniconCore

// FULL VOICE: silence, DC, NaN/Inf, extreme parameters, voice stealing, sample rates, CPU.

struct SplitMix { var s: UInt64
    mutating func next() -> Double { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; z ^= z >> 31; return Double(z >> 11) / Double(1 << 53) } }

func randomCfg(_ g: inout SplitMix, model: Int, extreme: Bool) -> FMRuntimeConfig {
    var c = FMRuntimeConfig(); c.active = true; c.voiceModel = model
    let ratios = FMRatioTable.values
    c.algo = Int(g.next() * 8) % 8
    c.ratioA = ratios[Int(g.next() * Double(ratios.count)) % ratios.count]
    c.ratioB1 = ratios[Int(g.next() * Double(ratios.count)) % ratios.count]
    c.ratioB2 = ratios[Int(g.next() * Double(ratios.count)) % ratios.count]
    c.levA = g.next() * (extreme ? 1.0 : 0.6); c.levB = g.next() * (extreme ? 1.0 : 0.6)
    c.feedback = g.next() * 0.92; c.growl = extreme ? g.next() : 0
    c.harm = g.next() * 2 - 1; c.detune = g.next() * 2 - 1; c.mix = g.next(); c.haunt = extreme ? g.next() : 0
    c.aAtk = 0.001 + g.next() * 0.3; c.aDec = 0.02 + g.next(); c.aEnd = g.next()
    c.bAtk = 0.001 + g.next() * 0.3; c.bDec = 0.02 + g.next(); c.bEnd = g.next()
    c.attack = 0.0005 + g.next() * 0.2; c.decay = 0.03 + g.next() * 1.5; c.sustain = g.next(); c.release = 0.04 + g.next()
    c.carrierLevel = Float(0.3 + g.next() * 0.7)
    c.cutoff = extreme ? g.next() : 1; c.resonance = extreme ? g.next() : 0; c.filterEnv = extreme ? g.next() : 0
    c.width = g.next(); c.keyTrack = g.next(); c.offsetHz = (g.next() * 2 - 1) * 8
    c.strike = g.next(); c.touch = g.next(); c.modRelease = 0.02 + g.next()
    if extreme { for i in 0..<16 { c.matrix[i] = Float(g.next()) } }
    return c
}

func runVoiceChecks(_ rep: Report, model: Int) {
    rep.line("FULL VOICE (model \(model))")
    // silence: nothing playing → exact zeros
    var c = steadyCfg(algo: 1, ratioA: 2, levA: 0.4, model: model)
    let quiet = renderFM(c, notes: [], seconds: 1).mid
    rep.line("  silence with no notes: max |x| = \(peak(quiet))")
    // release to silence
    let rel = renderFM(c, notes: [Note(hz: 220, vel: 1, at: 0, dur: 0.5)], seconds: 3).mid
    let tail = Array(rel[Int(2.5 * fs)...])
    rep.line(String(format: "  after release (2.5 s on): max |x| = %.3g, DC of last 0.5 s = %.3g", peak(tail), tail.reduce(0, { $0 + Double($1) }) / Double(tail.count)))
    // random parameter sweeps
    var g = SplitMix(s: 0xFADE)
    var nanCount = 0, maxPeak = 0.0, maxDC = 0.0, runs = 0
    for extreme in [false, true] {
        for _ in 0..<(extreme ? 160 : 80) {
            let cfg = randomCfg(&g, model: model, extreme: extreme)
            var notes: [Note] = []
            for k in 0..<6 { notes.append(Note(hz: noteHz(24 + g.next() * 84), vel: g.next(), at: Double(k) * 0.08, dur: 0.15 + g.next() * 0.4)) }
            let r = renderFM(cfg, notes: notes, seconds: 1.4)
            for x in r.mid + r.side where !x.isFinite { nanCount += 1 }
            maxPeak = max(maxPeak, peak(r.mid))
            maxDC = max(maxDC, abs(r.mid.reduce(0.0) { $0 + Double($1) } / Double(r.mid.count)))
            runs += 1
        }
    }
    rep.line(String(format: "  %d random patches (%d extreme: all knobs, matrix, growl, filter res, haunt), 6 notes C1–C8: non-finite samples = %d, max peak %.2f, max |DC| %.4f", runs, 160, nanCount, maxPeak, maxDC))
    // parameter transitions: slam every knob each block
    var g2 = SplitMix(s: 7)
    let bank = M2DXVoiceBank(); bank.announceModel(model)
    var bad = 0, worstStep = 0.0
    var bus = [Float](repeating: 0, count: 256), sd = bus
    for i in 0..<8 { bank.noteOn(freq: noteHz(40 + Double(i) * 7), level: 0.8, track: 0, gateId: 10 + i) }
    var last: Float = 0
    for _ in 0..<600 {
        let cfg = randomCfg(&g2, model: model, extreme: false)
        for k in 0..<256 { bus[k] = 0; sd[k] = 0 }
        bank.renderTrack(cfg: cfg, frames: 256, sampleRate: fs, bus: &bus, side: &sd)
        for k in 0..<256 { if !bus[k].isFinite { bad += 1 }; worstStep = max(worstStep, Double(abs(bus[k] - last))); last = bus[k] }
    }
    rep.line(String(format: "  parameter slam (all knobs re-randomised every 5.3 ms, 8 held notes, 3.2 s): non-finite %d, largest sample-to-sample step %.3f", bad, worstStep))
    // voice stealing: 40 notes in 1 s, long holds
    c = Ref.ep(model); c.sustain = 0.6
    var notes: [Note] = []
    for k in 0..<40 { notes.append(Note(hz: noteHz(36 + Double(k % 24) * 2), vel: 0.8, at: Double(k) * 0.025, dur: 3)) }
    let st = renderFM(c, notes: notes, seconds: 2).mid
    var step = 0.0; for i in 1..<st.count { step = max(step, Double(abs(st[i] - st[i - 1]))) }
    rep.line(String(format: "  voice stealing (40 held notes in 1 s into 16 voices): peak %.2f, largest sample step %.3f, non-finite %d", peak(st), step, st.filter { !$0.isFinite }.count))
    // sample rates: same note, tuning and level
    var line = "  sample rates:"
    for sr in [44100.0, 48000, 88200, 96000, 192000] {
        let r = renderFM(steadyCfg(algo: 4, model: model), notes: [Note(hz: 440, vel: 1, at: 0, dur: -1)], seconds: 1.5, rate: sr).mid
        let f = measureF0(r, from: Int(0.5 * sr), to: Int(1.4 * sr), rate: sr)
        line += String(format: " %.0f Hz: %+.4f ¢, peak %.3f;", sr, 1200 * log2(f / 440), peak(r))
    }
    rep.line(line)
}

/// CPU through the bank (one FM track). 256-frame blocks, 48 kHz (budget 5.333 ms).
func benchBank(_ cfg: FMRuntimeConfig, voices: Int, seconds: Double = 6, retrigger: Bool = false) -> (avgUs: Double, worstMs: Double, nsPerVoiceSample: Double) {
    let bank = M2DXVoiceBank(); bank.announceModel(cfg.voiceModel)
    var bus = [Float](repeating: 0, count: 256), sd = bus
    for v in 0..<voices { bank.noteOn(freq: noteHz(36 + Double(v) * 4), level: 0.8, track: 0, gateId: 500 + v) }
    let blocks = Int(seconds * fs / 256)
    var total = 0.0, worst = 0.0, n = 0
    for b in 0..<blocks {
        for k in 0..<256 { bus[k] = 0; sd[k] = 0 }
        if retrigger && b % 40 == 0 { for v in 0..<voices { bank.noteOn(freq: noteHz(36 + Double((v + b / 40) % 12) * 4), level: 0.9, track: 0, gateId: 500 + v) } }
        let t0 = DispatchTime.now().uptimeNanoseconds
        bank.renderTrack(cfg: cfg, frames: 256, sampleRate: fs, bus: &bus, side: &sd)
        let dt = Double(DispatchTime.now().uptimeNanoseconds - t0)
        if b > 30 { total += dt; worst = max(worst, dt); n += 1 }
    }
    let avg = total / Double(max(1, n))
    return (avg / 1000, worst / 1e6, avg / 256 / Double(max(1, voices)))
}

func runBench(_ rep: Report, model: Int) {
    rep.line("CPU (model \(model)) — M2DXVoiceBank.renderTrack, 256-frame blocks at 48 kHz (budget 5.333 ms), one core; held voices")
    func sustainCfg(_ c: FMRuntimeConfig) -> FMRuntimeConfig { var x = c; x.sustain = 1; x.attack = 0.01; x.aEnd = 0.6; x.bEnd = 0.6; x.aDec = 10; x.bDec = 10; x.decay = 20; return x }
    var heavy = steadyCfg(algo: 0, ratioA: 2, ratioB1: 3, ratioB2: 1.5, levA: 0.6, levB: 0.6, feedback: 0.92, model: model)
    heavy.cutoff = 0.7; heavy.resonance = 0.5; heavy.filterEnv = 0.3; heavy.haunt = 0.5; heavy.growl = 0.6; heavy.width = 0.5
    heavy.strike = 0.6; heavy.touch = 0.6
    for i in 0..<16 { heavy.matrix[i] = 0.3 }
    for (label, cfg) in [("sine (ORGAN, no mod)", steadyCfg(algo: 4, model: model)), ("EP (PAIRS)", sustainCfg(Ref.ep(model))),
                         ("CHAIN + feedback, matrix, filter, haunt, growl", sustainCfg(heavy))] {
        for n in [1, 8, 16] {
            let r = benchBank(cfg, voices: n)
            rep.line(String(format: "  %-48@ %2d voices: avg %7.1f µs/block (%4.1f %% of budget), worst %.3f ms, %5.0f ns per voice-sample",
                            label as NSString, n, r.avgUs, r.avgUs / 5333.3 * 100, r.worstMs, r.nsPerVoiceSample))
        }
    }
    let r = benchBank(sustainCfg(heavy), voices: 16, retrigger: true)
    rep.line(String(format: "  heavy, 16 voices re-triggered every 0.2 s (steal storm): avg %.1f µs/block, worst %.3f ms", r.avgUs, r.worstMs))
}

/// CLASSIC bit-identity: FNV hash of the raw bits of two fixed renders (same script as the reference copy of the pre-PRISM
/// M2DXCore.swift with the PRISM additions stripped). Must equal the reference: 910063aaa797a904 2d55afcdb6f082f6.
func classicHash() -> String {
    func hash(_ cfg: FMRuntimeConfig) -> UInt64 {
        let b = M2DXVoiceBank(); var h: UInt64 = 1469598103934665603
        var bus = [Float](repeating: 0, count: 256), sd = bus
        for blk in 0..<300 {
            if blk == 0 { b.noteOn(freq: 220, level: 0.8, track: 0, gateId: 1); b.noteOn(freq: 330.5, level: 0.5, track: 0, gateId: 2) }
            if blk == 60 { b.noteOff(gateId: 1); b.noteOn(freq: 880, level: 1, track: 0, gateId: 3) }
            if blk == 120 { b.noteOff(gateId: 2) }
            for k in 0..<256 { bus[k] = 0; sd[k] = 0 }
            b.renderTrack(cfg: cfg, frames: 256, sampleRate: 48000, bus: &bus, side: &sd)
            for k in 0..<256 { h = (h ^ UInt64(bus[k].bitPattern)) &* 1099511628211; h = (h ^ UInt64(sd[k].bitPattern)) &* 1099511628211 }
        }
        return h
    }
    var c1 = FMRuntimeConfig(); c1.active = true; c1.algo = 0; c1.levA = 0.5; c1.levB = 0.4; c1.feedback = 0.3; c1.ratioA = 2; c1.ratioB1 = 3
    var c2 = FMRuntimeConfig(); c2.active = true; c2.algo = 6; c2.levA = 0.7; c2.levB = 0.6; c2.growl = 0.5; c2.haunt = 0.4; c2.cutoff = 0.6; c2.resonance = 0.4; c2.width = 0.5; c2.keyTrack = 0.5; c2.harm = 0.4
    for i in 0..<16 { c2.matrix[i] = 0.2 }
    return String(hash(c1), radix: 16) + " " + String(hash(c2), radix: 16)
}
