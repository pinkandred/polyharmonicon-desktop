import Foundation
import PolyharmoniconCore

// Listening-test packaging: loudness-match every take (ITU-R BS.1770 K-weighting, −70 LUFS absolute and −10 LU
// relative gates) to the same integrated loudness, keep ≥ 1 dB of peak headroom, and report the raw numbers.

struct KBiquad { var b0, b1, b2, a1, a2: Double; var z1 = 0.0, z2 = 0.0
    mutating func run(_ x: Double) -> Double { let y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y } }

/// BS.1770 integrated loudness of a stereo file (48 kHz coefficients from the standard).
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
    let blk = 19200, hop = 4800          // 400 ms blocks, 75 % overlap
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
func readStereoAny(_ path: String) -> ([Float], [Float]) { readStereo(path) }

// ---------------------------------------------------------------------------------------------------------------
// The listening set. Each GROUP shares one dry source; every file of a group is level-matched to the group's DRY
// reference (BS.1770 integrated loudness) so that what you hear differ is the reverb, not the level. Where a
// peak would pass −1 dBFS the whole group comes down together. Nothing here ranks anything.
// ---------------------------------------------------------------------------------------------------------------
struct Ex { var file: String; var eng: Eng?; var p: Params = [:]; var mix: Double = 35; var tape: Bool = false; var note: String = "" }

func srcFor(_ name: String, _ mats: [String: [Float]], _ stems: String) -> ([Float], [Float]) {
    if let m = mats[name] { return (m, m) }
    let (l, r) = readStereo("\(stems)/\(name).wav")
    return (l, r)
}

