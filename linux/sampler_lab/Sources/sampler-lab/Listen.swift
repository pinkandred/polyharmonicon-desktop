import Foundation
import PolyharmoniconCore

// Listening-test packaging for the sampler. Every folder holds ONE comparison; inside a folder every file is matched to file A by integrated loudness
// (BS.1770), never by peak or compression, so transients and dynamics keep their own differences. Nothing here ranks anything.

struct Phrase { var t: Double; var note: Int; var vel: Double; var hold: Double }

func renderPhrase(_ e: SamplerEngine, _ phrase: [Phrase], seconds: Double, rate: Double = 48000) -> ([Float], [Float]) {
    let total = Int(seconds * rate)
    var l = [Float](repeating: 0, count: total), r = l
    var buses = (0..<8).map { _ in [Float](repeating: 0, count: 256) }, sides = buses
    var pos = 0
    var on = phrase.sorted { $0.t < $1.t }
    var offs: [(Int, Int)] = []
    var gate = 1
    while pos < total {
        let n = min(256, total - pos)
        while let p = on.first, Int(p.t * rate) <= pos + n - 1 { e.noteOn(track: 0, note: p.note, velocity: p.vel, level: 1, gateId: gate); offs.append((Int((p.t + p.hold) * rate), gate)); gate += 1; on.removeFirst() }
        for (at, g) in offs where at <= pos + n { e.gateOff(g) }
        offs.removeAll { $0.0 <= pos + n }
        for t in 0..<8 { for i in 0..<256 { buses[t][i] = 0; sides[t][i] = 0 } }
        e.render(frames: n, buses: &buses, sides: &sides)
        for i in 0..<n { l[pos + i] = buses[0][i] + sides[0][i]; r[pos + i] = buses[0][i] - sides[0][i] }
        pos += n
    }
    return (l, r)
}

// ---- materials (all synthesised here: no third-party audio) ----
func lcg(_ s: inout UInt64) -> Float { s = s &* 6364136223846793005 &+ 1442695040888963407; return Float(Int64(bitPattern: s >> 11) % 2_000_001) / 1_000_000 - 1 }
func snareHit(_ n: Int) -> [Float] {
    var s: UInt64 = 7, bp = (0.0, 0.0)
    return (0..<n).map { i in
        let t = Double(i) / 48000, nz = Double(lcg(&s))
        bp.0 += 0.35 * (nz - bp.0); bp.1 += 0.35 * (bp.0 - bp.1)
        let noise = (nz - bp.1) * exp(-t / 0.07) * 0.5
        return Float(noise + 0.5 * sin(2 * Double.pi * 190 * t * (1 + 0.15 * exp(-t / 0.02))) * exp(-t / 0.09))
    }
}
func ePiano(_ n: Int, f: Double = 261.6255653) -> [Float] {
    (0..<n).map { i in let t = Double(i) / 48000
        let idx = 2.2 * exp(-t / 0.35)
        let m = sin(2 * Double.pi * f * 14 * t) * idx * exp(-t / 0.06)
        return Float(0.5 * exp(-t / 1.1) * sin(2 * Double.pi * f * t + m) + 0.18 * exp(-t / 0.25) * sin(2 * Double.pi * f * 2 * t + 0.5 * m)) }
}
func vocalAh(_ n: Int, f: Double = 220, dull: Bool = false) -> [Float] {
    var out = [Float](repeating: 0, count: n)
    let formants: [(Double, Double, Double)] = dull ? [(350, 90, 1.0), (800, 100, 0.25), (2400, 200, 0.05)] : [(800, 90, 1.0), (1150, 100, 0.7), (2900, 160, 0.4), (3900, 200, 0.2)]
    var k = 1
    while Double(k) * f < 12000 {
        let fk = Double(k) * f
        var g = 0.0; for (fc, bw, a) in formants { g += a / (1 + pow((fk - fc) / bw, 2)) }
        for i in 0..<n { let t = Double(i) / 48000; out[i] += Float(g / Double(k) * 0.9 * sin(2 * Double.pi * fk * t + Double(k))) }
        k += 1
    }
    let m = Double(out.map { abs($0) }.max() ?? 1)
    return out.enumerated().map { i, v in let t = Double(i) / 48000; return Float(Double(v) / m * 0.6 * min(1, t / 0.03) * exp(-max(0, t - 1.6) / 0.25)) }
}
func bassSaw(_ n: Int, f: Double = 55) -> [Float] {
    var lp = 0.0
    return (0..<n).map { i in let t = Double(i) / 48000
        var s = 0.0; var k = 1; while Double(k) * f < 12000 { s += sin(2 * Double.pi * Double(k) * f * t) / Double(k); k += 1 }
        let a = 0.02 + 0.28 * exp(-t / 0.4); lp += a * (s - lp); return Float(lp * 0.9 * exp(-t / 1.4)) }
}
func hatNoise(_ n: Int) -> [Float] {
    var s: UInt64 = 99, hp = 0.0, prev = 0.0
    return (0..<n).map { i in let t = Double(i) / 48000; let x = Double(lcg(&s)); hp = 0.8 * (hp + x - prev); prev = x
        return Float(hp * 0.5 * exp(-t / 0.35)) }
}
func brightSaw(_ n: Int, f: Double = 440) -> [Float] {
    (0..<n).map { i in let t = Double(i) / 48000; var s = 0.0; var k = 1
        while Double(k) * f < 22000 { s += sin(2 * Double.pi * Double(k) * f * t) / Double(k); k += 1 }
        return Float(0.35 * s * min(1, t / 0.01) * exp(-t / 1.6)) }
}
func widePad(_ n: Int, f: Double = 220) -> ([Float], [Float]) {
    var l = [Float](repeating: 0, count: n), r = l
    for (idx, det) in [(0, pow(2, 5.0 / 1200)), (1, pow(2, -5.0 / 1200))] {
        var k = 1
        while Double(k) * f * det < 9000 { for i in 0..<n { let t = Double(i) / 48000; let v = Float(0.22 / Double(k) * sin(2 * Double.pi * Double(k) * f * det * t + Double(k * (idx + 1)))); if idx == 0 { l[i] += v } else { r[i] += v } }; k += 1 }
    }
    return (l.enumerated().map { $0.element * Float(min(1, Double($0.offset) / 48000 / 0.3)) }, r.enumerated().map { $0.element * Float(min(1, Double($0.offset) / 48000 / 0.3)) })
}

