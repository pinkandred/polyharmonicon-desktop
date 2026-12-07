import Foundation
import PolyharmoniconCore

func runMultiTap(_ r: Report) {
    let sr = 48000
    r.line("== MULTI-TAP: timing of every pattern (impulse, synced 1/8 @ 120 bpm = 250 ms/step, TAPS 16, SHAPE flat, WIDTH 60, FBACK 0)")
    var rig = Rig(); rig.synced = true; rig.bpm = 120
    for pat in 0..<DLMap.patternNames.count {
        var p = defaultParams("multitap2"); p[.fback] = 0; p[.shape] = 50; p[.taps] = 100; p[.swing] = 0
        p[.pattern] = Double(pat) / Double(DLMap.patternNames.count - 1) * 100 + 0.01
        p[.time] = knobFromSyncDiv(5)                       // 1/8
        let ev = DLPatterns.events(pat)
        let ir = impulseResponse("multitap2", p, seconds: 12, rig: rig)
        var mono = [Float](repeating: 0, count: ir.l.count)
        for i in 0..<mono.count { mono[i] = abs(ir.l[i]) + abs(ir.r[i]) }
        let pk = findPeaks(mono, min: 0.01, gap: 200)
        let count = min(pk.count, min(DLPatterns.maxTaps(pat), ev.t.count))
        var maxErr = 0.0
        var line = ""
        for i in 0..<count {
            let want = ev.t[i] * 0.25 * 48000
            maxErr = max(maxErr, abs(Double(pk[i].0) - want))
            if i < 6 { line += String(format: " %.0f", Double(pk[i].0) / 48) }
        }
        // stereo: left-heaviness of each tap
        var side = ""
        for i in 0..<min(count, 6) { let a = abs(ir.l[pk[i].0]), b = abs(ir.r[pk[i].0]); side += a > b * 1.5 ? "L" : (b > a * 1.5 ? "R" : "C") }
        r.line(String(format: "  %-9@ taps found %2d  max timing error %.2f samples  first events (ms):%@  sides %@", DLMap.patternNames[pat] as NSString, count, maxErr, line as NSString, side as NSString))
    }
    r.line("\n== MULTI-TAP: shape contours (EVEN, 8 taps): tap levels (dB re first tap)")
    for s in [0.0, 25, 50, 75, 100] {
        var p = defaultParams("multitap2"); p[.fback] = 0; p[.shape] = s; p[.taps] = 6.0 / 14 * 100; p[.time] = 75
        let ir = impulseResponse("multitap2", p, seconds: 8)
        var mono = [Float](repeating: 0, count: ir.l.count)
        for i in 0..<mono.count { mono[i] = (ir.l[i] * ir.l[i] + ir.r[i] * ir.r[i]).squareRoot() }
        let pk = findPeaks(mono, min: 0.005, gap: 200)
        r.line(String(format: "  SHAPE %3.0f (%@): ", s, DLMap.shapeName(s) as NSString) + pk.map { String(format: "%.1f", 20 * log10(Double($0.1) / Double(pk[0].1))) }.joined(separator: " "))
    }
    r.line("\n== MULTI-TAP: whole-pattern feedback (EVEN, 3 taps, FBACK 50 %): peaks (ms) and levels over 4 passes")
    do {
        var p = defaultParams("multitap2"); p[.fback] = 50; p[.shape] = 50; p[.taps] = 1.0 / 14 * 100; p[.time] = 75; p[.width] = 0   // TAPS knob 7 → 3 taps
        p[.taps] = 100.0 / 14.0 * 1.0
        let ir = impulseResponse("multitap2", p, seconds: 5)
        let pk = findPeaks(ir.l, min: 0.003, gap: 200)
        r.line("  " + pk.prefix(14).map { String(format: "%.0fms/%.1fdB", Double($0.0) / 48, 20 * log10(Double($0.1))) }.joined(separator: " "))
    }
    r.line("\n== MULTI-TAP: tempo change while echoes are in flight (EVEN, 3 taps, synced 1/8): bpm 120 → 90 at 100 ms; old echoes keep their time, new adopt")
    do {
        var p = defaultParams("multitap2"); p[.fback] = 0; p[.shape] = 50; p[.taps] = 100.0 / 14.0 * 1.0; p[.time] = knobFromSyncDiv(5); p[.width] = 0
        var x = silence(sr * 4); x[0] = 0.5; x[sr] = 0.5                      // two clicks: before and after the tempo change
        var rg = Rig(); rg.synced = true; rg.bpm = 120
        let n = x.count
        var out = [Float](repeating: 0, count: n), tmpR = out
        // render in two halves with a bpm switch at 0.1 s: use block-wise rig by running manually
        let fam = PHDelayFamily(sampleRate: 48000); fam.prepare(mode: "multitap2")
        var l = x, rr = x
        func P(_ k: FXParam) -> Double { p[k] ?? 50 }
        var pos = 0
        while pos < n { let f = min(256, n - pos); let bpm = pos < 4800 ? 120 : 90
            l.withUnsafeMutableBufferPointer { a in rr.withUnsafeMutableBufferPointer { b in
                var m = DLMusic(); m.sampleTime = Int64(pos)
                fam.process(mode: "multitap2", P: P, synced: true, bpm: bpm, music: m, outL: a.baseAddress! + pos, outR: b.baseAddress! + pos, frames: f) } }
            pos += f }
        out = l; tmpR = rr
        var wet = [Float](repeating: 0, count: n); for i in 0..<n { wet[i] = out[i] - ((i == 0 || i == sr) ? 0.5 * 0.5 : 0) }   // crude dry removal (mix 100 dry = 0 anyway)
        _ = tmpR
        let pk = findPeaks(out, min: 0.02, gap: 200).filter { $0.0 > 20 && abs($0.0 - sr) > 20 }
        r.line("  peaks (ms): " + pk.map { String(format: "%.1f", Double($0.0) / 48) }.joined(separator: " ") + "   (120 bpm taps at 250/500/750 ms; the second click at 1000 ms should echo at 1000+333/667/1000 ms for 90 bpm)")
    }
}
