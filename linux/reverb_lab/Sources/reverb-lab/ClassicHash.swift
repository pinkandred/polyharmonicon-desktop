import Foundation
import PolyharmoniconCore

/// FNV-1a over the float bit patterns — the fingerprint of the first reverb engine's output. Used three ways:
///  · printed by `reverb-lab classichash` (and pinned in ReverbFamilyTests.testLegacyReverbIsBitIdentical),
///  · compared against the engine as it was at git HEAD (classic_hash_check.sh → LegacyHEAD.swift),
///  · compared against the TrackFXProcessor path an old project's slot takes.
func fnv(_ a: [Float], _ h: UInt64 = 0xcbf29ce484222325) -> UInt64 {
    var h = h
    for v in a { var b = v.bitPattern; for _ in 0..<4 { h ^= UInt64(b & 0xff); h = h &* 0x100000001b3; b >>= 8 } }
    return h
}

/// Deterministic stimulus: LCG noise bursts + sine, 3 s, parameter jump at 1.5 s (so smoothing/state paths are covered).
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

func classicParams(_ mode: String, second: Bool) -> Params {
    switch mode {
    case "hall":    return second ? [.decay: 35, .size: 80, .damp: 20, .mix: 55] : [.decay: 65, .size: 40, .damp: 55, .mix: 70]
    case "plate":   return second ? [.decay: 20, .bright: 90, .diff: 70, .mix: 45] : [.decay: 60, .bright: 40, .diff: 45, .mix: 70]
    case "spring":  return second ? [.reso: 30, .decay: 75, .bright: 70, .mix: 60] : [.reso: 70, .decay: 40, .bright: 45, .mix: 70]
    default:        return second ? [.decay: 40, .pitch: 90, .amount: 85, .mix: 60] : [.decay: 70, .pitch: 20, .amount: 60, .mix: 70]
    }
}

func classicHashes() -> [(String, UInt64)] {
    let (x, y) = classicStimulus()
    var out: [(String, UInt64)] = []
    for mode in ["hall", "plate", "spring", "shimmer"] {
        let r = runReverb(.legacy(mode), classicParams(mode, second: false), x, y, ctl: { b in b == 3 * 48000 / 2 / 256 ? classicParams(mode, second: true) : nil })
        out.append((mode, fnv(r.r, fnv(r.l))))
    }
    return out
}
