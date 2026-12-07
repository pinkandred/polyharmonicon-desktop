import Foundation
import PolyharmoniconCore

// SR-1 tape lab. Subcommands:
//   tape-lab measure <outdir>          objective measurements → <outdir>/report.txt + CSV files for plots
//   tape-lab bench                     CPU cost (256-frame blocks, like the live callback)
//   tape-lab render <in.wav> <outdir>  listening-test variants of one dry recording
// Levels: "tape level" is dB re the reference level (0 VU = −26 dBFS rms sine into the machine at DRIVE 0.4).

let fs = 48000.0
let refPeak = pow(10.0, -26.0 / 20.0) * 2.0.squareRoot()     // must match SR1TapeDeck.referencePeak
let speeds: [SR1TapeSpeed] = [.ips15, .ips30]

// MARK: running the tape

func runTape(_ inL: [Float], _ inR: [Float], drive: Double, speed: SR1TapeSpeed, on: Bool = true,
             noise: Bool = true, transport: Bool = true, block: Int = 256, tape: SR1Tape? = nil,
             control: ((Int) -> (on: Bool, drive: Double, speed: SR1TapeSpeed))? = nil) -> ([Float], [Float]) {
    let t = tape ?? SR1Tape()
    t.setLabOptions(noise: noise, transport: transport)
    var l = inL, r = inR
    let n = l.count
    l.withUnsafeMutableBufferPointer { lp in
        r.withUnsafeMutableBufferPointer { rp in
            var i = 0
            while i < n {
                let m = min(block, n - i)
                let c = control?(i) ?? (on: on, drive: drive, speed: speed)
                t.process(lp.baseAddress! + i, rp.baseAddress! + i, frames: m, sampleRate: fs, on: c.on, drive: c.drive, speed: c.speed)
                i += m
            }
        }
    }
    return (l, r)
}

func sine(_ f: Double, _ amp: Double, _ seconds: Double) -> [Float] {
    (0..<Int(seconds * fs)).map { Float(amp * sin(2 * Double.pi * f * Double($0) / fs)) }
}

// MARK: analysis

/// Blackman–Harris-windowed amplitude of frequency f over x[a..<b] (Goertzel on the windowed data).
func amplitude(_ x: [Float], _ f: Double, from a: Int, to b: Int) -> Double {
    let n = b - a
    var re = 0.0, im = 0.0, wsum = 0.0
    let w0 = 2 * Double.pi * f / fs
    for i in 0..<n {
        let p = 2 * Double.pi * Double(i) / Double(n - 1)
        let w = 0.35875 - 0.48829 * cos(p) + 0.14128 * cos(2 * p) - 0.01168 * cos(3 * p)
        let v = Double(x[a + i]) * w
        re += v * cos(w0 * Double(a + i)); im -= v * sin(w0 * Double(a + i)); wsum += w
    }
    return 2 * (re * re + im * im).squareRoot() / wsum
}
func db(_ v: Double) -> Double { 20 * log10(max(v, 1e-12)) }
func rms(_ x: [Float], _ a: Int = 0, _ b: Int? = nil) -> Double {
    let e = b ?? x.count; var s = 0.0
    for i in a..<e { s += Double(x[i]) * Double(x[i]) }
    return (s / Double(max(1, e - a))).squareRoot()
}

/// In-place iterative radix-2 FFT.
func fft(_ re: inout [Double], _ im: inout [Double]) {
    let n = re.count
    var j = 0
    for i in 1..<n {
        var bit = n >> 1
        while j & bit != 0 { j ^= bit; bit >>= 1 }
        j |= bit
        if i < j { re.swapAt(i, j); im.swapAt(i, j) }
    }
    var len = 2
    while len <= n {
        let ang = -2 * Double.pi / Double(len)
        for s in stride(from: 0, to: n, by: len) {
            for k in 0..<(len / 2) {
                let wr = cos(ang * Double(k)), wi = sin(ang * Double(k))
                let ur = re[s + k], ui = im[s + k]
                let vr = re[s + k + len / 2] * wr - im[s + k + len / 2] * wi
                let vi = re[s + k + len / 2] * wi + im[s + k + len / 2] * wr
                re[s + k] = ur + vr; im[s + k] = ui + vi
                re[s + k + len / 2] = ur - vr; im[s + k + len / 2] = ui - vi
            }
        }
        len <<= 1
    }
}

