import Foundation
import PolyharmoniconCore

// Listening-test packaging: every group shares one dry source; each file of a group is loudness-matched (ITU-R BS.1770 K-weighting,
// −70 LUFS absolute and −10 LU relative gates) to that group's DRY reference, so what differs is the delay, not the level. Where a peak
// would pass −1 dBFS the whole group comes down together. Nothing here ranks anything.

struct KBiquad { var b0, b1, b2, a1, a2: Double; var z1 = 0.0, z2 = 0.0
    mutating func run(_ x: Double) -> Double { let y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y } }

func lufs(_ l: [Float], _ r: [Float]) -> Double {
    var shelfL = KBiquad(b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285, a1: -1.69065929318241, a2: 0.73248077421585)
    var hpL = KBiquad(b0: 1.0, b1: -2.0, b2: 1.0, a1: -1.99004745483398, a2: 0.99007225036621)
    var shelfR = shelfL, hpR = hpL
    let n = min(l.count, r.count)
    var e = [Double](repeating: 0, count: n)
    for i in 0..<n {
        let a = hpL.run(shelfL.run(Double(l[i]))), b = hpR.run(shelfR.run(Double(r[i])))
        e[i] = a * a + b * b
    }
    let blk = 19200, hop = 4800
    var blocks: [Double] = []
    var s = 0
    while s + blk <= n { var acc = 0.0; for i in s..<(s + blk) { acc += e[i] }; blocks.append(acc / Double(blk)); s += hop }
    func L(_ z: Double) -> Double { -0.691 + 10 * log10(max(z, 1e-30)) }
    let abs = blocks.filter { L($0) > -70 }
    guard !abs.isEmpty else { return -100 }
    let rel = L(abs.reduce(0, +) / Double(abs.count)) - 10
    let gated = abs.filter { L($0) > rel }
    return L(gated.reduce(0, +) / Double(max(1, gated.count)))
}

func readStereo(_ path: String) -> ([Float], [Float]) {
    guard let d = FileManager.default.contents(atPath: path) else { return ([], []) }
    let b = [UInt8](d)
    var o = 12, l: [Float] = [], r: [Float] = []
    while o + 8 <= b.count {
        let id = String(bytes: b[o..<(o + 4)], encoding: .ascii) ?? ""
        let sz = Int(b[o + 4]) | Int(b[o + 5]) << 8 | Int(b[o + 6]) << 16 | Int(b[o + 7]) << 24
        if id == "data" {
            let n = sz / 8
            b.withUnsafeBufferPointer { p in
                let base = UnsafeRawPointer(p.baseAddress! + o + 8)
                for i in 0..<n { l.append(base.loadUnaligned(fromByteOffset: i * 8, as: Float.self)); r.append(base.loadUnaligned(fromByteOffset: i * 8 + 4, as: Float.self)) }
            }
        }
        o += 8 + sz
    }
    return (l, r)
}

/// 24-bit PCM stereo WAV (6 bytes a frame: a third smaller than float32, transparent for listening).
func writeWav24(_ path: String, _ l: [Float], _ r: [Float], rate: Int = 48000) {
    var d = Data()
    func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
    let n = min(l.count, r.count)
    d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + n * 6)); d.append(contentsOf: Array("WAVEfmt ".utf8))
    u32(16); u16(1); u16(2); u32(UInt32(rate)); u32(UInt32(rate * 6)); u16(6); u16(24)
    d.append(contentsOf: Array("data".utf8)); u32(UInt32(n * 6))
    var bytes = [UInt8](); bytes.reserveCapacity(n * 6)
    for i in 0..<n {
        for v in [l[i], r[i]] {
            let q = Int32(max(-8388607, min(8388607, (Double(v) * 8388607).rounded())))
            bytes.append(UInt8(truncatingIfNeeded: q)); bytes.append(UInt8(truncatingIfNeeded: q >> 8)); bytes.append(UInt8(truncatingIfNeeded: q >> 16))
        }
    }
    d.append(contentsOf: bytes)
    FileManager.default.createFile(atPath: path, contents: d)
}

// ---------------------------------------------------------------------------------------------------------------
// What the instrument knows about each source: tempo grid, scale, the notes it was played with.
// ---------------------------------------------------------------------------------------------------------------
struct SrcInfo {
    var bpm = 120
    var anchor = 0                                  // sample of a 16th-note boundary in the dry file
    var scaleMask = 0b0101_1010_1101, root = 0
    var notes: [(Int, Double)] = []                  // (sample, MIDI) of every note on
}
let majorMask = 0b1010_1011_0101
let minorMask = 0b0101_1010_1101

func srcInfo(_ name: String, _ mats: [String: [Float]], _ stemNotes: [String: [(Int, Double)]], _ stemOnset: [String: Int]) -> SrcInfo {
    var s = SrcInfo()
    func midi(_ f: Double) -> Double { 69 + 12 * log2(f / 440) }
    switch name {
    case "snare", "percussion": s.bpm = 120; s.anchor = 4800
    case "drums": s.bpm = 110; s.anchor = 4800
    case "pluck":
        s.bpm = 133; s.anchor = 2400; s.scaleMask = majorMask; s.root = 7
        let n: [(Double, Double)] = [(0.0, 196.0), (0.45, 246.94), (0.9, 293.66), (1.35, 392.0), (2.2, 329.63), (2.65, 293.66), (3.1, 246.94), (4.2, 220.0)]
        s.notes = n.map { (Int($0.0 * 48000) + 2400, midi($0.1)) }
    case "epiano":
        s.bpm = 120; s.anchor = 2400; s.scaleMask = majorMask; s.root = 0
        s.notes = [(2400, midi(130.81)), (2400 + 96000, midi(110.0)), (2400 + 192000, midi(87.31))]
    case "bass": s.bpm = 67; s.anchor = 2400; s.scaleMask = minorMask; s.root = 9
        let n: [(Double, Double)] = [(0, 55), (0.9, 55), (1.8, 65.41), (2.7, 49), (3.6, 55)]
        s.notes = n.map { (Int($0.0 * 48000) + 2400, midi($0.1)) }
    case "pad": s.scaleMask = majorMask; s.root = 0; s.notes = [(2400, midi(130.81)), (2400 + Int(3.6 * 48000), midi(110.0))]
    case "vocal": s.scaleMask = minorMask; s.root = 7
        let n: [(Double, Double)] = [(0, 196), (1.5, 233.08), (2.8, 261.63), (4.6, 196)]
        s.notes = n.map { (Int($0.0 * 48000) + 2400, midi($0.1)) }
    default:
        if name.hasPrefix("stem_") {                // rendered by the real instrument at 128 bpm, C minor; step 0 = the first sample that sounds
            let on = stemOnset[name] ?? 0
            s.bpm = 128; s.anchor = on; s.scaleMask = minorMask; s.root = 0
            s.notes = stemNotes[name] ?? []
        }
    }
    return s
}

