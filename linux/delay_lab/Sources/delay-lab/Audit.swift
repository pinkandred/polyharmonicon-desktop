import Foundation
import PolyharmoniconCore

/// Measurements of the first delay engine (PHDelay: PING-PONG / SLAPBACK v1 / MULTI-TAP v1), as it was audited before the family.
func runAudit(_ r: Report) {
    let sr = 48000
    r.line("== AUDIT of the first delay engine (PHDelay), measured through the shipping class, 256-frame blocks")
    r.line("\n-- delay accuracy and sync (impulse; MIX 100 → wet only). TIME knob → seconds map: PING-PONG 50 ms + k·350 ms, SLAPBACK v1 40 + k·80 ms, MULTI-TAP v1 20 + k·680 ms")
    for (mode, knob) in [("pingpong", 50.0), ("slapback", 50.0), ("multitap", 50.0)] {
        var p = defaultParams(mode); p[.time] = knob; p[.fback] = 0; p[.mix] = 100
        let ir = impulseResponse(mode, p, seconds: 2, keepMix: true)
        let pk = findPeaks(ir.l, min: 0.02, gap: 200)
        let want = delayFreeTimeSeconds(mode: mode, knob0to100: knob)
        r.line(String(format: "  %@ TIME %.0f: expected %.1f ms, first peak %.2f ms (error %+.2f samples)", niceName(mode).padding(toLength: 12, withPad: " ", startingAt: 0) as NSString, knob, want * 1000, Double(pk.first?.0 ?? 0) / 48 - 0, (Double(pk.first?.0 ?? 0) - want * 48000)))
    }
    do {
        var rig = Rig(); rig.synced = true; rig.bpm = 120
        var p = defaultParams("pingpong"); p[.time] = knobFromSyncDiv(3); p[.fback] = 0; p[.mix] = 100
        let ir = impulseResponse("pingpong", p, seconds: 2, rig: rig, keepMix: true)
        let pk = findPeaks(ir.l, min: 0.02, gap: 200)
        r.line(String(format: "  synced 1/4 @ 120 bpm: expected 500.0 ms, measured %.2f ms", Double(pk.first?.0 ?? 0) / 48))
    }
    r.line("\n-- repeat level and brightness per generation (PING-PONG, WIDTH 0, 1 kHz + 6 kHz burst, TIME 200 ms)")
    for fb in [50.0, 100] {
        var p = defaultParams("pingpong"); p[.fback] = fb; p[.width] = 0; p[.time] = 100 * (0.2 - 0.05) / 0.35; p[.mix] = 100
        var x = burst(1000, ms: 30, total: sr * 8, at: 0, amp: 0.3); let hi = burst(6000, ms: 30, total: sr * 8, at: 0, amp: 0.15); for i in 0..<x.count { x[i] += hi[i] }
        let y = runDelay("pingpong", p, x, x, warm: warmSamples)
        var lv: [String] = []
        for g in 1...10 { let a = Int(0.2 * Double(sr) * Double(g)) - 400, b = a + 2800; if b < y.l.count { lv.append(String(format: "%.1f", db(rms(y.l, a, b) / 0.2))) } }
        r.line("  FBACK \(Int(fb)): generation rms dB re 0.2: " + lv.joined(separator: " ") + String(format: "   (centroid g1 %.0f Hz, g5 %.0f Hz; level at 7–8 s %.1f dB)", spectralCentroid(y.l, from: Int(0.2 * 48000) - 400, to: Int(0.2 * 48000) + 7792), spectralCentroid(y.l, from: Int(1.0 * 48000) - 400, to: Int(1.0 * 48000) + 7792), db(rms(y.l, sr * 7, sr * 8))))
    }
    r.line("\n-- wet/dry law: MIX 50 on a 1 kHz sine, dry-only level and wet-only level re input (linear crossfade: both −6 dB)")
    do {
        var p = defaultParams("slapback"); p[.fback] = 0; p[.time] = 50; p[.mix] = 50
        let x = sine(1000, sr * 3, amp: 0.2)
        let y = runDelay("slapback", p, x, x, warm: warmSamples)
        r.line(String(format: "  SLAPBACK v1 MIX 50 %% on a steady tone: output rms %.2f dB re input (a coherent sum of dry×0.5 and a delayed copy×0.5 depends on the delay; the law itself is dry·(1−m) + wet·m)", db(rms(y.l, sr, sr * 3) / rms(x, sr, sr * 3))))
    }
    r.line("\n-- TIME change: glide (90 ms time constant): pitch of a delayed 1 kHz tone after TIME 30 → 60 at 1 s")
    do {
        var p = defaultParams("pingpong"); p[.fback] = 0; p[.width] = 0; p[.time] = 30; p[.mix] = 100
        let x = sine(1000, sr * 4, amp: 0.2)
        let y = runDelay("pingpong", p, x, x, warm: warmSamples, ctl: { b in b * 256 > sr ? { var q = p; q[.time] = 60; return q }() : nil })
        var line = "  pitch (cents) every 50 ms from 1.0 s:"
        for s in stride(from: 1.0, to: 1.6, by: 0.05) { let a = Int(s * Double(sr)); line += String(format: " %.0f", 1200 * log2(measureF0(y.l, from: a, to: a + 2400) / 1000)) }
        r.line(line)
    }
    r.line("\n-- linear interpolation: HF loss at a fractional delay (TIME glides continuously: the read position is almost never an integer). Wet level of a 10 kHz tone at integer vs half-sample delay")
    do {
        var worst = 0.0
        for frac in [0.0, 0.25, 0.5] {
            var p = defaultParams("pingpong"); p[.fback] = 0; p[.width] = 0; p[.mix] = 100
            p[.time] = 100 * ((12000.0 + frac) / 48000 - 0.05) / 0.35
            let x = sine(10000, sr * 3, amp: 0.2)
            let y = runDelay("pingpong", p, x, x, warm: warmSamples)
            let a = amplitude(y.l, 10000, from: sr * 2, to: sr * 3) / 0.2
            if frac == 0 { worst = db(a) }
            r.line(String(format: "  fractional part %.2f: wet level %.2f dB (relative to the integer-delay case %+.2f dB; includes the loop's own 5.5 kHz lowpass for feedback only, not for the first echo)", frac, db(a), db(a) - worst))
        }
    }
    r.line("\n-- feedback ceiling: PING-PONG FBACK 100 → loop gain = min(0.95,1)·0.92 = 0.874 per pass: the old delay can never self-oscillate or sustain; 1 kHz level per pass −1.2 dB before the loop filters")
}