func listeningPlan() -> [(group: String, source: String, tail: Double, items: [Ex])] {
    func four(_ mix: Double = 35, _ over: Params = [:]) -> [Ex] {
        [Ex(file: "A dry", eng: nil),
         Ex(file: "B HALL", eng: .family("hall2"), p: over, mix: mix), Ex(file: "C PLATE", eng: .family("plate2"), p: over, mix: mix),
         Ex(file: "D SPRING", eng: .family("spring2"), p: over, mix: mix), Ex(file: "E SHIMMER", eng: .family("shimmer2"), p: over, mix: mix)]
    }
    var g: [(String, String, Double, [Ex])] = []
    g.append(("01 short percussion", "percussion", 4, four()))
    g.append(("02 snare", "snare", 4, four()))
    g.append(("03 melodic pluck", "pluck", 5, four()))
    g.append(("04 sustained chord - pad", "pad", 6, four()))
    g.append(("05 electric piano", "epiano", 5, four()))
    g.append(("06 vocal formants", "vocal", 5, four()))
    g.append(("07 bass", "bass", 4, four()))
    g.append(("08 drum loop", "drums", 4, four()))
    for (n, s) in [("09 ANALOG", "stem_sub"), ("10 PRISM", "stem_fm"), ("11 FLOW", "stem_wave"), ("12 QUANTA", "stem_gran")] { g.append(("\(n) through the four", s, 6, four())) }
    // --- design questions, v1 vs new on the same source ---
    g.append(("13 old vs new - snare", "snare", 4, [Ex(file: "A dry", eng: nil),
        Ex(file: "B HALL v1", eng: .legacy("hall")), Ex(file: "C HALL", eng: .family("hall2")), Ex(file: "D PLATE v1", eng: .legacy("plate")), Ex(file: "E PLATE", eng: .family("plate2")),
        Ex(file: "F SPRING v1", eng: .legacy("spring")), Ex(file: "G SPRING", eng: .family("spring2"))]))
    g.append(("14 old vs new - pad", "pad", 6, [Ex(file: "A dry", eng: nil),
        Ex(file: "B HALL v1", eng: .legacy("hall")), Ex(file: "C HALL", eng: .family("hall2")), Ex(file: "D SHIM v1 (OCT+)", eng: .legacy("shimmer")), Ex(file: "E SHIMMER (OCT+)", eng: .family("shimmer2"))]))
    // --- HALL ---
    g.append(("15 HALL - early reflections and depth (snare, no tail)", "snare", 2, [Ex(file: "A dry", eng: nil),
        Ex(file: "B ER only-ish: DECAY 0 PREDLY 0", eng: .family("hall2"), p: [.decay: 0, .size: 55, .predly: 0], mix: 40),
        Ex(file: "C same, PREDLY 40", eng: .family("hall2"), p: [.decay: 0, .size: 55, .predly: 40], mix: 40),
        Ex(file: "D same, PREDLY 70", eng: .family("hall2"), p: [.decay: 0, .size: 55, .predly: 70], mix: 40)]))
    g.append(("16 HALL - small to enormous (snare)", "snare", 9, [Ex(file: "A dry", eng: nil),
        Ex(file: "B SIZE 0", eng: .family("hall2"), p: [.decay: 45, .size: 0], mix: 35), Ex(file: "C SIZE 25", eng: .family("hall2"), p: [.decay: 50, .size: 25], mix: 35),
        Ex(file: "D SIZE 50", eng: .family("hall2"), p: [.decay: 58, .size: 50], mix: 35), Ex(file: "E SIZE 75", eng: .family("hall2"), p: [.decay: 68, .size: 75], mix: 35),
        Ex(file: "F SIZE 100 DECAY 85", eng: .family("hall2"), p: [.decay: 85, .size: 100], mix: 35)]))
    g.append(("17 HALL - long clean decay (pad, epiano)", "pad", 12, [Ex(file: "A dry", eng: nil),
        Ex(file: "B DECAY 70", eng: .family("hall2"), p: [.decay: 70], mix: 30), Ex(file: "C DECAY 85", eng: .family("hall2"), p: [.decay: 85, .size: 70], mix: 30), Ex(file: "D DECAY 100 SIZE 100", eng: .family("hall2"), p: [.decay: 100, .size: 100], mix: 28)]))
    g.append(("18 HALL - DAMP (air) on vocal", "vocal", 6, [Ex(file: "A dry", eng: nil),
        Ex(file: "B DAMP 0", eng: .family("hall2"), p: [.damp: 0], mix: 30), Ex(file: "C DAMP 25 (default)", eng: .family("hall2"), p: [.damp: 25], mix: 30), Ex(file: "D DAMP 70", eng: .family("hall2"), p: [.damp: 70], mix: 30)]))
    // --- PLATE ---
    g.append(("19 PLATE - percussion and snare bloom", "snare", 5, [Ex(file: "A dry", eng: nil),
        Ex(file: "B DECAY 25", eng: .family("plate2"), p: [.decay: 25, .predly: 0], mix: 40), Ex(file: "C DECAY 45", eng: .family("plate2"), p: [.decay: 45, .predly: 0], mix: 40),
        Ex(file: "D DECAY 45 PREDLY 35", eng: .family("plate2"), p: [.decay: 45, .predly: 35], mix: 40)]))
    g.append(("20 PLATE - vocal and synth presence", "vocal", 5, [Ex(file: "A dry", eng: nil),
        Ex(file: "B vocal DECAY 40", eng: .family("plate2"), p: [.decay: 40], mix: 28), Ex(file: "C vocal DAMP 60 (darker plate)", eng: .family("plate2"), p: [.decay: 40, .damp: 60], mix: 28), Ex(file: "D vocal WIDTH 0 (one pickup)", eng: .family("plate2"), p: [.decay: 40, .width: 0], mix: 28)]))
    g.append(("21 PLATE - dense long plate (pad)", "pad", 10, [Ex(file: "A dry", eng: nil),
        Ex(file: "B DECAY 70", eng: .family("plate2"), p: [.decay: 70], mix: 32), Ex(file: "C DECAY 100", eng: .family("plate2"), p: [.decay: 100, .damp: 30], mix: 30)]))
    // --- SPRING ---
    g.append(("22 SPRING - transient chirp and dispersion (percussion, MIX 60)", "percussion", 4, [Ex(file: "A dry", eng: nil),
        Ex(file: "B CHIRP 15", eng: .family("spring2"), p: [.chirp: 15], mix: 60), Ex(file: "C CHIRP 55 (default)", eng: .family("spring2"), p: [.chirp: 55], mix: 60), Ex(file: "D CHIRP 100", eng: .family("spring2"), p: [.chirp: 100], mix: 60),
        Ex(file: "E LENGTH 10 short spring", eng: .family("spring2"), p: [.length: 10], mix: 60), Ex(file: "F LENGTH 90 long spring", eng: .family("spring2"), p: [.length: 90], mix: 60)]))
    g.append(("23 SPRING - pluck (guitar-like)", "pluck", 5, [Ex(file: "A dry", eng: nil),
        Ex(file: "B default", eng: .family("spring2"), mix: 30), Ex(file: "C DECAY 75 DAMP 20 (brighter)", eng: .family("spring2"), p: [.decay: 75, .damp: 20], mix: 30)]))
    g.append(("24 SPRING - subtle vs pushed", "pluck", 5, [Ex(file: "A dry", eng: nil),
        Ex(file: "B subtle: MIX 15 CHIRP 40 DECAY 35", eng: .family("spring2"), p: [.chirp: 40, .decay: 35], mix: 15),
        Ex(file: "C pushed: MIX 55 CHIRP 90 DECAY 85", eng: .family("spring2"), p: [.chirp: 90, .decay: 85], mix: 55)]))
    // --- SHIMMER ---
    g.append(("25 SHIMMER - octave accumulation (sparse notes)", "sparse-notes", 8, [Ex(file: "A dry", eng: nil),
        Ex(file: "B AMOUNT 30", eng: .family("shimmer2"), p: [.amount: 30, .decay: 70], mix: 40), Ex(file: "C AMOUNT 60", eng: .family("shimmer2"), p: [.amount: 60, .decay: 70], mix: 40), Ex(file: "D AMOUNT 90", eng: .family("shimmer2"), p: [.amount: 90, .decay: 70], mix: 40)]))
    g.append(("26 SHIMMER - sustained chord intervals (pad)", "pad", 10, [Ex(file: "A dry", eng: nil),
        Ex(file: "B OCT+", eng: .family("shimmer2"), p: [.pitch: 50, .amount: 60], mix: 40), Ex(file: "C 5TH+", eng: .family("shimmer2"), p: [.pitch: 33, .amount: 60], mix: 40),
        Ex(file: "D OCT-", eng: .family("shimmer2"), p: [.pitch: 0, .amount: 60], mix: 40), Ex(file: "E DUAL", eng: .family("shimmer2"), p: [.pitch: 100, .amount: 60], mix: 40), Ex(file: "F 2OCT+", eng: .family("shimmer2"), p: [.pitch: 83, .amount: 60], mix: 40)]))
    g.append(("27 SHIMMER - harmonic ghosts after sparse notes", "sparse-notes", 12, [Ex(file: "A dry", eng: nil),
        Ex(file: "B OCT+ DECAY 85", eng: .family("shimmer2"), p: [.pitch: 50, .amount: 70, .decay: 85], mix: 45), Ex(file: "C 5TH+ DECAY 85", eng: .family("shimmer2"), p: [.pitch: 33, .amount: 70, .decay: 85], mix: 45)]))
    g.append(("28 QUANTA to SHIMMER", "stem_gran", 10, [Ex(file: "A dry", eng: nil),
        Ex(file: "B SHIMMER OCT+", eng: .family("shimmer2"), p: [.amount: 55], mix: 40), Ex(file: "C SHIMMER DUAL AMOUNT 70", eng: .family("shimmer2"), p: [.pitch: 100, .amount: 70, .decay: 75], mix: 40)]))
    // --- levels / extremes / SR-1 ---
    g.append(("29 short and long decay (drums)", "drums", 6, [Ex(file: "A dry", eng: nil),
        Ex(file: "B HALL DECAY 15", eng: .family("hall2"), p: [.decay: 15], mix: 35), Ex(file: "C HALL DECAY 60", eng: .family("hall2"), p: [.decay: 60], mix: 35), Ex(file: "D PLATE DECAY 20", eng: .family("plate2"), p: [.decay: 20], mix: 35), Ex(file: "E PLATE DECAY 70", eng: .family("plate2"), p: [.decay: 70], mix: 35)]))
    g.append(("30 subtle to obvious wet (epiano, HALL)", "epiano", 6, [Ex(file: "A dry", eng: nil),
        Ex(file: "B MIX 10", eng: .family("hall2"), mix: 10), Ex(file: "C MIX 25", eng: .family("hall2"), mix: 25), Ex(file: "D MIX 50", eng: .family("hall2"), mix: 50), Ex(file: "E MIX 100 (wet only)", eng: .family("hall2"), mix: 100)]))
    g.append(("31 extreme but musical (pad)", "pad", 14, [Ex(file: "A dry", eng: nil),
        Ex(file: "B HALL SIZE 100 DECAY 100", eng: .family("hall2"), p: [.size: 100, .decay: 100], mix: 45), Ex(file: "C PLATE DECAY 100", eng: .family("plate2"), p: [.decay: 100], mix: 45),
        Ex(file: "D SPRING DECAY 100 CHIRP 100", eng: .family("spring2"), p: [.decay: 100, .chirp: 100], mix: 45), Ex(file: "E SHIMMER AMOUNT 100 DECAY 100", eng: .family("shimmer2"), p: [.amount: 100, .decay: 100], mix: 45)]))
    g.append(("32 SR-1 off and on (pad)", "pad", 6, [Ex(file: "A HALL SR-1 OFF", eng: .family("hall2")), Ex(file: "B HALL SR-1 ON", eng: .family("hall2"), tape: true),
        Ex(file: "C SHIMMER SR-1 OFF", eng: .family("shimmer2")), Ex(file: "D SHIMMER SR-1 ON", eng: .family("shimmer2"), tape: true)]))
    g.append(("33 SR-1 off and on (drums)", "drums", 4, [Ex(file: "A PLATE SR-1 OFF", eng: .family("plate2")), Ex(file: "B PLATE SR-1 ON", eng: .family("plate2"), tape: true),
        Ex(file: "C SPRING SR-1 OFF", eng: .family("spring2")), Ex(file: "D SPRING SR-1 ON", eng: .family("spring2"), tape: true)]))
    return g.map { (group: $0.0, source: $0.1, tail: $0.2, items: $0.3) }
}