/// Crude autocorrelation pitch estimate (60 … 800 Hz) of the 120 ms after `at` — only used to tell scale-aware modes which note a stem played.
func estimateMidi(_ x: [Float], at: Int) -> Double {
    let n = 5760, a = at + 2400
    guard a + n + 800 < x.count else { return 57 }
    var best = 0.0, bestLag = 0
    for lag in 60...800 {
        var s = 0.0, e1 = 0.0, e2 = 0.0
        for i in 0..<n { let p = Double(x[a + i]), q = Double(x[a + i + lag]); s += p * q; e1 += p * p; e2 += q * q }
        let c = s / max((e1 * e2).squareRoot(), 1e-12)
        if c > best + 0.02 { best = c; bestLag = lag }
    }
    return bestLag > 0 ? 69 + 12 * log2(48000.0 / Double(bestLag) / 440) : 57
}

// ---------------------------------------------------------------------------------------------------------------
struct Ex {
    var file: String
    var mode: String?                              // delay engine (nil = dry reference)
    var p: Params = [:]
    var mix: Double = 35
    var synced = false
    var reverb: (String, Double)? = nil            // follow the delay with a reverb (id, MIX)
    var reverbFirst = false                        // …or put it BEFORE the delay (reverb → delay)
    var tape = false                               // SR-1 on the result (15 ips, DRIVE 0.4)
    var order = 0                                  // GRANULAR window order experiment (0 shipping)
    var auto: ((Int) -> Params?)? = nil            // per-block parameter changes
    var scale = true                               // hand the scale/ref note to the effect
}

