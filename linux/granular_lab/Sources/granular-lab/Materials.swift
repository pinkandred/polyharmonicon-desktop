import Foundation

// Synthetic, reproducible source material for every granular experiment. Each is mono, 48 kHz, with a root pitch (the MIDI note
// the sample "is", the same notion the instrument's sample root has). No recorded files are required to reproduce a result.

struct Material { let name: String; let buf: [Float]; let rootMidi: Int; let about: String
    var rootHz: Double { 440 * pow(2, Double(rootMidi - 69) / 12) } }

struct LCG { var s: UInt64
    init(_ seed: UInt64) { s = seed }
    mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 11) / Double(1 << 53) }
    mutating func bi() -> Double { next() * 2 - 1 }
}

/// RBJ biquad, direct form I.
struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0, x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    static func bandpass(_ f: Double, q: Double) -> Biquad {
        let w = 2 * Double.pi * f / fs, al = sin(w) / (2 * q), a0 = 1 + al
        return Biquad(b0: al / a0, b1: 0, b2: -al / a0, a1: -2 * cos(w) / a0, a2: (1 - al) / a0)
    }
    static func lowpass(_ f: Double, q: Double = 0.7071) -> Biquad {
        let w = 2 * Double.pi * f / fs, al = sin(w) / (2 * q), a0 = 1 + al, c = cos(w)
        return Biquad(b0: (1 - c) / 2 / a0, b1: (1 - c) / a0, b2: (1 - c) / 2 / a0, a1: -2 * c / a0, a2: (1 - al) / a0)
    }
    static func highpass(_ f: Double, q: Double = 0.7071) -> Biquad {
        let w = 2 * Double.pi * f / fs, al = sin(w) / (2 * q), a0 = 1 + al, c = cos(w)
        return Biquad(b0: (1 + c) / 2 / a0, b1: -(1 + c) / a0, b2: (1 + c) / 2 / a0, a1: -2 * c / a0, a2: (1 - al) / a0)
    }
    mutating func p(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y; return y
    }
}

func normalize(_ x: [Float], peak pk: Float = 0.8) -> [Float] {
    let m = x.map { abs($0) }.max() ?? 1
    return m > 0 ? x.map { $0 * pk / m } : x
}

