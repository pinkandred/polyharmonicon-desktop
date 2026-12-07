import Foundation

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

func runListen(raw: String, out: String) {
    let fm = FileManager.default
    try? fm.createDirectory(atPath: out, withIntermediateDirectories: true)
    let files = ((try? fm.contentsOfDirectory(atPath: raw)) ?? []).filter { $0.hasSuffix(".wav") }.sorted()
    let rep = Report(raw)
    let target = -20.0
    rep.line(String(format: "Loudness match: every take → %.0f LUFS integrated (BS.1770), peak ≤ −1 dBFS", target))
    rep.line("take                                      raw LUFS   raw pk     gain   out pk")
    var gains: [String: Double] = [:]
    var data: [String: ([Float], [Float])] = [:]
    for f in files { data[f] = readStereo(raw + "/" + f) }
    // one gain per take, but never push a take past −1 dBFS: if any would clip, lower the whole set's target
    var tgt = target
    for f in files {
        let (l, r) = data[f]!
        let lu = lufs(l, r)
        let pk = Double(max(l.map { abs($0) }.max() ?? 0, r.map { abs($0) }.max() ?? 0))
        let g = pow(10, (tgt - lu) / 20)
        if pk * g > 0.891 { tgt -= db(pk * g / 0.891) }
    }
    for f in files {
        let (l, r) = data[f]!
        let lu = lufs(l, r)
        let pk = Double(max(l.map { abs($0) }.max() ?? 0, r.map { abs($0) }.max() ?? 0))
        let g = pow(10, (tgt - lu) / 20)
        gains[f] = g
        let name = f.replacingOccurrences(of: ".wav", with: "")
        writeWav(out + "/" + name + ".wav", l.map { $0 * Float(g) }, r.map { $0 * Float(g) })
        rep.line(String(format: "%-40@ %8.1f %8.1f %+8.1f %9.1f", name as NSString, lu, db(pk), db(g), db(pk * g)))
    }
    rep.line(String(format: "(all takes at %.1f LUFS)", tgt))
    rep.save("loudness.txt")
}