/// Averaged power spectrum (Hann, 8192 points): returns power per bin (mean-square contribution).
func powerSpectrum(_ x: [Float], from a: Int, to b: Int, n: Int = 8192) -> [Double] {
    var acc = [Double](repeating: 0, count: n / 2), frames = 0
    var wsum2 = 0.0
    // 4-term Blackman–Harris (−92 dB sidelobes) so leakage does not masquerade as distortion
    let win = (0..<n).map { i -> Double in let p = 2 * Double.pi * Double(i) / Double(n)
        return 0.35875 - 0.48829 * cos(p) + 0.14128 * cos(2 * p) - 0.01168 * cos(3 * p) }
    for w in win { wsum2 += w * w }
    var s = a
    while s + n <= b {
        var re = (0..<n).map { Double(x[s + $0]) * win[$0] }, im = [Double](repeating: 0, count: n)
        fft(&re, &im)
        for k in 0..<(n / 2) { acc[k] += (re[k] * re[k] + im[k] * im[k]) * (k == 0 ? 1 : 2) / (wsum2 * Double(n)) }
        frames += 1; s += n / 2
    }
    return acc.map { $0 / Double(max(1, frames)) }
}

func aWeight2(_ f: Double) -> Double {
    let f2 = f * f
    let ra = 12194.0 * 12194.0 * f2 * f2 / ((f2 + 20.6 * 20.6) * ((f2 + 107.7 * 107.7) * (f2 + 737.9 * 737.9)).squareRoot() * (f2 + 12194.0 * 12194.0))
    let a = ra * 1.2589254117941673
    return a * a
}

// MARK: WAV

func writeWav(_ url: URL, _ l: [Float], _ r: [Float]) {
    var d = Data()
    func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
    let bytes = UInt32(l.count * 8)
    d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVE".utf8))
    d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(3); u16(2); u32(UInt32(fs)); u32(UInt32(fs) * 8); u16(8); u16(32)
    d.append(contentsOf: Array("data".utf8)); u32(bytes)
    var inter = [Float](repeating: 0, count: l.count * 2)
    for i in 0..<l.count { inter[2 * i] = l[i]; inter[2 * i + 1] = r[i] }
    inter.withUnsafeBufferPointer { d.append(Data(buffer: $0)) }
    try? d.write(to: url)
}
func readWav(_ url: URL) -> ([Float], [Float])? {
    guard let d = try? Data(contentsOf: url), d.count > 44 else { return nil }
    let b = [UInt8](d)
    func le16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
    func le32(_ o: Int) -> Int { le16(o) | le16(o + 2) << 16 }
    var o = 12, fmt = 0, ch = 0, bits = 0
    while o + 8 <= b.count {
        let id = String(bytes: b[o..<o + 4], encoding: .ascii) ?? "", sz = le32(o + 4)
        if id == "fmt " { fmt = le16(o + 8); ch = le16(o + 10); bits = le16(o + 22) }
        if id == "data" {
            guard fmt == 3, bits == 32, ch == 2 else { return nil }
            let n = min(sz, b.count - o - 8) / 8
            var l = [Float](repeating: 0, count: n), r = l
            d.withUnsafeBytes { raw in
                let p = raw.baseAddress!.advanced(by: o + 8)
                for i in 0..<n { l[i] = p.loadUnaligned(fromByteOffset: i * 8, as: Float.self); r[i] = p.loadUnaligned(fromByteOffset: i * 8 + 4, as: Float.self) }
            }
            return (l, r)
        }
        o += 8 + sz + (sz & 1)
    }
    return nil
}

// MARK: the previous SR-1 algorithm (verbatim port of the old TapeMachine DSP), for A/B renders

