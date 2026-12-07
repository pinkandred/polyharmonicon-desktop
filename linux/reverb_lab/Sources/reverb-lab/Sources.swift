import Foundation
import PolyharmoniconCore

func spectralCentroid(_ x: [Float], sr: Double = 48000, from a: Int = 0, to b: Int? = nil) -> Double {
    let e = b ?? x.count; let n = 1 << Int(floor(log2(Double(e - a)))); guard n >= 1024 else { return 0 }
    var re = [Double](repeating: 0, count: n), im = re
    for i in 0..<n { re[i] = Double(x[a + i]) * (0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n))) }
    fft(&re, &im)
    var num = 0.0, den = 0.0
    for k in 1..<(n / 2) { let p = re[k] * re[k] + im[k] * im[k]; num += p * Double(k) * sr / Double(n); den += p }
    return den > 0 ? num / den : 0
}
func lowShare(_ x: [Float], hz: Double = 160, sr: Double = 48000) -> Double {
    let n = 1 << Int(floor(log2(Double(x.count)))); var re = [Double](repeating: 0, count: n), im = re
    for i in 0..<n { re[i] = Double(x[i]) }
    fft(&re, &im); var lo = 0.0, all = 0.0
    for k in 1..<(n / 2) { let p = re[k] * re[k] + im[k] * im[k]; all += p; if Double(k) * sr / Double(n) < hz { lo += p } }
    return all > 0 ? lo / all : 0
}
/// Fluctuation of the 50 ms rms (dB std) of a sustained passage — modulation side effects show up here.
func levelFluctuation(_ x: [Float], from a: Int, to b: Int) -> Double {
    let w = 2400; var v: [Double] = []
    var i = a; while i + w <= b { v.append(20 * log10(max(rms(x, i, i + w), 1e-9))); i += w }
    let m = v.reduce(0, +) / Double(max(1, v.count))
    return (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(max(1, v.count))).squareRoot()
}

/// Every source through every engine at default settings (MIX 35): level, transient preservation, tail character.
func runSources(_ rep: Report, writeAudio: Bool) {
    rep.line("== Sources × engines (defaults, MIX 35 unless noted; 48 kHz) ==")
    rep.line("wet = wet-only level re dry (dB); crest = peak/rms of the mixed output minus the dry's (dB; 0 = attacks preserved, negative = smeared);")
    rep.line("tail ring = loop strength of the wet tail 0.3 s after the last note ends; LF = share of wet energy below 160 Hz (dry in brackets); centroid = wet vs dry spectral centroid (Hz).")
    let mats = makeMaterials()
    for (name, x) in mats {
        let dryRms = rms(x), dryPk = peak(x), dryCrest = 20 * log10(dryPk / dryRms)
        rep.line("-- \(name) (dry rms \(String(format: "%.3f", dryRms)), crest \(f1(dryCrest)) dB, LF share \(String(format: "%.2f", lowShare(x))), centroid \(Int(spectralCentroid(x))) Hz) --")
        for e in allEngines {
            var p = defaultParams(e)
            let wet = runReverb(e, { var q = p; q[.mix] = 100; return q }(), x, x, tail: 4 * 48000, warm: warmSamples)
            p[.mix] = 35
            let mixed = runReverb(e, p, x, x, tail: 4 * 48000, warm: warmSamples)
            let wetRms = rms(wet.l, 0, x.count), mixCrest = 20 * log10(max(peak(mixed.l), 1e-9) / max(rms(mixed.l, 0, x.count), 1e-9))
            var last = x.count - 1; while last > 0 && abs(x[last]) < 0.002 { last -= 1 }
            let a = min(wet.l.count - 40000, last + 14400)
            let loop = loopiness(wet.l, from: Double(a) / 48000, len: 0.8)
            rep.line(String(format: "   %-10@ wet %+5.1f dB  crest %+5.1f dB  tail ring %.2f  LF %.2f  centroid %5d Hz", e.name as NSString, 20 * log10(wetRms / dryRms), mixCrest - dryCrest, loop.peak, lowShare(wet.l), Int(spectralCentroid(wet.l, from: 0, to: x.count))))
            if writeAudio && ["snare", "pluck", "drums", "pad", "vocal"].contains(name) {
                writeWav("\(rep.dir)/audio/src_\(name)_\(e.name.replacingOccurrences(of: " ", with: "_")).wav", mixed.l, mixed.r)
            }
        }
    }
}
