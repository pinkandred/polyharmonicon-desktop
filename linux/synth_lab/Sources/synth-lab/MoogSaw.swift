import Foundation

// Analysis of real Moog sawtooth recordings (Minimoog Voyager oscillator output, straight from the oscillator, no
// filter; 44.1 kHz / 16 bit, M-Audio Quattro). Recordings: Pekonen, Lazzarini, Timoney, Kleimola, Välimäki,
// "Discrete-Time Modelling of the Moog Sawtooth Oscillator Waveform", EURASIP JASP 2011, companion page
// research.spa.aalto.fi/publications/papers/jasp-moog/. The Voyager's oscillator is a descendant of the Model D
// core (the paper cites the Model D circuit as the design origin).

struct SawShape {
    var f0 = 0.0
    var harmonicsDB: [Double] = []     // harmonic k magnitude re an ideal 1/k sawtooth with the same fundamental
    var period: [Double] = []          // one averaged period, 256 points, normalised to ±1 peak
    var fallMicros = 0.0               // reset (falling edge) 10→90 % duration
    var rampCurvature = 0.0            // mid-ramp deviation from the straight line through 10 %/90 % points (re p-p)
}

func analyseSaw(_ x: [Float], rate: Double, nominal: Double) -> SawShape {
    var s = SawShape()
    let a = x.count / 10, b = x.count - x.count / 10
    var f0 = measureF0(x, from: a, to: b, rate: rate)
    if f0 <= 0 || abs(f0 / nominal - 1) > 0.05 { f0 = nominal }
    s.f0 = f0
    let nh = min(60, Int(20000 / f0))
    let h = harmonics(x, f0: f0, count: nh, from: a, to: b, rate: rate)
    s.harmonicsDB = (0..<nh).map { k in db(h[k] / h[0]) - db(1.0 / Double(k + 1)) }
    // Average period: fold by phase, 256 bins, using linear interpolation for the fractional-period positions.
    let bins = 256
    var acc = [Double](repeating: 0, count: bins), cnt = [Double](repeating: 0, count: bins)
    let per = rate / f0
    // align on a rising... the Moog saw here RISES slowly and resets downward: find a reset (largest negative step)
    var maxDrop = 0.0, dropAt = a
    for i in a..<(a + Int(per * 2) + 2) {
        let d = Double(x[i + 1] - x[i])
        if d < maxDrop { maxDrop = d; dropAt = i }
    }
    let start = Double(dropAt) + 1
    var t = start
    let periods = Int(Double(b - dropAt - 4) / per) - 1
    for _ in 0..<max(1, periods) {
        for k in 0..<bins {
            let pos = t + Double(k) / Double(bins) * per
            let i = Int(pos), fr = pos - Double(i)
            if i + 1 < x.count { acc[k] += Double(x[i]) * (1 - fr) + Double(x[i + 1]) * fr; cnt[k] += 1 }
        }
        t += per
    }
    var p = (0..<bins).map { acc[$0] / max(1, cnt[$0]) }
    let mean = p.reduce(0, +) / Double(bins)
    p = p.map { $0 - mean }
    let pk = p.map { abs($0) }.max() ?? 1
    s.period = p.map { $0 / pk }
    // Fall time: examine the raw samples around resets.
    var fallSum = 0.0, fallN = 0.0
    var i = a
    while i < b - Int(per) - 4 {
        // locate next big drop
        var md = 0.0, at = i
        for j in i..<(i + Int(per)) { let d = Double(x[j + 1] - x[j]); if d < md { md = d; at = j } }
        // extent of the fall: walk back to local max and forward to local min
        var hi = at, lo = at + 1
        while hi > i && x[hi - 1] >= x[hi] { hi -= 1 }
        while lo < b - 1 && x[lo + 1] <= x[lo] { lo += 1 }
        let vh = Double(x[hi]), vl = Double(x[lo]), span = vh - vl
        if span > 0.2 {
            // 90 % and 10 % crossing times on the fall
            func cross(_ level: Double) -> Double {
                var k = hi
                while k < lo && Double(x[k + 1]) > level { k += 1 }
                let v0 = Double(x[k]), v1 = Double(x[k + 1])
                return Double(k) + (v0 - level) / max(1e-9, v0 - v1)
            }
            let t90 = cross(vl + 0.9 * span), t10 = cross(vl + 0.1 * span)
            fallSum += (t10 - t90) / rate * 1e6; fallN += 1
        }
        i = at + Int(per * 0.5) + 1
    }
    s.fallMicros = fallN > 0 ? fallSum / fallN : 0
    // Ramp curvature from the averaged period: points at 10 % and 90 % of the rising part (skip the reset region).
    let r0 = 6, r1 = bins - 8
    let line0 = s.period[r0], line1 = s.period[r1]
    var dev = 0.0
    for k in r0...r1 {
        let lin = line0 + (line1 - line0) * Double(k - r0) / Double(r1 - r0)
        if abs(s.period[k] - lin) > abs(dev) { dev = s.period[k] - lin }
    }
    s.rampCurvature = dev / 2
    return s
}

