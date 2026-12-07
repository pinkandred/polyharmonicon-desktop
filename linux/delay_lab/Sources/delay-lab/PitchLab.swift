import Foundation
import PolyharmoniconCore

let kindNames = ["PV 2048 (43 ms frame)", "PV 1024 (21 ms frame)", "Doppler dual-tap 40 ms", "Doppler dual-tap 25 ms", "PV 4096 (85 ms frame)"]

func shiftSignal(_ kind: Int, _ x: [Float], ratio: Double) -> (y: [Float], latency: Int) {
    let p = DLShifterProbe(sampleRate: 48000, kind: kind)
    return (x.map { p.process($0, ratio: ratio) }, p.latencySamples)
}

/// Frequency of the strongest peak near `f` (parabolic interpolation of the log-magnitude spectrum), Hz.
func peakFreq(_ x: [Float], near f: Double, from a: Int, to b: Int, sr: Double = 48000) -> Double {
    let n = 1 << 16
    var re = [Double](repeating: 0, count: n), im = re
    let m = b - a
    for i in 0..<min(m, n) { let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(m - 1)); re[i] = Double(x[a + i]) * w }
    fft(&re, &im)
    let k0 = Int(f / sr * Double(n))
    var best = k0, bv = 0.0
    for k in max(2, k0 - 25)...(k0 + 25) { let v = re[k] * re[k] + im[k] * im[k]; if v > bv { bv = v; best = k } }
    func lm(_ k: Int) -> Double { log(max(re[k] * re[k] + im[k] * im[k], 1e-30)) }
    let a1 = lm(best - 1), b1 = lm(best), c1 = lm(best + 1)
    let d = 0.5 * (a1 - c1) / (a1 - 2 * b1 + c1)
    return (Double(best) + d) * sr / Double(n)
}

func onsetIndex(_ x: [Float], from a: Int, to b: Int) -> Int {
    var env = [Float](repeating: 0, count: b - a); var e: Float = 0
    for i in a..<b { e += (abs(x[i]) - e) * 0.05; env[i - a] = e }
    let mx = env.max() ?? 0
    for i in 0..<env.count where env[i] > 0.3 * mx { return a + i }
    return a
}

