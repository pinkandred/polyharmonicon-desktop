import Foundation
import PolyharmoniconCore

// Sections 3, 5, 6: what a scan through a table does. Every candidate is asked for the single cycle at scan position s;
// the harmonic content of that cycle is what the ear follows while a note travels the table.

typealias CycleAt = (_ scan: Double) -> [Float]

func cycleFromOld(_ wt: Wavetable) -> CycleAt {
    let d = WavetableData(wt)
    return { s in (0..<2048).map { Float(d.sample(phase: Double($0) / 2048, scan: s, freq: 40)) } }
}
func cycleFromBank(_ wt: Wavetable, _ o: WaveBankOptions, sharp: Double = 1) -> CycleAt {
    let b = WaveBank(wt, options: o)
    return { s in
        let r = b.resolve(scan: s, sharp: sharp); let sel = b.select(freq: 40)
        return (0..<2048).map { b.sample(phase: Double($0) / 2048, fa: r.fa, fb: r.fb, t: r.t, gain: r.g, sel: sel) }
    }
}

/// Candidate: morph in the harmonic domain, log-magnitude with unwrapped phase (what a "spectral morph" plug-in does).
/// Built from the same frames the bank stores (so loudness and alignment are shared), then RMS-flattened.
func cycleFromLogMag(_ wt: Wavetable, _ o: WaveBankOptions) -> CycleAt {
    let b = WaveBank(wt, options: o)
    let fc = b.frameCount
    var re: [[Double]] = [], im: [[Double]] = []
    for f in 0..<fc {
        var x = b.cycle(level: 0, frame: f).map { Double($0) }, y = [Double](repeating: 0, count: 2048)
        fft(&x, &y); re.append(x); im.append(y)
    }
    let target = o.targetRMS
    return { s in
        let xs = min(1, max(0, s)) * Double(fc - 1)
        let a = min(fc - 2, Int(xs)); let t = xs - Double(a)
        if fc < 2 { return b.cycle(level: 0, frame: 0) }
        var or = [Double](repeating: 0, count: 2048), oi = or
        var peakMag = 1e-12
        for k in 1..<1024 { peakMag = max(peakMag, hypot(re[a][k], im[a][k]), hypot(re[a + 1][k], im[a + 1][k])) }
        let floorM = peakMag * 1e-3
        for k in 1..<1024 {
            let m0 = hypot(re[a][k], im[a][k]) + floorM, m1 = hypot(re[a + 1][k], im[a + 1][k]) + floorM
            let p0 = atan2(im[a][k], re[a][k]), p1 = atan2(im[a + 1][k], re[a + 1][k])
            var dp = p1 - p0; while dp > .pi { dp -= 2 * .pi }; while dp < -.pi { dp += 2 * .pi }
            let m = exp((1 - t) * log(m0) + t * log(m1)) - floorM * 0, p = p0 + t * dp
            or[k] = m * cos(p); oi[k] = m * sin(p); or[2048 - k] = or[k]; oi[2048 - k] = -oi[k]
        }
        // inverse via forward FFT of the conjugate
        for k in 0..<2048 { oi[k] = -oi[k] }
        fft(&or, &oi)
        var x = or.map { Float($0 / 2048) }
        let r = rms(x); if r > 1e-9 { let g = Float(target / r); for i in 0..<2048 { x[i] *= g } }
        return x
    }
}

struct ScanStats { var lufsPP = 0.0, lufsSD = 0.0, peakMax = 0.0, peakMin = 0.0, centKink = 0.0, centMono = 0.0, fluxCV = 0.0, rmsPP = 0.0 }

