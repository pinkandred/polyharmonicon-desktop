import Foundation

// Dry test sources. Every one is synthesised here from first principles (no samples), 48 kHz mono, peak ≤ 0.8.
// Different sources expose different failures: impulses and rims show ringing/echo density, drums and snare show smeared
// attacks and bloom, plucks show metallic ringing, sustained notes show modulation and colour, vocal formants show
// colouration of voiced sound, bass shows low-frequency build-up, chords show muddiness.

private struct OnePole { var z = 0.0; var a: Double
    init(hz: Double, sr: Double = 48000) { a = 1 - exp(-2 * Double.pi * hz / sr) }
    mutating func lp(_ x: Double) -> Double { z += a * (x - z); return z }
    mutating func hp(_ x: Double) -> Double { z += a * (x - z); return x - z } }

private struct Reson { var y1 = 0.0, y2 = 0.0; let b0: Double, a1: Double, a2: Double
    init(f: Double, bw: Double, sr: Double = 48000) {
        let r = exp(-Double.pi * bw / sr); a1 = -2 * r * cos(2 * Double.pi * f / sr); a2 = r * r; b0 = 1 - r }
    mutating func run(_ x: Double) -> Double { let y = b0 * x - a1 * y1 - a2 * y2; y2 = y1; y1 = y; return y } }

private func norm(_ x: [Double], peak: Double = 0.8) -> [Float] {
    let m = x.map { abs($0) }.max() ?? 1
    return x.map { Float($0 / max(m, 1e-9) * peak) }
}
private func mix(_ parts: [(Int, [Double], Double)], length: Int) -> [Double] {
    var o = [Double](repeating: 0, count: length)
    for (start, sig, g) in parts { for i in 0..<sig.count where start + i < length && start + i >= 0 { o[start + i] += sig[i] * g } }
    return o
}
private struct Rng { var s: UInt64
    mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(Int64(bitPattern: s) >> 11) / Double(1 << 52) } }

