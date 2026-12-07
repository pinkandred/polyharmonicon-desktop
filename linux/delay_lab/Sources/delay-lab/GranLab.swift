import Foundation
import PolyharmoniconCore

func granParams(time: Double? = nil, grainMs: Double = 80, o: Double = 2, pitch: Int = 3, dir: Double = 0, scatter: Double = 0, fb: Double = 0,
                shape: Double = 40, width: Double = 0, freeze: Double = 0, damp: Double = 0, mix: Double = 100) -> Params {
    var p = defaultParams("gran2", mix: mix)
    p[.time] = time ?? 25
    p[.grain] = 100 * log(grainMs / 1000 / 0.005) / log(0.8 / 0.005)
    p[.dens] = 100 * log(o / 0.2) / log(16 / 0.2)
    p[.pitch] = Double(pitch) / 13 * 100
    p[.dir] = dir; p[.scatter] = scatter; p[.fback] = fb; p[.shape] = shape; p[.width] = width; p[.freeze] = freeze; p[.damp] = damp
    return p
}
func timeKnob(forSeconds s: Double) -> Double { 100 * (s / 4).squareRoot() }

func runGranular(_ r: Report) {
    let sr = 48000
    r.line("== GRANULAR: scheduling and density (noise in, 10 s): grains started per second vs overlap/length request")
    for (o, ms) in [(0.5, 80.0), (1, 80), (2, 80), (4, 80), (8, 40), (16, 20), (16, 5), (2, 400)] {
        let p = granParams(time: timeKnob(forSeconds: 0.5), grainMs: ms, o: o)
        let x = whiteNoise(sr * 10, seed: 3, amp: 0.1)
        _ = runDelay("gran2", p, x, x)
        let st = lastFamily!.granularStats()
        let want = min(800.0, o / (ms / 1000))
        r.line(String(format: "  O %5.1f  L %5.0f ms: started %5d in 10 s (%.1f/s) expected %.1f/s (grain-density error %+.1f %%)  refused %d  stopped-at-head %d", o, ms, st.started, Double(st.started) / 9.9, want, 100 * (Double(st.started) / 9.9 / want - 1), st.refused, st.stopped))
    }
    r.line("\n== GRANULAR: grid lock (synced, 120 bpm, GRAIN 1/8 = 250 ms, DENS → period 1/8, SHAPE 0 = Hann): a 1 kHz sine in; the wet envelope has a null at every grain boundary — where are they?")
    do {
        var rig = Rig(); rig.synced = true; rig.bpm = 120; rig.music = gridMusic()
        var p = granParams(time: 0, grainMs: 250, o: 1, shape: 0)
        p[.time] = knobFromSyncDiv(3)
        p[.grain] = 100 * log(0.25 / 0.005) / log(0.8 / 0.005)
        p[.dens] = 100 * log(1.0 / 0.2) / log(16 / 0.2)
        let x = sine(1000, sr * 8, amp: 0.3)
        let y = runDelay("gran2", p, x, x, rig: rig, warm: warmSamples)
        // 2 ms rms envelope, find local minima below 25 % of the mean
        let hop = 96
        _ = hop
        var env: [Double] = []
        for a0 in stride(from: 0, to: y.l.count - hop, by: hop) { env.append(rms(y.l, a0, a0 + hop)) }
        env = env.map { $0 }
        let top = env.max() ?? 1
        var mins: [Double] = []
        var i = 2
        while i < env.count - 2 {
            if env[i] < 0.12 * top {
                var j = i; var wsum = 0.0, tsum = 0.0
                while j < env.count && env[j] < 0.12 * top { let wgt = 0.12 * top - env[j]; wsum += wgt; tsum += wgt * Double(j * hop + hop / 2); j += 1 }
                if j - i >= 2 { mins.append(tsum / wsum) }
                i = j
            } else { i += 1 }
        }
        let errs = mins.map { m -> Double in let ph = m.truncatingRemainder(dividingBy: 12000); return min(ph, 12000 - ph) / 48 }
        r.line("  nulls (ms): " + mins.prefix(8).map { String(format: "%.1f", $0 / 48) }.joined(separator: " ") + String(format: "   max distance from the 250 ms grid %.2f ms over %d nulls", errs.max() ?? -1, mins.count))
        let st = lastFamily!.granularStats()
        r.line("  grains started \(st.started), refused \(st.refused), stopped at head \(st.stopped)")
    }
    r.line("\n== GRANULAR: reconstruction. DC-like test: a 440 Hz sine, unison / forward / SCATTER 0, grains of 80 ms; wet amplitude (rms) re input and 10-ms ripple vs overlap")
    for shape in [0.0, 40, 100] {
        var line = String(format: "  SHAPE %3.0f:", shape)
        for o in [1.0, 2, 3, 4, 8] {
            let p = granParams(time: timeKnob(forSeconds: 0.3), grainMs: 80, o: o, shape: shape)
            let x = sine(440, sr * 4, amp: 0.3)
            let y = runDelay("gran2", p, x, x, warm: warmSamples)
            var rr: [Double] = []
            for a in stride(from: sr, to: sr * 4 - 480, by: 480) { rr.append(rms(y.l, a, a + 480)) }
            let mean = rr.reduce(0, +) / Double(rr.count)
            line += String(format: "  O %.0f: %+.1f dB, min/max %.1f/%.1f dB", o, db(mean / (0.3 / 2.0.squareRoot())), db((rr.min() ?? 0) / mean), db((rr.max() ?? 0) / mean))
        }
        r.line(line)
    }
    r.line("\n== GRANULAR: grain-pitch accuracy. 440 Hz sine; isolated 400 ms grains (O 0.3, SHAPE 0, SCATTER 0); frequency measured inside the grain (zero-crossing, central 150 ms), forward and reversed")
    for (pi, name) in [(0, "OCT-"), (1, "5TH-"), (2, "4TH-"), (4, "4TH+"), (5, "5TH+"), (6, "OCT+")] {
        var line = "  " + name + ":"
        for dir in [0.0, 100.0] {
            let p = granParams(time: timeKnob(forSeconds: 1.2), grainMs: 400, o: 0.3, pitch: pi, dir: dir, shape: 0)
            let x = sine(440, sr * 6, amp: 0.3)
            let y = runDelay("gran2", p, x, x, warm: warmSamples)
            let want = 440 * pow(2, DLMap.grainPitchFixed[pi] / 12)
            // find a grain: the region where the envelope is high; use the largest 150 ms window of rms
            var best = sr, bv = 0.0
            for a0 in stride(from: sr, to: sr * 5, by: 2400) { let v = rms(y.l, a0, a0 + 7200); if v > bv { bv = v; best = a0 } }
            let m = measureF0(y.l, from: best, to: best + 7200)
            line += String(format: "  %@: %.3f Hz (%+.2f¢)", dir == 0 ? "fwd" : "rev", m, 1200 * log2(m / want))
        }
        r.line(line)
    }
    r.line("\n== GRANULAR: reverse-grain correctness and the window-order experiment")
    r.line("   input: plucked 330 Hz note (2 ms attack, 120 ms decay) every 1.0 s; one 200 ms grain per second, reversed (DIR 100), unison, positioned so the grain covers the pluck")
    for order in [0, 1] {
        DLLab.granOrder = order
        for shape in [0.0, 60.0, 100.0] {
            var p = granParams(time: timeKnob(forSeconds: 0.98), grainMs: 200, o: 0.2, pitch: 3, dir: 100, shape: shape)
            p[.dens] = 0                           // O = 0.2 → period 1.0 s
            var x = silence(sr * 8)
            for k in 0..<6 { for i in 0..<24000 { let t = Double(i) / 48000; x[k * 48000 + 4000 + i] = 0.5 * Float(sin(2 * Double.pi * 330 * t) * (1 - exp(-t / 0.0007)) * exp(-t / 0.12)) } }
            let y = runDelay("gran2", p, x, x, warm: warmSamples)
            // reversed climax = the largest sample of each grain; compare with the pluck's own peak 0.5
            var pk: [Double] = []
            for k in 2..<6 { pk.append(peak(Array(y.l[(k * 48000)..<((k + 1) * 48000)]))) }
            r.line(String(format: "  order %@ SHAPE %3.0f: reversed climax peak %.3f (%.1f dB re the pluck's 0.5)", order == 0 ? "A window-in-source-time (shipping)" : "B window-in-output-time        ", shape, pk.reduce(0, +) / Double(pk.count), db(pk.reduce(0, +) / Double(pk.count) / 0.5)))
        }
    }
    DLLab.granOrder = 0
}

