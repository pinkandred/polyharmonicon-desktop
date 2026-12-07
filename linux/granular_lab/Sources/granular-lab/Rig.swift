import Foundation
import PolyharmoniconCore

// Drives a Grainer exactly as VoicePool does: segments cut at note events, mid bus + side bus, L = mid + side, R = mid - side.

struct NoteEv { var at: Int; var ratio: Double = 1; var level: Double = 1; var gate: Int = 1; var offAt: Int? = nil; var freq: Double = 0; var vel: Double = -1 }

struct Stereo { var l: [Float]; var r: [Float]; var mid: [Float] { zip(l, r).map { 0.5 * ($0 + $1) } } }

final class ClassicRig {
    let g = Grainer()
    init(_ m: Material, sr: Double = fs) {
        g.allocFeedback(sr: sr)
        _ = g.installBuffer(m.buf, srRatio: 1, sampleRate: sr)
    }
    func render(_ cfg: GranularConfig, notes: [NoteEv], frames: Int, block: Int = 256, sr: Double = fs) -> Stereo {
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

func synthCfg() -> GranularConfig {
    var c = GranularConfig(); c.active = true; c.synthMode = true
    c.synA = 0.005; c.synD = 0.05; c.synS = 1.0; c.synR = 0.2; c.rate = 0; c.scrub = 0.0
    return c
}

/// Largest first-difference step relative to the signal's own RMS: a click detector independent of loudness.
func clickScore(_ x: [Float], from a: Int = 0, to b: Int? = nil) -> (maxStepOverRMS: Double, at: Int) {
    let e = b ?? x.count; var worst = 0.0, at = 0
    let r = max(rms(x, a, e), 1e-9)
    guard e - a > 2 else { return (0, 0) }
    for i in (a + 1)..<e { let d = abs(Double(x[i] - x[i - 1])) / r; if d > worst { worst = d; at = i } }
    return (worst, at)
}
/// Second-difference click detector: count of samples whose |x[n]-2x[n-1]+x[n-2]| exceeds `thresh` x the mean of the previous 2 ms.
func discontinuities(_ x: [Float], from a: Int = 0, to b: Int? = nil, thresh: Double = 8) -> Int {
    let e = b ?? x.count; guard e - a > 400 else { return 0 }
    var d2 = [Double](repeating: 0, count: e - a)
    for i in (a + 2)..<e { d2[i - a] = abs(Double(x[i] - 2 * x[i - 1] + x[i - 2])) }
    var count = 0, i = 100
    while i < d2.count - 100 {
        var s = 0.0; for j in (i - 96)..<(i - 4) { s += d2[j] }; s /= 92
        if d2[i] > thresh * max(s, 1e-6) && d2[i] > 0.01 { count += 1; i += 48 } else { i += 1 }
    }
    return count
}
