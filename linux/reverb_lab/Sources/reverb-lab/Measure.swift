import Foundation

// Room-acoustics style measurements on an impulse response (ISO 3382 definitions where they apply), plus the
// reverberation-specific ones: normalised echo density (Abel & Huang 2006), spectral ringing, loop periodicity, IACC.

let octaveCentres: [Double] = [125, 250, 500, 1000, 2000, 4000, 8000]

struct Biquad { var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0; var z1 = 0.0, z2 = 0.0
    mutating func run(_ x: Double) -> Double { let y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y }
    static func bandpass(_ f: Double, q: Double, sr: Double) -> Biquad {            // RBJ constant 0 dB peak gain
        let w = 2 * Double.pi * f / sr, al = sin(w) / (2 * q), a0 = 1 + al
        return Biquad(b0: al / a0, b1: 0, b2: -al / a0, a1: -2 * cos(w) / a0, a2: (1 - al) / a0)
    }
}

/// Octave band of x: two cascaded RBJ band-passes (Q = √2 each), run forward then backward (zero phase).
func octaveBand(_ x: [Float], _ f: Double, sr: Double = 48000) -> [Float] {
    var y = x.map { Double($0) }
    for _ in 0..<2 {
        var a = Biquad.bandpass(f, q: 1.41, sr: sr), b = Biquad.bandpass(f, q: 1.41, sr: sr)
        for i in 0..<y.count { y[i] = b.run(a.run(y[i])) }
        y.reverse()
    }
    return y.map { Float($0) }
}

/// Schroeder backward-integrated energy decay curve in dB (0 at t = 0).
func edc(_ h: [Float]) -> [Double] {
    var acc = 0.0, e = [Double](repeating: 0, count: h.count)
    for i in stride(from: h.count - 1, through: 0, by: -1) { acc += Double(h[i]) * Double(h[i]); e[i] = acc }
    let e0 = max(e[0], 1e-300)
    return e.map { 10 * log10(max($0 / e0, 1e-30)) }
}

struct Decay { var edt = 0.0, t20 = 0.0, t30 = 0.0, curvature = 0.0, residualDB = 0.0 }

/// Least-squares line through the EDC between hi and lo dB; returns slope (dB/s) and rms residual.
func fitDecay(_ e: [Double], hi: Double, lo: Double, sr: Double) -> (slope: Double, resid: Double, ok: Bool) {
    var xs: [Double] = [], ys: [Double] = []
    for i in 0..<e.count where e[i] <= hi && e[i] >= lo { xs.append(Double(i) / sr); ys.append(e[i]) }
    guard xs.count > 20 else { return (0, 0, false) }
    let n = Double(xs.count), sx = xs.reduce(0, +), sy = ys.reduce(0, +)
    var sxx = 0.0, sxy = 0.0
    for i in 0..<xs.count { sxx += xs[i] * xs[i]; sxy += xs[i] * ys[i] }
    let m = (n * sxy - sx * sy) / max(n * sxx - sx * sx, 1e-30), c = (sy - m * sx) / n
    var rs = 0.0
    for i in 0..<xs.count { let d = ys[i] - (m * xs[i] + c); rs += d * d }
    return (m, (rs / n).squareRoot(), true)
}

func decayTimes(_ h: [Float], sr: Double = 48000) -> Decay {
    let e = edc(h)
    var d = Decay()
    let a = fitDecay(e, hi: 0, lo: -10, sr: sr); if a.ok { d.edt = -60 / a.slope }
    let b = fitDecay(e, hi: -5, lo: -25, sr: sr); if b.ok { d.t20 = -60 / b.slope; d.residualDB = b.resid }
    let c = fitDecay(e, hi: -5, lo: -35, sr: sr); if c.ok { d.t30 = -60 / c.slope }
    if d.t20 > 0 { d.curvature = d.t30 / d.t20 }
    return d
}

/// Mean-square of the IR over [a, b) seconds.
func energy(_ h: [Float], _ a: Double, _ b: Double, sr: Double = 48000) -> Double {
    let i0 = max(0, Int(a * sr)), i1 = min(h.count, Int(b * sr)); var s = 0.0
    if i1 > i0 { for i in i0..<i1 { s += Double(h[i]) * Double(h[i]) } }
    return s
}