func listeningPlan() -> [(group: String, source: String, tail: Double, items: [Ex])] {
    var g: [(String, String, Double, [Ex])] = []
    let dry = Ex(file: "A dry", mode: nil)
    func kn(_ s: Double, _ lo: Double, _ hi: Double) -> Double { 100 * log(s / lo) / log(hi / lo) }
    let t1 = { (s: Double) in kn(s, 0.045, 0.70) }              // TAPE head-1 time (s) → knob
    let sl = { (ms: Double) in kn(ms / 1000, 0.020, 0.200) }    // SLAPBACK ms → knob
    let gp = { (i: Int) in Double(i) / 13 * 100 }                // GRANULAR PITCH stop → knob
    let pp = { (i: Int) in Double(i) / 9 * 100 }                 // PITCH SHIFT interval stop → knob
    let gg = { (ms: Double) in kn(ms / 1000, 0.005, 0.8) }       // GRAIN ms → knob
    let gd = { (o: Double) in kn(o, 0.2, 16) }                   // DENS overlap → knob
    let gt = { (s: Double) in 100 * (s / 4).squareRoot() }       // GRANULAR position s → knob
    func tapeP(_ f: Double, drive: Double = 35, age: Double = 25, wow: Double = 25, heads: Double = 50, time: Double = 0.27, width: Double = 40) -> Params {
        [.fback: f, .drive: drive, .age: age, .wow: wow, .heads: heads, .time: t1(time), .width: width]
    }

    // ---------------- TAPE ECHO ----------------
    for (n, s) in [("01 TAPE ECHO - clean to evolved to self-oscillation (pluck)", "pluck"), ("02 TAPE ECHO - clean to evolved to self-oscillation (snare)", "snare")] {
        g.append((n, s, 9, [dry,
            Ex(file: "B clean-ish: FBACK 18 DRIVE 10 AGE 0 WOW 0", mode: "tape2", p: tapeP(18, drive: 10, age: 0, wow: 0), mix: 35),
            Ex(file: "C defaults", mode: "tape2", p: [:], mix: 35),
            Ex(file: "D evolved: FBACK 55 DRIVE 55 AGE 50 WOW 45", mode: "tape2", p: tapeP(55, drive: 55, age: 50, wow: 45), mix: 35),
            Ex(file: "E pushed: FBACK 80 DRIVE 75 AGE 65 WOW 55", mode: "tape2", p: tapeP(80, drive: 75, age: 65, wow: 55), mix: 35),
            Ex(file: "F near oscillation: FBACK 90 DRIVE 60", mode: "tape2", p: tapeP(90, drive: 60, age: 40, wow: 40), mix: 35),
            Ex(file: "G self-oscillation: FBACK 100 (it rings on after the notes)", mode: "tape2", p: tapeP(100, drive: 60, age: 40, wow: 40), mix: 35)]))
    }
    g.append(("03 TAPE ECHO - heads and stereo (percussion)", "percussion", 5, [dry,
        Ex(file: "B HEAD 1", mode: "tape2", p: tapeP(25, heads: 0), mix: 40), Ex(file: "C HEAD 2", mode: "tape2", p: tapeP(25, heads: 17), mix: 40),
        Ex(file: "D HEADS 1+2", mode: "tape2", p: tapeP(25, heads: 50), mix: 40), Ex(file: "E HEADS 1+2+3", mode: "tape2", p: tapeP(25, heads: 100), mix: 40),
        Ex(file: "F HEADS 1+2+3 WIDTH 100 (heads cross the stereo field)", mode: "tape2", p: tapeP(25, heads: 100, width: 100), mix: 40)]))
    g.append(("04 TAPE ECHO - the machine repitches its own repeats (TIME sweep, pluck)", "pluck", 8, [dry,
        Ex(file: "B TIME swept 150 ms to 600 ms over 3 s (the repeats slide down)", mode: "tape2", p: tapeP(55, time: 0.15), mix: 40,
           auto: { b in b * 256 > 48000 * 2 ? { var q = tapeP(55, time: 0.15); let u = min(1, Double(b * 256 - 96000) / 144000); q[.time] = t1(0.15 * pow(4, u)); return q }() : nil }),
        Ex(file: "C TIME swept 600 ms to 150 ms (the repeats slide up)", mode: "tape2", p: tapeP(55, time: 0.6), mix: 40,
           auto: { b in b * 256 > 48000 * 2 ? { var q = tapeP(55, time: 0.6); let u = min(1, Double(b * 256 - 96000) / 144000); q[.time] = t1(0.6 * pow(0.25, u)); return q }() : nil }),
        Ex(file: "D steady 270 ms with WOW 0", mode: "tape2", p: tapeP(55, wow: 0), mix: 40), Ex(file: "E steady with WOW 80", mode: "tape2", p: tapeP(55, wow: 80), mix: 40)]))
    g.append(("05 TAPE ECHO - tempo-synced 1/8 and 3/16 (drums)", "drums", 5, [dry,
        Ex(file: "B synced 1/8 one head", mode: "tape2", p: tapeP(35, heads: 0, time: 0.2) .merging([.time: knobFromSyncDiv(5)]) { $1 }, mix: 35, synced: true),
        Ex(file: "C synced DOT 1/8 heads 1+2", mode: "tape2", p: tapeP(35, heads: 50).merging([.time: knobFromSyncDiv(4)]) { $1 }, mix: 35, synced: true)]))

    // ---------------- MULTI-TAP ----------------
    func mt(_ pat: Int, taps: Int = 8, shape: Double = 60, fb: Double = 20, width: Double = 60, time: Double = knobFromSyncDiv(5), swing: Double = 0) -> Params {
        [.pattern: Double(pat) / 11 * 100 + 0.01, .taps: Double(taps - 2) / 14 * 100, .shape: shape, .fback: fb, .width: width, .time: time, .swing: swing]
    }
    g.append(("06 MULTI-TAP - simple rhythm to stereo structure to polyrhythm (snare)", "snare", 6, [dry,
        Ex(file: "B EVEN 4 taps mono (WIDTH 0)", mode: "multitap2", p: mt(0, taps: 4, width: 0), mix: 40, synced: true),
        Ex(file: "C EVEN 4 taps ping-pong (WIDTH 100)", mode: "multitap2", p: mt(0, taps: 4, width: 100), mix: 40, synced: true),
        Ex(file: "D DOTTED 5 taps", mode: "multitap2", p: mt(1, taps: 5), mix: 40, synced: true),
        Ex(file: "E TRESILLO 3+3+2", mode: "multitap2", p: mt(2, taps: 6), mix: 40, synced: true),
        Ex(file: "F 3 : 4 polyrhythm (left every 4 steps, right every 3)", mode: "multitap2", p: mt(4, taps: 10, width: 100), mix: 40, synced: true),
        Ex(file: "G 5 : 4 polyrhythm", mode: "multitap2", p: mt(5, taps: 10, width: 100), mix: 40, synced: true)]))
    g.append(("07 MULTI-TAP - patterns on a pluck phrase", "pluck", 6, [dry,
        Ex(file: "B SON CLAVE 3-2", mode: "multitap2", p: mt(3, taps: 8), mix: 38, synced: true), Ex(file: "C SWUNG", mode: "multitap2", p: mt(10, taps: 10), mix: 38, synced: true),
        Ex(file: "D ACCEL (a ricochet)", mode: "multitap2", p: mt(6, taps: 10, time: knobFromSyncDiv(3)), mix: 38, synced: true),
        Ex(file: "E BOUNCE", mode: "multitap2", p: mt(8, taps: 12, time: knobFromSyncDiv(3)), mix: 38, synced: true),
        Ex(file: "F GOLDEN (Fibonacci spacing)", mode: "multitap2", p: mt(9, taps: 8, time: knobFromSyncDiv(7)), mix: 38, synced: true),
        Ex(file: "G SCATTER", mode: "multitap2", p: mt(11, taps: 10), mix: 38, synced: true)]))
    g.append(("08 MULTI-TAP - shape, feedback, swing (drums)", "drums", 6, [dry,
        Ex(file: "B SHAPE RISE (taps swell)", mode: "multitap2", p: mt(0, taps: 6, shape: 5), mix: 35, synced: true),
        Ex(file: "C SHAPE FLAT", mode: "multitap2", p: mt(0, taps: 6, shape: 50), mix: 35, synced: true),
        Ex(file: "D SHAPE DROP", mode: "multitap2", p: mt(0, taps: 6, shape: 95), mix: 35, synced: true),
        Ex(file: "E whole-pattern FEEDBACK 55 (the pattern repeats)", mode: "multitap2", p: mt(2, taps: 3, fb: 55), mix: 35, synced: true),
        Ex(file: "F SWING 80 on EVEN", mode: "multitap2", p: mt(0, taps: 8, swing: 80), mix: 35, synced: true)]))
    g.append(("09 MULTI-TAP - the old MULTI-TAP v1 against the new (percussion)", "percussion", 5, [dry,
        Ex(file: "B MULTI-TAP v1 defaults", mode: "multitap", mix: 35, synced: true), Ex(file: "C MULTI-TAP new EVEN 3 taps, same spacing", mode: "multitap2", p: mt(0, taps: 3), mix: 35, synced: true),
        Ex(file: "D PING-PONG (old)", mode: "pingpong", mix: 35, synced: true)]))

    // ---------------- SLAPBACK ----------------
    func slap(_ ms: Double, _ fb: Double = 10, tone: Double = 42, width: Double = 50, punch: Double = 40) -> Params { [.time: sl(ms), .fback: fb, .tone: tone, .width: width, .punch: punch] }
    for (n, s) in [("10 SLAPBACK - dry to size to obvious slap (snare)", "snare"), ("11 SLAPBACK - drums", "drums"), ("12 SLAPBACK - pluck", "pluck"), ("13 SLAPBACK - vocal formants", "vocal"),
                   ("14 SLAPBACK - bass", "bass"), ("15 SLAPBACK - chords (e-piano)", "epiano")] {
        g.append((n, s, 3, [dry,
            Ex(file: "B subtle size: 28 ms MIX 18", mode: "slap2", p: slap(28, 0, punch: 20), mix: 18),
            Ex(file: "C doubling: 38 ms MIX 25", mode: "slap2", p: slap(38, 0), mix: 25),
            Ex(file: "D slap: 95 ms defaults", mode: "slap2", p: [:], mix: 30),
            Ex(file: "E obvious slap: 140 ms REGEN 40 MIX 40", mode: "slap2", p: slap(140, 40, punch: 60), mix: 40),
            Ex(file: "F old SLAPBACK v1 (95 ms)", mode: "slapback", p: [.time: (0.095 - 0.04) / 0.08 * 100, .fback: 10, .tone: 42], mix: 30)]))
    }
    g.append(("16 SLAPBACK - the precedence region: 15 to 90 ms (pluck)", "pluck", 3, [dry,
        Ex(file: "B 20 ms", mode: "slap2", p: slap(20, 0), mix: 30), Ex(file: "C 32 ms", mode: "slap2", p: slap(32, 0), mix: 30), Ex(file: "D 48 ms", mode: "slap2", p: slap(48, 0), mix: 30),
        Ex(file: "E 70 ms", mode: "slap2", p: slap(70, 0), mix: 30), Ex(file: "F 110 ms", mode: "slap2", p: slap(110, 0), mix: 30)]))
    g.append(("17 SLAPBACK - WIDTH and PUNCH (snare)", "snare", 3, [dry,
        Ex(file: "B WIDTH 0 (mono slap)", mode: "slap2", p: slap(80, 0, width: 0), mix: 30), Ex(file: "C WIDTH 100 (decorrelated)", mode: "slap2", p: slap(80, 0, width: 100), mix: 30),
        Ex(file: "D PUNCH 0", mode: "slap2", p: slap(80, 0, punch: 0), mix: 30), Ex(file: "E PUNCH 100", mode: "slap2", p: slap(80, 0, punch: 100), mix: 30)]))

    // ---------------- REVERSE ----------------
    func rv(div: Int, fb: Double = 25, blend: Double = 40, width: Double = 25, tone: Double = 50) -> Params { [.time: knobFromSyncDiv(div), .fback: fb, .blend: blend, .width: width, .tone: tone] }
    g.append(("18 REVERSE - an isolated transient (snare, synced 1/4)", "snare", 4, [dry,
        Ex(file: "B 1/4 window, FBACK 0", mode: "reverse2", p: rv(div: 3, fb: 0, width: 0), mix: 45, synced: true),
        Ex(file: "C 1/8 window", mode: "reverse2", p: rv(div: 5, fb: 0, width: 0), mix: 45, synced: true),
        Ex(file: "D 1/2 window", mode: "reverse2", p: rv(div: 1, fb: 0, width: 0), mix: 45, synced: true),
        Ex(file: "E 1/4 window, FBACK 55 (reversed echoes repeat)", mode: "reverse2", p: rv(div: 3, fb: 55, width: 0), mix: 45, synced: true),
        Ex(file: "F 1/4 window, free-running (not on the grid)", mode: "reverse2", p: [.time: kn(0.5, 0.08, 2.0), .fback: 0, .width: 0], mix: 45)]))
    g.append(("19 REVERSE - melody (pluck)", "pluck", 5, [dry,
        Ex(file: "B 1/4 synced", mode: "reverse2", p: rv(div: 3, fb: 15), mix: 45, synced: true), Ex(file: "C 1/8 synced", mode: "reverse2", p: rv(div: 5, fb: 15), mix: 45, synced: true),
        Ex(file: "D 1/2 synced, BLEND 80 (smoother seams)", mode: "reverse2", p: rv(div: 1, fb: 15, blend: 80), mix: 45, synced: true),
        Ex(file: "E 1/4 synced, WIDTH 100 (right channel staggered)", mode: "reverse2", p: rv(div: 3, fb: 15, width: 100), mix: 45, synced: true)]))
    g.append(("20 REVERSE - tempo-synchronised phrase (drums)", "drums", 5, [dry,
        Ex(file: "B 1/4 on the grid", mode: "reverse2", p: rv(div: 3, fb: 0, width: 0), mix: 40, synced: true), Ex(file: "C 1/2 on the grid", mode: "reverse2", p: rv(div: 1, fb: 0, width: 0), mix: 40, synced: true),
        Ex(file: "D 1/4 + feedback 50", mode: "reverse2", p: rv(div: 3, fb: 50), mix: 40, synced: true)]))
    g.append(("21 REVERSE - chords (e-piano) and swells", "epiano", 6, [dry,
        Ex(file: "B 1/2 window", mode: "reverse2", p: rv(div: 1, fb: 0, blend: 60, width: 0), mix: 45, synced: true),
        Ex(file: "C 1/1 window (a bar: whole chords return backwards)", mode: "reverse2", p: rv(div: 0, fb: 0, blend: 60, width: 0), mix: 45, synced: true),
        Ex(file: "D 1/2 window FBACK 45", mode: "reverse2", p: rv(div: 1, fb: 45, blend: 60), mix: 45, synced: true),
        Ex(file: "E TONE darker", mode: "reverse2", p: rv(div: 1, fb: 0, blend: 60, tone: 20), mix: 45, synced: true)]))

    // ---------------- PITCH SHIFT ----------------
    func ps(_ iv: Int, chain: Double = 50, fb: Double = 55, time: Double = 0.25, damp: Double = 35, width: Double = 50) -> Params {
        [.pitch: pp(iv), .chain: chain, .fback: fb, .time: kn(time, 0.1, 1.0), .damp: damp, .width: width]
    }
    g.append(("22 PITCH SHIFT - upward and downward intervals (pluck)", "pluck", 5, [dry,
        Ex(file: "B OCT-", mode: "pitch2", p: ps(0, chain: 10, fb: 30), mix: 40), Ex(file: "C 5TH-", mode: "pitch2", p: ps(1, chain: 10, fb: 30), mix: 40), Ex(file: "D 4TH+", mode: "pitch2", p: ps(5, chain: 10, fb: 30), mix: 40),
        Ex(file: "E 5TH+", mode: "pitch2", p: ps(6, chain: 10, fb: 30), mix: 40), Ex(file: "F OCT+", mode: "pitch2", p: ps(7, chain: 10, fb: 30), mix: 40), Ex(file: "G 3RD+ (major)", mode: "pitch2", p: ps(4, chain: 10, fb: 30), mix: 40)]))
    g.append(("23 PITCH SHIFT - generations: every pass adds the interval (pluck)", "pluck", 6, [dry,
        Ex(file: "B STACK 5TH+ (echo n is n fifths up)", mode: "pitch2", p: ps(6, chain: 50, fb: 70), mix: 40), Ex(file: "C STACK 4TH+", mode: "pitch2", p: ps(5, chain: 50, fb: 70), mix: 40),
        Ex(file: "D STACK 5TH- (descending)", mode: "pitch2", p: ps(1, chain: 50, fb: 70), mix: 40), Ex(file: "E STACK OCT-", mode: "pitch2", p: ps(0, chain: 50, fb: 70), mix: 40),
        Ex(file: "F FIXED OCT+ (every echo the same interval)", mode: "pitch2", p: ps(7, chain: 10, fb: 70), mix: 40), Ex(file: "G ALT 5TH+ (up then home, ping-pong)", mode: "pitch2", p: ps(6, chain: 90, fb: 70), mix: 40)]))
    g.append(("24 PITCH SHIFT - split ± and stereo (e-piano chords)", "epiano", 6, [dry,
        Ex(file: "B OCT± (left up, right down)", mode: "pitch2", p: ps(8, chain: 10, fb: 35), mix: 40), Ex(file: "C 5TH± (left a fifth up, right a fourth down)", mode: "pitch2", p: ps(9, chain: 10, fb: 35), mix: 40),
        Ex(file: "D OCT± STACK (the two sides diverge)", mode: "pitch2", p: ps(8, chain: 50, fb: 60), mix: 40), Ex(file: "E 5TH+ STACK, WIDTH 100", mode: "pitch2", p: ps(6, chain: 50, fb: 55, width: 100), mix: 40)]))
    g.append(("25 PITCH SHIFT - drums and bass: transient and low register", "drums", 5, [dry,
        Ex(file: "B OCT- on drums", mode: "pitch2", p: ps(0, chain: 10, fb: 30), mix: 35), Ex(file: "C 5TH+ on drums", mode: "pitch2", p: ps(6, chain: 10, fb: 30), mix: 35), Ex(file: "D OCT+ STACK on drums (a ladder of hits)", mode: "pitch2", p: ps(7, chain: 50, fb: 55), mix: 35)]))
    g.append(("26 PITCH SHIFT against SHIMMER (pluck): discrete echoes vs a diffuse tail", "pluck", 8, [dry,
        Ex(file: "B PITCH SHIFT STACK OCT+ (discrete echoes)", mode: "pitch2", p: ps(7, chain: 50, fb: 60), mix: 40),
        Ex(file: "C SHIMMER OCT+ (reverb tail climbs)", mode: nil, mix: 40, reverb: ("shimmer2", 40)),
        Ex(file: "D PITCH SHIFT then SHIMMER", mode: "pitch2", p: ps(7, chain: 50, fb: 45), mix: 30, reverb: ("shimmer2", 30))]))

    // ---------------- GRANULAR ----------------
    func gr(time: Double = 0.25, grain: Double = 80, o: Double = 2, pitch: Int = 3, dir: Double = 0, scatter: Double = 15, fb: Double = 0, shape: Double = 40, width: Double = 40, freeze: Double = 0, damp: Double = 0) -> Params {
        [.time: gt(time), .grain: gg(grain), .dens: gd(o), .pitch: gp(pitch), .dir: dir, .scatter: scatter, .fback: fb, .shape: shape, .width: width, .freeze: freeze, .damp: damp]
    }
    for (n, s) in [("27 GRANULAR - the progression: normal, pitched, reversed, pitched + reversed (pluck)", "pluck"), ("28 GRANULAR - the progression (e-piano chords)", "epiano")] {
        g.append((n, s, 5, [dry,
            Ex(file: "B normal grains (recognisable: a delayed, slightly scattered copy)", mode: "gran2", p: gr(time: 0.3), mix: 45),
            Ex(file: "C pitched grains: 5TH+", mode: "gran2", p: gr(time: 0.3, pitch: 5), mix: 45),
            Ex(file: "D pitched grains: OCT-", mode: "gran2", p: gr(time: 0.3, pitch: 0), mix: 45),
            Ex(file: "E reversed grains", mode: "gran2", p: gr(time: 0.55, grain: 160, dir: 100, shape: 70), mix: 45),
            Ex(file: "F pitch-shifted reversed grains: OCT+ and reversed", mode: "gran2", p: gr(time: 0.6, grain: 160, pitch: 6, dir: 100, shape: 70), mix: 45),
            Ex(file: "G alternating direction (DIR 50) and 5TH set", mode: "gran2", p: gr(time: 0.45, grain: 120, pitch: 9, dir: 50), mix: 45)]))
    }
    g.append(("29 GRANULAR - rhythmic fragmentation, tempo-synced (drums)", "drums", 4, [dry,
        Ex(file: "B 1/16 grains, one per step, 1/8 back", mode: "gran2", p: gr(time: 0.3, grain: 125, o: 1, scatter: 0, shape: 70).merging([.time: knobFromSyncDiv(5), .grain: gg(131)]) { $1 }, mix: 50, synced: true),
        Ex(file: "C same, every other grain reversed", mode: "gran2", p: gr(time: 0.3, grain: 125, o: 1, dir: 50, scatter: 0, shape: 70).merging([.time: knobFromSyncDiv(5), .grain: gg(131)]) { $1 }, mix: 50, synced: true),
        Ex(file: "D same, grains an octave up", mode: "gran2", p: gr(time: 0.3, grain: 125, o: 1, pitch: 6, scatter: 0, shape: 70).merging([.time: knobFromSyncDiv(5), .grain: gg(131)]) { $1 }, mix: 50, synced: true),
        Ex(file: "E 1/8 grains, 1/4 back, reversed, scatter 25", mode: "gran2", p: gr(time: 0.5, grain: 250, o: 1, dir: 100, scatter: 25, shape: 70).merging([.time: knobFromSyncDiv(3), .grain: gg(273)]) { $1 }, mix: 50, synced: true)]))
    g.append(("30 GRANULAR - from fragments to a cloud (DENS and SCATTER, pluck)", "pluck", 6, [dry,
        Ex(file: "B fragments: DENS x0.6 GRAIN 90", mode: "gran2", p: gr(time: 0.3, grain: 90, o: 0.6, scatter: 10, shape: 60), mix: 50),
        Ex(file: "C stream: DENS x2.5", mode: "gran2", p: gr(time: 0.3, grain: 90, o: 2.5, scatter: 20), mix: 50),
        Ex(file: "D thick: DENS x6, SCATTER 50, width 80", mode: "gran2", p: gr(time: 0.4, grain: 110, o: 6, scatter: 50, width: 80), mix: 50),
        Ex(file: "E cloud: DENS x14, GRAIN 200, SCATTER 80, CHROMA", mode: "gran2", p: gr(time: 0.8, grain: 200, o: 14, pitch: 13, scatter: 80, width: 100), mix: 50)]))
    g.append(("31 GRANULAR - project-scale pitch (pluck in G major)", "pluck", 5, [dry,
        Ex(file: "B SCALE: random diatonic degrees relative to the note just played", mode: "gran2", p: gr(time: 0.3, grain: 140, o: 1.2, pitch: 10, scatter: 25), mix: 50),
        Ex(file: "C ARP up: the scale triad climbs, grain by grain", mode: "gran2", p: gr(time: 0.3, grain: 130, o: 1.0, pitch: 11, scatter: 0, shape: 60), mix: 50),
        Ex(file: "D ARP down", mode: "gran2", p: gr(time: 0.3, grain: 130, o: 1.0, pitch: 12, scatter: 0, shape: 60), mix: 50),
        Ex(file: "E for contrast: CHROMA (any semitone, ignores the key)", mode: "gran2", p: gr(time: 0.3, grain: 140, o: 1.2, pitch: 13, scatter: 25), mix: 50)]))
    g.append(("32 GRANULAR - feedback: a note becomes a backward, pitched memory of itself (e-piano)", "epiano", 9, [dry,
        Ex(file: "B FBACK 40, forward unison", mode: "gran2", p: gr(time: 0.4, grain: 120, o: 2.5, scatter: 10, fb: 40), mix: 40),
        Ex(file: "C FBACK 70, 5TH+ (each generation another fifth)", mode: "gran2", p: gr(time: 0.4, grain: 120, o: 2.5, pitch: 5, scatter: 10, fb: 70, damp: 30), mix: 40),
        Ex(file: "D FBACK 70, reversed", mode: "gran2", p: gr(time: 0.6, grain: 200, o: 2.5, dir: 100, scatter: 10, fb: 70, shape: 70, damp: 30), mix: 40),
        Ex(file: "E FBACK 80, OCT- and reversed (a slow backward descent)", mode: "gran2", p: gr(time: 0.6, grain: 200, o: 2.5, pitch: 0, dir: 100, scatter: 10, fb: 80, shape: 70, damp: 40), mix: 40)]))
    g.append(("33 GRANULAR - freeze and extreme transformation (e-piano)", "epiano", 10, [dry,
        Ex(file: "B FREEZE at 3 s: the history is held while the grains play", mode: "gran2", p: gr(time: 0.5, grain: 180, o: 3, scatter: 30), mix: 50,
           auto: { b in b * 256 > 48000 * 3 ? { var q = gr(time: 0.5, grain: 180, o: 3, scatter: 30); q[.freeze] = 100; return q }() : nil }),
        Ex(file: "C frozen, 5TH set grains, reversed half", mode: "gran2", p: gr(time: 0.8, grain: 260, o: 5, pitch: 9, dir: 50, scatter: 50, width: 90), mix: 55,
           auto: { b in b * 256 > 48000 * 3 ? { var q = gr(time: 0.8, grain: 260, o: 5, pitch: 9, dir: 50, scatter: 50, width: 90); q[.freeze] = 100; return q }() : nil }),
        Ex(file: "D extreme: DENS x16 GRAIN 600 CHROMA SCATTER 100 FBACK 60", mode: "gran2", p: gr(time: 1.5, grain: 600, o: 16, pitch: 13, dir: 50, scatter: 100, fb: 60, width: 100, damp: 40), mix: 60)]))
    g.append(("34 GRANULAR - order of operations (pluck): window in source time vs output time", "pluck", 4, [dry,
        Ex(file: "B shipping: capture - window - reverse - pitch (reversed climax kept)", mode: "gran2", p: gr(time: 0.45, grain: 180, o: 1.5, pitch: 6, dir: 100, scatter: 0, shape: 85), mix: 50),
        Ex(file: "C alternative: window in output time (the climax of each reversed grain is windowed down)", mode: "gran2", p: gr(time: 0.45, grain: 180, o: 1.5, pitch: 6, dir: 100, scatter: 0, shape: 85), mix: 50, order: 1)]))
    for (n, s) in [("35 QUANTA into GRANULAR (the real instrument's QUANTA voice)", "stem_gran"), ("36 ANALOG through the six", "stem_sub"), ("37 PRISM through the six", "stem_fm"), ("38 FLOW through the six", "stem_wave")] {
        var items = [dry,
            Ex(file: "B TAPE ECHO", mode: "tape2", p: [:], mix: 35), Ex(file: "C MULTI-TAP", mode: "multitap2", p: mt(2, taps: 6), mix: 35, synced: true),
            Ex(file: "D SLAPBACK", mode: "slap2", p: [:], mix: 30), Ex(file: "E REVERSE 1/4", mode: "reverse2", p: rv(div: 3), mix: 40, synced: true),
            Ex(file: "F PITCH SHIFT STACK 5TH+", mode: "pitch2", p: ps(6, chain: 50, fb: 55), mix: 35), Ex(file: "G GRANULAR defaults", mode: "gran2", p: gr(time: 0.3), mix: 45)]
        if s == "stem_gran" { items += [
            Ex(file: "H GRANULAR reversed 160 ms OCT+", mode: "gran2", p: gr(time: 0.6, grain: 160, pitch: 6, dir: 100, shape: 70), mix: 50),
            Ex(file: "I GRANULAR SCALE degrees (C minor)", mode: "gran2", p: gr(time: 0.3, grain: 150, o: 1.2, pitch: 10, scatter: 25), mix: 50),
            Ex(file: "J GRANULAR cloud + freeze", mode: "gran2", p: gr(time: 0.8, grain: 300, o: 8, pitch: 9, dir: 50, scatter: 60, fb: 40, width: 90), mix: 55)] }
        g.append((n, s, 7, items))
    }
    // ---------------- with reverbs and SR-1 ----------------
    g.append(("39 delay into reverb (pluck): ordering and tail", "pluck", 8, [dry,
        Ex(file: "B TAPE ECHO into HALL", mode: "tape2", p: [:], mix: 35, reverb: ("hall2", 25)), Ex(file: "C PITCH SHIFT STACK into PLATE", mode: "pitch2", p: ps(7, chain: 50, fb: 50), mix: 35, reverb: ("plate2", 25)),
        Ex(file: "D GRANULAR into SHIMMER", mode: "gran2", p: gr(time: 0.3, pitch: 5), mix: 45, reverb: ("shimmer2", 30)), Ex(file: "E REVERSE into HALL (reverse-reverb swell)", mode: "reverse2", p: rv(div: 3, fb: 0), mix: 45, synced: true, reverb: ("hall2", 35)),
        Ex(file: "F SLAPBACK into SPRING", mode: "slap2", p: [:], mix: 30, reverb: ("spring2", 30)), Ex(file: "G MULTI-TAP into HALL", mode: "multitap2", p: mt(2, taps: 6), mix: 35, synced: true, reverb: ("hall2", 25))]))
    g.append(("40 reverb into delay (pluck): the other order", "pluck", 8, [dry,
        Ex(file: "B HALL into TAPE ECHO", mode: "tape2", p: [:], mix: 35, reverb: ("hall2", 25), reverbFirst: true), Ex(file: "C PLATE into PITCH SHIFT", mode: "pitch2", p: ps(7, chain: 50, fb: 50), mix: 35, reverb: ("plate2", 25), reverbFirst: true),
        Ex(file: "D SHIMMER into GRANULAR (the tail is fractured)", mode: "gran2", p: gr(time: 0.3, pitch: 5), mix: 45, reverb: ("shimmer2", 30), reverbFirst: true), Ex(file: "E HALL into REVERSE", mode: "reverse2", p: rv(div: 3, fb: 0), mix: 45, synced: true, reverb: ("hall2", 35), reverbFirst: true)]))
    g.append(("41 delay and SR-1 (drums)", "drums", 5, [
        Ex(file: "A TAPE ECHO SR-1 OFF", mode: "tape2", p: [:], mix: 35), Ex(file: "B TAPE ECHO SR-1 ON", mode: "tape2", p: [:], mix: 35, tape: true),
        Ex(file: "C MULTI-TAP SR-1 OFF", mode: "multitap2", p: mt(2, taps: 6), mix: 35, synced: true), Ex(file: "D MULTI-TAP SR-1 ON", mode: "multitap2", p: mt(2, taps: 6), mix: 35, synced: true, tape: true),
        Ex(file: "E GRANULAR SR-1 OFF", mode: "gran2", p: gr(time: 0.3), mix: 45), Ex(file: "F GRANULAR SR-1 ON", mode: "gran2", p: gr(time: 0.3), mix: 45, tape: true)]))
    g.append(("42 delay, reverb and SR-1 together (e-piano)", "epiano", 8, [
        Ex(file: "A PITCH SHIFT then SHIMMER", mode: "pitch2", p: ps(6, chain: 50, fb: 50), mix: 35, reverb: ("shimmer2", 30)),
        Ex(file: "B the same through SR-1", mode: "pitch2", p: ps(6, chain: 50, fb: 50), mix: 35, reverb: ("shimmer2", 30), tape: true),
        Ex(file: "C GRANULAR then HALL", mode: "gran2", p: gr(time: 0.4, pitch: 5, fb: 40), mix: 45, reverb: ("hall2", 25)),
        Ex(file: "D the same through SR-1", mode: "gran2", p: gr(time: 0.4, pitch: 5, fb: 40), mix: 45, reverb: ("hall2", 25), tape: true)]))
    return g.map { (group: $0.0, source: $0.1, tail: $0.2, items: $0.3) }
}

