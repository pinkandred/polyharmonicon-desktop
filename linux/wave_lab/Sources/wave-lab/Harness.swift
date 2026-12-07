import Foundation
import PolyharmoniconCore

// Shared helpers: oscillator renderers for the classic bank and the new WaveBank, spectral descriptors, synthetic tables.

typealias Osc = (_ phase: Double, _ freq: Double) -> Double

/// Steady tone, `seconds` long, phase-continuous, from a per-sample closure.
func renderTone(freq: Double, seconds: Double, rate: Double = fs, startPhase: Double = 0, _ osc: Osc) -> [Float] {
    let n = Int(seconds * rate)
    var out = [Float](repeating: 0, count: n)
    var ph = startPhase
    let dt = freq / rate
    for i in 0..<n { out[i] = Float(osc(ph, freq)); ph += dt; ph -= floor(ph) }
    return out
}

func noteHz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

/// Spectral centroid (Hz, power weighted over the harmonics of f0 below `maxHz`) and harmonic RMS — one FFT, bins within
/// ±4 of each harmonic summed (Blackman–Harris main lobe).
func centroidHz(_ x: [Float], f0: Double, from a: Int, to b: Int, maxHz: Double = 20000) -> (centroid: Double, rms: Double) {
    let n = 16384
    let ps = powerSpectrum(x, from: a, to: min(b, a + n), n: n)
    let binHz = fs / Double(n)
    var num = 0.0, den = 0.0
    var k = 1
    while Double(k) * f0 <= maxHz {
        let c = Int((Double(k) * f0 / binHz).rounded())
        var p = 0.0
        for j in max(1, c - 4)...min(ps.count - 1, c + 4) { p += ps[j] }
        num += Double(k) * f0 * p; den += p
        k += 1
    }
    return (num / max(den, 1e-30), den.squareRoot())
}

/// Harmonic amplitudes (peak) of one stored cycle via a plain DFT of the cycle.
func cycleHarmonics(_ c: [Float], count: Int) -> [Double] {
    let n = c.count
    var re = c.map { Double($0) }, im = [Double](repeating: 0, count: n)
    fft(&re, &im)
    return (1...count).map { k in 2 * hypot(re[k], im[k]) / Double(n) }
}

func kweightDB(_ f: Double) -> Double {
    // BS.1770 K-weighting magnitude at f (pre-filter shelf + RLB high-pass), 48 kHz coefficients.
    func mag(_ b: [Double], _ a: [Double], _ f: Double) -> Double {
        let w = 2 * Double.pi * f / 48000
        let (c1, s1, c2, s2) = (cos(w), -sin(w), cos(2 * w), -sin(2 * w))
        let nr = b[0] + b[1] * c1 + b[2] * c2, ni = b[1] * s1 + b[2] * s2
        let dr = 1 + a[0] * c1 + a[1] * c2, di = a[0] * s1 + a[1] * s2
        return (nr * nr + ni * ni).squareRoot() / (dr * dr + di * di).squareRoot()
    }
    let sh = mag([1.53512485958697, -2.69169618940638, 1.19839281085285], [-1.69065929318241, 0.73248077421585], f)
    let hp = mag([1, -2, 1], [-1.99004745483398, 0.99007225036621], f)
    return 20 * log10(sh * hp)
}
/// K-weighted loudness (dB, arbitrary ref) of a harmonic series at f0 (peak amplitudes).
func kLoudness(_ amps: [Double], f0: Double) -> Double {
    var s = 0.0
    for (i, a) in amps.enumerated() {
        let f = Double(i + 1) * f0
        if f > 20000 { break }
        let w = pow(10, kweightDB(f) / 20)
        s += a * a * w * w / 2
    }
    return 10 * log10(max(s, 1e-30))
}

// MARK: synthetic tables (controlled test input — section 16 of the brief)

func additive(_ h: [Float], phase: [Double]? = nil, len: Int = kWavetableFrameLen) -> [Float] {
    var f = [Float](repeating: 0, count: len)
    for i in 0..<len {
        let ph = 2.0 * Double.pi * Double(i) / Double(len)
        var s = 0.0
        for (k, a) in h.enumerated() where a != 0 { s += Double(a) * sin(Double(k + 1) * ph + (phase?[k] ?? 0)) }
        f[i] = Float(s)
    }
    return WavetableDSP.conditioned(f)
}
func sawH(_ n: Int) -> [Float] { (1...n).map { 1 / Float($0) } }
func squareH(_ n: Int) -> [Float] { (1...n).map { $0 % 2 == 1 ? 1 / Float($0) : 0 } }

struct TestTable { let name: String; let wt: Wavetable }
func syntheticTables() -> [TestTable] {
    func mk(_ n: String, _ f: [[Float]]) -> TestTable { TestTable(name: n, wt: Wavetable(id: -1, name: n, frames: f, isCurated: true, dateDrawn: nil)) }
    var out: [TestTable] = []
    out.append(mk("sine>saw", [additive([1]), additive(sawH(64))]))
    out.append(mk("sine>square", [additive([1]), additive(squareH(63))]))
    out.append(mk("fund>harmonics(4)", [additive([1]), additive([1, 0.5, 0.33, 0.25]), additive(sawH(12)), additive(sawH(40))]))
    out.append(mk("odd>even", [additive(squareH(31)), additive((1...32).map { $0 % 2 == 0 ? 1 / Float($0) : 0.0 })]))
    out.append(mk("harmonic>sparse-high", [additive(sawH(24)), additive([1, 0, 0, 0, 0, 0, 0.6, 0, 0, 0, 0.5, 0, 0.4, 0, 0, 0, 0, 0, 0, 0, 0.3])]))
    func formant(_ c: Float) -> [Float] { (1...40).map { k in exp(-pow((Float(k) - c) / 2.2, 2)) / Float(k).squareRoot() + (k == 1 ? 0.5 : 0) } }
    out.append(mk("formant-sweep", [additive(formant(3)), additive(formant(8)), additive(formant(14)), additive(formant(22))]))
    // identical magnitude spectra, phase relationships differ
    let h = sawH(20)
    let ph0 = [Double](repeating: 0, count: 20)
    let phS = (0..<20).map { Double($0 + 1) * 1.2 }                 // pure time shift of the same waveform
    var rng = SystemRandomNumberGenerator(); _ = rng
    var seed: UInt64 = 12345
    let phR = (0..<20).map { _ -> Double in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) * 2 * .pi }
    out.append(mk("phase:time-shift", [additive(h, phase: ph0), additive(h, phase: phS)]))
    out.append(mk("phase:random", [additive(h, phase: ph0), additive(h, phase: phR)]))
    out.append(mk("phase:inverted", [additive(h, phase: ph0), additive(h, phase: ph0.map { $0 + .pi })]))
    // neighbouring frames that are deliberately unrelated
    var rs: UInt64 = 99
    func rnd() -> Float { rs = rs &* 6364136223846793005 &+ 1442695040888963407; return Float(rs >> 40) / Float(1 << 24) }
    out.append(mk("discontinuous", [additive((1...30).map { _ in rnd() }), additive((1...30).map { _ in rnd() }), additive((1...30).map { _ in rnd() })]))
    return out
}

/// The 16 tables every saved project was made with.
func classicLib() -> [Wavetable] { CuratedWavetables.build().filter { $0.id <= 16 } }
/// The 12 tables written for the WAVE voice.
func waveSet() -> [Wavetable] { CuratedWavetables.build().filter { $0.id > 16 && $0.id < 100 } }