/// `f0` only sets the K-weighting / harmonic count used to summarise each cycle.
func scanStats(_ cyc: CycleAt, f0: Double = 220, steps: Int = 240) -> (ScanStats, [[Double]]) {
    var loud: [Double] = [], cent: [Double] = [], pk: [Double] = [], rm: [Double] = []
    var spectra: [[Double]] = []
    let cnt = min(300, Int(20000 / f0))
    var rows: [[Double]] = []
    for i in 0...steps {
        let s = Double(i) / Double(steps)
        let c = cyc(s)
        let h = cycleHarmonics(c, count: cnt)
        spectra.append(h)
        loud.append(kLoudness(h, f0: f0))
        var num = 0.0, den = 0.0
        for (k, a) in h.enumerated() { num += Double(k + 1) * f0 * a * a; den += a * a }
        cent.append(num / max(den, 1e-30))
        pk.append(peak(c)); rm.append(rms(c))
        rows.append([s, loud.last!, cent.last!, pk.last!, rm.last!])
    }
    var st = ScanStats()
    st.lufsPP = loud.max()! - loud.min()!
    let mean = loud.reduce(0, +) / Double(loud.count)
    st.lufsSD = (loud.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(loud.count)).squareRoot()
    st.peakMax = peak(pk.map { Float($0) }); st.peakMin = pk.min()!
    st.rmsPP = db(rm.max()! / max(rm.min()!, 1e-9))
    // centroid trajectory: smoothness (max |second difference| in octaves per step²) and monotonicity violations
    let lc = cent.map { log2($0) }
    var kink = 0.0, back = 0.0
    for i in 1..<(lc.count - 1) { kink = max(kink, abs(lc[i + 1] - 2 * lc[i] + lc[i - 1])) }
    for i in 1..<lc.count where lc[i] - lc[i - 1] < 0 { back += lc[i - 1] - lc[i] }
    st.centKink = kink; st.centMono = back
    // spectral flux (log-spectral distance between neighbours), evenness = coefficient of variation
    var flux: [Double] = []
    for i in 1..<spectra.count {
        var d = 0.0; var n = 0.0
        let floorA = 1e-3
        for k in 0..<cnt {
            let a = max(spectra[i][k], floorA), b = max(spectra[i - 1][k], floorA)
            d += pow(20 * log10(a / b), 2); n += 1
        }
        flux.append((d / n).squareRoot())
    }
    let fm = flux.reduce(0, +) / Double(flux.count)
    st.fluxCV = (flux.map { ($0 - fm) * ($0 - fm) }.reduce(0, +) / Double(flux.count)).squareRoot() / max(fm, 1e-9)
    return (st, rows)
}

func runScan(_ rep: Report) {
    var base = WaveBankOptions(); base.flatLoudness = false; base.alignPhase = false
    var aligned = base; aligned.alignPhase = true
    var flat = base; flat.flatLoudness = true
    let full = WaveBankOptions()
    let lib = classicLib()
    let synth = syntheticTables()
    let groups: [(String, [(String, Wavetable)])] = [
        ("SYNTHETIC TABLES", synth.map { ($0.name, $0.wt) }),
        ("FACTORY TABLES", lib.map { ("\($0.id) \($0.name)", $0) }),
    ]
    rep.line("SCAN TRAJECTORY — harmonic content of the cycle at 241 scan positions, summarised at 220 Hz")
    rep.line("lufs PP = K-weighted loudness swing across the whole scan (dB) · kink = sharpest bend of log2 centroid · back = total backward centroid motion (oct)")
    rep.line("flux CV = unevenness of spectral speed (0 = constant-speed morph) · peak = max |x| over the scan")
    let cands: [(String, (Wavetable) -> CycleAt)] = [
        ("OLD linear", { cycleFromOld($0) }),
        ("NEW linear (no align, no flat)", { cycleFromBank($0, base) }),
        ("NEW +align", { cycleFromBank($0, aligned) }),
        ("NEW +flat loudness", { cycleFromBank($0, flat) }),
        ("NEW align+flat (chosen)", { cycleFromBank($0, full) }),
        ("NEW align+flat, sharp .3", { cycleFromBank($0, full, sharp: 0.3) }),
        ("NEW power-morph (dense 8)", { var o = full; o.morph = 1; return cycleFromBank($0, o) }),
        ("log-magnitude morph", { cycleFromLogMag($0, full) }),
    ]
    var agg: [String: [ScanStats]] = [:]
    for (gname, tabs) in groups {
        rep.line("")
        rep.line(gname)
        rep.line(String(format: "%-22@ %-31@ %7@ %6@ %6@ %6@ %6@", "table" as NSString, "candidate" as NSString, "lufsPP" as NSString, "kink" as NSString, "back" as NSString, "fluxCV" as NSString, "peak" as NSString))
        for (name, wt) in tabs {
            for (cn, mk) in cands {
                let (st, rows) = scanStats(mk(wt))
                agg[gname + "|" + cn, default: []].append(st)
                rep.line(String(format: "%-22@ %-31@ %7.2f %6.3f %6.3f %6.2f %6.2f", name as NSString, cn as NSString, st.lufsPP, st.centKink, st.centMono, st.fluxCV, st.peakMax))
                if cn.hasPrefix("NEW align+flat (chosen)") || cn == "OLD linear" {
                    rep.csv("scan_\(name.replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: ">", with: "-").replacingOccurrences(of: ":", with: "_"))_\(cn == "OLD linear" ? "old" : "new").csv", ["scan", "loud_dB", "centroid_hz", "peak", "rms"], rows)
                }
            }
        }
    }
    rep.line("")
    rep.line("MEANS")
    rep.line(String(format: "%-16@ %-31@ %7@ %6@ %6@ %6@ %6@", "set" as NSString, "candidate" as NSString, "lufsPP" as NSString, "kink" as NSString, "back" as NSString, "fluxCV" as NSString, "peak" as NSString))
    for (gname, _) in groups { for (cn, _) in cands {
        let a = agg[gname + "|" + cn]!
        func m(_ f: (ScanStats) -> Double) -> Double { a.map(f).reduce(0, +) / Double(a.count) }
        rep.line(String(format: "%-16@ %-31@ %7.2f %6.3f %6.3f %6.2f %6.2f", String(gname.prefix(9)) as NSString, cn as NSString, m { $0.lufsPP }, m { $0.centKink }, m { $0.centMono }, m { $0.fluxCV }, m { $0.peakMax }))
    } }
}