func safe(_ s: String) -> String { s.replacingOccurrences(of: "/", with: "-") }

func srcFor(_ name: String, _ mats: [String: [Float]], _ stems: String) -> ([Float], [Float]) {
    if let m = mats[name] { return (m, m) }
    return readStereo("\(stems)/\(name).wav")
}

func renderEx(_ ex: Ex, _ dl: [Float], _ dr: [Float], tail: Int, info: SrcInfo) -> ([Float], [Float]) {
    var l = dl + silence(tail), r = dr + silence(tail)
    func applyReverb(_ id: String, _ mix: Double) {
        let rv = PHReverbFamily(sampleRate: 48000); rv.prepare(mode: id)
        var p: [FXParam: Double] = [:]
        for n in fxParams("reverb", id) { if let k = FXParam.allCases.first(where: { fxParamName($0) == n }) { p[k] = fxParamDefault(mode: id, key: n) } }
        p[.mix] = mix
        var i = 0
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            while i < lp.count { let f = min(256, lp.count - i); rv.process(mode: id, P: { p[$0] ?? 50 }, outL: lp.baseAddress! + i, outR: rp.baseAddress! + i, frames: f); i += f } } }
    }
    if let (id, mix) = ex.reverb, ex.reverbFirst { applyReverb(id, mix) }
    if let mode = ex.mode {
        var p = defaultParams(mode); for (k, v) in ex.p { p[k] = v }; p[.mix] = ex.mix
        var rig = Rig(); rig.synced = ex.synced; rig.bpm = info.bpm
        let anchor = Int64(warmSamples + info.anchor)
        let s16 = 48000.0 * 60 / Double(info.bpm) / 4
        let useScale = ex.scale
        rig.music = { t in
            var m = DLMusic(); m.running = true; m.gridAnchor = anchor; m.samplesPer16th = s16; m.sampleTime = t
            if useScale {
                m.scaleMask = info.scaleMask; m.rootPC = info.root
                let local = Int(t) - warmSamples
                for n in info.notes where n.0 <= local { m.refNote = n.1 }
            }
            return m
        }
        DLLab.granOrder = ex.order
        let o = runDelay(mode, p, l, r, rig: rig, warm: warmSamples, ctl: ex.auto.map { f in { b in
            guard let q = f(b) else { return nil }
            var z = defaultParams(mode); for (k, v) in ex.p { z[k] = v }; for (k, v) in q { z[k] = v }; z[.mix] = ex.mix; return z } })
        DLLab.granOrder = 0
        l = o.l; r = o.r
    }
    if let (id, mix) = ex.reverb, !ex.reverbFirst { applyReverb(id, mix) }
    if ex.tape {
        let t = SR1Tape(); t.prepare(sampleRate: 48000)
        var i = 0
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            while i < lp.count { let f = min(256, lp.count - i); t.process(lp.baseAddress! + i, rp.baseAddress! + i, frames: f, sampleRate: 48000, on: true, drive: 0.4, speed: .ips15); i += f } } }
    }
    return (l, r)
}

