import Foundation
import PolyharmoniconCore

/// Drives the real Grainer with voiceModel 1 (QUANTA) the way VoicePool does.
final class QRig {
    let g = Grainer()
    let mat: Material
    var primed = false
    init(_ m: Material, sr: Double = fs, start: Int = 0, end: Int? = nil, trim: Double = 1) {
        mat = m
        g.allocFeedback(sr: sr)
        _ = g.installSource(GranularSource(buffer: m.buf, sampleRate: m.rate, start: start, end: end ?? m.buf.count, trim: trim))
    }
    func cfg() -> GranularConfig { qCfg(mat) }
    func render(_ cfg: GranularConfig, notes: [NoteEv], frames: Int, block: Int = 256, sr: Double = fs, tuning: QuantaTuning? = nil) -> Stereo {
        if let t = tuning { g.quanta.tuning = t }
        g.quanta.reset()
        if !primed { primed = true; var b = [Float](repeating: 0, count: 64), sd = b; g.renderTrack(cfg: cfg, frames: 64, sampleRate: sr, bus: &b, side: &sd) }
        var l = [Float](repeating: 0, count: frames), r = l
        var ev: [(at: Int, on: Bool, idx: Int)] = []
        for (i, n) in notes.enumerated() { ev.append((n.at, true, i)); if let o = n.offAt { ev.append((o, false, i)) } }
        ev.sort { $0.at < $1.at || ($0.at == $1.at && $0.on && !$1.on) }
        var bus = [Float](repeating: 0, count: block), side = bus
        var pos = 0, ei = 0
        while pos < frames {
            while ei < ev.count && ev[ei].at <= pos {
                let n = notes[ev[ei].idx]
                if ev[ei].on { g.noteOn(ratio: n.ratio, level: n.level, gateId: n.gate) } else { g.noteOff(gateId: n.gate) }
                ei += 1
            }
            var f = min(block, frames - pos)
            if ei < ev.count { f = min(f, max(1, ev[ei].at - pos)) }
            for i in 0..<f { bus[i] = 0; side[i] = 0 }
            g.renderTrack(cfg: cfg, frames: f, sampleRate: sr, bus: &bus, side: &side)
            for i in 0..<f { l[pos + i] = bus[i] + side[i]; r[pos + i] = bus[i] - side[i] }
            pos += f
        }
        return Stereo(l: l, r: r)
    }
}

extension Material { var rate: Double { fs } }

func qCfg(_ m: Material) -> GranularConfig {
    var c = GranularConfig(); c.active = true; c.synthMode = true; c.voiceModel = 1
    c.synA = 0.005; c.synD = 0.05; c.synS = 1.0; c.synR = 0.2
    c.rootHz = m.rootHz; c.rate = 0; c.scrub = 0; c.window = 0.5
    return c
}
/// note for an absolute frequency on material m
func qNote(_ m: Material, hz: Double, at: Int = 0, gate: Int = 1, level: Double = 1, off: Int? = nil) -> NoteEv {
    NoteEv(at: at, ratio: hz / m.rootHz, level: level, gate: gate, offAt: off)
}
func midiHz(_ n: Double) -> Double { 440 * pow(2, (n - 69) / 12) }

/// Autocorrelation pitch estimate near an expected frequency: returns (cents error, normalised peak height = periodicity/HNR proxy).
func pitchCheck(_ x: [Float], expected f0: Double, from a: Int, to b: Int) -> (cents: Double, strength: Double) {
    let lo = Int(fs / (f0 * 1.06)), hi = Int(fs / (f0 / 1.06)) + 1
    let n = b - a
    guard n > hi * 3 else { return (0, 0) }
    func ac(_ lag: Int) -> Double {
        var s = 0.0, e1 = 0.0, e2 = 0.0
        let m = n - lag
        for i in 0..<m { let u = Double(x[a + i]), v = Double(x[a + i + lag]); s += u * v; e1 += u * u; e2 += v * v }
        return s / max((e1 * e2).squareRoot(), 1e-12)
    }
    var best = lo, bv = -2.0
    for l in lo...hi { let v = ac(l); if v > bv { bv = v; best = l } }
    let y0 = ac(best - 1), y1 = bv, y2 = ac(best + 1)
    let d = y0 - 2 * y1 + y2
    let off = d != 0 ? 0.5 * (y0 - y2) / d : 0
    let lag = Double(best) + off
    return (1200 * log2((fs / lag) / f0), bv)
}
