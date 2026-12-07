import Foundation
import PolyharmoniconCore

// Section 1/4: what the factory tables are. Frame level, peak, RMS, crest, DC, spectral extent, wrap seam, loudness
// spread across the scan, and what a classic linear blend does to level between frames.

func runTables(_ rep: Report) {
    let lib = classicLib()
    rep.line("FACTORY TABLES (classic library, \(lib.count) tables)")
    rep.line("frame = peak-normalised single cycle, 2048 samples. rms/peak in linear, crest in dB, top = highest harmonic > -80 dB re strongest")
    rep.line(String(format: "%-3@ %-11@ %2@ | %-5@ %7@ %7@ %6@ %8@ %5@ %7@ %8@", "id" as NSString, "name" as NSString, "fr" as NSString, "frame" as NSString,
                    "peak" as NSString, "rms" as NSString, "crest" as NSString, "dc" as NSString, "top" as NSString, "cent(h)" as NSString, "seam" as NSString))
    var allRMS: [Double] = []
    var rows: [[Double]] = []
    for t in lib {
        var rmsList: [Double] = []
        for (fi, f) in t.frames.enumerated() {
            let pk = peak(f), r = rms(f), dc = Double(f.reduce(0, +)) / Double(f.count)
            let h = cycleHarmonics(f, count: 400)
            let mx = h.max() ?? 1
            var top = 1
            for k in 0..<h.count where h[k] > mx * 1e-4 { top = k + 1 }
            var num = 0.0, den = 0.0
            for (k, a) in h.enumerated() { num += Double(k + 1) * a * a; den += a * a }
            let seam = abs(f[0] - f[f.count - 1])
            rep.line(String(format: "%-3d %-11@ %2d | f%-4d %7.3f %7.3f %6.1f %8.1e %5d %7.2f %8.4f", t.id, t.name as NSString, t.frames.count, fi, pk, r, db(pk / r), dc, top, num / den, Double(seam)))
            rmsList.append(r); allRMS.append(r)
            rows.append([Double(t.id), Double(fi), pk, r, Double(top), num / den])
        }
        let lo = rmsList.min()!, hi = rmsList.max()!
        rep.line(String(format: "      -> frame RMS spread within table: %.1f dB", db(hi / lo)))
    }
    rep.line(String(format: "mean frame RMS over library: %.3f (peak-normalised; sine 0.707, saw 0.577)", allRMS.reduce(0, +) / Double(allRMS.count)))
    rep.csv("tables_frames.csv", ["id", "frame", "peak", "rms", "top", "centroid_h"], rows)

    // K-weighted loudness of every frame at three pitches, relative to the table's first frame
    rep.line("")
    rep.line("LOUDNESS ACROSS A TABLE (K-weighted, dB re frame 0, steady tone at 110 / 440 / 1760 Hz), classic peak-normalised frames")
    var worst = 0.0
    for t in lib {
        var line = String(format: "%-3d %-11@", t.id, t.name as NSString)
        for f0 in [110.0, 440.0, 1760.0] {
            let ls = t.frames.map { kLoudness(cycleHarmonics($0, count: min(1000, Int(20000 / f0))), f0: f0) }
            let rel = ls.map { $0 - ls[0] }
            line += String(format: "  %6.0f:", f0) + rel.map { String(format: "%+5.1f", $0) }.joined(separator: " ")
            worst = max(worst, (rel.max() ?? 0) - (rel.min() ?? 0))
        }
        rep.line(line)
    }
    rep.line(String(format: "worst frame-to-frame loudness spread in any table/pitch: %.1f dB", worst))

    // determinism of the library build
    let a = CuratedWavetables.build(), b = CuratedWavetables.build()
    var diffTables: [String] = []
    for i in 0..<a.count where a[i].frames != b[i].frames { diffTables.append(a[i].name) }
    rep.line("")
    rep.line("BUILD DETERMINISM: tables whose samples differ between two builds: \(diffTables.isEmpty ? "none" : diffTables.joined(separator: ", "))")

    // linear blend between frames, classic: RMS along the scan
    rep.line("")
    rep.line("CLASSIC BLEND: RMS along the scan at midpoints of each gap (dB re frame 0 RMS) — the classic engine crossfades linearly")
    for t in lib {
        let wd = WavetableData(t)
        var line = String(format: "%-3d %-11@", t.id, t.name as NSString)
        let base = cycleRMS(wd, scan: 0)
        for g in 0..<(t.frames.count - 1) {
            let s = (Double(g) + 0.5) / Double(t.frames.count - 1)
            line += String(format: "  gap%d %+5.1f", g, db(cycleRMS(wd, scan: s) / base))
        }
        rep.line(line)
    }
}

func cycleRMS(_ wd: WavetableData, scan: Double, freq: Double = 50) -> Double {
    var s = 0.0
    let n = 4096
    for i in 0..<n { let v = wd.sample(phase: Double(i) / Double(n), scan: scan, freq: freq); s += v * v }
    return (s / Double(n)).squareRoot()
}

/// The twelve tables written for the new voice: what they are, how they scan through the classic and the new engine.
func runWaveSet(_ rep: Report) {
    rep.line("")
    rep.line("WAVE FACTORY SET (ids 17…28) — frames, spectral extent, brightness order, and the scan through each engine")
    rep.line("centroid in Hz at 220 Hz (power weighted); mono = how many of the frame-to-frame steps raise the centroid; lufsPP = K-weighted loudness swing over the scan (dB) at 220 Hz")
    let full = WaveBankOptions()
    rep.line(String(format: "%-3@ %-13@ %2@ %5@ %-31@ %9@ %9@ %s", "id" as NSString, "name" as NSString, "fr" as NSString, "topH" as NSString, "frame centroids (Hz)" as NSString,
                    "OLD lufsPP" as NSString, "NEW lufsPP" as NSString, "mono"))
    var heat: [[Double]] = []
    for t in waveSet() {
        let cents = t.frames.map { f -> Double in
            let h = cycleHarmonics(f, count: 90)
            var num = 0.0, den = 0.0
            for (k, a) in h.enumerated() { num += Double(k + 1) * 220 * a * a; den += a * a }
            return num / den
        }
        var top = 1
        for f in t.frames { let h = cycleHarmonics(f, count: 200); let m = h.max()!; for k in 0..<h.count where h[k] > m * 1e-3 { top = max(top, k + 1) } }
        let up = zip(cents, cents.dropFirst()).filter { $1 > $0 }.count
        let old = scanStats(cycleFromOld(t), f0: 220, steps: 80).0, new = scanStats(cycleFromBank(t, full), f0: 220, steps: 80).0
        rep.line(String(format: "%-3d %-13@ %2d %5d %-31@ %9.2f %9.2f %d/%d", t.id, t.name as NSString, t.frames.count, top,
                        cents.map { String(format: "%.0f", $0) }.joined(separator: " ") as NSString, old.lufsPP, new.lufsPP, up, cents.count - 1))
        // heat map: scan × harmonic (dB re the table's loudest harmonic), 120 scan steps × 48 harmonics
        let cyc = cycleFromBank(t, full)
        for i in 0...120 {
            let h = cycleHarmonics(cyc(Double(i) / 120), count: 48)
            heat.append([Double(t.id), Double(i) / 120] + h.map { db(max($0, 1e-4)) })
        }
    }
    rep.csv("waveset_heat.csv", ["id", "scan"] + (1...48).map { "h\($0)" }, heat)
}