func synthKick(sr: Double = 48000) -> [Double] {
    let n = Int(0.5 * sr); var ph = 0.0
    return (0..<n).map { i in let t = Double(i) / sr
        let f = 45 + 110 * exp(-t * 28); ph += 2 * Double.pi * f / sr
        return (sin(ph) * exp(-t * 7.5) + 0.35 * exp(-t * 400)) * (1 - exp(-t * 3000)) }
}
func synthSnare(seed: UInt64 = 5, sr: Double = 48000) -> [Double] {
    var r = Rng(s: seed); let n = Int(0.4 * sr)
    var hp = OnePole(hz: 1200), lp = OnePole(hz: 9000), body = Reson(f: 190, bw: 60)
    return (0..<n).map { i in let t = Double(i) / sr
        let w = lp.lp(hp.hp(r.next()))
        let tone = body.run(i == 0 ? 1.0 : 0) * 12 * exp(-t * 30)
        return (w * exp(-t * 22) * 1.4 + tone + 0.15 * w * exp(-t * 90)) * (1 - exp(-t * 4000)) }
}
func synthHat(seed: UInt64 = 8, open: Bool = false, sr: Double = 48000) -> [Double] {
    var r = Rng(s: seed); let n = Int((open ? 0.35 : 0.08) * sr)
    var hp = OnePole(hz: 6500)
    return (0..<n).map { i in let t = Double(i) / sr; return hp.hp(hp.hp(r.next())) * exp(-t * (open ? 12 : 55)) * 0.5 }
}
func synthRim(sr: Double = 48000) -> [Double] {                    // short, dry, bright: tests ringing/echo density
    var a = Reson(f: 1700, bw: 400), b = Reson(f: 520, bw: 200)
    return (0..<Int(0.06 * sr)).map { i in let t = Double(i) / sr; return (a.run(i == 0 ? 1 : 0) + b.run(i == 0 ? 1 : 0)) * 20 * exp(-t * 90) }
}
func synthPluck(f: Double, seed: UInt64 = 3, dur: Double = 2.0, brightness: Double = 0.5, sr: Double = 48000) -> [Double] {
    var r = Rng(s: seed); let p = max(2, Int(sr / f)); var buf = (0..<p).map { _ in r.next() }
    // pluck-position comb + one-pole smoothing of the excitation
    var z = 0.0; for i in 0..<p { z += brightness * 0.9 * (buf[i] - z) + 0.1 * (buf[i] - z); buf[i] = z }
    let n = Int(dur * sr); var o = [Double](repeating: 0, count: n); var idx = 0; var prev = 0.0
    for i in 0..<n { let cur = buf[idx]; o[i] = cur; buf[idx] = 0.4985 * (cur + prev); prev = cur; idx = (idx + 1) % p }
    return o
}
func synthEPiano(f: Double, dur: Double = 2.5, sr: Double = 48000) -> [Double] {   // Rhodes-ish: two FM pairs, tine + body
    let n = Int(dur * sr)
    return (0..<n).map { i in let t = Double(i) / sr
        let idx1 = 1.6 * exp(-t * 4.5) + 0.25, idx2 = 0.7 * exp(-t * 9)
        let body = sin(2 * Double.pi * f * t + idx1 * sin(2 * Double.pi * f * t)) * exp(-t * 1.3)
        let tine = sin(2 * Double.pi * f * 7 * t + idx2 * sin(2 * Double.pi * f * 14 * t)) * 0.12 * exp(-t * 6)
        return (body + tine) * (1 - exp(-t * 900)) }
}
func synthSaw(f: Double, t: Double, detune: [Double] = [0], harmonics: Int = 24) -> Double {
    var s = 0.0
    for d in detune { let ff = f * pow(2, d / 1200); var k = 1; while k <= harmonics && ff * Double(k) < 14000 { s += sin(2 * Double.pi * ff * Double(k) * t + Double(k)) / Double(k); k += 1 } }
    return s / Double(detune.count)
}
func synthPad(freqs: [Double], dur: Double, sr: Double = 48000) -> [Double] {
    let n = Int(dur * sr); var lp = [OnePole](repeating: OnePole(hz: 2400), count: 2)
    return (0..<n).map { i in let t = Double(i) / sr
        let env = min(1, t / 0.6) * min(1, max(0, (dur - t) / 0.9))
        var s = 0.0; for f in freqs { s += synthSaw(f: f, t: t, detune: [-9, 0, 8], harmonics: 14) }
        return lp[1].lp(lp[0].lp(s)) * env * 0.12 }
}
func synthBass(f: Double, dur: Double, sr: Double = 48000) -> [Double] {
    let n = Int(dur * sr); var lp = OnePole(hz: 600)
    return (0..<n).map { i in let t = Double(i) / sr
        let env = (1 - exp(-t * 600)) * exp(-t * 1.6) * min(1, max(0, (dur - t) / 0.05))
        return (lp.lp(synthSaw(f: f, t: t, harmonics: 12)) * 0.6 + sin(2 * Double.pi * f * t) * 0.8) * env }
}
func synthVoice(f0: Double, vowel: Int, dur: Double, sr: Double = 48000) -> [Double] {
    // Rosenberg glottal pulse + vibrato through 4 formant resonators (rough male/alto values)
    let forms: [[(Double, Double)]] = [[(730, 90), (1090, 110), (2440, 160), (3400, 250)],        // a
                                       [(530, 60), (1840, 100), (2480, 120), (3500, 200)],        // e
                                       [(270, 60), (2290, 90), (3010, 150), (3500, 200)],         // i
                                       [(570, 70), (840, 80), (2410, 100), (3500, 200)]]          // o
    var res = forms[vowel % 4].map { Reson(f: $0.0, bw: $0.1) }
    let n = Int(dur * sr); var ph = 0.0
    return (0..<n).map { i in let t = Double(i) / sr
        let vib = 1 + 0.008 * sin(2 * Double.pi * 5.2 * t) * min(1, t / 0.5)
        ph += f0 * vib / sr; ph -= floor(ph)
        let g = ph < 0.4 ? 0.5 * (1 - cos(Double.pi * ph / 0.4)) : (ph < 0.56 ? cos(Double.pi * (ph - 0.4) / 0.32) : 0)
        var s = 0.0; for k in 0..<res.count { s += res[k].run(g - 0.2) * [1.0, 0.7, 0.35, 0.15][k] * 6 }
        return s * min(1, t / 0.08) * min(1, max(0, (dur - t) / 0.2)) }
}