final class OldSR1 {
    var mix: Float = 1
    var lpL: Float = 0, lpR: Float = 0, bumpL: Float = 0, bumpR: Float = 0
    var dcInL: Float = 0, dcInR: Float = 0, dcOutL: Float = 0, dcOutR: Float = 0
    let delayLen = 2048
    var dl: [Float], dr: [Float]
    var wpos = 0
    var wowPhase = 0.0, flutterPhase = 0.0
    init() { dl = [Float](repeating: 0, count: delayLen); dr = dl }
    func process(_ l: inout [Float], _ r: inout [Float], drive: Double, sr: Double) {
        let d = Float(drive)
        let pre = 1 + 5.0 * pow(d, 1.4)
        let comp = 0.15 / tanh(pre * 0.15)
        let bias: Float = 0.06 * d
        let biasOut = tanh(bias)
        let lpCoef = Float(1 - exp(-2 * Double.pi * (17000 - 9000 * Double(d)) / sr))
        let bumpCoef = Float(1 - exp(-2 * Double.pi * 95 / sr))
        let bumpGain = 0.18 + 0.30 * d
        let wowDepth = Double(0.0007 + 0.0016 * Double(d)) * sr * 0.5
        let flutDepth = 0.00012 * sr
        let wowInc = 2 * Double.pi * 0.55 / sr, flutInc = 2 * Double.pi * 6.3 / sr
        let base = 640.0
        func tap(_ buf: [Float], _ delay: Double) -> Float {
            var pos = Double(wpos) - delay
            if pos < 0 { pos += Double(delayLen) }
            let i0 = Int(pos), f = Float(pos - Double(i0))
            let a = buf[i0 % delayLen], b = buf[(i0 + 1) % delayLen]
            return a + (b - a) * f
        }
        for i in 0..<l.count {
            dl[wpos] = l[i]; dr[wpos] = r[i]
            let mod = wowDepth * sin(wowPhase) + flutDepth * sin(flutterPhase)
            wowPhase += wowInc; flutterPhase += flutInc
            if wowPhase > 2 * Double.pi { wowPhase -= 2 * Double.pi }
            if flutterPhase > 2 * Double.pi { flutterPhase -= 2 * Double.pi }
            let sL = tap(dl, base + mod), sR = tap(dr, base - mod * 0.85)
            wpos = (wpos + 1) % delayLen
            bumpL += bumpCoef * (sL - bumpL); bumpR += bumpCoef * (sR - bumpR)
            var xl = sL + bumpL * bumpGain, xr = sR + bumpR * bumpGain
            xl = (tanh(xl * pre + bias) - biasOut) * comp
            xr = (tanh(xr * pre + bias) - biasOut) * comp
            lpL += lpCoef * (xl - lpL); lpR += lpCoef * (xr - lpR)
            let ol = lpL - dcInL + 0.995 * dcOutL; dcInL = lpL; dcOutL = ol
            let orr = lpR - dcInR + 0.995 * dcOutR; dcInR = lpR; dcOutR = orr
            l[i] = ol; r[i] = orr
        }
    }
}

// MARK: measurements

var report = ""
func say(_ s: String) { print(s); report += s + "\n" }

func thdRow(_ f: Double, level: Double, drive: Double = 0.4, speed: SR1TapeSpeed, seconds: Double = 1.0)
    -> (gainDB: Double, h: [Double]) {
    let amp = refPeak * pow(10, (level - SR1Measure.driveDB(drive)) / 20)          // input that lands at `level` on tape
    let x = sine(f, amp, seconds)
    let (y, _) = runTape(x, x, drive: drive, speed: speed, noise: false, transport: false)
    let a = y.count / 2, b = y.count
    let a1 = amplitude(y, f, from: a, to: b)
    var h: [Double] = []
    for k in 2...7 where f * Double(k) < fs / 2 - 500 { h.append(amplitude(y, f * Double(k), from: a, to: b) / a1) }
    return (db(a1 / amp), h)
}

enum SR1Measure {
    static func driveDB(_ d: Double) -> Double { d < 0.4 ? -12 + 30 * d : (d - 0.4) / 0.6 * 16 }   // mirror of SR1TapeDeck.driveDB
}

