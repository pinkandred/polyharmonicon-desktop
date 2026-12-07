import Foundation
import PolyharmoniconCore

func runQuick(_ rep: Report) {
    rep.line("== quick sanity ==")
    for m in Materials.all {
        let rig = QRig(m)
        var c = rig.cfg(); c.qDensity = 1; c.qGrain = 0.25; c.rate = 1
        for midi in [48.0, 60, 72] {
            let hz = midiHz(midi)
            let o = rig.render(c, notes: [qNote(m, hz: hz)], frames: 48000).mid
            let pc = pitchCheck(o, expected: hz, from: 12000, to: 40000)
            rep.line(String(format: "%-6s midi %2.0f  rms %.3f  peak %.2f  pitch err %+.2f cents  periodicity %.2f", (m.name as NSString).utf8String!, midi, rms(o, 12000, 40000), peak(o), pc.cents, pc.strength))
        }
    }
}

func runDiag(_ rep: Report) {
    for m in [Materials.sine(220), Materials.pad(), Materials.vowel()] {
        let rig = QRig(m)
        for rate in [0.0, 1.0] {
            for midi in [48.0, 60, 72, 84] {
                var c = rig.cfg(); c.qDensity = 1; c.qGrain = 0.25; c.rate = rate; c.scrub = 0.3
                let hz = midiHz(midi)
                let o = rig.render(c, notes: [qNote(m, hz: hz)], frames: 48000).mid
                let pc = pitchCheck(o, expected: hz, from: 12000, to: 40000)
                rep.line(String(format: "%-6s time %.0f midi %2.0f rms %.3f pitch err %+.2f c periodicity %.2f", (m.name as NSString).utf8String!, rate, midi, rms(o, 12000, 40000), pc.cents, pc.strength))
            }
        }
    }
}

func topPeaks(_ x: [Float], from a: Int, to b: Int, count: Int = 6) -> [(Double, Double)] {
    let n = 16384; let ps = powerSpectrum(x, from: a, to: min(b, a + n * 2), n: n)
    var pk: [(Double, Double)] = []
    for k in 2..<(ps.count - 1) where ps[k] > ps[k - 1] && ps[k] >= ps[k + 1] { pk.append((Double(k) * fs / Double(n), 10 * log10(ps[k] + 1e-20))) }
    return Array(pk.sorted { $0.1 > $1.1 }.prefix(count))
}
func runDiag2(_ rep: Report) {
    let m = Materials.sine(220); let rig = QRig(m)
    var c = rig.cfg(); c.qDensity = 1; c.qGrain = 0.25; c.rate = 0; c.scrub = 0.3
    let o = rig.render(c, notes: [qNote(m, hz: midiHz(60))], frames: 48000).mid
    rep.line("peaks: " + topPeaks(o, from: 12000, to: 40000).map { String(format: "%.1fHz %.1fdB", $0.0, $0.1) }.joined(separator: "  "))
    rep.line("f_note \(midiHz(60))")
    writeWav("/tmp/q.wav", o)
}
