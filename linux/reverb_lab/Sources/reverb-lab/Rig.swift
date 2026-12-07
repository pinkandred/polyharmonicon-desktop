import Foundation
import PolyharmoniconCore

// Drives the real engines exactly as TrackFXProcessor does: 256-frame blocks, per-block parameter reads through P(),
// stereo in place. Legacy = PHReverb (ids hall/plate/spring/shimmer); family = PHReverbFamily (hall2/plate2/spring2/shimmer2).

typealias Params = [FXParam: Double]

enum Eng {
    case legacy(String)
    case family(String)
    var mode: String { switch self { case .legacy(let m): return m; case .family(let m): return m } }
    var name: String { switch self { case .legacy(let m): return m.uppercased() + " v1"; case .family(let m): return String(m.dropLast()).uppercased() } }
    var isFamily: Bool { if case .family = self { return true }; return false }
}

func defaultParams(_ e: Eng) -> Params {
    var p: Params = [:]
    let names: [String] = fxParams("reverb", e.mode)
    for n in names { if let k = FXParam.allCases.first(where: { fxParamName($0) == n }) { p[k] = fxParamDefault(mode: e.mode, key: n) } }
    p[.mix] = 100
    return p
}

struct Rendered { var l: [Float]; var r: [Float] }

/// Renders `inL/inR` through one reverb instance. `ctl(blockIndex)` may return fresh parameters per block (automation).
func runReverb(_ e: Eng, _ params: Params, _ inL: [Float], _ inR: [Float], sr: Double = 48000, block: Int = 256,
               tail: Int = 0, warm: Int = 0, ctl: ((Int) -> Params?)? = nil) -> Rendered {
    let total = inL.count + tail
    var l = [Float](repeating: 0, count: total), r = l
    for i in 0..<inL.count { l[i] = inL[i]; r[i] = inR[i] }
    var cur = params
    func P(_ k: FXParam) -> Double { cur[k] ?? 50 }
    let legacy = PHReverb(sampleRate: sr)
    let fam = PHReverbFamily(sampleRate: sr)
    fam.prepare(mode: e.mode)
    var wl = [Float](repeating: 0, count: block), wr = wl
    if warm > 0 {                                  // let wet/dry smoothing and fades settle on silence before the take
        var z = [Float](repeating: 0, count: block), z2 = z
        for _ in 0..<(warm / block) {
            z.withUnsafeMutableBufferPointer { a in z2.withUnsafeMutableBufferPointer { b in
                switch e { case .legacy(let m): legacy.process(mode: m, P: P, outL: a.baseAddress!, outR: b.baseAddress!, frames: block)
                           case .family(let m): fam.process(mode: m, P: P, outL: a.baseAddress!, outR: b.baseAddress!, frames: block) } } }
        }
    }
    _ = wl; _ = wr
    var pos = 0, bi = 0
    while pos < total {
        let f = min(block, total - pos)
        if let c = ctl?(bi) { cur = c }
        l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in
            let pl = a.baseAddress! + pos, pr = b.baseAddress! + pos
            switch e {
            case .legacy(let m): legacy.process(mode: m, P: P, outL: pl, outR: pr, frames: f)
            case .family(let m): fam.process(mode: m, P: P, outL: pl, outR: pr, frames: f)
            } } }
        pos += f; bi += 1
    }
    return Rendered(l: l, r: r)
}

/// Warm-up used by every IR measurement (legacy MIX smoothing has a ~14 ms time constant at start).
let warmSamples = 48000

/// Stereo-impulse response of an engine at MIX 100 (wet only), `seconds` long.
func impulseResponse(_ e: Eng, _ params: Params? = nil, seconds: Double = 6, sr: Double = 48000) -> Rendered {
    let n = Int(seconds * sr)
    var x = [Float](repeating: 0, count: n); x[0] = 1
    var p = params ?? defaultParams(e); p[.mix] = 100
    return runReverb(e, p, x, x, sr: sr, warm: warmSamples)
}

// ---- signals ----
func whiteNoise(_ n: Int, seed: UInt64 = 1, amp: Float = 0.25) -> [Float] {
    var s = seed &* 6364136223846793005 &+ 1442695040888963407
    return (0..<n).map { _ in s = s &* 6364136223846793005 &+ 1442695040888963407; return (Float(Int32(truncatingIfNeeded: s >> 32)) / 2147483648) * amp * 1.7320508 }
}
func pinkNoise(_ n: Int, seed: UInt64 = 7, rms target: Float = 0.1) -> [Float] {
    let w = whiteNoise(n, seed: seed, amp: 1)
    var b0: Float = 0, b1: Float = 0, b2: Float = 0, b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0
    var o = [Float](repeating: 0, count: n)
    for i in 0..<n {                                       // Paul Kellet's economy filter
        let x = w[i]
        b0 = 0.99886 * b0 + x * 0.0555179; b1 = 0.99332 * b1 + x * 0.0750759; b2 = 0.96900 * b2 + x * 0.1538520
        b3 = 0.86650 * b3 + x * 0.3104856; b4 = 0.55000 * b4 + x * 0.5329522; b5 = -0.7616 * b5 - x * 0.0168980
        o[i] = b0 + b1 + b2 + b3 + b4 + b5 + b6 + x * 0.5362; b6 = x * 0.115926
    }
    let r = Float(rms(o)); return o.map { $0 * target / max(r, 1e-9) }
}
func sine(_ f: Double, _ n: Int, amp: Float = 0.25, sr: Double = 48000) -> [Float] {
    (0..<n).map { amp * Float(sin(2 * Double.pi * f * Double($0) / sr)) }
}
func silence(_ n: Int) -> [Float] { [Float](repeating: 0, count: n) }