/// Section 6: two frames with identical magnitude spectra and different phase — loudness and peak at the midpoint of the blend.
func runPhase(_ rep: Report) {
    rep.line("")
    rep.line("PHASE — identical magnitude spectra, different phase relationship (saw, 20 harmonics). Blend midpoint vs the end frames.")
    rep.line("RMS dip = level of the 50 % blend re frame 0 (dB); peak = max|x| of the 50 % blend (frame peaks are 1.0)")
    var plain = WaveBankOptions(); plain.flatLoudness = false; plain.alignPhase = false
    var al = plain; al.alignPhase = true
    var alf = WaveBankOptions()
    rep.line(String(format: "%-18@ %-26@ %8@ %8@", "table" as NSString, "candidate" as NSString, "RMS dip" as NSString, "peak" as NSString))
    for t in syntheticTables() where t.name.hasPrefix("phase:") {
        for (cn, mk) in [("OLD", cycleFromOld(t.wt)), ("NEW plain", cycleFromBank(t.wt, plain)), ("NEW +align", cycleFromBank(t.wt, al)),
                         ("NEW align+flat (chosen)", cycleFromBank(t.wt, alf)), ("log-magnitude", cycleFromLogMag(t.wt, alf))] {
            let c0 = mk(0), c5 = mk(0.5)
            rep.line(String(format: "%-18@ %-26@ %+8.2f %8.3f", t.name as NSString, cn as NSString, db(rms(c5) / rms(c0)), peak(c5)))
        }
    }
}

/// Loudness of a scan as the pitch changes: the K-weighted level swing over the whole table at three pitches.
func runLoudness(_ rep: Report) {
    rep.line("")
    rep.line("LOUDNESS OVER A SCAN vs PITCH — K-weighted swing (max−min over the scan, dB), all 28 factory tables, mean / worst")
    var rmsO = WaveBankOptions(); rmsO.loudnessRefHz = 0
    var kw220 = rmsO; kw220.loudnessRefHz = 220
    var kw440 = rmsO; kw440.loudnessRefHz = 440
    var kw880 = rmsO; kw880.loudnessRefHz = 880
    var pm = kw440; pm.morph = 1
    let lib = classicLib() + waveSet()
    let cands: [(String, (Wavetable) -> CycleAt)] = [("OLD peak-normalised", { cycleFromOld($0) }), ("NEW RMS", { cycleFromBank($0, rmsO) }),
        ("NEW K-weighted @220", { cycleFromBank($0, kw220) }), ("NEW K-weighted @330", { var o = rmsO; o.loudnessRefHz = 330; return cycleFromBank($0, o) }), ("NEW K-weighted @440", { cycleFromBank($0, kw440) }), ("NEW K-weighted @880", { cycleFromBank($0, kw880) }),
        ("NEW K@440 + power morph", { cycleFromBank($0, pm) })]
    rep.line(String(format: "%-26@ %20@ %20@ %20@", "candidate" as NSString, "110 Hz mean/worst" as NSString, "440 Hz" as NSString, "1760 Hz" as NSString))
    for (cn, mk) in cands {
        var cells: [String] = []
        for f0 in [110.0, 440.0, 1760.0] {
            let v = lib.map { scanStats(mk($0), f0: f0, steps: 60).0.lufsPP }
            cells.append(String(format: "%6.2f / %5.2f", v.reduce(0, +) / Double(v.count), v.max()!))
        }
        rep.line(String(format: "%-26@ %20@ %20@ %20@", cn as NSString, cells[0] as NSString, cells[1] as NSString, cells[2] as NSString))
    }
}
