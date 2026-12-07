import Foundation
import PolyharmoniconCore

/// FNV-1a over the float bit patterns — the fingerprint of the first delay engine's output. Used three ways:
///  · printed by `delay-lab classichash` (and pinned in DelayFamilyTests.testLegacyDelayIsBitIdentical),
///  · compared against the engine as it was at git HEAD (classic_hash_check.sh → LegacyHEAD.swift),
///  · compared against the TrackFXProcessor path an old project's slot takes (the unit test).
func fnv(_ a: [Float], _ h: UInt64 = 0xcbf29ce484222325) -> UInt64 {
    var h = h
    for v in a { var b = v.bitPattern; for _ in 0..<4 { h ^= UInt64(b & 0xff); h = h &* 0x100000001b3; b >>= 8 } }
    return h
}

/// Deterministic stimulus: LCG noise bursts + sine, 3 s.
func classicStimulus() -> ([Float], [Float]) {
    var s: UInt32 = 12345
    func nz() -> Float { s = s &* 1664525 &+ 1013904223; return Float(Int32(bitPattern: s)) / 2147483648 }
    let n = 3 * 48000
    var l = [Float](repeating: 0, count: n), r = l
    for i in 0..<n {
        let burst: Float = (i % 24000) < 4800 ? 1 : 0
        let tone = 0.25 * Float(sin(2 * Double.pi * 220 * Double(i) / 48000))
        l[i] = burst * 0.4 * nz() + tone * (i > 72000 ? 1 : 0)
        r[i] = burst * 0.4 * nz() + tone * (i > 72000 ? 0.6 : 0)
    }
    return (l, r)
}

/// (timeSec, feedback, aux, mix) before and after a parameter jump at 1.5 s (so smoothing/state paths are covered).
func classicDelayParams(_ mode: String, second: Bool) -> (Double, Double, Double, Double) {
    switch mode {
    case "pingpong": return second ? (0.31, 0.7, 0.9, 0.5) : (0.18, 0.55, 0.4, 0.4)
    case "slapback": return second ? (0.1, 0.3, 0.8, 0.6) : (0.06, 0.45, 0.2, 0.5)
    default:         return second ? (0.42, 0.6, 0.9, 0.5) : (0.27, 0.4, 0.3, 0.45)       // multitap
    }
}

func classicDelayRun(_ mode: String, _ proc: (String, Double, Double, Double, Double, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void) -> (UInt64, UInt64) {
    let (x, y) = classicStimulus()
    var l = x, r = y
    var pos = 0, b = 0
    var cur = classicDelayParams(mode, second: false)
    while pos < l.count {
        let f = min(256, l.count - pos)
        if b == 3 * 48000 / 2 / 256 { cur = classicDelayParams(mode, second: true) }
        l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in proc(mode, cur.0, cur.1, cur.2, cur.3, a.baseAddress! + pos, c.baseAddress! + pos, f) } }
        pos += f; b += 1
    }
    return (fnv(l), fnv(r))
}

func classicDelayHashes() -> [(String, UInt64, UInt64)] {
    ["pingpong", "slapback", "multitap"].map { mode in
        let d = PHDelay(sampleRate: 48000)
        let h = classicDelayRun(mode) { m, t, fb, aux, mix, l, r, f in d.process(mode: m, timeSec: t, feedback: fb, aux: aux, mix: mix, outL: l, outR: r, frames: f) }
        return (mode, h.0, h.1)
    }
}
