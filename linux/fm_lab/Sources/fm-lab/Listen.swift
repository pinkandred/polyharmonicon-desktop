import Foundation

// Listening-test packaging: loudness-match every take (ITU-R BS.1770 K-weighting, −70 LUFS absolute and −10 LU
// relative gates) to the same integrated loudness, keep ≥ 1 dB of peak headroom, and report the raw numbers.

struct Biquad { var b0, b1, b2, a1, a2: Double; var z1 = 0.0, z2 = 0.0
    mutating func run(_ x: Double) -> Double { let y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y } }

/// BS.1770 integrated loudness of a stereo file (48 kHz coefficients from the standard).
func lufs(_ l: [Float], _ r: [Float]) -> Double {
    var shelfL = Biquad(b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285, a1: -1.69065929318241, a2: 0.73248077421585)
    var hpL = Biquad(b0: 1.0, b1: -2.0, b2: 1.0, a1: -1.99004745483398, a2: 0.99007225036621)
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
    rep.line(String(format: "%-40@ %8@ %8@ %8@ %9@", "take" as NSString, "raw LUFS" as NSString, "raw pk" as NSString, "gain" as NSString, "out pk" as NSString))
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

/// Objective scan of the rendered takes: clicks (largest sample step re rms), DC, band balance, and slow
/// amplitude movement (std of the 50 ms rms envelope over the steady part, in dB) — what the ears will judge.
func runScan(_ dir: String) {
    let fm = FileManager.default
    let files = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".wav") }.sorted()
    let rep = Report(dir)
    rep.line(String(format: "%-42@ %7@ %8@ %7@ %7@ %7@ %7@ %8@", "take" as NSString, "step/rms" as NSString, "DC" as NSString,
                    "<150" as NSString, "150-1k" as NSString, "1k-5k" as NSString, ">5k" as NSString, "mov dB" as NSString))
    for f in files {
        let (l, r) = readStereo(dir + "/" + f)
        let m = zip(l, r).map { ($0 + $1) * 0.5 }
        let n = m.count
        guard n > 48000 else { continue }
        let rr = rms(m)
        var step: Float = 0
        for i in 1..<n { step = max(step, abs(m[i] - m[i - 1])) }
        let dc = m.reduce(0, +) / Float(n)
        let ps = powerSpectrum(m, from: 0, to: n - 2 * 48000, n: 8192)
        var bands = [0.0, 0.0, 0.0, 0.0], tot = 0.0
        for k in 1..<ps.count {
            let hz = Double(k) * fs / 8192
            let b = hz < 150 ? 0 : hz < 1000 ? 1 : hz < 5000 ? 2 : 3
            bands[b] += ps[k]; tot += ps[k]
        }
        // movement: 50 ms rms envelope in dB over the middle half of the take
        var env: [Double] = []
        var i = n / 4
        while i + 2400 < 3 * n / 4 { env.append(db(rms(m, i, i + 2400))); i += 2400 }
        let mean = env.reduce(0, +) / Double(max(1, env.count))
        let sd = (env.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(max(1, env.count))).squareRoot()
        rep.line(String(format: "%-42@ %7.2f %8.5f %7.1f %7.1f %7.1f %7.1f %8.2f", f.replacingOccurrences(of: ".wav", with: "") as NSString,
                        Double(step) / max(rr, 1e-9), Double(dc), 10 * log10(bands[0] / tot), 10 * log10(bands[1] / tot),
                        10 * log10(bands[2] / tot), 10 * log10(bands[3] / tot), sd))
    }
    rep.save("scan.txt")
}
