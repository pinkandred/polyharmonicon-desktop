import Foundation
import PolyharmoniconCore

// Sections 5, 10: position modulation. Everything here drives the real WaveVoice.render (the code the instrument runs).

/// A probe table whose scan position can be read back from the output: frame 0 = sine (H1), frame 1 = H3 only.
/// Output = (1−s)·sin φ + s·sin 3φ, so s(t) = 1 − (amplitude of H1 at time t).
func probeBank() -> WaveBank {
    var o = WaveBankOptions(); o.flatLoudness = false; o.alignPhase = false
    return WaveBank(Wavetable(id: -9, name: "probe", frames: [additive([1]), additive([0, 0, 1])], isCurated: true, dateDrawn: nil), options: o)
}

func makeState(bank: WaveBank, freq: Double, scan: Double = 0.5, unison: Double = 0, character: Double = 0, motion: Double = 0,
               motionHz: Double = 0.35, ratio: Double = 0, scanEnv: Double = 0, velScan: Double = 0, vel: Double = 1) -> SubState {
    var s = SubState()
    var p = SubOscParams()
    p.oscType = 1; p.voiceModel = 2; p.wb = bank; p.scan = scan; p.unison = unison
    p.wtMotion = motion; p.wtMotionHz = motionHz; p.wvMotionRatio = ratio
    p.wvScanEnv = scanEnv; p.wvVelScan = velScan; p.wvCharacter = character
    p.decay = 0.5; p.fenvDecay = -1
    s.p = p
    s.freq = freq
    s.noteVel = vel
    WaveVoice.noteOn(&s, side1: 0.31, side2: 0.67)
    return s
}

/// Render `seconds` of the raw oscillator in 256-sample blocks; `update` is called before each block with (time, &state).
func renderVoiceOsc(_ s0: SubState, seconds: Double, rate: Double = fs, update: ((Double, inout SubState) -> Void)? = nil) -> (mid: [Float], side: [Float]) {
    var s = s0
    let n = Int(seconds * rate)
    var mid = [Float](repeating: 0, count: n), side = mid
    var o = [Float](repeating: 0, count: 256), sd = o
    var i = 0
    while i < n {
        let m = min(256, n - i)
        update?(Double(i) / rate, &s)
        _ = WaveVoice.render(&s, frames: m, sr: rate, elapsed: Double(i) / rate, out: &o, side: &sd)
        for k in 0..<m { mid[i + k] = o[k]; side[i + k] = sd[k] }
        i += m
    }
    return (mid, side)
}

