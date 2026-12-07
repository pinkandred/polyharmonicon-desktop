import Foundation
import PolyharmoniconCore

/// Render-thread cost through the real VoicePool.render (scheduler, voices, per-track FX, master), 256-frame
/// blocks like the live callback. Voices are held (gated) so the count stays at the target.
func benchPool(model: Int, voices: Int, seconds: Double = 10, detune: Double = 0.45, res: Double = 20, modulate: Bool = false) -> (avgNs: Double, worstMs: Double, perVoiceSampleNs: Double) {
    let pool = VoicePool(maxVoices: 16); pool.sampleRate = fs
    var p = model == 1 ? analogDefault() : classicDefault()
    p.detune = detune; p.o1.res = res; p.o2.res = res
    let (p1, p2) = p.params()
    for v in 0..<voices {
        let r = TriggerReq(freq: noteHz(36 + Double(v) * 3), level: 0.8, track: v % 8, p1: p1, p2: p2, gateId: 500 + v)
        pool.queue(r)
    }
    var l = [Float](repeating: 0, count: 256), r = [Float](repeating: 0, count: 256)
    let blocks = Int(seconds * fs / 256)
    var total = 0.0, worst = 0.0
    for b in 0..<blocks {
        if modulate && b % 4 == 0 {
            for t in 0..<8 { pool.setTrackFilter(track: t, c1: 0.3 + 0.4 * sin(Double(b) * 0.05), r1: 0.8, c2: 0.5, r2: 0.6) }
        }
        let t0 = DispatchTime.now().uptimeNanoseconds
        pool.render(left: &l, right: &r, frames: 256)
        let dt = Double(DispatchTime.now().uptimeNanoseconds - t0)
        if b > 20 { total += dt; worst = max(worst, dt) }
    }
    let avg = total / Double(blocks - 21)
    return (avg, worst / 1e6, avg / 256 / Double(max(1, voices)))
}

func runBench(_ out: String) {
    let rep = Report(out)
    rep.line("CPU — VoicePool.render, 256-frame blocks at 48 kHz (budget 5.33 ms), this machine, one core")
    let empty = benchPool(model: 0, voices: 0)
    rep.line(String(format: "  empty pool (FX, master): %.1f µs/block", empty.avgNs / 1000))
    for (label, model, det, res, mod) in [("classic", 0, 0.0, 20.0, false), ("analog, 1 VCO/chain", 1, 0.0, 20.0, false),
                                          ("analog, VCO pairs (default)", 1, 0.45, 20.0, false),
                                          ("analog, pairs, RESO 85 % + live filter sweeps", 1, 0.45, 85.0, true)] {
        for n in [1, 8, 16] {
            let b = benchPool(model: model, voices: n, detune: det, res: res, modulate: mod)
            let per = (b.avgNs - empty.avgNs) / 256 / Double(n)
            rep.line(String(format: "  %-44@ %2d voices: avg %7.1f µs/block (%4.1f %% of budget), worst %.3f ms, %5.0f ns per voice-sample",
                            label as NSString, n, b.avgNs / 1000, b.avgNs / 5_333_333 * 100 * 1000 / 1000, b.worstMs, per))
        }
    }
    rep.save("bench.txt")
}
