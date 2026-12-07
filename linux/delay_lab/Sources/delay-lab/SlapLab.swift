import Foundation
import PolyharmoniconCore

/// Magnitude response (dB) of a mono-summed impulse response via a 2^17 FFT, sampled on `freqs`.
func magResponse(_ h: [Float], freqs: [Double], sr: Double = 48000) -> [Double] {
    let n = 1 << 17
    var re = [Double](repeating: 0, count: n), im = re
    for i in 0..<min(n, h.count) { re[i] = Double(h[i]) }
    fft(&re, &im)
    return freqs.map { f in let k = Int((f / sr * Double(n)).rounded()); return 20 * log10(max((re[k] * re[k] + im[k] * im[k]).squareRoot(), 1e-9)) }
}

func combDepth(_ resp: [Double]) -> Double { (resp.max() ?? 0) - (resp.min() ?? 0) }

func runSlap(_ r: Report) {
    let sr = 48000
    let freqs = stride(from: 100.0, through: 10000.0, by: 25.0).map { $0 }
    r.line("== SLAPBACK: precedence-region behaviour. MIX 30 % (dry + wet, mono sum), FBACK 0, defaults otherwise")
    r.line("   comb depth = max − min of |H| over 100 Hz … 10 kHz (lower = less coloration); first notch should sit near 1/(2T)")
    for ms in [20.0, 30, 45, 60, 100, 150] {
        let knob = 100 * log(ms / 1000 / 0.020) / log(0.200 / 0.020)
        var pn = defaultParams("slap2", mix: 30); pn[.time] = knob; pn[.fback] = 0
        let irN = impulseResponse("slap2", pn, seconds: 1, keepMix: true)
        var monoN = [Float](repeating: 0, count: irN.l.count)
        for i in 0..<monoN.count { monoN[i] = (irN.l[i] + irN.r[i]) * 0.5 }
        // legacy: SLAPBACK v1 at its nearest time
        var pl = defaultParams("slapback", mix: 30); pl[.fback] = 0
        let tLegacy = Double(ms)
        pl[.time] = max(0, min(100, (tLegacy / 1000 - 0.04) / 0.08 * 100))
        let irL = impulseResponse("slapback", pl, seconds: 1, keepMix: true)
        var monoL = [Float](repeating: 0, count: irL.l.count)
        for i in 0..<monoL.count { monoL[i] = (irL.l[i] + irL.r[i]) * 0.5 }
        let rn = magResponse(monoN, freqs: freqs), rl = magResponse(monoL, freqs: freqs)
        let nm = freqs[rn.firstIndex(of: rn.min()!)!]
        let lm = (ms >= 40) ? String(format: "%.1f dB", combDepth(rl)) : "n/a (v1 floor 40 ms)"
        let half = 1000.0 / (2 * ms)
        let line1 = String(format: "  T %5.0f ms: new comb depth %.1f dB (deepest notch %.0f Hz, 1/(2T) = %.0f Hz)", ms, combDepth(rn), nm, half)
        r.line(line1 + " | v1 comb depth " + lm)
    }
    r.line("\n== SLAPBACK: the impulse response (T = 95 ms, WIDTH 50, MIX 100): arrivals")
    do {
        var p = defaultParams("slap2"); p[.fback] = 0
        let ir = impulseResponse("slap2", p, seconds: 1)
        var env = [Float](repeating: 0, count: ir.l.count)
        for i in 0..<env.count { env[i] = max(abs(ir.l[i]), abs(ir.r[i])) }
        let pk = findPeaks(env, min: 0.01, gap: 100)
        r.line("  peaks: " + pk.map { String(format: "%.1f ms (%.1f dB) %@", Double($0.0) / 48, 20 * log10(Double($0.1)), abs(ir.l[$0.0]) > abs(ir.r[$0.0]) ? "L" : "R") }.joined(separator: "  "))
        func energy(_ c: Double) -> Double { let a = Int((c - 0.004) * 48000), b = Int((c + 0.004) * 48000); var e = 0.0; for i in a..<b { e += Double(ir.l[i] * ir.l[i] + ir.r[i] * ir.r[i]) }; return e }
        r.line(String(format: "  energy in ±4 ms: primary %.1f dB, secondary (≈ 1.6 T) %.1f dB → secondary is %.1f dB below the primary", 10 * log10(energy(0.097)), 10 * log10(energy(0.1545)), 10 * log10(energy(0.097) / energy(0.1545))))
        let cl = spectralCentroid(ir.l, from: 0, to: 16384)
        r.line(String(format: "  centroid of the repeat %.0f Hz", cl))
    }
    r.line("\n== SLAPBACK: PUNCH is source-dependent. Wet peak and rms for a snare-like burst vs sustained noise (MIX 100)")
    for pu in [0.0, 40, 100] {
        var p = defaultParams("slap2"); p[.fback] = 0; p[.punch] = pu
        // burst: 15 ms noise with fast decay every 400 ms; sustained: continuous noise
        var burstSig = silence(sr * 3)
        let nz = whiteNoise(sr * 3, seed: 3, amp: 0.3)
        for k in 0..<7 { for i in 0..<2400 { burstSig[k * 19200 + i] = nz[k * 19200 + i] * Float(exp(-Double(i) / 500)) } }
        let sus = whiteNoise(sr * 3, seed: 5, amp: 0.1)
        let yb = runDelay("slap2", p, burstSig, burstSig, warm: warmSamples)
        let ys = runDelay("slap2", p, sus, sus, warm: warmSamples)
        let pkB = peak(Array(yb.l[(sr / 2)...]))
        r.line(String(format: "  PUNCH %3.0f: burst wet peak %.3f (%.1f dB) | sustained wet rms %.4f (%.1f dB re input)", pu, pkB, db(pkB), rms(ys.l, sr / 2, sr * 3), db(rms(ys.l, sr / 2, sr * 3) / rms(sus, sr / 2, sr * 3))))
    }
    r.line("\n== SLAPBACK: REGEN limit (FBACK 100): repeat levels (click, T = 95 ms)")
    do {
        var p = defaultParams("slap2"); p[.fback] = 100; p[.tone] = 50
        let ir = impulseResponse("slap2", p, seconds: 3)
        var env = [Float](repeating: 0, count: ir.l.count)
        for i in 0..<env.count { env[i] = max(abs(ir.l[i]), abs(ir.r[i])) }
        let pk = findPeaks(env, min: 0.002, gap: 100)
        r.line("  " + pk.prefix(12).map { String(format: "%.0f/%.1fdB", Double($0.0) / 48, 20 * log10(Double($0.1))) }.joined(separator: " "))
    }
}
