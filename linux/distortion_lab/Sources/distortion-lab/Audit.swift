import Foundation
import PolyharmoniconCore

// AUDIT of the first distortion family: the four DISTORTION modes (PHShaper) and the four BIT CRUSHER modes, through the real TrackFXProcessor.

func legacyProc(_ type: String, _ mode: String, _ over: [String: Double], rate: Double = 48000) -> Proc {
    { x in fxRun(fxSlot(type, mode, over), x, rate: rate).l }
}
let legacyDrive: [(type: String, mode: String, name: String, key: String, extra: [String: Double])] = [
    ("distortion", "soft", "SOFT CLIP", "DRIVE", [:]),
    ("distortion", "tapesat", "TAPE SAT v1", "SAT", [:]),
    ("distortion", "waveshaper", "WAVESHAPER", "SHAPE", [:]),
    ("distortion", "fuzz", "FUZZ v1", "GAIN", [:]),
    ("bit-crusher", "sampleonly", "CRUSH SAMPLE-ONLY", "RATE", [:]),
    ("bit-crusher", "bitonly", "CRUSH BIT-ONLY", "BITS", [:]),
    ("bit-crusher", "both", "CRUSH BOTH", "BITS", ["RATE": 70]),
    ("bit-crusher", "lofisat", "CRUSH LOFI+SAT", "BITS", ["RATE": 70, "SAT": 50]),
]

