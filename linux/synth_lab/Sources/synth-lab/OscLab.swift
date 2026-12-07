import Foundation
import PolyharmoniconCore

// Oscillator measurements: the classic voice's mip tables vs the analog voice's VCO (2× polyBLEP + measured saw
// signature + output-stage droop, decimated).

func legacyOscillator(type: Int, freq: Double, frames: Int) -> [Float] {
    var s = SubState()
    var p = SubOscParams(); p.type = type
    s.p = p; s.freq = freq; s.curSR = fs; s.phase = 0.1
    s.driftRatio = 1
    return (0..<frames).map { _ in Float(s.renderCustomOscSample(curSR: fs)) }
}

func analogOscillator(type: Int, freq: Double, frames: Int, droop: Bool = true, detune: Double = 0) -> [Float] {
    var p = SubOscParams(); p.type = type; p.vcoDetune = detune
    // a card with no calibration residue / drift, so tuning is exact for the spectrum measurements
    var card = VoiceCard(seed: 7)
    card.calCents = .init(); card.trackCents = .init(); card.thermalCommon = 0; card.thermalOwn = .init(); card.jitter = .init()
    return AnalogVoice.labOscillator(p, freq: freq, sr: fs, frames: frames, droop: droop, card: card)
}

func runOscLab(_ out: String) {
    let rep = Report(out)
    let names = ["SAW", "SQR", "TRI"]
    let pitches = [41.2, 55.0, 110, 220, 440, 880, 1760, 3520, 5000]
    rep.line("OSCILLATORS — aliasing and brightness, classic (mip tables @48k) vs analog (2x polyBLEP + droop, decimated)")
    rep.line("  alias = energy not on a harmonic, re total (dB);  worst = strongest non-harmonic line re fundamental (dB)")
    rep.line("  top = highest harmonic within 20 dB of the ideal 1/k (1/k² tri) envelope → shows where brightness stops")
    var rows: [[Double]] = []
    for type in 0..<3 {
        rep.line("  \(names[type])")
        for f in pitches {
            let n = Int(fs * 1.5)
            let L = legacyOscillator(type: type, freq: f, frames: n)
            let A = analogOscillator(type: type, freq: f, frames: n)
            let a0 = n / 3
            let il = inharmonicity(L, f0: f, from: a0, to: n)
            let ia = inharmonicity(A, f0: f, from: a0, to: n)
            func top(_ x: [Float]) -> Double {
                let nh = Int(20000 / f)
                guard nh >= 2 else { return f }
                let h = harmonics(x, f0: f, count: nh, from: a0, to: n)
                var last = 1
                for k in 1...nh {
                    let ideal = type == 2 ? (k % 2 == 1 ? 1.0 / Double(k * k) : 0) : (type == 1 && k % 2 == 0 ? 0 : 1.0 / Double(k))
                    if ideal > 0 && db(h[k - 1] / h[0]) > db(ideal) - 20 { last = k }
                }
                return Double(last) * f
            }
            let tl = top(L), ta = top(A)
            rep.line(String(format: "    %6.1f Hz  classic: alias %6.1f dB worst %6.1f dB @%5.0f Hz  top %5.0f Hz | analog: alias %6.1f dB worst %6.1f dB @%5.0f Hz  top %5.0f Hz",
                            f, il.totalDB, il.worstDB, il.worstHz, tl, ia.totalDB, ia.worstDB, ia.worstHz, ta))
            rows.append([Double(type), f, il.totalDB, il.worstDB, tl, ia.totalDB, ia.worstDB, ta])
        }
    }
    rep.csv("osc_alias.csv", ["type", "f0", "classic_alias_db", "classic_worst_db", "classic_top_hz", "analog_alias_db", "analog_worst_db", "analog_top_hz"], rows)
    // Spectrum snapshots for plotting: 110 Hz saw, both voices
    for (tag, x) in [("classic", legacyOscillator(type: 0, freq: 110, frames: 65536)), ("analog", analogOscillator(type: 0, freq: 110, frames: 65536))] {
        let ps = powerSpectrum(x, from: 0, to: 65536, n: 16384)
        var r: [[Double]] = []
        for k in stride(from: 1, to: ps.count, by: 1) { let hz = Double(k) * fs / 16384; if hz <= 24000 { r.append([hz, 10 * log10(max(ps[k], 1e-20))]) } }
        rep.csv("osc_spectrum_saw110_\(tag).csv", ["hz", "db"], r)
    }
    // One period of each analog waveform (for the plots): 220 Hz
    var wrows: [[Double]] = []
    for type in 0..<4 {
        let x = analogOscillator(type: type, freq: 220, frames: 4800)
        let per = Int(fs / 220)
        for i in 0..<(2 * per) { wrows.append([Double(type), Double(i) / fs * 1000, Double(x[2400 + i])]) }
    }
    rep.csv("osc_waveforms_220.csv", ["type", "ms", "level"], wrows)
    // Saw harmonic levels re ideal at 110 Hz, analog vs the Voyager measurement
    let xa = analogOscillator(type: 0, freq: 110, frames: 96000)
    let h = harmonics(xa, f0: 110, count: 12, from: 30000, to: 96000)
    rep.line("  analog SAW @110 Hz, harmonic re ideal 1/k (dB): " + (1..<12).map { String(format: "H%d %+.1f", $0 + 1, db(h[$0] / h[0]) - db(1 / Double($0 + 1))) }.joined(separator: "  "))
    rep.line("  (Voyager recording @98/220 Hz: H2 −1.7, H3 −2.5, H5 −3.1, H10 −2.8 — see moogsaw.txt)")
    // Tuning accuracy: exact card, several pitches
    rep.line("  Tuning (card with zero residue): measured vs requested, cents")
    var tl = ""
    for f in [55.0, 220, 880, 3520] {
        let x = analogOscillator(type: 0, freq: f, frames: 96000)
        let m = measureF0(x, from: 4800, to: 96000)
        tl += String(format: "  %.0f Hz %+.3f¢", f, 1200 * log2(m / f))
    }
    rep.line(tl)
    rep.save("osc.txt")
}