func runListen(out: String, stems: String) {
    let fm = FileManager.default
    try? fm.createDirectory(atPath: out, withIntermediateDirectories: true)
    var mats: [String: [Float]] = [:]
    for (n, x) in makeMaterials() { mats[n] = x }
    let rep = Report(out)
    rep.line("Loudness: every file of a group is matched to that group's DRY reference (BS.1770 integrated LUFS); a group is lowered together if a peak would pass -1 dBFS.")
    rep.line("group / file                                              ref LUFS   gain dB   peak dBFS")
    for grp in listeningPlan() {
        let dir = out + "/" + grp.group
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let (dl, dr) = srcFor(grp.source, mats, stems)
        if dl.isEmpty { rep.line("(skipped \(grp.group): missing \(grp.source))"); continue }
        let tailN = Int(grp.tail * 48000)
        var rendered: [(String, [Float], [Float])] = []
        for ex in grp.items {
            var l = dl + silence(tailN), r = dr + silence(tailN)
            if let e = ex.eng {
                var p = defaultParams(e); for (k, v) in ex.p { p[k] = v }; p[.mix] = ex.mix
                let o = runReverb(e, p, l, r, warm: warmSamples); l = o.l; r = o.r
            }
            if ex.tape {
                let t = SR1Tape(); t.prepare(sampleRate: 48000)
                var i = 0
                l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
                    while i < lp.count { let f = min(256, lp.count - i); t.process(lp.baseAddress! + i, rp.baseAddress! + i, frames: f, sampleRate: 48000, on: true, drive: 0.4, speed: .ips15); i += f } } }
            }
            rendered.append((ex.file, l, r))
        }
        // level reference = the dry (or, for the SR-1 groups, the first file)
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
            writeWav("\(dir)/\(name).wav", l.map { $0 * g }, r.map { $0 * g })
            let pk = Double(max(l.map { abs($0) }.max() ?? 0, r.map { abs($0) }.max() ?? 0)) * Double(g)
            rep.line(String(format: "%-56@ %8.1f %9.1f %10.1f", "\(grp.group)/\(name)" as NSString, ref + 20 * log10(scale), 20 * log10(Double(g)), 20 * log10(max(pk, 1e-9))))
        }
    }
    rep.save("loudness.txt")
}