func runListen(out: String, stems: String) {
    let fm = FileManager.default
    try? fm.createDirectory(atPath: out, withIntermediateDirectories: true)
    var mats: [String: [Float]] = [:]
    for (n, x) in makeMaterials() { mats[n] = x }
    // what the instrument "played" in each rendered stem (onset + pitch of the notes) — for the grid and scale-aware modes
    var stemNotes: [String: [(Int, Double)]] = [:], stemOnset: [String: Int] = [:]
    for s in ["stem_sub", "stem_fm", "stem_wave", "stem_gran"] {
        let (l, _) = readStereo("\(stems)/\(s).wav")
        guard !l.isEmpty else { continue }
        let on = l.firstIndex { abs($0) > 0.004 } ?? 0
        stemOnset[s] = on
        let step = 48000.0 * 60 / 128 / 4
        stemNotes[s] = [0, 8, 16, 32].map { st in let at = on + Int(Double(st) * step); return (at, estimateMidi(l, at: at)) }
    }
    let rep = Report(out)
    rep.line("Loudness: every file of a group is matched to that group's DRY reference (BS.1770 integrated LUFS; groups without a dry file: to file A); a group is lowered together if a peak would pass -1 dBFS.")
    rep.line("group / file                                                                       ref LUFS   gain dB   peak dBFS")
    for grp in listeningPlan() {
        let dir = out + "/" + safe(grp.group)
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let (dl, dr) = srcFor(grp.source, mats, stems)
        if dl.isEmpty { rep.line("(skipped \(grp.group): missing \(grp.source))"); continue }
        let info = srcInfo(grp.source, mats, stemNotes, stemOnset)
        let tailN = Int(grp.tail * 48000)
        var rendered: [(String, [Float], [Float])] = []
        for ex in grp.items {
            let (l, r) = renderEx(ex, dl, dr, tail: tailN, info: info)
            rendered.append((ex.file, l, r))
        }
        let ref = lufs(rendered[0].1, rendered[0].2)
        var gains: [Double] = []
        var scale = 1.0
        for (_, l, r) in rendered {
            let g = pow(10, (ref - lufs(l, r)) / 20)
            let pk = Double(max(l.map { abs($0) }.max() ?? 0, r.map { abs($0) }.max() ?? 0)) * g
            gains.append(g); if pk > 0.891 { scale = min(scale, 0.891 / pk) }
        }
        for (i, (name, l, r)) in rendered.enumerated() {
            let g = Float(gains[i] * scale)
            writeWav24("\(dir)/\(safe(name)).wav", l.map { $0 * g }, r.map { $0 * g })
            let pk = Double(max(l.map { abs($0) }.max() ?? 0, r.map { abs($0) }.max() ?? 0)) * Double(g)
            rep.line(String(format: "%-84@ %8.1f %9.1f %10.1f", "\(grp.group)/\(name)" as NSString, ref + 20 * log10(scale), 20 * log10(Double(g)), 20 * log10(max(pk, 1e-9))))
        }
    }
    rep.save("loudness.txt")
}
