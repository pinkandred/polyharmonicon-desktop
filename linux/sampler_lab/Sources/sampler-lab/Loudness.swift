import Foundation

// ITU-R BS.1770 integrated loudness (K-weighting, -70 LUFS absolute and -10 LU relative gates) and 24-bit stereo WAV output, as used for the delay listening tests.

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