/// Clarity C80 / C50 style ratios and the early/late split, relative to the first-arrival time.
func clarity(_ h: [Float], t: Double, sr: Double = 48000) -> Double {
    var first = 0
    let pk = h.map { abs($0) }.max() ?? 0
    for i in 0..<h.count where abs(h[i]) > pk * 0.03 { first = i; break }
    let t0 = Double(first) / sr
    return 10 * log10(max(energy(h, t0, t0 + t, sr: sr), 1e-30) / max(energy(h, t0 + t, 1e9, sr: sr), 1e-30))
}

func firstArrival(_ h: [Float], sr: Double = 48000, rel: Double = 0.03) -> Double {
    let pk = h.map { abs($0) }.max() ?? 0
    for i in 0..<h.count where abs(h[i]) > pk * Float(rel) { return Double(i) / sr * 1000 }
    return 0
}

/// Abel & Huang normalised echo density profile: fraction of samples in a sliding window (Hann, `win` seconds)
/// that exceed the window's standard deviation, divided by erfc(1/√2) = 0.3173 (the Gaussian expectation).
func echoDensityProfile(_ h: [Float], win: Double = 0.020, hop: Double = 0.001, sr: Double = 48000, until: Double = 1.0)
    -> [(t: Double, ned: Double)] {
    let w = Int(win * sr) | 1, half = w / 2
    var hann = [Double](repeating: 0, count: w); var hs = 0.0
    for i in 0..<w { hann[i] = 0.5 - 0.5 * cos(2 * Double.pi * Double(i + 1) / Double(w + 1)); hs += hann[i] }
    var out: [(Double, Double)] = []
    var c = half
    let end = min(h.count - half - 1, Int(until * sr))
    while c < end {
        var var_ = 0.0
        for i in 0..<w { let v = Double(h[c - half + i]); var_ += hann[i] * v * v }
        let sd = (var_ / hs).squareRoot()
        var cnt = 0.0
        if sd > 1e-12 { for i in 0..<w where abs(Double(h[c - half + i])) > sd { cnt += hann[i] } }
        out.append((Double(c) / sr, cnt / hs / 0.3173))
        c += Int(hop * sr)
    }
    return out
}
/// Time (ms) at which NED first reaches `level` (default 0.9).
func timeToDensity(_ prof: [(t: Double, ned: Double)], level: Double = 0.9) -> Double {
    for p in prof where p.ned >= level { return p.t * 1000 }
    return -1
}

/// Spectral ringing of a late segment: std of the dB magnitude after subtracting a 1/3-octave smooth (ideal Rayleigh
/// diffuse field: 5.6 dB), and the number of narrow peaks more than 12 dB above their ±60-bin median.
func ringing(_ h: [Float], from a: Double, len: Double = 1.0, sr: Double = 48000, f0: Double = 200, f1: Double = 8000) -> (stdDB: Double, peaks: Int) {
    let n = 1 << Int(ceil(log2(len * sr)))
    var re = [Double](repeating: 0, count: n), im = re
    let i0 = Int(a * sr)
    let m = min(Int(len * sr), h.count - i0); guard m > 1024 else { return (0, 0) }
    for i in 0..<m { re[i] = Double(h[i0 + i]) * (0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(m))) }
    fft(&re, &im)
    let bin = sr / Double(n)
    let lo = Int(f0 / bin), hi = min(n / 2 - 1, Int(f1 / bin))
    let mag = (0...hi).map { 20 * log10(max((re[$0] * re[$0] + im[$0] * im[$0]).squareRoot(), 1e-30)) }
    // subtract a log-frequency smooth (moving mean over ±1/6 octave, in dB power domain would bias; use dB mean — fine for a std)
    var dev: [Double] = []; var peaks = 0
    var k = lo
    while k <= hi {
        let w = max(8, Int(Double(k) * 0.12))
        let a0 = max(lo, k - w), a1 = min(hi, k + w)
        var s = 0.0; for j in a0...a1 { s += mag[j] }
        dev.append(mag[k] - s / Double(a1 - a0 + 1)); k += 1
    }
    let mean = dev.reduce(0, +) / Double(dev.count)
    let sd = (dev.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(dev.count)).squareRoot()
    // peaks vs local median
    var kk = lo + 70
    while kk < hi - 70 {
        let seg = (kk - 60...kk + 60).map { mag[$0] }.sorted()
        if mag[kk] - seg[seg.count / 2] > 12 && mag[kk] >= mag[kk - 1] && mag[kk] >= mag[kk + 1] { peaks += 1 }
        kk += 1
    }
    return (sd, peaks)
}