enum Materials {
    /// Sustained harmonic: detuned-unison additive saw pad on A3 with slow vibrato and an amplitude swell.
    static func pad() -> Material {
        let n = Int(4.0 * fs), f0 = 220.0
        var out = [Float](repeating: 0, count: n), r = LCG(1)
        let detunes = [-0.07, 0.0, 0.06], ph0 = (0..<3).map { _ in r.next() }
        var ph = [Double](repeating: 0, count: 3)
        for i in 0..<n {
            let t = Double(i) / fs
            let vib = 1 + 0.004 * sin(2 * .pi * 5.1 * t)
            var s = 0.0
            for v in 0..<3 {
                ph[v] += f0 * vib * pow(2, detunes[v] / 12) / fs
                let p = ph[v] + ph0[v]
                for h in 1...20 { s += sin(2 * .pi * Double(h) * p) / Double(h) * (Double(h) * f0 < 12000 ? 1.0 : 0.0) }
            }
            out[i] = Float(s * (0.35 + 0.65 * sin(.pi * t / 4)))
        }
        return Material(name: "pad", buf: normalize(out, peak: 0.7), rootMidi: 57, about: "sustained harmonic: 3-voice saw pad, A3, vibrato, swell")
    }
    /// Voice-like: glottal pulse train with 0.6 % jitter through 3 formant resonators gliding /a/ -> /i/ -> /u/.
    static func vowel() -> Material {
        let n = Int(4.0 * fs); var out = [Float](repeating: 0, count: n); var r = LCG(2)
        let f0 = 164.81   // E3
        var ph = 0.0
        var fm = [Biquad](repeating: Biquad(), count: 3)
        let forms: [[Double]] = [[800, 1150, 2900], [300, 2300, 3000], [330, 700, 2500]]
        for i in 0..<n {
            let t = Double(i) / fs, seg = min(1.999, t / 2.0), k = Int(seg), fr = seg - Double(k)
            let sm = fr * fr * (3 - 2 * fr)
            if i % 64 == 0 {
                for j in 0..<3 {
                    let f = forms[k][j] * (1 - sm) + forms[k + 1][j] * sm
                    fm[j] = Biquad.bandpass(f, q: j == 0 ? 8 : 12)
                }
            }
            let vib = 1 + 0.006 * sin(2 * .pi * 5.3 * t) + 0.003 * r.bi()
            let prev = ph; ph += f0 * vib / fs
            var src = 0.0
            if ph >= 1 { ph -= 1 }
            // Rosenberg-ish glottal pulse: smooth rise, sharp fall; derivative taken as the radiated source
            let u = ph < 0.4 ? 0.5 * (1 - cos(.pi * ph / 0.4)) : (ph < 0.55 ? cos(.pi / 2 * (ph - 0.4) / 0.15) : 0)
            let up = prev < 0.4 ? 0.5 * (1 - cos(.pi * prev / 0.4)) : (prev < 0.55 ? cos(.pi / 2 * (prev - 0.4) / 0.15) : 0)
            src = (u - up) * 40 + r.bi() * 0.02
            var y = 0.0
            for j in 0..<3 { y += fm[j].p(src) * (j == 0 ? 1.0 : (j == 1 ? 0.6 : 0.35)) }
            out[i] = Float(y * (0.85 + 0.15 * sin(2 * .pi * 0.7 * t)))
        }
        return Material(name: "vowel", buf: normalize(out, peak: 0.7), rootMidi: 52, about: "vocal/formant: glottal source, jitter, formants gliding a-i-u, E3")
    }
    /// Drums: two bars at 120 bpm (kick / snare / hats), synthesized.
    static func drums() -> Material {
        let n = Int(4.0 * fs); var out = [Float](repeating: 0, count: n); var r = LCG(3)
        func add(_ at: Double, _ f: (Double) -> Double, len: Double) {
            let a = Int(at * fs); for i in 0..<Int(len * fs) where a + i < n { out[a + i] += Float(f(Double(i) / fs)) }
        }
        for beat in 0..<8 {
            let t0 = Double(beat) * 0.5
            if beat % 4 == 0 || beat % 4 == 2 && beat >= 4 {   // kick
                var ph = 0.0
                add(t0, { t in let f = 45 + 110 * exp(-t * 28); ph += f / fs; return (sin(2 * .pi * ph) * exp(-t * 7) + (t < 0.002 ? r.bi() * 0.5 : 0)) * 0.9 }, len: 0.4)
            }
            if beat % 4 == 1 || beat % 4 == 3 {   // snare
                var bp = Biquad.bandpass(2200, q: 0.8), ph = 0.0
                add(t0, { t in ph += 185 / fs; return (bp.p(r.bi()) * 1.4 * exp(-t * 16) + sin(2 * .pi * ph) * exp(-t * 22) * 0.5) * 0.8 }, len: 0.3)
            }
            for h in 0..<2 {   // hats on the eighths
                var hp = Biquad.highpass(7000, q: 0.9)
                add(t0 + Double(h) * 0.25, { t in hp.p(r.bi()) * exp(-t * (h == 1 ? 45 : 90)) * 0.35 }, len: 0.12)
            }
        }
        return Material(name: "drums", buf: normalize(out, peak: 0.8), rootMidi: 60, about: "drums/transients: kick, snare, hats, two bars @120")
    }
    /// Noisy / inharmonic: bell-like inharmonic partials plus a band-swept noise wash.
    static func noisy() -> Material {
        let n = Int(4.0 * fs); var out = [Float](repeating: 0, count: n); var r = LCG(4)
        let ratios = [1.0, 2.76, 5.40, 8.93, 13.34], amps = [1.0, 0.7, 0.5, 0.35, 0.2]
        var bp = Biquad.bandpass(1000, q: 2)
        for i in 0..<n {
            let t = Double(i) / fs
            var s = 0.0
            for (k, ra) in ratios.enumerated() { s += amps[k] * sin(2 * .pi * 311.1 * ra * t) * exp(-t * (0.8 + Double(k) * 0.6)) }
            if i % 64 == 0 { bp = Biquad.bandpass(400 * pow(20, 0.5 + 0.5 * sin(2 * .pi * 0.3 * t)), q: 1.5) }
            out[i] = Float(s * 0.6 + bp.p(r.bi()) * 0.8)
        }
        return Material(name: "noisy", buf: normalize(out, peak: 0.7), rootMidi: 63, about: "noisy/inharmonic: bell partials (1, 2.76, 5.4…) + swept noise")
    }
    /// Bass: plucked A1 saw + sub, four notes.
    static func bass() -> Material {
        let n = Int(4.0 * fs); var out = [Float](repeating: 0, count: n)
        let notes = [55.0, 55.0, 65.41, 49.0]; var lp = Biquad.lowpass(900)
        var ph = 0.0
        for i in 0..<n {
            let t = Double(i) / fs, k = min(3, Int(t)), lt = t - Double(k)
            ph += notes[k] / fs; ph -= floor(ph)
            let env = exp(-lt * 2.2) * min(1, lt * 400)
            let saw = 2 * ph - 1
            out[i] = Float(lp.p(saw * 0.6 + sin(2 * .pi * ph) * 0.7) * env)
        }
        return Material(name: "bass", buf: normalize(out, peak: 0.8), rootMidi: 33, about: "bass: plucked A1 saw+sub, four notes")
    }
    /// Complex full-spectrum: everything at once (pad + vowel + drums + noise).
    static func full() -> Material {
        let a = pad().buf, b = vowel().buf, c = drums().buf, d = noisy().buf
        var out = [Float](repeating: 0, count: a.count)
        for i in 0..<a.count { out[i] = a[i] * 0.45 + b[i] * 0.45 + c[i] * 0.55 + d[i] * 0.3 }
        return Material(name: "full", buf: normalize(out, peak: 0.75), rootMidi: 57, about: "complex full-spectrum mix of the above")
    }
    static func sine(_ f: Double = 440, seconds: Double = 2) -> Material {
        let n = Int(seconds * fs)
        return Material(name: "sine", buf: (0..<n).map { Float(0.5 * sin(2 * .pi * f * Double($0) / fs)) },
                        rootMidi: Int((69 + 12 * log2(f / 440)).rounded()), about: "pure sine")
    }
    static func noise(seconds: Double = 4) -> Material {
        var r = LCG(5); let n = Int(seconds * fs)
        return Material(name: "white", buf: (0..<n).map { _ in Float(r.bi() * 0.5) }, rootMidi: 60, about: "white noise")
    }
    static func dc(_ v: Float = 0.5, seconds: Double = 2) -> Material {
        Material(name: "dc", buf: [Float](repeating: v, count: Int(seconds * fs)), rootMidi: 60, about: "constant 0.5")
    }
    static var all: [Material] { [pad(), vowel(), drums(), noisy(), bass(), full()] }
}