func measure(_ out: URL) {
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    func csv(_ name: String, _ header: String, _ rows: [[Double]]) {
        var s = header + "\n"
        for r in rows { s += r.map { String(format: "%.5g", $0) }.joined(separator: ",") + "\n" }
        try? s.write(to: out.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    say("SR-1 tape lab — objective measurements (fs 48 kHz). Tape level = dB re reference (0 VU) at DRIVE 0.4.")
    say("THD/response measurements run with hiss and transport off (they would otherwise mask/smear the harmonics).")

    // 1. THD vs level, 1 kHz (compare with SM911 data)
    say("\n== 1. Harmonics vs tape level, 1 kHz (datasheet targets: 15 ips THD3 0.10 % @0, 0.25 % @+4, 1 % @+9, 3 % @+12.5;")
    say("                                     30 ips THD3 0.04 % @0, 0.17 % @+4, 1 % @+10, 3 % @+13)")
    for sp in speeds {
        say("  \(sp.rawValue) ips   level   gain(dB)   H2 %     H3 %     H5 %    THD %")
        var rows: [[Double]] = []
        for L in stride(from: -20.0, through: 20.0, by: 2.0) {
            let (g, h) = thdRow(1000, level: L, speed: sp)
            let thd = (h.map { $0 * $0 }.reduce(0, +)).squareRoot()
            rows.append([L, g, 100 * h[0], 100 * h[1], 100 * h[3], 100 * thd])
            if Int(L) % 4 == 0 || L == 10 || L == 14 {
                say(String(format: "            %+5.0f   %+7.2f   %7.4f  %7.4f  %7.4f  %7.4f", L, g, 100 * h[0], 100 * h[1], 100 * h[3], 100 * thd))
            }
        }
        csv("thd_1k_\(sp.rawValue).csv", "level_db,gain_db,h2_pct,h3_pct,h5_pct,thd_pct", rows)
    }

    // 2. frequency-dependent saturation: compression and THD at 40 Hz / 1 kHz / 10 kHz / 16 kHz
    say("\n== 2. Frequency-dependent saturation: output re input (dB) of the fundamental, by frequency and tape level")
    for sp in speeds {
        var rows: [[Double]] = []
        say("  \(sp.rawValue) ips   level     40 Hz    100 Hz    1 kHz    10 kHz    16 kHz     (THD3 %: 40 Hz / 1 kHz / 10 kHz)")
        for L in stride(from: -10.0, through: 20.0, by: 2.0) {
            var g: [Double] = [], t3: [Double] = []
            for f in [40.0, 100, 1000, 10000, 16000] {
                let r = thdRow(f, level: L, speed: sp, seconds: f < 100 ? 1.5 : 0.6)
                g.append(r.gainDB); t3.append(r.h.count > 1 ? r.h[1] * 100 : 0)
            }
            rows.append([L] + g)
            if Int(L) % 4 == 0 || L == 10 || L == 14 || L == 18 {
                say(String(format: "            %+5.0f   %+7.2f  %+7.2f  %+7.2f  %+7.2f  %+7.2f      %.3f / %.3f / %.3f", L, g[0], g[1], g[2], g[3], g[4], t3[0], t3[2], t3[3]))
            }
        }
        csv("compression_\(sp.rawValue).csv", "level_db,g40,g100,g1k,g10k,g16k", rows)
    }

    // 3. small-signal frequency response at several drives, and at a hot level
    say("\n== 3. Frequency response (dB re 1 kHz). Small signal = tape level −20 dB; 'hot' = +10 dB tape level")
    let freqs: [Double] = [12, 16, 20, 25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200, 250, 315, 400, 500, 630, 800, 1000,
                           1250, 1600, 2000, 2500, 3150, 4000, 5000, 6300, 8000, 10000, 12500, 14000, 16000, 18000, 20000, 22000]
    for sp in speeds {
        var rows: [[Double]] = []
        var ref: [Double] = []
        let cases: [(String, Double, Double)] = [("drive 0.0", 0.0, -20), ("drive 0.4", 0.4, -20), ("drive 1.0", 1.0, -20), ("hot +10", 0.4, 10)]
        var cols: [[Double]] = []
        for (_, dr, L) in cases {
            var col: [Double] = []
            for f in freqs {
                // at a given DRIVE the input sits where it lands on tape at level L for DRIVE 0.4
                let amp = refPeak * pow(10, L / 20)
                let secs = f < 60 ? 2.0 : 0.5
                let x = sine(f, amp, secs)
                let (y, _) = runTape(x, x, drive: dr, speed: sp, noise: false, transport: false)
                col.append(db(amplitude(y, f, from: y.count / 2, to: y.count) / amp))
            }
            let r1k = col[freqs.firstIndex(of: 1000)!]
            ref.append(r1k)
            cols.append(col.map { $0 - r1k })
        }
        for (i, f) in freqs.enumerated() { rows.append([f] + cols.map { $0[i] }) }
        csv("response_\(sp.rawValue).csv", "freq,drive0,drive04,drive1,hot10", rows)
        say("  \(sp.rawValue) ips  (1 kHz absolute gain: " + ref.map { String(format: "%+.2f", $0) }.joined(separator: " / ") + " dB)")
        say("     Hz     drv0.0  drv0.4  drv1.0  hot+10")
        for (i, f) in freqs.enumerated() where [20, 31.5, 40, 50, 63, 100, 200, 1000, 5000, 10000, 16000, 18000, 20000].contains(f) {
            say(String(format: "   %6.0f   %+6.2f  %+6.2f  %+6.2f  %+6.2f", f, cols[0][i], cols[1][i], cols[2][i], cols[3][i]))
        }
    }

    // 4. wow & flutter
    say("\n== 4. Wow & flutter: 3150 Hz tone, 30 s, instantaneous frequency by quadrature demodulation")
    for sp in speeds {
        let f0 = 3150.0, secs = 30.0
        let x = sine(f0, refPeak * 0.5, secs)
        let (y, yr) = runTape(x, x, drive: 0.4, speed: sp, noise: false, transport: true)
        // demodulate: baseband I/Q, low-pass (two one-poles at 200 Hz), phase → frequency, decimate to 1 kHz
        // four cascaded one-poles at 100 Hz: rejects the 2·f0 image before decimating to 1 kHz
        var iq = (0.0, 0.0), iq2 = (0.0, 0.0), prevPh = 0.0, unwrapped = 0.0
        var q3 = [(0.0, 0.0), (0.0, 0.0)], q4 = [(0.0, 0.0), (0.0, 0.0)]
        let a = 1 - exp(-2 * Double.pi * 100 / fs)
        var dev: [Double] = []
        var devR: [Double] = [], iqR = (0.0, 0.0), iqR2 = (0.0, 0.0), prevPhR = 0.0, unR = 0.0
        var interPhase: [Double] = []
        for i in 0..<y.count {
            let ph = 2 * Double.pi * f0 * Double(i) / fs
            iq.0 += a * (Double(y[i]) * cos(ph) - iq.0); iq.1 += a * (-Double(y[i]) * sin(ph) - iq.1)
            q3[0].0 += a * (iq.0 - q3[0].0); q3[0].1 += a * (iq.1 - q3[0].1)
            q4[0].0 += a * (q3[0].0 - q4[0].0); q4[0].1 += a * (q3[0].1 - q4[0].1)
            iq2.0 += a * (q4[0].0 - iq2.0); iq2.1 += a * (q4[0].1 - iq2.1)
            iqR.0 += a * (Double(yr[i]) * cos(ph) - iqR.0); iqR.1 += a * (-Double(yr[i]) * sin(ph) - iqR.1)
            q3[1].0 += a * (iqR.0 - q3[1].0); q3[1].1 += a * (iqR.1 - q3[1].1)
            q4[1].0 += a * (q3[1].0 - q4[1].0); q4[1].1 += a * (q3[1].1 - q4[1].1)
            iqR2.0 += a * (q4[1].0 - iqR2.0); iqR2.1 += a * (q4[1].1 - iqR2.1)
            if i % 48 == 0 {
                let p = atan2(iq2.1, iq2.0), pr = atan2(iqR2.1, iqR2.0)
                var d = p - prevPh; if d > Double.pi { d -= 2 * Double.pi }; if d < -Double.pi { d += 2 * Double.pi }
                var dr = pr - prevPhR; if dr > Double.pi { dr -= 2 * Double.pi }; if dr < -Double.pi { dr += 2 * Double.pi }
                unwrapped += d; unR += dr
                prevPh = p; prevPhR = pr
                if i > Int(fs * 2) {
                    dev.append(d / (2 * Double.pi) * 1000 / f0)          // fractional frequency deviation (per 1 ms step)
                    devR.append(dr / (2 * Double.pi) * 1000 / f0)
                    interPhase.append(unwrapped - unR)
                }
            }
        }
        let m = dev.reduce(0, +) / Double(dev.count)
        let d0 = dev.map { $0 - m }
        let rmsU = (d0.map { $0 * $0 }.reduce(0, +) / Double(d0.count)).squareRoot()
        let pkU = d0.map { abs($0) }.max() ?? 0
        // approximate IEC 386 / DIN 45507 weighting: 1st-order HP 1.6 Hz · 1st-order LP 6 Hz, 0 dB at 4 Hz
        var hp = 0.0, hpIn = 0.0, lp = 0.0
        let ahp = exp(-2 * Double.pi * 1.6 / 1000), alp = 1 - exp(-2 * Double.pi * 6 / 1000)
        let g4 = { () -> Double in
            let w = 4.0; let h = (w / 1.6) / (1 + (w / 1.6) * (w / 1.6)).squareRoot(); let l = 1 / (1 + (w / 6) * (w / 6)).squareRoot(); return h * l }()
        var wd: [Double] = []
        for v in d0 { let o = ahp * (hp + v - hpIn); hpIn = v; hp = o; lp += alp * (hp - lp); wd.append(lp / g4) }
        let wds = Array(wd.dropFirst(3000))
        let rmsW = (wds.map { $0 * $0 }.reduce(0, +) / Double(wds.count)).squareRoot()
        let pkW = wds.map { abs($0) }.max() ?? 0
        // components: spectrum of the deviation
        let n = 16384
        var re = Array(d0.prefix(n)), im = [Double](repeating: 0, count: n)
        if re.count < n { re += [Double](repeating: 0, count: n - re.count) }
        for i in 0..<n { re[i] *= 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n)) }
        fft(&re, &im)
        var peaks: [(Double, Double)] = []
        for k in 2..<(n / 2 - 1) {
            let pw = re[k] * re[k] + im[k] * im[k]
            let pl = re[k - 1] * re[k - 1] + im[k - 1] * im[k - 1], pr = re[k + 1] * re[k + 1] + im[k + 1] * im[k + 1]
            if pw > pl && pw > pr { peaks.append((Double(k) * 1000 / Double(n), pw.squareRoot() * 4 / Double(n))) }
        }
        peaks.sort { $0.1 > $1.1 }
        let ip = interPhase.map { $0 / (2 * Double.pi * f0) * 1e6 }
        let ipm = ip.reduce(0, +) / Double(ip.count)
        let ipRms = (ip.map { ($0 - ipm) * ($0 - ipm) }.reduce(0, +) / Double(ip.count)).squareRoot()
        say(String(format: "  %d ips: unweighted rms %.4f %% peak %.4f %%;  weighted (≈IEC 386) rms %.4f %% peak %.4f %%;  L/R time weave rms %.2f µs",
                   sp.rawValue, 100 * rmsU, 100 * pkU, 100 * rmsW, 100 * pkW, ipRms))
        say("          strongest components: " + peaks.prefix(6).map { String(format: "%.2f Hz (%.4f %%)", $0.0, 100 * $0.1) }.joined(separator: ", "))
        csv("flutter_\(sp.rawValue).csv", "t_s,deviation_pct", d0.enumerated().filter { $0.offset % 10 == 0 }.map { [Double($0.offset) / 1000, 100 * $0.element] })
    }

    // 5. noise
    say("\n== 5. Noise (silence in, TAPE ON). dB re reference-level sine rms; dBFS at DRIVE 0.4")
    for sp in speeds {
        let z = [Float](repeating: 0, count: Int(fs * 12))
        let (y, yr) = runTape(z, z, drive: 0.4, speed: sp)
        let ps = powerSpectrum(y, from: Int(fs * 1), to: y.count)
        let n = 8192, df = fs / Double(n)
        var a = 0.0, u = 0.0
        var bands: [[Double]] = []
        for k in 1..<(n / 2) { let f = Double(k) * df; if f >= 20 && f <= 20000 { u += ps[k]; a += ps[k] * aWeight2(f) } }
        let refRms = refPeak / 2.0.squareRoot()
        var fc = 20.0
        while fc <= 20000 {
            var p = 0.0
            for k in 1..<(n / 2) { let f = Double(k) * df; if f >= fc / pow(2, 1.0 / 6) && f < fc * pow(2, 1.0 / 6) { p += ps[k] } }
            bands.append([fc, 10 * log10(max(p, 1e-30)) - db(refRms)])
            fc *= pow(2, 1.0 / 3)
        }
        csv("noise_\(sp.rawValue).csv", "band_hz,level_db_re_ref", bands)
        let corr = zip(y, yr).map { Double($0.0) * Double($0.1) }.reduce(0, +) / (rms(y) * rms(yr) * Double(y.count))
        say(String(format: "  %d ips: A-weighted %.1f dB re ref (%.1f dBFS);  unweighted 20 Hz–20 kHz %.1f dB re ref (%.1f dBFS);  L/R correlation %.3f",
                   sp.rawValue, 10 * log10(a) - db(refRms), 10 * log10(a), 10 * log10(u) - db(refRms), 10 * log10(u), corr))
        say("          third-octave bands (dB re ref): " + bands.enumerated().filter { [0, 4, 7, 10, 13, 16, 19, 22, 25, 28].contains($0.offset) }
            .map { String(format: "%.0f Hz %.0f", $0.element[0], $0.element[1]) }.joined(separator: ", "))
    }
    for d in [0.0, 0.4, 1.0] {
        let z = [Float](repeating: 0, count: Int(fs * 4))
        let (y, _) = runTape(z, z, drive: d, speed: .ips15)
        say(String(format: "  15 ips hiss at DRIVE %.1f: %.1f dBFS rms (unweighted)", d, db(rms(y, Int(fs), y.count))))
    }

    // 6. DC, silence, bypass
    say("\n== 6. DC, silence, bypass")
    let dc = [Float](repeating: 0.2, count: Int(fs * 3))
    let (ydc, _) = runTape(dc, dc, drive: 0.4, speed: .ips15, noise: false)
    let meanDC = ydc[Int(fs * 2)...].map { Double($0) }.reduce(0, +) / Double(Int(fs))
    say(String(format: "  DC 0.2 in → mean output over the last second %.2e (tape cannot record DC)", meanDC))
    let z = [Float](repeating: 0, count: Int(fs * 2))
    let (yz, _) = runTape(z, z, drive: 0.4, speed: .ips15, noise: false)
    say(String(format: "  silence in, noise off → peak %.2e", Double(yz.map { abs($0) }.max() ?? 0)))
    let sig = sine(440, 0.3, 1)
    let (yb, _) = runTape(sig, sig, drive: 0.7, speed: .ips15, on: false)
    say("  TAPE OFF → output identical to input: \(yb == sig)")

    // 7. aliasing
    say("\n== 7. Aliasing: largest non-harmonic component below 20 kHz (dB re fundamental)")
    for sp in speeds {
        for (f, lvl, dr) in [(5100.0, 10.0, 0.4), (10300.0, 6.0, 0.4), (10300.0, 12.0, 0.9), (13100.0, 8.0, 1.0)] {
            let amp = refPeak * pow(10, (lvl - SR1Measure.driveDB(dr)) / 20)
            let x = sine(f, amp, 1.0)
            let (y, _) = runTape(x, x, drive: dr, speed: sp, noise: false, transport: false)
            let ps = powerSpectrum(y, from: Int(fs * 0.3), to: y.count)
            let df = fs / 8192
            var harm = Set<Int>()
            for k in 1...8 { let hk = Int((f * Double(k) / df).rounded()); for j in -8...8 { harm.insert(hk + j) } }
            let k0 = Int((f / df).rounded())
            let fund = ps[(k0 - 3)...(k0 + 3)].reduce(0, +)
            var worst = 1e-30, wf = 0.0
            for k in 4..<Int(20000 / df) where !harm.contains(k) { if ps[k] > worst { worst = ps[k]; wf = Double(k) * df } }
            say(String(format: "  %d ips: %5.0f Hz at %+3.0f dB tape level, DRIVE %.1f (input %+.1f dBFS peak): %.1f dB at %.0f Hz",
                       sp.rawValue, f, lvl + SR1Measure.driveDB(dr), dr, db(amp), 10 * log10(worst / fund), wf))
        }
    }

    // 8. extreme input / NaN / Inf
    say("\n== 8. Extreme input stability")
    var ext = [Float](repeating: 0, count: Int(fs * 3))
    for i in 0..<ext.count {
        let t = Double(i) / fs
        if t < 0.5 { ext[i] = Float(1e6 * (i % 40 < 20 ? 1 : -1)) }                     // absurd square wave
        else if t < 0.6 { ext[i] = i % 97 == 0 ? .nan : (i % 89 == 0 ? .infinity : Float(sin(Double(i) * 0.3))) }
        else if t < 1.0 { ext[i] = Float(i % 2 == 0 ? 1 : -1) }                           // full-scale Nyquist
        else { ext[i] = Float(0.05 * sin(2 * Double.pi * 440 * t)) }                       // normal program again
    }
    for sp in speeds {
        let (ye, _) = runTape(ext, ext, drive: 1.0, speed: sp)
        let finite = ye.allSatisfy { $0.isFinite }
        let pk = Double(ye.map { abs($0) }.max() ?? 0)
        let tail = rms(ye, Int(fs * 2), ye.count), expect = 0.05 / 2.0.squareRoot()
        say(String(format: "  %d ips: all finite %@, peak %.3f, recovered level %.2f dB re input", sp.rawValue, finite ? "yes" : "NO", pk, db(tail / expect)))
    }

    // 9. switching: TAPE on/off and speed changes on a steady tone — the largest sample-to-sample step
    say("\n== 9. Switching (click check): 110 Hz + 2 kHz, max |Δy| inside the transitions vs steady state")
    let sw = zip(sine(110, 0.08, 3), sine(2000, 0.03, 3)).map { $0 + $1 }
    let (ys, _) = runTape(sw, sw, drive: 0.6, speed: .ips15, control: { i in
        let t = Double(i) / fs
        return (t >= 0.5 && t < 2.5, 0.6, t >= 1.2 && t < 1.9 ? .ips30 : .ips15)
    })
    func maxStep(_ a: Double, _ b: Double) -> Double {
        var m = 0.0; for i in Int(a * fs)..<Int(b * fs) { m = max(m, abs(Double(ys[i]) - Double(ys[i - 1]))) }; return m
    }
    let steady = max(maxStep(0.1, 0.45), maxStep(0.8, 1.15))
    for (name, a, b) in [("tape on", 0.49, 0.6), ("15→30 ips", 1.19, 1.3), ("30→15 ips", 1.89, 2.0), ("tape off", 2.49, 2.6)] {
        say(String(format: "  %-10@ max step %.4f  (steady-state max %.4f, ratio %.2f)", name as NSString, maxStep(a, b), steady, maxStep(a, b) / steady))
    }

    // 10. latency
    var imp = [Float](repeating: 0, count: 4800); imp[100] = 0.01
    let (yi, _) = runTape(imp, imp, drive: 0.4, speed: .ips30, noise: false, transport: false)
    let pkIdx = yi.indices.max { abs(yi[$0]) < abs(yi[$1]) } ?? 100
    say("\n== 10. Latency: impulse peak arrives \(pkIdx - 100) samples late (\(String(format: "%.2f", Double(pkIdx - 100) / fs * 1000)) ms)")

    try? report.write(to: out.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
}

// MARK: benchmark

func bench() {
    let secs = 60.0, n = Int(fs * secs)
    var x = [Float](repeating: 0, count: n)
    var s: UInt32 = 1
    for i in 0..<n { s = s &* 1664525 &+ 1013904223; x[i] = Float(Int32(bitPattern: s)) / Float(Int32.max) * 0.1 }
    for sp in speeds {
        let t = SR1Tape()
        let p0 = Date(); t.prepare(sampleRate: fs); let prep = Date().timeIntervalSince(p0)
        print(String(format: "prepare(): %.2f ms (control thread)", prep * 1000))
        var l = x, r = x
        var worst = 0.0
        let t0 = Date()
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            var i = 0
            while i < n {
                let b0 = Date()
                t.process(lp.baseAddress! + i, rp.baseAddress! + i, frames: 256, sampleRate: fs, on: true, drive: 0.7, speed: sp)
                worst = max(worst, Date().timeIntervalSince(b0)); i += 256
            }
        } }
        let dt = Date().timeIntervalSince(t0)
        print(String(format: "%d ips: %.0f s of stereo audio in %.3f s → %.0f× realtime, %.2f %% of one core, %.1f ns per stereo frame, worst 256-frame block %.1f µs (budget %.0f µs)",
                     sp.rawValue, secs, dt, secs / dt, dt / secs * 100, dt / Double(n) * 1e9, worst * 1e6, 256 / fs * 1e6))
    }
    // old SR-1 for comparison
    let o = OldSR1(); var l = x, r = x
    let t0 = Date(); o.process(&l, &r, drive: 0.7, sr: fs)
    let dt = Date().timeIntervalSince(t0)
    print(String(format: "previous SR-1: %.2f %% of one core", dt / secs * 100))
}

