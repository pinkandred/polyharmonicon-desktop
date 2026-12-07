import Foundation
import PolyharmoniconCore

func gridMusic(bpm: Int = 120, sr: Double = 48000) -> (Int64) -> DLMusic {
    { t in var m = DLMusic(); m.running = true; m.gridAnchor = 0; m.samplesPer16th = sr * 60 / Double(bpm) / 4; m.sampleTime = t; return m }
}

func runReverse(_ r: Report) {
    let sr = 48000
    var rig = Rig(); rig.synced = true; rig.bpm = 120; rig.music = gridMusic()
    let s16 = 6000
    r.line("== REVERSE: grid alignment (synced W = 1/4 = 500 ms @ 120 bpm, anchor on a 16th, BLEND 40, FBACK 0, MIX 100)")
    r.line("   clicks on the 16th grid; each lands (reversed) at 2E − 1 − s. error = distance of the landing from the 16th grid (samples)")
    var p = defaultParams("reverse2"); p[.fback] = 0; p[.width] = 0; p[.time] = knobFromSyncDiv(3); p[.tone] = 50; p[.blend] = 40
    let positions = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]             // 16th index within 4 beats (2 windows)
    var maxErr = 0.0, minLat = Int.max, maxLat = 0
    var rows: [String] = []
    for k in positions {
        var x = silence(sr * 4); x[2 * 24000 + k * s16 + 2] = 0.8                       // start in window #4 so everything has settled
        let y = runDelay("reverse2", p, x, x, rig: rig, warm: warmSamples)
        let at = 2 * 24000 + k * s16 + 2
        let pk = findPeaks(y.l, min: 0.05, gap: 600).filter { $0.0 > at }
        if let q = pk.first {
            let lat = q.0 - at
            let phase = (q.0 % s16)
            let err = min(phase, s16 - phase)
            maxErr = max(maxErr, Double(err)); minLat = min(minLat, lat); maxLat = max(maxLat, lat)
            rows.append(String(format: "   16th %2d at %6.1f ms → heard at %6.1f ms (latency %6.1f ms), off-grid %d samples", k, Double(at) / 48, Double(q.0) / 48, Double(lat) / 48, err))
        } else { rows.append("   16th \(k): no arrival found") }
    }
    for l in rows { r.line(l) }
    r.line(String(format: "   max off-grid %.0f samples (the click is placed 2 samples after the grid line on purpose, so a perfect landing reads 2·(−1)+… = ±4)", maxErr))
    r.line(String(format: "   latency of a reversed image: min %.1f ms, max %.1f ms (window W = 500 ms; theory: 0 < latency ≤ 2W = 1000 ms)", Double(minLat) / 48, Double(maxLat) / 48))

    r.line("\n== REVERSE: seams. 440 Hz sine, W 400 ms free-running: largest sample step and RMS ripple (10 ms windows) of the wet signal")
    for bl in [0.0, 25, 40, 70, 100] {
        var q = defaultParams("reverse2"); q[.fback] = 0; q[.width] = 0; q[.blend] = bl; q[.time] = 100 * log(0.4 / 0.08) / log(2.0 / 0.08)
        let x = sine(440, sr * 4, amp: 0.3)
        let y = runDelay("reverse2", q, x, x, warm: warmSamples)
        var maxStep: Float = 0
        for i in (sr)..<(sr * 4) { maxStep = max(maxStep, abs(y.l[i] - y.l[i - 1])) }
        var rms10: [Double] = []
        for a in stride(from: sr, to: sr * 4 - 480, by: 480) { rms10.append(rms(y.l, a, a + 480)) }
        let mean = rms10.reduce(0, +) / Double(rms10.count)
        let dev = (rms10.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(rms10.count)).squareRoot()
        let mn = rms10.min() ?? 0
        r.line(String(format: "  BLEND %3.0f: max sample step %.3f (a 0.3-amp 440 Hz sine steps %.3f), rms 10 ms: mean %.3f, min %.3f (%.1f dB below mean), ripple %.1f%%", bl, maxStep, 0.3 * 2 * Double.pi * 440 / 48000, mean, mn, 20 * log10(mn / mean), 100 * dev / mean))
    }
    r.line("\n== REVERSE: level — pink-ish noise 0.1 rms through, MIX 100: wet rms re input")
    for bl in [0.0, 40, 100] {
        var q = defaultParams("reverse2"); q[.fback] = 0; q[.blend] = bl
        let x = whiteNoise(sr * 6, seed: 9, amp: 0.1)
        let y = runDelay("reverse2", q, x, x, warm: warmSamples)
        r.line(String(format: "  BLEND %3.0f: %.2f dB", bl, db(rms(y.l, sr * 2, sr * 6) / rms(x, sr * 2, sr * 6))))
    }
    r.line("\n== REVERSE: feedback — click at 0 (W 500 ms synced, FBACK 60): arrivals; comb (shipping) vs re-capture (alternating)")
    for ringFB in [false, true] {
        DLLab.reverseRingFeedback = ringFB
        var q = defaultParams("reverse2"); q[.fback] = 60; q[.width] = 0; q[.time] = knobFromSyncDiv(3); q[.blend] = 40
        var x = silence(sr * 8); x[24000 * 2 - 30] = 0.8
        let y = runDelay("reverse2", q, x, x, rig: rig, warm: warmSamples)
        let pk = findPeaks(y.l, min: 0.01, gap: 600)
        r.line((ringFB ? "  re-capture : " : "  comb (ship): ") + pk.prefix(10).map { String(format: "%.0fms/%.1fdB", Double($0.0) / 48, 20 * log10(Double($0.1))) }.joined(separator: " "))
    }
    DLLab.reverseRingFeedback = false
    r.line("\n== REVERSE: a W change takes effect at the next window (never cuts the capturing one): W 1/4 → 1/8 at t = 0.9 s; window ends (first arrival of each click) ")
    do {
        var q = defaultParams("reverse2"); q[.fback] = 0; q[.width] = 0; q[.time] = knobFromSyncDiv(3); q[.blend] = 40
        var x = silence(sr * 4); for k in 0..<8 { x[Int(Double(k) * 0.5 * 48000) + 100] = 0.6 }
        let y = runDelay("reverse2", q, x, x, rig: rig, warm: warmSamples, ctl: { b in b * 256 >= Int(0.9 * 48000) ? { var z = q; z[.time] = knobFromSyncDiv(5); return z }() : nil })
        let pk = findPeaks(y.l, min: 0.05, gap: 600)
        r.line("  arrivals (ms): " + pk.map { String(format: "%.0f", Double($0.0) / 48) }.joined(separator: " "))
    }
}