func runMod(_ rep: Report) {
    let probe = probeBank()
    let f0 = 1000.0
    rep.line("POSITION MODULATION — live scan through WaveVoice.render (probe table: scan read back from the H1 amplitude, 1 ms resolution)")
    rep.line("")
    rep.line("1. SMOOTHING. An LFO on SCAN reaches the voice as a 60 Hz stream of values (AppState pushes it like the filter). scan = 0.5 + 0.4·sin(2π·fm·t).")
    rep.line("   gain = recovered modulation depth re ideal (dB); lag = delay of the recovered modulation (ms); stair = largest 1 ms step of the recovered scan re its")
    rep.line("   own smooth trend (0 = smooth, 1 = a stair of the full 60 Hz step)")
    var rows: [[Double]] = []
    for tau in [0.0, 0.004, 0.008, 0.012, 0.02, 0.04] {
        WaveVoice.scanTau = tau
        var line = String(format: "   τ = %4.0f ms:", tau * 1000)
        for fm in [0.5, 2.0, 8.0, 20.0] {
            var st = makeState(bank: probe, freq: f0)
            let push = 1.0 / 60
            var nextPush = 0.0
            let x = renderVoiceOsc(st, seconds: 2.0) { t, s in
                if t >= nextPush { s.wvLive.scan = 0.5 + 0.4 * sin(2 * .pi * fm * nextPush); nextPush += push }
            }.mid
            _ = st; st = makeState(bank: probe, freq: f0)
            // synchronous detection of H1 and H3 over one period (1 ms) windows, hop 1 sample → scan(t)
            let per = Int(fs / f0)
            var rec: [Double] = []
            let start = Int(0.5 * fs), end = Int(1.9 * fs)
            var i = start
            while i < end {
                var a1 = 0.0, a3 = 0.0
                for k in 0..<per { let ph = 2 * Double.pi * f0 * Double(i + k) / fs; a1 += Double(x[i + k]) * sin(ph); a3 += Double(x[i + k]) * sin(3 * ph) }
                a1 *= 2 / Double(per); a3 *= 2 / Double(per)
                rec.append(a3 / max(a1 + a3, 1e-9)); i += 48          // 1 ms hop
            }
            // fit sin/cos at fm to the recovered trace
            var sc = 0.0, ss = 0.0, cc = 0.0, n = 0.0
            var mean = 0.0
            for r in rec { mean += r }; mean /= Double(rec.count)
            for (j, r) in rec.enumerated() {
                let t = Double(start + j * 48 + per / 2) / fs
                ss += (r - mean) * sin(2 * .pi * fm * t); cc += (r - mean) * cos(2 * .pi * fm * t); n += 1
                _ = sc
            }
            let amp = 2 * hypot(ss, cc) / n
            let phase = atan2(cc, ss)                      // recovered = amp·sin(2π fm t + phase)
            let lag = -phase / (2 * .pi * fm) * 1000
            // stair: largest deviation of the 1-ms difference from a smooth (3-point average) trend
            var stair = 0.0
            for j in 3..<(rec.count - 3) {
                let d = rec[j + 1] - rec[j]
                let trend = (rec[j + 3] - rec[j - 3]) / 6
                stair = max(stair, abs(d - trend))
            }
            let stepSize = 0.4 * 2 * .pi * fm / 60
            line += String(format: "  fm %4.1f: %+5.1f dB %5.1f ms stair %4.2f", fm, db(amp / 0.4), lag, stair / max(stepSize, 1e-9))
            rows.append([tau * 1000, fm, db(amp / 0.4), lag, stair / max(stepSize, 1e-9)])
        }
        rep.line(line)
    }
    rep.csv("mod_smoothing.csv", ["tau_ms", "fm", "gain_db", "lag_ms", "stair"], rows)
    WaveVoice.scanTau = 0.012

    // ---- cycle-synchronous stepping vs mid-cycle switching ----
    rep.line("")
    rep.line("2. STEPPED SCAN (CHARACTER). probe table (sine → third harmonic; both frames are 0 at the start of a cycle), 110 Hz. Largest sample step re the steepest step of either frame alone (1 = no click).")
    var o = WaveBankOptions()
    let pwm = probe
    func clickMetric(_ x: [Float], _ a: Int, _ b: Int) -> Double {
        var m: Float = 0
        for i in (a + 1)..<b { m = max(m, abs(x[i] - x[i - 1])) }
        return Double(m) / (3 * 2 * Double.pi / (fs / 110))
    }
    let unit = 3 * 2 * Double.pi / (fs / 110)
    func maxStep(_ x: [Float], _ t0: Double, _ t1: Double) -> Double {
        var m: Float = 0
        for i in (Int(t0 * fs) + 1)..<Int(t1 * fs) { m = max(m, abs(x[i] - x[i - 1])) }
        return Double(m) / unit
    }
    // a hard jump of the position (frame 0 → frame 1) at an arbitrary moment inside a cycle
    let tJump = 0.3 + 0.0033
    for ch in [0.0, 0.3, 0.6, 1.0] {
        let st = makeState(bank: pwm, freq: 110, scan: 0.1, character: ch)
        let x = renderVoiceOsc(st, seconds: 0.6) { t, s in s.wvLive.scan = t >= 0.3 ? 0.9 : 0.1 }.mid
        rep.line(String(format: "   CHARACTER %3.0f %%: hard jump 0.1 → 0.9 through the voice: largest step %.2f (1 = the steepest step of either frame)", ch * 100, maxStep(x, 0.25, 0.4)))
    }
    var ph = 0.0
    var mid = [Float](repeating: 0, count: Int(0.6 * fs))
    for i in 0..<mid.count { let t = Double(i) / fs; mid[i] = probe.sample(phase: ph, scan: t >= tJump ? 0.9 : 0.1, freq: 110, sharp: 0.02); ph += 110 / fs; ph -= floor(ph) }
    rep.line(String(format: "   naive stepped scan (switch mid-cycle, no smoothing): largest step %.2f", maxStep(mid, 0.25, 0.4)))

    // ---- audio-rate MOTION ----
    rep.line("")
    rep.line("3. AUDIO-RATE MOTION. Bright Saw table, note 220 Hz, scan centre 0.5, MOTION depth +50 %: inharmonic energy (alias / non-harmonic products) and brightness")
    let saw = WaveBank(libTable(2), options: WaveBankOptions())
    var base = makeState(bank: saw, freq: 220, scan: 0.3, motion: 0)
    var x = renderVoiceOsc(base, seconds: 0.6).mid
    var ih = inharmonicity(x, f0: 220, from: 4000, to: 4000 + 16384)
    rep.line(String(format: "   no motion:                inharm %6.1f dB   centroid %6.0f Hz   peak %.2f", ih.totalDB, centroid(x, from: 4000, to: 4000 + 16384), peak(x)))
    for (label, hz, ratio) in [("free 0.35 Hz", 0.35, 0.0), ("free 8 Hz", 8.0, 0.0), ("free 40 Hz", 40.0, 0.0), ("free 150 Hz", 150.0, 0.0),
                               ("tracked ×0.5", 0.0, 0.5), ("tracked ×1", 0.0, 1.0), ("tracked ×1.5", 0.0, 1.5), ("tracked ×2", 0.0, 2.0), ("tracked ×3", 0.0, 3.0),
                               ("tracked ×6", 0.0, 6.0), ("tracked ×8", 0.0, 8.0)] {
        base = makeState(bank: saw, freq: 220, scan: 0.3, motion: 0.5, motionHz: hz, ratio: ratio)
        x = renderVoiceOsc(base, seconds: 0.6).mid
        ih = inharmonicity(x, f0: 220, from: 4000, to: 4000 + 16384)
        rep.line(String(format: "   %-24@ inharm %6.1f dB   centroid %6.0f Hz   peak %.2f", label as NSString, ih.totalDB, centroid(x, from: 4000, to: 4000 + 16384), peak(x)))
    }
    rep.line("   high note, 1760 Hz, tracked ×8 (sidebands reach 14 kHz + the bank's 20 kHz edge):")
    base = makeState(bank: saw, freq: 1760, scan: 0.3, motion: 0.5, ratio: 8)
    x = renderVoiceOsc(base, seconds: 0.6).mid
    ih = inharmonicity(x, f0: 1760, from: 4000, to: 4000 + 16384)
    rep.line(String(format: "   tracked ×8 @1760:         inharm %6.1f dB   centroid %6.0f Hz   peak %.2f", ih.totalDB, centroid(x, from: 4000, to: 4000 + 16384), peak(x)))
    base = makeState(bank: saw, freq: 1760, scan: 0.3, motion: 0.5, motionHz: 3000)
    x = renderVoiceOsc(base, seconds: 0.6).mid
    ih = inharmonicity(x, f0: 1760, from: 4000, to: 4000 + 16384)
    rep.line(String(format: "   free 3000 Hz @1760:       inharm %6.1f dB   centroid %6.0f Hz   peak %.2f", ih.totalDB, centroid(x, from: 4000, to: 4000 + 16384), peak(x)))
}