func runShifters(_ r: Report) {
    let sr = 48000
    let ints: [Double] = [-12, -7, -5, -4, 4, 5, 7, 12]
    r.line("== PITCH SHIFT: shifter candidates on their own (no delay around them)")
    r.line("   interval accuracy: pure tones 55 / 110 / 440 / 1760 Hz, a three-note chord (220, 277.18, 329.63 Hz) and a low fifth (82.41 + 123.47 Hz): worst cents error over the interval set")
    for kind in 0..<5 {
        var worst: [Double] = [0, 0, 0, 0, 0, 0]
        for st in ints {
            let ratio = pow(2, st / 12)
            for (ti, f) in [110.0, 440, 1760, 55].enumerated() {
                let x = sine(f, sr * 4, amp: 0.3)
                let y = shiftSignal(kind, x, ratio: ratio).y
                let m = peakFreq(y, near: f * ratio, from: sr * 2, to: sr * 4)
                worst[ti] = max(worst[ti], abs(1200 * log2(m / (f * ratio))))
            }
            let chord: [Double] = [220, 277.18, 329.63]
            var xs = silence(sr * 4)
            for f in chord { let s = sine(f, sr * 4, amp: 0.15); for i in 0..<xs.count { xs[i] += s[i] } }
            let y = shiftSignal(kind, xs, ratio: ratio).y
            for f in chord { let m = peakFreq(y, near: f * ratio, from: sr * 2, to: sr * 4); worst[4] = max(worst[4], abs(1200 * log2(m / (f * ratio)))) }
            var lf = silence(sr * 4)
            for f in [82.41, 123.47] { let s2 = sine(f, sr * 4, amp: 0.2); for i in 0..<lf.count { lf[i] += s2[i] } }
            let y2 = shiftSignal(kind, lf, ratio: ratio).y
            for f in [82.41, 123.47] { let m = peakFreq(y2, near: f * ratio, from: sr * 2, to: sr * 4); worst[5] = max(worst[5], abs(1200 * log2(m / (f * ratio)))) }
        }
        r.line(String(format: "  %-26@ worst cents: 55 Hz %.2f | 110 Hz %.2f | 440 Hz %.2f | 1760 Hz %.2f | chord %.2f | low fifth %.2f", kindNames[kind] as NSString, worst[3], worst[0], worst[1], worst[2], worst[4], worst[5]))
    }
    r.line("\n   latency and onset jitter: 12 snare-like bursts (10 ms noise, exp decay) every 250 ms + 0.37 ms steps; ratio +7 st and −12 st")
    for kind in 0..<5 {
        for st in [7.0, -12.0] {
            let ratio = pow(2, st / 12)
            var x = silence(sr * 4)
            let nz = whiteNoise(sr * 4, seed: 11, amp: 0.4)
            var starts: [Int] = []
            for k in 0..<12 {
                let s0 = 4800 + k * 12000 + k * 18
                starts.append(s0)
                for i in 0..<480 where s0 + i < x.count { x[s0 + i] = nz[s0 + i] * Float(exp(-Double(i) / 120)) }
            }
            let sh = shiftSignal(kind, x, ratio: ratio)
            var lats: [Double] = [], spreadIn: [Double] = [], spreadOut: [Double] = []
            for s0 in starts.dropFirst(2) where s0 + 12000 < x.count {
                let o = onsetIndex(sh.y, from: s0, to: s0 + 11000)
                lats.append(Double(o - s0) / 48)
                func t90(_ sig: [Float], _ a: Int) -> Double {      // ms to collect 10 % → 90 % of the burst's energy
                    var cum = 0.0, tot = 0.0; for i in a..<(a + 5000) { tot += Double(sig[i] * sig[i]) }
                    var i10 = 0, i90 = 0
                    for i in 0..<5000 { cum += Double(sig[a + i] * sig[a + i]); if i10 == 0 && cum > 0.1 * tot { i10 = i }; if i90 == 0 && cum > 0.9 * tot { i90 = i; break } }
                    return Double(i90 - i10) / 48
                }
                spreadIn.append(t90(x, s0)); spreadOut.append(t90(sh.y, o - 100))
            }
            let m = lats.reduce(0, +) / Double(lats.count)
            let sd = (lats.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(lats.count)).squareRoot()
            r.line(String(format: "  %-26@ %+3.0f st: onset delay %.1f ms ± %.1f ms jitter (reported latency %.1f ms) | energy 10–90 %% spread: in %.1f ms → out %.1f ms",
                          kindNames[kind] as NSString, st, m, sd, Double(sh.latency) / 48, spreadIn.reduce(0, +) / Double(spreadIn.count), spreadOut.reduce(0, +) / Double(spreadOut.count)))
        }
    }
    r.line("\n   level: white noise 0.1 rms, +7 st: output rms re input")
    for kind in 0..<5 {
        let x = whiteNoise(sr * 3, seed: 5, amp: 0.1)
        let y = shiftSignal(kind, x, ratio: pow(2, 7.0 / 12)).y
        r.line(String(format: "  %-26@ %.2f dB", kindNames[kind] as NSString, db(rms(y, sr, sr * 3) / rms(x, sr, sr * 3))))
    }
    r.line("\n   CPU: 10 s of stereo audio per shifter (release build), ms per second of audio")
    for kind in 0..<5 {
        let p = DLShifterProbe(sampleRate: 48000, kind: kind)
        let x = whiteNoise(sr * 10, seed: 5, amp: 0.1)
        let t0 = Date(); var acc: Float = 0
        for v in x { acc += p.process(v, ratio: 1.4983) }
        let dt = Date().timeIntervalSince(t0) * 100
        r.line(String(format: "  %-26@ %.1f ms/s (%.2f %% of one core)  [%f]", kindNames[kind] as NSString, dt, dt / 10, acc))
    }
}