struct Group { var name: String; var about: String; var files: [(String, [Float], [Float])] }

func note(_ m: Int) -> String { Theme2.names[m % 12] + "\(m / 12 - 1)" }
enum Theme2 { static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"] }

func loadWavMono(_ path: String) -> ([Float], [Float]?, Double)? {
    guard let d = FileManager.default.contents(atPath: path) else { return nil }
    let b = [UInt8](d)
    guard b.count > 44 else { return nil }
    func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
    func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
    var o = 12, ch = 1, rate = 48000, bits = 16, fmt = 1
    while o + 8 <= b.count {
        let id = String(bytes: b[o..<(o + 4)], encoding: .ascii) ?? "", sz = u32(o + 4)
        if id == "fmt " { fmt = u16(o + 8); ch = u16(o + 10); rate = u32(o + 12); bits = u16(o + 22) }
        if id == "data" {
            let bytes = bits / 8, n = min(sz, b.count - o - 8) / (bytes * ch)
            var l = [Float](repeating: 0, count: n), r = [Float](repeating: 0, count: n)
            for i in 0..<n { for c in 0..<ch {
                let p = o + 8 + (i * ch + c) * bytes
                var v: Float
                if fmt == 3 { v = Float(bitPattern: UInt32(u32(p))) } else if bits == 16 { v = Float(Int16(truncatingIfNeeded: u16(p))) / 32768 } else { var x = Int32(b[p]) | Int32(b[p + 1]) << 8 | Int32(b[p + 2]) << 16; if x & 0x800000 != 0 { x |= ~0xFFFFFF }; v = Float(x) / 8388608 }
                if c == 0 { l[i] = v } else if c == 1 { r[i] = v } } }
            return (l, ch > 1 ? r : nil, Double(rate))
        }
        o += 8 + sz + (sz & 1)
    }
    return nil
}

func runListen(out: String, extra: String) {
    let fm = FileManager.default
    try? fm.createDirectory(atPath: out, withIntermediateDirectories: true)
    var groups: [Group] = []
    let n4 = 48000 * 4
    func eng(_ sl: [SampleSlice], legacy: Bool = false, fade: Int = 0, rate: Double = 48000) -> SamplerEngine { makeEngine(sl, legacy: legacy, rate: rate, fade: fade) }
    func stereoOf(_ m: [Float]) -> ([Float], [Float]) { (m, m) }
    let rootPhrase: (Int) -> [Phrase] = { r in [Phrase(t: 0.1, note: r, vel: 0.9, hold: 1.0), Phrase(t: 1.6, note: r + 12, vel: 0.9, hold: 1.0), Phrase(t: 3.1, note: r + 24, vel: 0.9, hold: 1.0), Phrase(t: 4.6, note: r - 12, vel: 0.9, hold: 1.0)] }

    // 01 legacy vs new, four kinds of source
    for (title, src, root, longHold) in [("epiano", ePiano(n4), 60, 1.2), ("vocal", vocalAh(n4), 57, 1.4), ("snare", snareHit(n4), 60, 0.6), ("bass", bassSaw(n4), 33, 1.2)] {
        var ph = rootPhrase(root); for i in ph.indices { ph[i].hold = longHold }
        var files: [(String, [Float], [Float])] = []
        for (nm, legacy) in [("A legacy (linear read)", true), ("B new (sinc)", false)] {
            let (l, r) = renderPhrase(eng([slice(src, root: root)], legacy: legacy), ph, seconds: 6.6)
            files.append((nm, l, r))
        }
        groups.append(Group(name: "01 legacy vs new — \(title)", about: "The same recording played at its root (\(note(root))), an octave up, two octaves up, and an octave down. A is the first sampler (linear interpolation), B the new read. Listen for brightness, 'fizz' on the upward notes, and whether the new one is merely darker.", files: files))
    }
    // 02 aliasing
    for (title, src, root) in [("hi-hat noise", hatNoise(n4), 60), ("bright sawtooth", brightSaw(n4), 69)] {
        let ph = [Phrase(t: 0.1, note: root + 7, vel: 0.9, hold: 1.6), Phrase(t: 2.0, note: root + 12, vel: 0.9, hold: 1.6), Phrase(t: 3.9, note: root + 19, vel: 0.9, hold: 1.6), Phrase(t: 5.8, note: root + 24, vel: 0.9, hold: 1.6)]
        var files: [(String, [Float], [Float])] = []
        for (nm, legacy) in [("A legacy (linear read)", true), ("B new (sinc, cutoff follows the transposition)", false)] {
            let (l, r) = renderPhrase(eng([slice(src, root: root)], legacy: legacy), ph, seconds: 7.8)
            files.append((nm, l, r))
        }
        groups.append(Group(name: "02 aliasing — \(title)", about: "Content that, pitched up, would land above 24 kHz. Real instruments remove it; a plain interpolator folds it back as inharmonic 'metal' and noise. +7, +12, +19, +24 semitones. A folds back; B removes it. B is NOT made darker: in-band brightness is unchanged (see results/engine.txt, section A).", files: files))
    }
    // 03 sample-rate conversion
    do {
        let src44 = ePiano(Int(44100 * 3.6)).enumerated().map { i, v in v }      // regenerate at 44.1 kHz time base
        let s44 = (0..<Int(44100 * 3.6)).map { i -> Float in let t = Double(i) / 44100; let f = 261.6255653
            let idx = 2.2 * exp(-t / 0.35); let m = sin(2 * Double.pi * f * 14 * t) * idx * exp(-t / 0.06)
            return Float(0.5 * exp(-t / 1.1) * sin(2 * Double.pi * f * t + m) + 0.18 * exp(-t / 0.25) * sin(2 * Double.pi * f * 2 * t + 0.5 * m)) }
        _ = src44
        let ph = [Phrase(t: 0.1, note: 60, vel: 0.9, hold: 3.2)]
        var files: [(String, [Float], [Float])] = []
        for (nm, legacy) in [("A legacy (linear read)", true), ("B new (sinc)", false)] {
            let (l, r) = renderPhrase(eng([slice(s44, root: 60, rate: 44100)], legacy: legacy), ph, seconds: 3.6)
            files.append((nm, l, r))
        }
        let (l, r) = renderPhrase(eng([slice(ePiano(Int(48000 * 3.6)), root: 60)]), ph, seconds: 3.6)
        files.append(("C reference: the same sound recorded at 48 kHz", l, r))
        groups.append(Group(name: "03 sample-rate conversion", about: "A bright electric piano recorded at 44.1 kHz and played back on a 48 kHz engine at its root. The linear read droops the top end (−4.6 dB at 20 kHz) and adds images; the new read is flat to 18 kHz. C is the same sound made natively at 48 kHz.", files: files))
    }
    // 04 loop seam
    do {
        let pad = vocalAh(48000 * 3, f: 196)
        let ph = [Phrase(t: 0.1, note: 55, vel: 0.9, hold: 6.0)]
        var files: [(String, [Float], [Float])] = []
        for (nm, mode, xf) in [("A plain loop (no cross-fade)", 1, 0), ("B forward loop, 80 ms equal-power cross-fade", 1, 3840), ("C ping-pong loop", 2, 0)] {
            var s = slice(pad, root: 55); s.loopMode = mode; s.loopStart = 40000; s.loopEnd = 120000; s.crossfade = xf
            let (l, r) = renderPhrase(eng([s]), ph, seconds: 7.5)
            files.append((nm, l, r))
        }
        groups.append(Group(name: "04 loop seam", about: "A held vocal 'ah' sustained for 6 s by looping 1.7 s of it. The loop points are placed where the waveform does not line up. A clicks or buzzes once a cycle; B hides the seam; C bounces (a different texture, no seam by construction).", files: files))
    }
    // 05 velocity layers
    do {
        var soft = slice(vocalAh(48000 * 2, f: 220, dull: true), root: 57); soft.highVel = 63
        var hard = slice(vocalAh(48000 * 2, f: 220), root: 57); hard.lowVel = 64; hard.slot = 1; hard.gain = 1.0
        soft.gain = 0.55
        let ph = (0..<24).map { i in Phrase(t: 0.1 + Double(i) * 0.5, note: 57, vel: (12.0 + Double(i) * 4.8) / 127, hold: 0.4) }
        var files: [(String, [Float], [Float])] = []
        for (nm, fade) in [("A discrete layers (switch at velocity 64)", 0), ("B cross-faded layers (±8 velocity steps)", 8), ("C cross-faded layers (±16 velocity steps)", 16)] {
            let (l, r) = renderPhrase(eng([soft, hard], fade: fade), ph, seconds: 13.5)
            files.append((nm, l, r))
        }
        let (l1, r1) = renderPhrase(eng([hard]), ph, seconds: 13.5)
        files.append(("D one sample (the bright layer) only: velocity just turns it up", l1, r1))
        groups.append(Group(name: "05 velocity layers", about: "24 notes of rising velocity (12 → 122). Two recordings of the same note: a dull soft one and a bright loud one. A switches abruptly at velocity 64; B and C blend them across a window. D is what one sample can do: only loudness changes, never timbre.", files: files))
    }
    // 06/07 multisample
    do {
        func bank(_ roots: [Int]) -> SamplerEngine {
            let ranges = ZoneMapping.keyRanges(roots: roots); var sl: [SampleSlice] = []
            for (i, r) in roots.enumerated() { var s = slice(formantInstrument(440 * pow(2, Double(r - 69) / 12), n: 48000 * 3), root: r); s.slot = i; s.lowKey = ranges[i].low; s.highKey = ranges[i].high; sl.append(s) }
            return eng(sl)
        }
        func truth(_ notes: [Int], gap: Double, hold: Double) -> ([Float], [Float]) {
            var l = [Float](repeating: 0, count: Int((Double(notes.count) * gap + 1.5) * 48000))
            for (k, nt) in notes.enumerated() {
                let x = formantInstrument(440 * pow(2, Double(nt - 69) / 12), n: Int(hold * 48000))
                let a = Int((0.1 + Double(k) * gap) * 48000)
                for i in 0..<x.count where a + i < l.count { l[a + i] += x[i] * Float(min(1, Double(i) / 240) * min(1, Double(x.count - i) / 2400)) }
            }
            return (l, l)
        }
        let boundary = [50, 52, 53, 54, 55, 56, 58, 60, 62, 64, 65, 66, 67, 68, 70, 72]
        let ph6 = boundary.enumerated().map { Phrase(t: 0.1 + Double($0.offset) * 0.45, note: $0.element, vel: 0.9, hold: 0.4) }
        var f6: [(String, [Float], [Float])] = []
        let s6 = Double(boundary.count) * 0.45 + 1.5
        var (l, r) = renderPhrase(bank([48, 60, 72]), ph6, seconds: s6); f6.append(("A multisample (recordings at C3, C4, C5)", l, r))
        (l, r) = renderPhrase(bank([60]), ph6, seconds: s6); f6.append(("B one recording (C4) stretched", l, r))
        let t6 = truth(boundary, gap: 0.45, hold: 0.4); f6.append(("C ground truth: the instrument made exactly at every pitch", t6.0, t6.1))
        groups.append(Group(name: "06 multisample boundaries", about: "A fixed-formant instrument played across the zone boundaries (between C3|C4 at key 54|55 and between C4|C5 at 66|67). Listen for a jump of timbre at the boundary in A (inevitable: it is a different recording), and compare how far B drifts from C away from its single root.", files: f6))
        let chrom = Array(stride(from: 36, through: 96, by: 2))
        let ph7 = chrom.enumerated().map { Phrase(t: 0.1 + Double($0.offset) * 0.32, note: $0.element, vel: 0.9, hold: 0.28) }
        let s7 = Double(chrom.count) * 0.32 + 1.5
        var f7: [(String, [Float], [Float])] = []
        (l, r) = renderPhrase(bank([60]), ph7, seconds: s7); f7.append(("A one recording (C4) across the whole keyboard", l, r))
        (l, r) = renderPhrase(bank([36, 48, 60, 72, 84, 96]), ph7, seconds: s7); f7.append(("B multisample, a recording every octave", l, r))
        (l, r) = renderPhrase(bank(Array(stride(from: 36, through: 96, by: 6))), ph7, seconds: s7); f7.append(("C multisample, a recording every 6 semitones", l, r))
        let t7 = truth(chrom, gap: 0.32, hold: 0.28); f7.append(("D ground truth", t7.0, t7.1))
        groups.append(Group(name: "07 multisample vs one sample stretched", about: "A chromatic run C2 → C7 on a fixed-formant instrument. One recording stretched 3 octaves each way changes the formant (chipmunk / giant); every octave is already close; every 6 semitones is closer still. D is the truth. Numbers: results/engine.txt, section E.", files: f7))
    }
    // 08 AUTO SAMPLE: both renders come from the real instrument (tests/autosample.c with AUTO_LISTEN_DIR)
    func rawStereo(_ path: String) -> ([Float], [Float])? {
        guard let d = FileManager.default.contents(atPath: path), d.count > 8 else { return nil }
        let n = d.count / 8; var l = [Float](repeating: 0, count: n), r = l
        d.withUnsafeBytes { p in for i in 0..<n { l[i] = p.loadUnaligned(fromByteOffset: i * 8, as: Float.self); r[i] = p.loadUnaligned(fromByteOffset: i * 8 + 4, as: Float.self) } }
        return (l, r)
    }
    if let a = rawStereo(extra + "/source_synth.raw"), let b = rawStereo(extra + "/auto_sampled.raw") {
        groups.append(Group(name: "08 AUTO SAMPLE result", about: "The same eight-note arpeggio played by the source synthesiser (a SUB track) and by the instrument that AUTO SAMPLE built from it (3 notes x 2 velocity layers, recorded and mapped by the instrument itself, sampled every octave). A is the original, B the multisample. Listen for where the sampled version leaves the original (the stretch between sampled notes, the tail).", files: [("A the source synth", a.0, a.1), ("B the auto-sampled multisample", b.0, b.1)]))
    }
    // 09 captured web test material (made by the real PipeWire capture test) + 10 FX chain
    if let cap = loadWavMono(extra + "/captured.wav") {
        var s = slice(cap.0, root: 69, rate: cap.2); s.samplesR = cap.1
        let notes = [57, 61, 64, 69, 73, 76, 81]
        let ph = notes.enumerated().map { Phrase(t: 0.1 + Double($0.offset) * 0.7, note: $0.element, vel: 0.9, hold: 0.6) }
        var files: [(String, [Float], [Float])] = []
        for (nm, legacy) in [("A legacy (linear read)", true), ("B new (sinc)", false)] {
            let (l, r) = renderPhrase(eng([s], legacy: legacy), ph, seconds: Double(notes.count) * 0.7 + 1.5)
            files.append((nm, l, r))
        }
        var orig = cap.0 + [Float](repeating: 0, count: 24000); orig = Array(orig.prefix(Int(5 * 48000)))
        files.insert(("0 the captured clip itself (as it arrived through PipeWire)", orig, (cap.1 ?? cap.0) + [Float](repeating: 0, count: 24000)), at: 0)
        groups.append(Group(name: "09 captured from an application (PipeWire)", about: "A test application (pw-play) played a sound; the instrument captured it through PipeWire into the library, trimmed it and found its root by itself. Then it was played chromatically. This is the real capture path, not a recording of the speakers.", files: files))
    }
    // 10 through delays, reverbs and SR-1
    do {
        let ep = ePiano(n4)
        let ph = [Phrase(t: 0.1, note: 60, vel: 0.9, hold: 0.5), Phrase(t: 0.8, note: 64, vel: 0.8, hold: 0.5), Phrase(t: 1.5, note: 67, vel: 0.85, hold: 0.5), Phrase(t: 2.2, note: 72, vel: 0.9, hold: 1.0)]
        let (dl, dr) = renderPhrase(eng([slice(ep, root: 60)]), ph, seconds: 4.0)
        func pad(_ x: [Float], _ n: Int) -> [Float] { x + [Float](repeating: 0, count: n) }
        func reverb(_ id: String, mix: Double, _ l: inout [Float], _ r: inout [Float]) {
            let rv = PHReverbFamily(sampleRate: 48000); rv.prepare(mode: id)
            var p: [FXParam: Double] = [:]
            for n in fxParams("reverb", id) { if let k = FXParam.allCases.first(where: { fxParamName($0) == n }) { p[k] = fxParamDefault(mode: id, key: n) } }
            p[.mix] = mix
            var i = 0
            l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in while i < lp.count { let f = min(256, lp.count - i); rv.process(mode: id, P: { p[$0] ?? 50 }, outL: lp.baseAddress! + i, outR: rp.baseAddress! + i, frames: f); i += f } } }
        }
        func delay(_ id: String, mix: Double, _ l: inout [Float], _ r: inout [Float]) {
            let fam = PHDelayFamily(sampleRate: 48000); fam.prepare(mode: id)
            var p: [FXParam: Double] = [:]
            for n in fxParams("delay", id) { if let k = FXParam.allCases.first(where: { fxParamName($0) == n }) { p[k] = fxParamDefault(mode: id, key: n) } }
            p[.mix] = mix
            var i = 0
            l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in while i < lp.count { let f = min(256, lp.count - i); fam.process(mode: id, P: { p[$0] ?? 50 }, synced: false, bpm: 120, music: DLMusic(), outL: lp.baseAddress! + i, outR: rp.baseAddress! + i, frames: f); i += f } } }
        }
        func tape(_ l: inout [Float], _ r: inout [Float]) {
            let t = SR1Tape(); t.prepare(sampleRate: 48000)
            var i = 0
            l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in while i < lp.count { let f = min(256, lp.count - i); t.process(lp.baseAddress! + i, rp.baseAddress! + i, frames: f, sampleRate: 48000, on: true, drive: 0.4, speed: .ips15); i += f } } }
        }
        var files: [(String, [Float], [Float])] = [("A dry sampler", pad(dl, 96000), pad(dr, 96000))]
        var a = pad(dl, 96000), b = pad(dr, 96000); delay("tape2", mix: 40, &a, &b); files.append(("B → TAPE ECHO (MIX 40)", a, b))
        a = pad(dl, 96000); b = pad(dr, 96000); reverb("hall2", mix: 35, &a, &b); files.append(("C → HALL (MIX 35)", a, b))
        a = pad(dl, 96000); b = pad(dr, 96000); delay("tape2", mix: 40, &a, &b); reverb("hall2", mix: 35, &a, &b); files.append(("D → TAPE ECHO → HALL", a, b))
        a = pad(dl, 96000); b = pad(dr, 96000); reverb("hall2", mix: 35, &a, &b); delay("tape2", mix: 40, &a, &b); files.append(("E → HALL → TAPE ECHO", a, b))
        a = pad(dl, 96000); b = pad(dr, 96000); delay("tape2", mix: 40, &a, &b); reverb("hall2", mix: 35, &a, &b); tape(&a, &b); files.append(("F → TAPE ECHO → HALL → SR-1", a, b))
        groups.append(Group(name: "10 sampler through delay, reverb and SR-1", about: "An electric-piano phrase played from the sampler, through the real shipping effects. The order matters (D vs E) and SR-1 glues the whole chain (F).", files: files))
        // 11 MIX endpoints
        var f11: [(String, [Float], [Float])] = [("A MIX 0  — dry only", [], [])]
        a = pad(dl, 96000); b = pad(dr, 96000); reverb("hall2", mix: 0, &a, &b); f11[0] = ("A HALL MIX 0 — dry only", a, b)
        a = pad(dl, 96000); b = pad(dr, 96000); reverb("hall2", mix: 50, &a, &b); f11.append(("B HALL MIX 50", a, b))
        a = pad(dl, 96000); b = pad(dr, 96000); reverb("hall2", mix: 100, &a, &b); f11.append(("C HALL MIX 100 — wet ONLY (the dry attack is gone)", a, b))
        a = pad(dl, 96000); b = pad(dr, 96000); delay("tape2", mix: 0, &a, &b); f11.append(("D TAPE ECHO MIX 0 — dry only", a, b))
        a = pad(dl, 96000); b = pad(dr, 96000); delay("tape2", mix: 100, &a, &b); f11.append(("E TAPE ECHO MIX 100 — wet ONLY (no direct sound, only the echoes)", a, b))
        groups.append(Group(name: "11 MIX endpoints (zero dry bleed)", about: "IF THE CONTROL SAYS MIX, 100 % MEANS WET ONLY. In C and E the first note you hear is the effect's output, never the dry sound. (Before this pass the end of the knob still leaked dry.)", files: f11))
    }
    // ---- write, loudness-matched to file A ----
    var log = "Loudness: every file of a folder is matched to that folder's file A by BS.1770 integrated LUFS (no peak matching, no compression: transients and dynamics keep their own differences); a folder is lowered as a whole if a peak would pass -1 dBFS.\n\nfolder / file                                                                       ref LUFS   gain dB   peak dBFS\n"
    var readme = "POLYHARMONICON SAMPLER LISTENING TESTS\n======================================\n\nNothing here ranks anything. Each folder answers one question; you make the musical call.\nAll sources are synthesised by the sampler lab or made by the instrument's own capture / AUTO SAMPLE paths (no third-party audio).\nFiles are 24-bit / 48 kHz stereo WAV.\n\nHear FIRST:\n  02 aliasing ........ A vs B on the hi-hat: the metallic fizz in A is the old sampler folding frequencies back\n  01 legacy vs new ... the epiano: does B just sound darker, or cleaner? (it is not filtered: results/engine.txt section A and C)\n  07 multisample ..... A (one recording) vs C/D: the chipmunk / giant effect of stretching one recording\n  05 velocity ........ A vs B: the switch at velocity 64 against the cross-fade\n  11 MIX endpoints ... C and E: the wet-only ends of the MIX knob\n\n"
    for g in groups {
        let dir = out + "/" + g.name.replacingOccurrences(of: "/", with: "-")
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let refFile = g.files.first { !$0.1.isEmpty } ?? g.files[0]
        let ref = lufs(g.files.count > 1 && g.files[0].0.hasPrefix("0 ") ? g.files[1].1 : refFile.1, g.files.count > 1 && g.files[0].0.hasPrefix("0 ") ? g.files[1].2 : refFile.2)
        var gains: [Double] = [], scale = 1.0
        for (_, l, r) in g.files {
            let gg = pow(10, (ref - lufs(l, r)) / 20)
            let pk = Double(max(l.map { abs($0) }.max() ?? 0, r.map { abs($0) }.max() ?? 0)) * gg
            gains.append(gg); if pk > 0.891 { scale = min(scale, 0.891 / pk) }
        }
        var body = "\(g.name)\n\(String(repeating: "-", count: g.name.count))\n\(g.about)\n\nFiles:\n"
        for (i, (name, l, r)) in g.files.enumerated() {
            let gg = Float(gains[i] * scale)
            writeWav24("\(dir)/\(name.replacingOccurrences(of: "/", with: "-")).wav", l.map { $0 * gg }, r.map { $0 * gg })
            let pk = Double(max(l.map { abs($0) }.max() ?? 0, r.map { abs($0) }.max() ?? 0)) * Double(gg)
            log += String(format: "%-84@ %8.1f %9.1f %10.1f\n", "\(g.name)/\(name)" as NSString, ref + 20 * log10(scale), 20 * log10(Double(gg)), 20 * log10(max(pk, 1e-9)))
            body += "  \(name)\n"
        }
        try? body.write(toFile: dir + "/README.txt", atomically: true, encoding: .utf8)
        readme += "\(g.name)\n    \(g.about)\n\n"
    }
    try? log.write(toFile: out + "/loudness.txt", atomically: true, encoding: .utf8)
    try? readme.write(toFile: out + "/README.txt", atomically: true, encoding: .utf8)
    print("wrote \(groups.count) folders to \(out)")
}
