import Foundation

// Shared measurement helpers for the synth lab: FFT, windowed tone amplitude, WAV I/O, CSV output.

let fs = 48000.0

func db(_ v: Double) -> Double { 20 * log10(max(v, 1e-12)) }

func rms(_ x: [Float], _ a: Int = 0, _ b: Int? = nil) -> Double {
    let e = b ?? x.count; var s = 0.0
    guard e > a else { return 0 }
    for i in a..<e { s += Double(x[i]) * Double(x[i]) }
    return (s / Double(e - a)).squareRoot()
}

func peak(_ x: [Float]) -> Double { Double(x.map { abs($0) }.max() ?? 0) }

/// Blackman–Harris-windowed amplitude of frequency f (Hz) over x[a..<b].
func amplitude(_ x: [Float], _ f: Double, from a: Int, to b: Int, rate: Double = fs) -> Double {
    let n = b - a
    var re = 0.0, im = 0.0, wsum = 0.0
    let w0 = 2 * Double.pi * f / rate
    for i in 0..<n {
        let p = 2 * Double.pi * Double(i) / Double(n - 1)
        let w = 0.35875 - 0.48829 * cos(p) + 0.14128 * cos(2 * p) - 0.01168 * cos(3 * p)
        let v = Double(x[a + i]) * w
        re += v * cos(w0 * Double(i)); im -= v * sin(w0 * Double(i)); wsum += w
    }
    return 2 * (re * re + im * im).squareRoot() / wsum
}

/// Complex amplitude (re, im) — for phase-sensitive measurements.
func phasor(_ x: [Float], _ f: Double, from a: Int, to b: Int, rate: Double = fs) -> (Double, Double) {
    let n = b - a
    var re = 0.0, im = 0.0, wsum = 0.0
    let w0 = 2 * Double.pi * f / rate
    for i in 0..<n {
        let p = 2 * Double.pi * Double(i) / Double(n - 1)
        let w = 0.35875 - 0.48829 * cos(p) + 0.14128 * cos(2 * p) - 0.01168 * cos(3 * p)
        let v = Double(x[a + i]) * w
        re += v * cos(w0 * Double(i)); im -= v * sin(w0 * Double(i)); wsum += w
    }
    return (2 * re / wsum, 2 * im / wsum)
}

/// In-place iterative radix-2 FFT.
func fft(_ re: inout [Double], _ im: inout [Double]) {
    let n = re.count
    var j = 0
    for i in 1..<n {
        var bit = n >> 1
        while j & bit != 0 { j ^= bit; bit >>= 1 }
        j |= bit
        if i < j { re.swapAt(i, j); im.swapAt(i, j) }
    }
    var len = 2
    while len <= n {
        let ang = -2 * Double.pi / Double(len)
        let half = len / 2
        for s in stride(from: 0, to: n, by: len) {
            for k in 0..<half {
                let wr = cos(ang * Double(k)), wi = sin(ang * Double(k))
                let ur = re[s + k], ui = im[s + k]
                let vr = re[s + k + half] * wr - im[s + k + half] * wi
                let vi = re[s + k + half] * wi + im[s + k + half] * wr
                re[s + k] = ur + vr; im[s + k] = ui + vi
                re[s + k + half] = ur - vr; im[s + k + half] = ui - vi
            }
        }
        len <<= 1
    }
}

/// Averaged power spectrum (Blackman–Harris, n points, 50 % overlap); power per bin as mean-square contribution.
func powerSpectrum(_ x: [Float], from a: Int, to b: Int, n: Int = 16384) -> [Double] {
    var acc = [Double](repeating: 0, count: n / 2), frames = 0
    let win = (0..<n).map { i -> Double in let p = 2 * Double.pi * Double(i) / Double(n)
        return 0.35875 - 0.48829 * cos(p) + 0.14128 * cos(2 * p) - 0.01168 * cos(3 * p) }
    var wsum2 = 0.0
    for w in win { wsum2 += w * w }
    var s = a
    while s + n <= b {
        var re = (0..<n).map { Double(x[s + $0]) * win[$0] }, im = [Double](repeating: 0, count: n)
        fft(&re, &im)
        for k in 0..<(n / 2) { acc[k] += (re[k] * re[k] + im[k] * im[k]) * (k == 0 ? 1 : 2) / (wsum2 * Double(n)) }
        frames += 1; s += n / 2
    }
    return acc.map { $0 / Double(max(1, frames)) }
}

/// Harmonic amplitudes 1…count of a periodic signal with fundamental f0 (Hz) over x[a..<b].
func harmonics(_ x: [Float], f0: Double, count: Int, from a: Int, to b: Int, rate: Double = fs) -> [Double] {
    (1...count).map { k in Double(k) * f0 < rate / 2 ? amplitude(x, Double(k) * f0, from: a, to: b, rate: rate) : 0 }
}