func runAudit(_ rep: Report) {
    rep.line("AUDIT of the first distortion processors (PHShaper: SOFT CLIP / TAPE SAT / WAVESHAPER / FUZZ; bit crusher: 4 modes) — through the real TrackFXProcessor, MIX 100, TONE 50")
    rep.line()
    // 1. transfer curve and THD vs level at 1 kHz, DRIVE at 50
    rep.line("1. TRANSFER AND THD vs INPUT LEVEL (1 kHz sine, primary control 50, other controls default, MIX 100)")
    rep.line("   gain = fundamental out re in (dB); THD % (harmonics 2…10); even/odd = (odd energy / even energy) dB; DC = mean output")
    for m in legacyDrive where m.type == "distortion" {
        rep.line("   \(m.name)")
        for lvl in [-50.0, -30, -20, -12, -6, 0, 6] {
            var o = m.extra; o[m.key] = 50; o["MIX"] = 100
            let r = sineMetrics(legacyProc(m.type, m.mode, o), f: 1000, ampDB: lvl)
            rep.line("     in \(fmt(lvl, 5, 0)) dBFS: gain \(fmt(r.gainDB))  THD \(fmt(r.thdPct, 6, 2)) %  odd/even \(fmt(r.oddEvenDB))  DC \(String(format: "%+.4f", r.dc))  crest \(fmt(r.crestDB, 5, 1))")
        }
    }
    rep.line()
    // 2. harmonic spectrum
    rep.line("2. HARMONIC SPECTRUM (1 kHz at −12 dBFS, primary control 50): H2…H9 in dB re the fundamental")
    for m in legacyDrive where m.type == "distortion" {
        var o = m.extra; o[m.key] = 50; o["MIX"] = 100
        let r = sineMetrics(legacyProc(m.type, m.mode, o), f: 1000, ampDB: -12)
        rep.line("   \(m.name.padding(toLength: 14, withPad: " ", startingAt: 0)) " + r.harmDB.prefix(8).map { fmt($0, 7, 1) }.joined())
    }
    rep.line()
    // 3. alias energy: high fundamentals
    rep.line("3. ALIASING (inharmonic energy ≤ 20 kHz re total, dB; −12 dBFS sine, primary control 75): lower is cleaner")
    for m in legacyDrive where m.type == "distortion" {
        var o = m.extra; o[m.key] = 75; o["MIX"] = 100
        var s = "   \(m.name.padding(toLength: 14, withPad: " ", startingAt: 0))"
        for f in [1000.0, 3000, 5011, 8009, 12011] { s += "  \(Int(f)) Hz: " + fmt(sineMetrics(legacyProc(m.type, m.mode, o), f: f, ampDB: -12).aliasDB, 7, 1) }
        rep.line(s)
    }
    rep.line()
    // 4. IMD
    rep.line("4. INTERMODULATION (primary control 50): SMPTE 60 Hz + 7 kHz (−12 dBFS sum): sidebands %; CCIF 19 + 20 kHz: difference tone @1 kHz / 2f1−f2 @18 kHz, dB")
    for m in legacyDrive where m.type == "distortion" {
        var o = m.extra; o[m.key] = 50; o["MIX"] = 100
        let p = legacyProc(m.type, m.mode, o); let c = imdCCIF(p, ampDB: -12)
        rep.line("   \(m.name.padding(toLength: 14, withPad: " ", startingAt: 0)) SMPTE \(fmt(imdSMPTE(p, ampDB: -12), 6, 2)) %   CCIF diff \(fmt(c.diffDB)) dB  3rd \(fmt(c.thirdDB)) dB")
    }
    rep.line()
    // 5. frequency response and drive-level behaviour
    rep.line("5. SMALL-SIGNAL RESPONSE (−40 dBFS, primary 50, TONE 50): dB at 50 Hz / 200 Hz / 1 kHz / 5 kHz / 12 kHz")
    for m in legacyDrive where m.type == "distortion" {
        var o = m.extra; o[m.key] = 50; o["MIX"] = 100
        let p = legacyProc(m.type, m.mode, o)
        rep.line("   \(m.name.padding(toLength: 14, withPad: " ", startingAt: 0)) " + [50.0, 200, 1000, 5000, 12000].map { fmt(responseDB(p, f: $0), 7, 2) }.joined())
    }
    rep.line()
    rep.line("6. GAIN STAGING: output level vs the primary control (a chord at −14 dBFS RMS-ish; dB change in K-weighted loudness re the control at 0)")
    let chord = chordSig(48000 * 2)
    for m in legacyDrive where m.type == "distortion" {
        var line = "   \(m.name.padding(toLength: 14, withPad: " ", startingAt: 0))"
        var ref = 0.0
        for d in [0.0, 25, 50, 75, 100] {
            var o = m.extra; o[m.key] = d; o["MIX"] = 100
            let y = fxRun(fxSlot(m.type, m.mode, o), chord).l
            let l = lufs(y, y); if d == 0 { ref = l }
            line += "  \(Int(d)): " + String(format: "%+5.1f", l - ref) + " LU (\(String(format: "%5.1f", lufs(y, y))))"
        }
        rep.line(line)
    }
    rep.line()
    // 7. chord / transients
    rep.line("7. CHORD ROUGHNESS (power off the chord's harmonic series, dB; the input is < −90) and DRUM CREST (dB; input crest in brackets), primary 50 / 90")
    let drums = drumSig(48000 * 2)
    rep.line("   input chord roughness \(fmt(chordRoughness(chord, notes: [130.81, 164.81, 196.0, 246.94])))   drum crest \(fmt(crest(drums)))")
    for m in legacyDrive where m.type == "distortion" {
        var line = "   \(m.name.padding(toLength: 14, withPad: " ", startingAt: 0))"
        for d in [50.0, 90] {
            var o = m.extra; o[m.key] = d; o["MIX"] = 100
            let y = fxRun(fxSlot(m.type, m.mode, o), chord).l, z = fxRun(fxSlot(m.type, m.mode, o), drums).l
            line += "  [\(Int(d))] rough " + fmt(chordRoughness(y, notes: [130.81, 164.81, 196.0, 246.94])) + "  drum crest " + fmt(crest(z))
        }
        rep.line(line)
    }
    rep.line()
    // 8. stereo
    rep.line("8. STEREO (a stereo chain: mid = a sine at 300 Hz, side = a different sine at 500 Hz; primary 75). Channel independence and image")
    for m in legacyDrive where m.type != "x" {
        var o = m.extra; o[m.key] = 75; o["MIX"] = 100
        let n = 8000 + 32768
        let mid = sine(300, n, amp: 0.2), side = sine(500, n, amp: 0.2)
        let (l, r) = fxRun(fxSlot(m.type, m.mode, o), mid, side: side)
        // hard-panned: only the left channel has signal (mid = side)
        let (l2, r2) = fxRun(fxSlot(m.type, m.mode, o), mid, side: mid)
        // antiphase: mid 0, side only
        let (l3, r3) = fxRun(fxSlot(m.type, m.mode, o), [Float](repeating: 0, count: n), side: side)
        rep.line("   \(m.name.padding(toLength: 18, withPad: " ", startingAt: 0)) L/R corr \(fmt(corr(l, r), 6, 3))   hard-left: R leak \(fmt(db(rms(r2, 8000, n) / max(rms(l2, 8000, n), 1e-12)), 6, 1)) dB   antiphase corr \(fmt(corr(l3, r3), 6, 3))")
    }
    rep.line()
    // 9. MIX and endpoints
    rep.line("9. MIX: output at MIX 0 equals the dry input delayed by the oversampling latency (distortion: 39 samples; bit crusher: none); MIX 100 wet only")
    let bus = noiseSig(24000, seed: 5)
    for m in legacyDrive {
        var o = m.extra; o[m.key] = 80; o["MIX"] = 0
        let (l, _) = fxRun(fxSlot(m.type, m.mode, o), bus)
        var best = 0, bv = Double.infinity
        for lag in 0...80 { var e = 0.0; for i in 6000..<12000 { let d = Double(l[i] - bus[i - lag]); e += d * d }; if e < bv { bv = e; best = lag } }
        rep.line("   \(m.name.padding(toLength: 18, withPad: " ", startingAt: 0)) MIX 0: residual vs dry at lag \(best): \(String(format: "%.2e", bv))")
    }
    rep.line()
    // 10. sample-rate dependence
    rep.line("10. SAMPLE-RATE DEPENDENCE (primary 75, 1 kHz −12 dBFS): THD % and TONE-30 response at 44.1 / 48 / 96 kHz")
    for m in legacyDrive where m.type == "distortion" {
        var line = "   \(m.name.padding(toLength: 14, withPad: " ", startingAt: 0))"
        for rate in [44100.0, 48000, 96000] {
            var o = m.extra; o[m.key] = 75; o["MIX"] = 100; var o2 = o; o2["TONE"] = 30
            let r = sineMetrics(legacyProc(m.type, m.mode, o, rate: rate), f: 1000, ampDB: -12, rate: rate)
            let t = responseDB(legacyProc(m.type, m.mode, o2, rate: rate), f: 8000, rate: rate)
            line += "  \(Int(rate)): THD \(fmt(r.thdPct, 5, 2)) / 8k@TONE30 \(fmt(t, 6, 1)) dB"
        }
        rep.line(line)
    }
    rep.line()
    // 11. extreme / stability
    rep.line("11. EXTREME INPUT (±100, ±1e6, NaN, Inf, denormal-level): output finite? peak?")
    for m in legacyDrive {
        var o = m.extra; o[m.key] = 100; o["MIX"] = 100
        var x = sine(300, 6000, amp: 100); x[100] = .nan; x[200] = .infinity; x[300] = 1e6; x[400] = -1e6
        let y = fxRun(fxSlot(m.type, m.mode, o), x).l
        let tiny = fxRun(fxSlot(m.type, m.mode, o), [Float](repeating: 1e-39, count: 6000)).l
        let nonfinite = y.filter { !$0.isFinite }.count, denorm = tiny.filter { $0 != 0 && abs($0) < 1.2e-38 }.count
        rep.line("   \(m.name.padding(toLength: 18, withPad: " ", startingAt: 0)) non-finite \(nonfinite) of \(y.count)   peak \(fmt(Double(y.filter { $0.isFinite }.map { abs($0) }.max() ?? 0), 8, 2))   denormals out for denormal in: \(denorm)")
    }
    rep.line()
    // 12. bit-crusher mechanism audit
    rep.line("12. BIT CRUSHER MECHANISM (what the first one actually does)")
    for (mode, name) in [("bitonly", "BIT-ONLY"), ("sampleonly", "SAMPLE-ONLY")] {
        rep.line("   \(name):")
        for v in [0.0, 25, 50, 75, 100] {
            var o: [String: Double] = ["MIX": 100]
            o[mode == "bitonly" ? "BITS" : "RATE"] = v
            let x = sine(440, 8000 + 16384, amp: 0.4)
            let y = fxRun(fxSlot("bit-crusher", mode, o), x).l
            // distinct output levels (quantisation steps) and hold structure
            let levels = Set(y[8000...].map { Int(($0 * 1_000_000).rounded()) }).count
            var runs: [Int] = []; var run = 1
            for i in 8001..<y.count { if y[i] == y[i - 1] { run += 1 } else { runs.append(run); run = 1 } }
            let mx = runs.max() ?? 0, mn = runs.min() ?? 0
            let eff = mode == "bitonly" ? "bits knob \(Int(v)) → \(String(format: "%.1f", v / 100 * 15 + 1)) bits" : "hold min/max run \(mn)/\(mx) samples"
            rep.line("     knob \(fmt(v, 4, 0)): distinct output levels \(levels)   \(eff)   output peak \(fmt(Double(y[8000...].map { abs($0) }.max() ?? 0), 6, 3)) (input 0.400)")
        }
    }
    // pre-saturation: the quantiser sees softSat(x*1.4)
    let tiny = fxRun(fxSlot("bit-crusher", "bitonly", ["BITS": 100, "MIX": 100]), sine(1000, 16384, amp: 0.01)).l
    rep.line("   at BITS 100 (16 bit) a 0.01 sine comes out at \(fmt(Double(tiny[8000...].map { abs($0) }.max() ?? 0) / 0.01, 6, 3)) × its input level; (soft-saturation 1.4 before the quantiser)")
    let dcIn = fxRun(fxSlot("bit-crusher", "bitonly", ["BITS": 0, "MIX": 100]), [Float](repeating: 0.1, count: 8000)).l
    rep.line("   BITS 0 (2 bits: 4 levels): DC input 0.1 → \(dcIn[7000]) (a mid-tread rounding quantiser: DC and low levels collapse to the nearest level, no dither)")
    let (lc, rc) = fxRun(fxSlot("bit-crusher", "sampleonly", ["RATE": 30, "MIX": 100]), sine(440, 8000 + 16384, amp: 0.3), side: sine(660, 8000 + 16384, amp: 0.2))
    var sameRuns = 0; for i in 8001..<lc.count where (lc[i] == lc[i - 1]) == (rc[i] == rc[i - 1]) { sameRuns += 1 }
    rep.line("   stereo: left and right hold on the same samples \(String(format: "%.1f", Double(sameRuns) / Double(lc.count - 8001) * 100)) % of the time (shared hold counter → a coherent, mono-ish hold clock)")
    rep.line()
    // 13. CPU
    rep.line("13. CPU (256-frame block, stereo chain, mean / p99 µs)")
    for m in legacyDrive {
        var o = m.extra; o[m.key] = 75; o["MIX"] = 100
        let slots = [fxSlot(m.type, m.mode, o), FXSlotConfig(), FXSlotConfig(), FXSlotConfig()]
        let proc = TrackFXProcessor(); proc.prepare(slots: slots)
        var b = noiseSig(256, amp: 0.3), sd = noiseSig(256, seed: 3, amp: 0.1), l = [Float](repeating: 0, count: 256), r = l
        let lfos = [LFOConfig](repeating: LFOConfig(), count: 3)
        var times: [Double] = []
        for i in 0..<2000 {
            let a = nowNs()
            b.withUnsafeMutableBufferPointer { bp in sd.withUnsafeMutableBufferPointer { sp in l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
                proc.process(bp.baseAddress!, frames: 256, outL: lp.baseAddress!, outR: rp.baseAddress!, slots: slots, lfos: lfos, track: 0, panGainL: 1, panGainR: 1, bpm: 120, music: DLMusic(), side: UnsafePointer(sp.baseAddress!))
            } } } }
            if i > 100 { times.append(Double(nowNs() - a) / 1000) }
        }
        times.sort()
        rep.line("   \(m.name.padding(toLength: 18, withPad: " ", startingAt: 0)) mean \(fmt(times.reduce(0, +) / Double(times.count), 6, 1)) µs  p99 \(fmt(times[Int(Double(times.count) * 0.99)], 6, 1)) µs   (\(String(format: "%.2f", times.reduce(0, +) / Double(times.count) / 5333 * 100)) % of 5.33 ms)")
    }
}

@inline(__always) func nowNs() -> UInt64 { var t = timespec(); clock_gettime(CLOCK_MONOTONIC, &t); return UInt64(t.tv_sec) * 1_000_000_000 + UInt64(t.tv_nsec) }
