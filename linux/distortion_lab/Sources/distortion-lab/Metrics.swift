import Foundation
import PolyharmoniconCore

// Measurements that apply to any mono processor: the legacy slots, lab prototypes and the shipping family all go through the same code.
typealias Proc = ([Float]) -> [Float]

struct SineResult {
    var gainDB = 0.0, thdPct = 0.0, harmDB: [Double] = [], oddEvenDB = 0.0, dc = 0.0, aliasDB = 0.0, crestDB = 0.0
}

/// Steady-state measurement of a sine through `p`. `n` samples are analysed after 8000 of settling.
func sineMetrics(_ p: Proc, f: Double, ampDB: Double, rate: Double = 48000, n: Int = 32768, aliasLimit: Double = 20000) -> SineResult {
    let amp = dbAmp(ampDB), total = 8000 + n
    let x = sine(f, total, amp: amp, rate: rate)
    let y = p(x)
    var r = SineResult()
    let a1 = amplitude(y, f, from: 8000, to: total, rate: rate)
    r.gainDB = db(a1 / amp)
    var sumSq = 0.0, odd = 0.0, even = 0.0
    var k = 2
    while Double(k) * f < rate / 2 && k <= 10 {
        let a = amplitude(y, Double(k) * f, from: 8000, to: total, rate: rate)
        r.harmDB.append(db(a / max(a1, 1e-12))); sumSq += a * a
        if k % 2 == 0 { even += a * a } else { odd += a * a }
        k += 1
    }
    r.thdPct = 100 * sumSq.squareRoot() / max(a1, 1e-12)
    r.oddEvenDB = 10 * log10(max(odd, 1e-30) / max(even, 1e-30))
    r.dc = mean(y, 8000, total)
    let ps = powerSpectrum(y, from: 8000, to: total, n: 16384)
    let binHz = rate / 16384
    var harm = 0.0, other = 0.0
    for kk in 1..<ps.count {
        let fr = Double(kk) * binHz; if fr > aliasLimit { break }
        let h = (fr / f).rounded(); let near = h >= 1 && abs(fr - h * f) <= 4 * binHz
        if near { harm += ps[kk] } else { other += ps[kk] }
    }
    r.aliasDB = 10 * log10(max(other, 1e-30) / max(harm + other, 1e-30))
    r.crestDB = crest(y, 8000, total)
    return r
}

/// SMPTE-style IMD: 60 Hz + 7 kHz (4:1). Sidebands at 7 kHz ± k·60 relative to the 7 kHz tone, in %.
func imdSMPTE(_ p: Proc, ampDB: Double, rate: Double = 48000) -> Double {
    let n = 8000 + 32768, a = dbAmp(ampDB)
    let x = addSig(sine(60, n, amp: a * 0.8, rate: rate), sine(7000, n, amp: a * 0.2, rate: rate))
    let y = p(x)
    let t = amplitude(y, 7000, from: 8000, to: n, rate: rate)
    var s = 0.0
    for k in 1...3 { for sgn in [-1.0, 1.0] { let v = amplitude(y, 7000 + sgn * Double(k) * 60, from: 8000, to: n, rate: rate); s += v * v } }
    return 100 * s.squareRoot() / max(t, 1e-12)
}
/// CCIF IMD: 19 kHz + 20 kHz; difference tone at 1 kHz and 2f1−f2 = 18 kHz relative to the tones, in dB.
func imdCCIF(_ p: Proc, ampDB: Double, rate: Double = 48000) -> (diffDB: Double, thirdDB: Double) {
    let n = 8000 + 32768, a = dbAmp(ampDB)
    let x = addSig(sine(19000, n, amp: a * 0.5, rate: rate), sine(20000, n, amp: a * 0.5, rate: rate))
    let y = p(x)
    let t = (amplitude(y, 19000, from: 8000, to: n, rate: rate) + amplitude(y, 20000, from: 8000, to: n, rate: rate)) / 2
    return (db(amplitude(y, 1000, from: 8000, to: n, rate: rate) / max(t, 1e-12)), db(amplitude(y, 18000, from: 8000, to: n, rate: rate) / max(t, 1e-12)))
}
/// Chord "roughness": power NOT on the harmonic series of any chord note (20 Hz … 6 kHz), relative to the total, dB. The input chord is ≈ −∞.
func chordRoughness(_ y: [Float], notes: [Double], rate: Double = 48000, from a: Int = 8000, to b: Int? = nil) -> Double {
    let end = b ?? y.count
    let n = 32768
    let ps = powerSpectrum(y, from: a, to: min(end, a + n * 3), n: n)
    let binHz = rate / Double(n)
    var on = 0.0, off = 0.0
    for k in 1..<ps.count {
        let f = Double(k) * binHz; if f < 20 { continue }; if f > 6000 { break }
        var near = false
        for nf in notes { let h = (f / nf).rounded(); if h >= 1 && abs(f - h * nf) <= 3 * binHz { near = true; break } }
        if near { on += ps[k] } else { off += ps[k] }
    }
    return 10 * log10(max(off, 1e-30) / max(on + off, 1e-30))
}
/// Small-signal frequency response (−40 dBFS sine), dB.
func responseDB(_ p: Proc, f: Double, rate: Double = 48000) -> Double {
    sineMetrics(p, f: f, ampDB: -40, rate: rate, n: 16384).gainDB
}
func fmt(_ v: Double, _ w: Int = 6, _ d: Int = 1) -> String { String(format: "%\(w).\(d)f", v) }
