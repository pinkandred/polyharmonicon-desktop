import Foundation
import PolyharmoniconCore

// Experiments D: how each kind of material behaves.

/// third-octave band levels (dB) 100 Hz … 12.5 kHz of a whole signal
func bandProfile(_ x: [Float], from a: Int, to b: Int) -> [Double] {
    let n = 8192; let ps = powerSpectrum(x, from: a, to: b, n: n)
    var out: [Double] = []
    var f = 100.0
    while f < 12500 {
        let lo = f / pow(2, 1.0 / 6), hi = f * pow(2, 1.0 / 6); var e = 0.0
        for k in 1..<ps.count { let hz = Double(k) * fs / Double(n); if hz >= lo && hz < hi { e += ps[k] } }
        out.append(10 * log10(max(e, 1e-14))); f *= pow(2, 1.0 / 3)
    }
    return out
}
func profileDistance(_ a: [Double], _ b: [Double]) -> Double {
    // mean absolute dB difference after removing the overall level difference
    let da = zip(a, b).map { $0 - $1 }, m = da.reduce(0, +) / Double(da.count)
    return da.map { abs($0 - m) }.reduce(0, +) / Double(da.count)
}

func expMaterials(_ rep: Report) {
    rep.line("\n== D1. materials: does the source keep its identity, and what does the key do? (note = the sample's own root, TIME +1x, default patch) ==")
    rep.line("   material  pitch lock (periodicity at the key, TIME 1)  spectral distance to the source (mean |dB| over 1/3-oct bands)   QUANTA | CLASSIC (density 250 Hz, 100 ms)")
    for m in Materials.all {
        let src = bandProfile(m.buf, from: 0, to: m.buf.count)
        let rig = QRig(m); var c = rig.cfg(); c.rate = 1; c.qGrain = 0.4
        let hz = m.rootHz
        let o = rig.render(c, notes: [qNote(m, hz: hz)], frames: 48000 * 4).mid
        let pc = pitchCheck(o, expected: hz, from: 12000, to: 72000)
        let dq = profileDistance(src, bandProfile(o, from: 8000, to: 180000))
        let old = ClassicRig(m); var cc = synthCfg(); cc.density = 250; cc.grainSize = 0.1; cc.rate = 1; cc.jitter = 0
        let oc = old.render(cc, notes: [NoteEv(at: 0, ratio: 1)], frames: 48000 * 4).mid
        let pcc = pitchCheck(oc, expected: hz, from: 12000, to: 72000)
        let dc = profileDistance(src, bandProfile(oc, from: 8000, to: 180000))
        rep.line(String(format: "   %-8@  periodicity %.2f   distance %.1f dB   |  CLASSIC periodicity %.2f  distance %.1f dB", m.name as NSString, pc.strength, dq, pcc.strength, dc))
    }
    rep.line("\n   one octave up and down, same patch (periodicity at the key / spectral centroid of the output):")
    for m in Materials.all {
        var line = String(format: "   %-8@", m.name as NSString)
        for oct in [-1.0, 0, 1] {
            let rig = QRig(m); var c = rig.cfg(); c.rate = 1; c.qGrain = 0.4
            let hz = m.rootHz * pow(2, oct)
            let o = rig.render(c, notes: [qNote(m, hz: hz)], frames: 48000 * 3).mid
            line += String(format: "  %+.0f oct: %.2f / %5.0f Hz", oct, pitchCheck(o, expected: hz, from: 12000, to: 72000).strength, centroid(o, from: 8000, to: 100000))
        }
        rep.line(line)
    }
    rep.line("\n   TIME frozen at three places in the material (centroid of the held note, Hz): shows how much of the material a frozen moment carries")
    for m in [Materials.pad(), Materials.vowel(), Materials.drums(), Materials.full()] {
        var line = String(format: "   %-8@", m.name as NSString)
        for pos in [0.05, 0.3, 0.6, 0.9] {
            let rig = QRig(m); var c = rig.cfg(); c.rate = 0; c.scrub = pos
            let o = rig.render(c, notes: [qNote(m, hz: m.rootHz)], frames: 48000 * 2).mid
            line += String(format: "  POS %.2f: %5.0f", pos, centroid(o, from: 12000, to: 90000))
        }
        rep.line(line)
    }
}