// MARK: listening renders

func render(_ input: URL, _ outDir: URL) {
    guard let (l, r) = readWav(input) else { print("cannot read \(input.path) (needs 32-bit float stereo WAV)"); exit(1) }
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let name = input.deletingPathExtension().lastPathComponent
    // The instrument feeds the tape after the master level (default 0.6 on the cubic taper = −13.6 dB, then the
    // −0.3 dB ceiling). The dry renders are at unity, so: scale down into the tape, back up after it, so every
    // variant plays at the dry file's loudness and DRIVE lands where it does in the app at the default master level.
    let master = Float(pow(0.6, 3) * pow(10, -0.3 / 20))
    func variant(_ tag: String, _ f: ([Float], [Float]) -> ([Float], [Float])) {
        let (a, b) = f(l.map { $0 * master }, r.map { $0 * master })
        writeWav(outDir.appendingPathComponent("\(name) - \(tag).wav"), a.map { $0 / master }, b.map { $0 / master })
    }
    variant("1 tape off") { ($0, $1) }
    variant("2 tape 15ips drive 0.40 nominal") { runTape($0, $1, drive: 0.4, speed: .ips15) }
    variant("3 tape 15ips drive 0.65 moderate") { runTape($0, $1, drive: 0.65, speed: .ips15) }
    variant("4 tape 15ips drive 0.90 hot") { runTape($0, $1, drive: 0.9, speed: .ips15) }
    variant("5 tape 30ips drive 0.40 nominal") { runTape($0, $1, drive: 0.4, speed: .ips30) }
    variant("6 tape 30ips drive 0.65 moderate") { runTape($0, $1, drive: 0.65, speed: .ips30) }
    variant("7 tape 30ips drive 0.90 hot") { runTape($0, $1, drive: 0.9, speed: .ips30) }
    variant("8 previous SR-1 drive 0.65") { a, b in var x = a, y = b; OldSR1().process(&x, &y, drive: 0.65, sr: fs); return (x, y) }
    print("rendered \(name)")
}

let args = CommandLine.arguments
switch args.count > 1 ? args[1] : "" {
case "measure": measure(URL(fileURLWithPath: args.count > 2 ? args[2] : "out"))
case "bench": bench()
case "render" where args.count > 3: render(URL(fileURLWithPath: args[2]), URL(fileURLWithPath: args[3]))
default: print("usage: tape-lab measure <outdir> | bench | render <in.wav> <outdir>")
}
