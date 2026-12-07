import Foundation
import PolyharmoniconCore

/// Offline renders of the competing scan approaches on the same tables: one held note (C3) while SCAN travels 0 → 1 → 0 over 12 s.
/// A old bank (linear, peak-normalised frames) · B FLOW (linear, loudness-matched, phase-aligned) · C power-morph (equal power per
/// harmonic) · D log-magnitude spectral morph · E FLOW stepped (CHARACTER 100). Loudness-matched by `listen` afterwards.
func runScanRender(_ out: String) {
    let raw = out + "/_raw"
    try? FileManager.default.createDirectory(atPath: raw, withIntermediateDirectories: true)
    let f0 = 130.81, seconds = 12.0
    func tri(_ t: Double) -> Double { let x = t / seconds * 2; return x < 1 ? x : 2 - x }
    func write(_ name: String, _ x: [Float]) {
        var y = x
        let fade = Int(0.25 * fs)
        for i in 0..<fade { let g = Float(i) / Float(fade); y[i] *= g; y[y.count - 1 - i] *= g }
        writeWav(raw + "/" + name + ".wav", y, y)
    }
    let full = WaveBankOptions()
    var pm = full; pm.morph = 1
    var plain = WaveBankOptions(); plain.flatLoudness = false; plain.alignPhase = false
    for (tid, tname) in [(18, "Glass Harp"), (19, "Liquid Vowel"), (22, "Brass Swell")] {
        let t = libTable(tid)
        let n = Int(seconds * fs)
        func render(_ osc: (Double, Double) -> Double) -> [Float] {
            var x = [Float](repeating: 0, count: n), ph = 0.0
            for i in 0..<n { x[i] = Float(osc(ph, tri(Double(i) / fs))); ph += f0 / fs; ph -= floor(ph) }
            return x
        }
        let old = WavetableData(t)
        write("\(tname) - A old bank", render { p, s in old.sample(phase: p, scan: s, freq: f0) })
        let b = WaveBank(t, options: full)
        write("\(tname) - B FLOW liquid", render { p, s in Double(b.sample(phase: p, scan: s, freq: f0)) })
        let c = WaveBank(t, options: pm)
        write("\(tname) - C power-morph", render { p, s in Double(c.sample(phase: p, scan: s, freq: f0)) })
        let lm = cycleFromLogMag(t, full)
        let dense = Wavetable(id: -7, name: "dense", frames: (0...40).map { lm(Double($0) / 40) }, isCurated: true, dateDrawn: nil)
        let d = WaveBank(dense, options: plain)
        write("\(tname) - D log-magnitude", render { p, s in Double(d.sample(phase: p, scan: s, freq: f0)) })
        let st = makeState(bank: b, freq: f0, scan: 0, character: 1)
        let e = renderVoiceOsc(st, seconds: seconds) { tt, s in s.wvLive.scan = tri(tt) }.mid
        write("\(tname) - E FLOW stepped", e)
    }
    runListen(raw: raw, out: out)
    try? FileManager.default.removeItem(atPath: raw)
}