/// Largest normalised autocorrelation of the late IR (lags 4 ms … 600 ms): near 0 for a diffuse tail, large if it loops.
func loopiness(_ h: [Float], from a: Double, len: Double = 0.8, sr: Double = 48000) -> (peak: Double, lagMs: Double) {
    let i0 = Int(a * sr), m = min(Int(len * sr), h.count - i0); guard m > 4096 else { return (0, 0) }
    let n = 1 << Int(ceil(log2(Double(2 * m))))
    var re = [Double](repeating: 0, count: n), im = re
    // flatten the decay envelope first so the slope doesn't bias the correlation
    var e = 0.0; for i in 0..<m { e += Double(h[i0 + i]) * Double(h[i0 + i]) }
    var env = 1e-12; let k = exp(-1.0 / (0.01 * sr))
    var x = [Double](repeating: 0, count: m)
    for i in 0..<m { let v = Double(h[i0 + i]); env = max(v * v, env * k); x[i] = v / env.squareRoot() }
    _ = e
    for i in 0..<m { re[i] = x[i] }
    fft(&re, &im)
    for i in 0..<n { re[i] = re[i] * re[i] + im[i] * im[i]; im[i] = 0 }
    fft(&re, &im)                                                    // real symmetric: forward FFT = inverse up to scale
    let r0 = re[0]; var best = 0.0, lag = 0
    for l in Int(0.004 * sr)..<min(m / 2, Int(0.6 * sr)) {
        let c = abs(re[l] / r0) * Double(m) / Double(m - l)
        if c > best { best = c; lag = l }
    }
    return (best, Double(lag) / sr * 1000)
}

/// Inter-aural-style cross-correlation coefficient: max |normalised xcorr| for lags ±1 ms over [a, b) seconds.
func iacc(_ l: [Float], _ r: [Float], _ a: Double, _ b: Double, sr: Double = 48000) -> Double {
    let i0 = Int(a * sr), i1 = min(l.count, Int(b * sr)); guard i1 - i0 > 64 else { return 0 }
    let maxLag = Int(0.001 * sr)
    var el = 0.0, er = 0.0
    for i in i0..<i1 { el += Double(l[i]) * Double(l[i]); er += Double(r[i]) * Double(r[i]) }
    let den = (el * er).squareRoot(); guard den > 1e-30 else { return 0 }
    var best = 0.0
    for lag in -maxLag...maxLag {
        var s = 0.0
        for i in max(i0, i0 - lag)..<min(i1, i1 - lag) { s += Double(l[i]) * Double(r[i + lag]) }
        best = max(best, abs(s) / den)
    }
    return best
}

/// Magnitude response (dB re its own mean over 100 Hz–10 kHz) averaged in 1/3-octave bands.
func thirdOctave(_ h: [Float], sr: Double = 48000, from a: Double = 0) -> [(f: Double, db: Double)] {
    let n = 1 << Int(ceil(log2(Double(h.count - Int(a * sr)))))
    var re = [Double](repeating: 0, count: n), im = re
    let i0 = Int(a * sr)
    for i in 0..<(h.count - i0) { re[i] = Double(h[i0 + i]) }
    fft(&re, &im)
    var out: [(Double, Double)] = []
    var f = 63.0
    while f <= 16000 {
        let lo = f / pow(2, 1.0 / 6), hi = f * pow(2, 1.0 / 6)
        let k0 = Int(lo / sr * Double(n)), k1 = max(k0 + 1, Int(hi / sr * Double(n)))
        var p = 0.0; for k in k0..<k1 { p += re[k] * re[k] + im[k] * im[k] }
        out.append((f, 10 * log10(max(p / Double(k1 - k0), 1e-30)))); f *= pow(2, 1.0 / 3)
    }
    return out
}

func bandRT(_ h: [Float], sr: Double = 48000) -> [Decay] { octaveCentres.map { decayTimes(octaveBand(h, $0, sr: sr), sr: sr) } }

/// Decay time of the late field only: EDC renormalised at `from` seconds, T20 fit (−5…−25 dB) ×3, per band.
func lateDecay(_ h: [Float], from a: Double, sr: Double = 48000) -> Double {
    let i0 = Int(a * sr); guard i0 < h.count - 100 else { return 0 }
    let d = decayTimes(Array(h[i0...]), sr: sr); return d.t20
}