func runMoogSaw(_ out: String) {
    let rep = Report(out)
    let files: [(String, Double)] = [("moog_m043", 98.10), ("moog_m057", 220.62), ("moog_m071", 495.44),
                                     ("moog_m084", 1049), ("moog_m096", 2096), ("moog_m115", 6256)]
    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("reference").path
    rep.line("Real Moog sawtooth (Minimoog Voyager VCO, unfiltered) — harmonic magnitudes re ideal 1/k sawtooth")
    var shapeRows: [[Double]] = []
    var harmRows: [[Double]] = []
    for (name, nominal) in files {
        let (x, rate) = readWav(here + "/" + name + ".wav")
        let s = analyseSaw(x, rate: rate, nominal: nominal)
        let hs = s.harmonicsDB
        func at(_ k: Int) -> String { k <= hs.count ? String(format: "%+5.1f", hs[k - 1]) : "  —  " }
        rep.line(String(format: "%@  f0 %7.2f Hz  fall %5.1f µs  ramp bow %+.3f  H2 %@ H3 %@ H5 %@ H10 %@ H20 %@ H40 %@ dB",
                        name, s.f0, s.fallMicros, s.rampCurvature, at(2), at(3), at(5), at(10), at(20), at(40)))
        for (k, v) in hs.enumerated() { harmRows.append([s.f0, Double(k + 1), Double(k + 1) * s.f0, v]) }
        for (k, v) in s.period.enumerated() { shapeRows.append([s.f0, Double(k) / Double(s.period.count), v]) }
    }
    rep.csv("moogsaw_harmonics.csv", ["f0", "k", "hz", "db_re_ideal"], harmRows)
    rep.csv("moogsaw_period.csv", ["f0", "phase", "level"], shapeRows)
    rep.save("moogsaw.txt")
}

/// Complex low-harmonic signature of the recorded saw relative to an ideal reset-aligned saw (2φ−1, reset at φ=0):
/// scale fitted on harmonics 8…16, residual for harmonics 1…6 as (sin, cos) coefficients in units of the ideal
/// fundamental. This is what the analog saw adds on top of a textbook ramp.
func sawSignature(_ period: [Double]) -> (scale: Double, residual: [(Double, Double)], magsDB: [Double]) {
    let n = period.count
    func coef(_ k: Int) -> (Double, Double) {
        var s = 0.0, c = 0.0
        for i in 0..<n {
            let ph = 2 * Double.pi * Double(k) * (Double(i) + 0.5) / Double(n)
            s += period[i] * sin(ph); c += period[i] * cos(ph)
        }
        return (2 * s / Double(n), 2 * c / Double(n))
    }
    // ideal 2φ−1: sin coefficient −2/(πk), cos 0
    var num = 0.0, den = 0.0
    for k in 8...16 {
        let (s, c) = coef(k)
        let m = (s * s + c * c).squareRoot(), id = 2 / (Double.pi * Double(k))
        num += m * id; den += id * id
    }
    let scale = num / den            // measured / ideal on the plateau
    var res: [(Double, Double)] = [], mags: [Double] = []
    let id1 = 2 / Double.pi
    for k in 1...6 {
        let (s, c) = coef(k)
        let idS = -2 / (Double.pi * Double(k)) * scale
        res.append(((s - idS) / (id1 * scale), c / (id1 * scale)))
        mags.append(db((s * s + c * c).squareRoot() / (2 / (Double.pi * Double(k)) * scale)))
    }
    return (scale, res, mags)
}