/// Energy that is NOT at a harmonic of f0 (aliasing / inharmonic products), relative to total, in dB, and the
/// strongest single non-harmonic component relative to the fundamental. Bins within ±`guardBins` of a harmonic
/// (window main lobe) are treated as harmonic.
func inharmonicity(_ x: [Float], f0: Double, from a: Int, to b: Int, n: Int = 16384, maxHz: Double = 20000)
    -> (totalDB: Double, worstDB: Double, worstHz: Double) {
    let ps = powerSpectrum(x, from: a, to: b, n: n)
    let binHz = fs / Double(n)
    var harm = 0.0, other = 0.0, worst = 0.0, worstHz = 0.0
    let guardBins = 4.0
    var fund = 0.0
    for k in 1..<ps.count {
        let f = Double(k) * binHz
        if f > maxHz { break }
        let h = (f / f0).rounded()
        let near = h >= 1 && abs(f - h * f0) <= guardBins * binHz
        if near { harm += ps[k]; if h == 1 { fund += ps[k] } } else {
            other += ps[k]
            if ps[k] > worst { worst = ps[k]; worstHz = f }
        }
    }
    return (10 * log10(max(other, 1e-30) / max(harm + other, 1e-30)),
            10 * log10(max(worst, 1e-30) / max(fund, 1e-30)), worstHz)
}

/// Fundamental frequency by zero-crossing-refined autocorrelation-free method: counts rising zero crossings of the
/// DC-removed signal with linear interpolation. Good to ~0.01 cent over a few seconds for clean tones.
func measureF0(_ x: [Float], from a: Int, to b: Int, rate: Double = fs) -> Double {
    var mean = 0.0
    for i in a..<b { mean += Double(x[i]) }
    mean /= Double(b - a)
    var first = -1.0, last = -1.0, count = 0
    var prev = Double(x[a]) - mean
    for i in (a + 1)..<b {
        let v = Double(x[i]) - mean
        if prev < 0 && v >= 0 {
            let t = Double(i - 1) + (-prev) / (v - prev)
            if first < 0 { first = t } else { count += 1 }
            last = t
        }
        prev = v
    }
    guard count > 0 else { return 0 }
    return Double(count) / ((last - first) / rate)
}

// MARK: WAV

func readWav(_ path: String) -> (samples: [Float], rate: Double) {
    guard let d = FileManager.default.contents(atPath: path) else { fatalError("cannot read \(path)") }
    let b = [UInt8](d)
    func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
    func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
    var o = 12, rate = 44100.0, chans = 1, bits = 16, fmt = 1
    var out: [Float] = []
    while o + 8 <= b.count {
        let id = String(bytes: b[o..<(o + 4)], encoding: .ascii) ?? ""
        let sz = u32(o + 4)
        if id == "fmt " { fmt = u16(o + 8); chans = u16(o + 10); rate = Double(u32(o + 12)); bits = u16(o + 22) }
        if id == "data" {
            let n = min(sz, b.count - o - 8) / (bits / 8) / chans
            out.reserveCapacity(n)
            for i in 0..<n {
                let p = o + 8 + i * chans * (bits / 8)
                if fmt == 3 && bits == 32 {
                    let v = UInt32(u32(p)); out.append(Float(bitPattern: v))
                } else if bits == 16 {
                    out.append(Float(Int16(truncatingIfNeeded: u16(p))) / 32768)
                } else if bits == 24 {
                    let v = Int32(truncatingIfNeeded: (Int(b[p]) | Int(b[p + 1]) << 8 | Int(b[p + 2]) << 16) << 8) >> 8
                    out.append(Float(v) / 8388608)
                }
            }
        }
        o += 8 + sz + (sz & 1)
    }
    return (out, rate)
}

func writeWav(_ path: String, _ l: [Float], _ r: [Float]? = nil, rate: Int = 48000) {
    let r = r ?? l
    var d = Data()
    func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
    let n = min(l.count, r.count)
    d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + n * 8)); d.append(contentsOf: Array("WAVEfmt ".utf8))
    u32(16); u16(3); u16(2); u32(UInt32(rate)); u32(UInt32(rate * 8)); u16(8); u16(32)
    d.append(contentsOf: Array("data".utf8)); u32(UInt32(n * 8))
    var inter = [Float](repeating: 0, count: n * 2)
    for i in 0..<n { inter[2 * i] = l[i]; inter[2 * i + 1] = r[i] }
    inter.withUnsafeBytes { d.append(contentsOf: $0) }
    FileManager.default.createFile(atPath: path, contents: d)
}

// MARK: CSV / report

final class Report {
    let dir: String
    private var text = ""
    init(_ dir: String) {
        self.dir = dir
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }
    func line(_ s: String = "") { print(s); text += s + "\n" }
    func csv(_ name: String, _ header: [String], _ rows: [[Double]]) {
        var s = header.joined(separator: ",") + "\n"
        for r in rows { s += r.map { String(format: "%.6g", $0) }.joined(separator: ",") + "\n" }
        FileManager.default.createFile(atPath: dir + "/" + name, contents: s.data(using: .utf8))
    }
    func save(_ name: String) { FileManager.default.createFile(atPath: dir + "/" + name, contents: text.data(using: .utf8)) }
}