func runGranLevel(_ r: Report) {
    let sr = 48000
    r.line("== GRANULAR: level — wet rms re input rms (pink-ish noise 0.1 rms), MIX 100, over overlap × (unison fwd | OCT+ | reverse | scatter 100 + chroma)")
    let x = whiteNoise(sr * 8, seed: 5, amp: 0.1)
    for ms in [30.0, 120, 400] {
        for o in [0.5, 1, 2, 4, 8, 16] {
            var line = String(format: "  L %3.0f ms O %4.1f:", ms, o)
            for (nm, p) in [("uni", granParams(time: timeKnob(forSeconds: 0.5), grainMs: ms, o: o)),
                            ("oct+", granParams(time: timeKnob(forSeconds: 0.5), grainMs: ms, o: o, pitch: 6)),
                            ("rev", granParams(time: timeKnob(forSeconds: 0.9), grainMs: ms, o: o, dir: 100)),
                            ("mess", granParams(time: timeKnob(forSeconds: 0.9), grainMs: ms, o: o, pitch: 13, dir: 50, scatter: 100, width: 100))] {
                let y = runDelay("gran2", p, x, x, warm: warmSamples)
                line += String(format: "  %@ %+5.1f", nm, db(rms(y.l, sr * 3, sr * 8) / rms(x, sr * 3, sr * 8)))
            }
            r.line(line)
        }
    }
}