/// The named source set used by the lab and the listening tests. Value = mono samples, 48 kHz.
func makeMaterials(sr: Double = 48000) -> [(String, [Float])] {
    var out: [(String, [Float])] = []
    // impulse train: one click, then silence
    var imp = [Double](repeating: 0, count: Int(8 * sr)); imp[2400] = 1
    out.append(("impulse", norm(imp, peak: 0.9)))
    // short percussion: rim shots + hat
    let rim = synthRim()
    out.append(("percussion", norm(mix([(4800, rim, 1), (4800 + 36000, rim, 0.8), (4800 + 60000, rim, 0.9), (4800 + 72000, synthHat(), 0.6), (4800 + 96000, rim, 1)], length: Int(8 * sr)), peak: 0.8)))
    // snare: single hits and a roll
    let sn = synthSnare()
    out.append(("snare", norm(mix([(4800, sn, 1), (4800 + 72000, sn, 0.9), (4800 + 96000, sn, 0.6), (4800 + 100800, sn, 0.7), (4800 + 105600, sn, 0.8), (4800 + 110400, sn, 1.0)], length: Int(8 * sr)), peak: 0.8)))
    // drum loop: 2 bars at 110 bpm
    let beat = Int(60.0 / 110 * sr)
    var parts: [(Int, [Double], Double)] = []
    for bar in 0..<2 { for b in 0..<4 {
        let t0 = 4800 + (bar * 4 + b) * beat
        if b % 2 == 0 { parts.append((t0, synthKick(), 1)) } else { parts.append((t0, sn, 0.85)) }
        parts.append((t0, synthHat(seed: UInt64(b + 20)), 0.55)); parts.append((t0 + beat / 2, synthHat(seed: UInt64(b + 30), open: b == 3), 0.4))
        if b == 2 { parts.append((t0 + beat / 2, synthKick(), 0.7)) }
    } }
    out.append(("drums", norm(mix(parts, length: Int(8.3 * sr)), peak: 0.8)))
    // melodic pluck: a short phrase
    let notes: [(Double, Double)] = [(0.0, 196.0), (0.45, 246.94), (0.9, 293.66), (1.35, 392.0), (2.2, 329.63), (2.65, 293.66), (3.1, 246.94), (4.2, 220.0)]
    out.append(("pluck", norm(mix(notes.enumerated().map { (Int($0.element.0 * sr) + 2400, synthPluck(f: $0.element.1, seed: UInt64($0.offset + 1)), 1) }, length: Int(8 * sr)), peak: 0.75)))
    // electric piano phrase and chords
    let ep: [(Double, [Double])] = [(0, [130.81, 196.0, 246.94, 329.63]), (2.0, [110.0, 164.81, 220.0, 261.63]), (4.0, [87.31, 130.81, 174.61, 220.0])]
    out.append(("epiano", norm(mix(ep.flatMap { c in c.1.enumerated().map { (Int(c.0 * sr) + 2400 + $0.offset * 1200, synthEPiano(f: $0.element), 1) } }, length: Int(8 * sr)), peak: 0.75)))
    // sustained pad chord (Cmaj9) with release, then a second chord
    let pad1 = synthPad(freqs: [130.81, 196.0, 261.63, 329.63, 392.0, 587.33], dur: 3.2), pad2 = synthPad(freqs: [110.0, 164.81, 220.0, 261.63, 329.63, 493.88], dur: 3.2)
    out.append(("pad", norm(mix([(2400, pad1, 1), (2400 + Int(3.6 * sr), pad2, 1)], length: Int(8.5 * sr)), peak: 0.7)))
    // sparse pad notes with silence between (harmonic ghosts)
    let n1 = synthPad(freqs: [261.63], dur: 1.0), n2 = synthPad(freqs: [329.63], dur: 1.0), n3 = synthPad(freqs: [392.0], dur: 1.0)
    out.append(("sparse-notes", norm(mix([(2400, n1, 1), (2400 + Int(4.5 * sr), n2, 1), (2400 + Int(9 * sr), n3, 1)], length: Int(14 * sr)), peak: 0.7)))
    // bass line
    let bn: [(Double, Double, Double)] = [(0, 55, 0.7), (0.9, 55, 0.4), (1.8, 65.41, 0.7), (2.7, 49, 0.7), (3.6, 55, 1.2)]
    out.append(("bass", norm(mix(bn.map { (Int($0.0 * sr) + 2400, synthBass(f: $0.1, dur: $0.2 > 0.5 ? $0.2 : 0.4), 1) }, length: Int(6 * sr)), peak: 0.8)))
    // sung vowels (formant source)
    let v: [(Double, Double, Int, Double)] = [(0, 196, 0, 1.2), (1.5, 233.08, 1, 1.0), (2.8, 261.63, 3, 1.4), (4.6, 196, 2, 1.8)]
    out.append(("vocal", norm(mix(v.map { (Int($0.0 * sr) + 2400, synthVoice(f0: $0.1, vowel: $0.2, dur: $0.3), 1) }, length: Int(7.5 * sr)), peak: 0.7)))
    return out
}

func exportMaterials(_ dir: String) {
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    var lines: [String] = []
    for (name, x) in makeMaterials() {
        writeWav(dir + "/" + name + ".wav", x, x)
        lines.append(String(format: "%-14@ %5.1f s  peak %.2f  rms %.3f", name as NSString, Double(x.count) / 48000, peak(x), rms(x)))
    }
    FileManager.default.createFile(atPath: dir + "/materials.txt", contents: lines.joined(separator: "\n").data(using: .utf8))
}
