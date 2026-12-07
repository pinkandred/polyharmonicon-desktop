import Foundation
import PolyharmoniconCore

// Section 7: band-limiting. Sweep pitch, compare the classic octave-band bank with candidate WaveBank configurations
// against the ideal (the source spectrum truncated at 20 kHz).

struct MipCase { let name: String; let make: (Wavetable) -> Osc }

func idealAmps(_ frame: [Float]) -> [Double] { cycleHarmonics(frame, count: 1023) }

func runMip(_ rep: Report) {
    let saw64 = Wavetable(id: -1, name: "saw64", frames: [additive(sawH(64)), additive(sawH(64))], isCurated: true, dateDrawn: nil)
    let flat64 = Wavetable(id: -2, name: "flat64", frames: [additive([Float](repeating: 1, count: 64)), additive([Float](repeating: 1, count: 64))], isCurated: true, dateDrawn: nil)
    let flat400 = Wavetable(id: -4, name: "flat400", frames: [additive([Float](repeating: 1, count: 400)), additive([Float](repeating: 1, count: 400))], isCurated: true, dateDrawn: nil)
    var cases: [MipCase] = []
    cases.append(MipCase(name: "OLD octave bands") { wt in let d = WavetableData(wt); return { p, f in d.sample(phase: p, scan: 0, freq: f) } })
    for (lpo, z) in [(1.0, 0.0), (1.0, 1.0), (2.0, 0.0), (2.0, 0.5), (2.0, 1.0), (3.0, 0.5), (4.0, 0.5)] {
        cases.append(MipCase(name: String(format: "NEW %g/oct zone %.1f", lpo, z)) { wt in
            var o = WaveBankOptions(); o.levelsPerOctave = lpo; o.zone = z; o.flatLoudness = false; o.alignPhase = false; o.cubic = false
            let b = WaveBank(wt, options: o)
            return { p, f in Double(b.sample(phase: p, scan: 0, freq: f)) } })
    }
    cases.append(MipCase(name: "NEW 4/oct zone 0.5 +cubic<240") { wt in
        var o = WaveBankOptions(); o.flatLoudness = false; o.alignPhase = false; o.cubic = true
        let b = WaveBank(wt, options: o)
        return { p, f in Double(b.sample(phase: p, scan: 0, freq: f)) } })
    let freqs = (0...118).map { 24.0 * pow(2, Double($0) / 12) }.filter { $0 < 12500 }
    for wt in [saw64, flat64, flat400] {
        rep.line("")
        rep.line("BAND-LIMITING SWEEP — source \(wt.name) (see name), semitone steps 24 Hz…12.5 kHz, 48 kHz")
        rep.line("err = brightness (spectral centroid, ≤20 kHz) of the rendered tone vs the ideal truncation, dB; jump = largest change of err between semitone neighbours (notes up to 6 kHz; above that even the ideal loses a harmonic per semitone);")
        rep.line("alias = inharmonic energy (total, dB re total) — energy that is not on a harmonic of the note")
        let amps = idealAmps(wt.frames[0])
        var table: [[Double]] = []
        var summary: [(String, Double, Double, Double, Double, Double)] = []
        for c in cases {
            let osc = c.make(wt)
            var errs: [Double] = [], aliases: [Double] = []
            for f in freqs {
                let x = renderTone(freq: f, seconds: 0.5, osc)
                let (cm, _) = centroidHz(x, f0: f, from: 4000, to: 4000 + 16384)
                var num = 0.0, den = 0.0
                for k in 1...1023 where Double(k) * f <= 20000 { num += Double(k) * f * amps[k - 1] * amps[k - 1]; den += amps[k - 1] * amps[k - 1] }
                errs.append(20 * log10(cm / (num / den)))
                aliases.append(inharmonicity(x, f0: f, from: 4000, to: 4000 + 16384).totalDB)
            }
            var jump = 0.0, at = 0.0
            for i in 1..<errs.count where freqs[i] <= 6000 && abs(errs[i] - errs[i - 1]) > jump { jump = abs(errs[i] - errs[i - 1]); at = freqs[i] }
            let lowErr = zip(freqs, errs).filter { $0.0 <= 6000 }.map { abs($0.1) }.max()!
            summary.append((c.name, lowErr, errs.reduce(0, +) / Double(errs.count), jump, at, aliases.max()!))
            table.append(errs); table.append(aliases)
        }
        rep.line(String(format: "%-24@ %9@ %9@ %9@ %9@ %10@", "candidate" as NSString, "max|err|≤6k" as NSString, "mean err" as NSString, "jump dB" as NSString, "jump @Hz" as NSString, "worst alias" as NSString))
        for s in summary { rep.line(String(format: "%-24@ %9.2f %9.2f %9.3f %9.0f %10.1f", s.0 as NSString, s.1, s.2, s.3, s.4, s.5)) }
        var rows: [[Double]] = []
        for (i, f) in freqs.enumerated() { rows.append([f] + (0..<cases.count).flatMap { [table[2 * $0][i], table[2 * $0 + 1][i]] }) }
        rep.csv("mip_\(wt.name).csv", ["hz"] + cases.flatMap { [$0.name + " err", $0.name + " alias"] }, rows)
    }
}

/// In-frame interpolation: linear vs cubic readout of a 2048-point cycle. Error against an exact additive render.
func runInterp(_ rep: Report) {
    rep.line("")
    rep.line("IN-FRAME INTERPOLATION (2048-point cycle): inharmonic (image/alias) energy and level error of linear vs cubic readout")
    let wt = Wavetable(id: -3, name: "saw220", frames: [additive(sawH(220)), additive(sawH(220))], isCurated: true, dateDrawn: nil)
    var ol = WaveBankOptions(); ol.flatLoudness = false; ol.alignPhase = false; ol.cubic = false
    var oc = ol; oc.cubic = true; oc.cubicBelowHz = 1e9
    let bl = WaveBank(wt, options: ol), bc = WaveBank(wt, options: oc)
    rep.line(String(format: "%8@ | %-22@ | %-22@", "Hz" as NSString, "linear alias dB / level err" as NSString, "cubic  alias dB / level err" as NSString))
    for f in [27.5, 55.0, 110.0, 220.0, 440.0, 880.0, 1760.0, 3520.0] {
        var cells: [String] = []
        for b in [bl, bc] {
            let x = renderTone(freq: f, seconds: 0.5) { p, fq in Double(b.sample(phase: p, scan: 0, freq: fq)) }
            let ia = inharmonicity(x, f0: f, from: 4000, to: 4000 + 16384)
            // level error: rms of the rendered tone vs the stored cycle's rms
            let cyc = b.cycle(level: 0, frame: 0)
            let ref = rms(cyc), got = rms(x, 4000, 4000 + 16384)
            // use the level the bank actually selects for this pitch
            _ = ref
            cells.append(String(format: "%7.1f / %+6.2f", ia.totalDB, db(got / max(rmsSel(b, f), 1e-9))))
        }
        rep.line(String(format: "%8.1f | %-22@ | %-22@", f, cells[0] as NSString, cells[1] as NSString))
    }
}
func rmsSel(_ b: WaveBank, _ f: Double) -> Double {
    let s = b.select(freq: f); var acc = 0.0
    let n = 2048
    for i in 0..<n { let v = Double(b.sample(phase: Double(i) / Double(n) + 0.0001, fa: 0, fb: 1, t: 0, gain: 1, sel: s)); acc += v * v }
    return (acc / Double(n)).squareRoot()
}