func runShifterChords(_ r: Report) {
    let sr = 48000
    r.line("== PITCH SHIFT: chord accuracy per interval (cents error of each partial; chord A3 220 / C#4 277.18 / E4 329.63 Hz, and a single low A2 110 + E3 164.81 fifth)")
    for kind in [0, 4] {
        for st in [-12.0, -7, -5, -4, 4, 5, 7, 12] {
            let ratio = pow(2, st / 12)
            var xs = silence(sr * 4)
            for f in [220.0, 277.18, 329.63] { let s = sine(f, sr * 4, amp: 0.15); for i in 0..<xs.count { xs[i] += s[i] } }
            let y = shiftSignal(kind, xs, ratio: ratio).y
            var line = String(format: "  %@ %+3.0f st:", kind == 0 ? "PV2048" : "PV4096", st)
            for f in [220.0, 277.18, 329.63] {
                let m = peakFreq(y, near: f * ratio, from: sr * 2, to: sr * 4)
                line += String(format: " %7.2f", 1200 * log2(m / (f * ratio)))
            }
            r.line(line)
        }
    }
}

func runPitch(_ r: Report) {
    let sr = 48000
    r.line("== PITCH SHIFT DELAY: every exposed interval over feedback generations (440 Hz tone burst 150 ms, T = 250 ms, FBACK 75, DAMP 0, WIDTH 0, MIX 100)")
    r.line("   per echo generation g: measured frequency vs the expected 440·ratio^g (cents), echo arrival time vs g·T (ms)")
    for (chainName, chainKnob) in [("STACK", 50.0), ("FIXED", 10.0), ("ALT", 90.0)] {
        r.line("  CHAIN \(chainName)")
        for ii in 0..<10 {
            var p = defaultParams("pitch2"); p[.fback] = 75; p[.damp] = 0; p[.width] = 0; p[.chain] = chainKnob
            p[.pitch] = Double(ii) / 9 * 100; p[.time] = 100 * log(0.25 / 0.1) / log(10)
            let x = burst(440, ms: 150, total: sr * 2, at: 100, amp: 0.4)
            // flat envelope tone: use a 150 ms plateau burst
            var xs = silence(sr * 4); for i in 0..<7200 { let w = min(1, min(Double(i), Double(7200 - i)) / 480); xs[100 + i] = 0.4 * Float(w * sin(2 * Double.pi * 440 * Double(i) / 48000)) }
            _ = x
            let y = runDelay("pitch2", p, xs, xs, tail: sr, warm: warmSamples)
            let sL = DLMap.pitchDelaySemis[ii], sRv = DLMap.pitchDelaySemisR[ii]
            var line = String(format: "   %-6@ (L %+3.0f R %+3.0f):", DLMap.pitchDelayNames[ii] as NSString, sL, sRv)
            for g in 1...4 {
                let a = 100 + g * 12000 + 2400, b = a + 4800            // steady part of the echo (after the shifter has locked: ~50 ms)
                if b > y.l.count { break }
                let ch = (chainName == "ALT" && g % 2 == 0) || (ii >= 8 && false) ? y.r : y.l
                var exp = 440.0
                var semis = 0.0
                switch chainName {
                case "FIXED": semis = ii >= 8 ? sL : sL
                case "STACK": semis = Double(g) * sL
                default: let nL = Double((g + 1) / 2), nR = Double(g / 2); semis = nL * sL + nR * (ii >= 8 ? sRv : -sL)       // ALT: left passes go up, right passes undo (split settings: right = its own interval)
                }
                if ii >= 8 && chainName == "STACK" { semis = Double(g) * sL }
                exp = 440 * pow(2, semis / 12)
                if exp > 20000 || exp < 40 { line += "    n/a"; continue }
                let m = peakFreq(ch, near: exp, from: a, to: b)
                line += String(format: " g%d %+6.2f¢", g, 1200 * log2(m / exp))
            }
            r.line(line)
        }
    }
    r.line("\n   echo timing and level: STACK OCT+ (FBACK 75): echo peaks vs g·T")
    do {
        var p = defaultParams("pitch2"); p[.fback] = 75; p[.damp] = 0; p[.width] = 0; p[.chain] = 50; p[.pitch] = 78; p[.time] = 100 * log(0.25 / 0.1) / log(10)
        var xs = silence(sr * 3); for i in 0..<2400 { xs[100 + i] = 0.4 * Float(sin(2 * Double.pi * 440 * Double(i) / 48000) * 0.5 * (1 - cos(2 * Double.pi * Double(i) / 2400))) }
        let y = runDelay("pitch2", p, xs, xs, warm: warmSamples)
        var line = "   echo centre (ms) / rms (dB re source):"
        let srcRms = rms(xs, 100, 2500)
        for g in 1...5 {
            let a = 100 + g * 12000 - 1200, b = a + 4800
            var best = a; var bv: Float = 0
            for i in a..<b where abs(y.l[i]) > bv { bv = abs(y.l[i]); best = i }
            line += String(format: "  g%d %.1f ms / %.1f dB", g, Double(best - 100 - 1200) / 48, db(rms(y.l, a, b) / srcRms))
        }
        r.line(line + "   (expected centres 250 · g ms)")
    }
    r.line("\n   stability: FBACK 100, DAMP 0 and 100, every interval and chain, 20 s of 0.3-rms noise bursts: peak and rms level of the last 5 s")
    var worstPeak = 0.0
    for chain in [10.0, 50, 90] {
        for ii in [0, 3, 7, 8] {
            var p = defaultParams("pitch2"); p[.fback] = 100; p[.damp] = 0; p[.chain] = chain; p[.pitch] = Double(ii) / 9 * 100; p[.time] = 30
            var x = silence(sr * 20); let nz = whiteNoise(sr * 20, seed: 3, amp: 0.3)
            for k in 0..<10 { for i in 0..<4800 { x[k * 96000 + i] = nz[k * 96000 + i] } }
            let y = runDelay("pitch2", p, x, x)
            let pk = peak(Array(y.l[(sr * 15)...]))
            worstPeak = max(worstPeak, pk)
            r.line(String(format: "   chain %3.0f pitch %@: peak %.3f rms %.3f", chain, DLMap.pitchDelayNames[ii] as NSString, pk, rms(y.l, sr * 15, sr * 20)))
        }
    }
    r.line(String(format: "   worst peak %.3f", worstPeak))
}