func runSawSignature(_ out: String) {
    let rep = Report(out)
    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("reference").path
    for (name, nominal) in [("moog_m043", 98.10), ("moog_m057", 220.62), ("moog_m071", 495.44)] {
        let (x, rate) = readWav(here + "/" + name + ".wav")
        let s = analyseSaw(x, rate: rate, nominal: nominal)
        let sig = sawSignature(s.period)
        rep.line(String(format: "%@ f0 %.1f: plateau scale %.3f", name, s.f0, sig.scale))
        for (k, r) in sig.residual.enumerated() {
            rep.line(String(format: "   H%d: residual sin %+.4f cos %+.4f  (|H| re plateau-scaled ideal %+.2f dB)", k + 1, r.0, r.1, sig.magsDB[k]))
        }
    }
    rep.save("moogsaw_signature.txt")
}

/// HF droop: harmonic k of a high-f0 recording vs harmonic k of the 98 Hz recording (same waveform shape, so the
/// shape cancels; both normalised at their fundamentals). The difference is the output-stage frequency response
/// at k·f0. Fit a first-order low-pass corner on 1.5–16 kHz (the interface's anti-alias filter acts above ~18 kHz).
func runSawDroop(_ out: String) {
    let rep = Report(out)
    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("reference").path
    let (x0, r0) = readWav(here + "/moog_m043.wav")
    let ref = analyseSaw(x0, rate: r0, nominal: 98.10).harmonicsDB
    var pts: [(Double, Double)] = []
    for (name, nominal) in [("moog_m071", 495.44), ("moog_m084", 1049), ("moog_m096", 2096), ("moog_m115", 6256)] {
        let (x, r) = readWav(here + "/" + name + ".wav")
        let h = analyseSaw(x, rate: r, nominal: nominal)
        for k in 2...h.harmonicsDB.count {
            let f = Double(k) * h.f0
            if f >= 1500 && f <= 16000 && k <= ref.count { pts.append((f, h.harmonicsDB[k - 1] - ref[k - 1])) }
        }
    }
    var best = (fc: 0.0, err: 1e9)
    var fc = 4000.0
    while fc < 30000 {
        var e = 0.0
        for (f, d) in pts { let m = -10 * log10(1 + (f / fc) * (f / fc)); e += (m - d) * (m - d) }
        if e < best.err { best = (fc, e) }
        fc *= 1.01
    }
    rep.line(String(format: "HF droop (Voyager VCO output): first-order corner fit %.0f Hz, rms error %.2f dB over %d points",
                    best.fc, (best.err / Double(pts.count)).squareRoot(), pts.count))
    var best2 = (fc: 0.0, err: 1e9)
    fc = 4000
    while fc < 30000 {
        var e = 0.0
        for (f, d) in pts { let m = -10 * log10(1 + pow(f / fc, 4)); e += (m - d) * (m - d) }
        if e < best2.err { best2 = (fc, e) }
        fc *= 1.01
    }
    rep.line(String(format: "                                  second-order Butterworth corner fit %.0f Hz, rms error %.2f dB",
                    best2.fc, (best2.err / Double(pts.count)).squareRoot()))
    for (f, d) in pts.sorted(by: { $0.0 < $1.0 }) {
        rep.line(String(format: "   %6.0f Hz  measured %+5.1f dB  model %+5.1f dB", f, d, -10 * log10(1 + (f / best.fc) * (f / best.fc))))
    }
    rep.csv("moogsaw_droop.csv", ["hz", "measured_db"], pts.map { [$0.0, $0.1] })
    rep.save("moogsaw_droop.txt")
}