/// Spectral purity of a shifted sine: fraction of energy within ±4 bins (±47 Hz at n=2^14) of the expected frequency.
func purity(_ y: [Float], expect f: Double, from a: Int, to b: Int) -> Double {
    let n = 1 << 14
    var re = [Double](repeating: 0, count: n), im = re
    let m = min(n, b - a)
    for i in 0..<m { let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(m - 1)); re[i] = Double(y[a + i]) * w }
    fft(&re, &im)
    var near = 0.0, tot = 0.0
    let k0 = Int((f / 48000 * Double(n)).rounded())
    for k in 1..<(n / 2) { let v = re[k] * re[k] + im[k] * im[k]; tot += v; if abs(k - k0) <= 6 { near += v } }
    return near / max(tot, 1e-30)
}

func runPurity(_ r: Report) {
    let sr = 48000
    r.line("== PITCH SHIFT: spectral purity of a shifted sine (energy within ±6 bins of the expected frequency, n=16384), kind PV4096, various f and intervals")
    for st in [-12.0, -7, -5, -4, 4, 5, 7, 12] {
        let ratio = pow(2, st / 12)
        var worst = 1.0, worstF = 0.0, mean = 0.0, cnt = 0.0
        for f in stride(from: 200.0, through: 1600.0, by: 31.7) {
            let x = sine(f, sr * 3, amp: 0.3)
            let y = shiftSignal(4, x, ratio: ratio).y
            let pu = purity(y, expect: f * ratio, from: sr * 2 - 4000, to: sr * 2 + 12000)
            if pu < worst { worst = pu; worstF = f }
            mean += pu; cnt += 1
        }
        r.line(String(format: "  %+3.0f st: mean purity %.4f, worst %.4f at f = %.0f Hz", st, mean / cnt, worst, worstF))
    }
}

