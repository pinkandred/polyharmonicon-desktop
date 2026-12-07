import Foundation
import PolyharmoniconCore

// Runs a slot through the REAL per-track FX processor (mono bus → chain → pan), 256-frame blocks: nothing here is a lab re-implementation.

func fxSlot(_ type: String, _ mode: String, _ over: [String: Double] = [:]) -> FXSlotConfig {
    var s = FXSlotConfig(type: type, mode: mode, params: [:])
    for n in fxParams(type, mode) { s.params[n] = fxParamDefault(mode: mode, key: n) }
    for (k, v) in over { s.params[k] = v }
    for k in FXParam.allCases { s.runtimeParams[k.rawValue] = s.params[fxParamName(k)] ?? 50 }
    return s
}

/// `side` nil → the slot sees a mono bus (mono path, then pan). With a side signal the chain is stereo (L = mid + side, R = mid − side).
func fxRun(_ s: FXSlotConfig, _ bus: [Float], side: [Float]? = nil, rate: Double = 48000, block: Int = 256,
           ctl: ((Int) -> FXSlotConfig?)? = nil) -> (l: [Float], r: [Float]) {
    var slots = [s, FXSlotConfig(), FXSlotConfig(), FXSlotConfig()]
    let proc = TrackFXProcessor(); proc.sampleRate = rate; proc.prepare(slots: slots)
    var b = bus
    var sd = side ?? [Float](repeating: 0, count: bus.count)
    var l = [Float](repeating: 0, count: bus.count), r = l
    let lfos = [LFOConfig](repeating: LFOConfig(), count: 3)
    var blockIdx = 0
    b.withUnsafeMutableBufferPointer { bp in sd.withUnsafeMutableBufferPointer { sp in l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
        var pos = 0
        while pos < bus.count {
            let f = min(block, bus.count - pos)
            if let c = ctl?(blockIdx) { slots[0] = c }
            proc.process(bp.baseAddress! + pos, frames: f, outL: lp.baseAddress! + pos, outR: rp.baseAddress! + pos, slots: slots, lfos: lfos, track: 0,
                         panGainL: 1, panGainR: 1, bpm: 120, music: DLMusic(), side: side == nil ? nil : UnsafePointer(sp.baseAddress! + pos))
            pos += f; blockIdx += 1
        } } } } }
    return (l, r)
}

func sine(_ f: Double, _ n: Int, amp: Double = 0.5, rate: Double = 48000, phase: Double = 0) -> [Float] {
    (0..<n).map { Float(amp * sin(2 * Double.pi * f * Double($0) / rate + phase)) }
}
func dbAmp(_ d: Double) -> Double { pow(10, d / 20) }
func addSig(_ a: [Float], _ b: [Float]) -> [Float] { zip(a, b).map { $0 + $1 } }
func scale(_ a: [Float], _ g: Double) -> [Float] { a.map { $0 * Float(g) } }
func noiseSig(_ n: Int, seed: UInt64 = 1, amp: Double = 0.3) -> [Float] {
    var s = seed; return (0..<n).map { _ in s = s &* 6364136223846793005 &+ 1442695040888963407; return Float(Double(Int64(bitPattern: s >> 11) % 2_000_001) / 1_000_000 - 1) * Float(amp) }
}
/// A C major 7 chord of six sawtooth-ish partials-rich voices (root C3), band-limited by construction.
func chordSig(_ n: Int, rate: Double = 48000, amp: Double = 0.15, notes: [Double] = [130.81, 164.81, 196.0, 246.94]) -> [Float] {
    var out = [Float](repeating: 0, count: n)
    for f in notes {
        var k = 1
        while Double(k) * f < 12000 { for i in 0..<n { out[i] += Float(amp / Double(k) * sin(2 * Double.pi * Double(k) * f * Double(i) / rate)) }; k += 1 }
    }
    return out
}
/// Percussive hit: 180 Hz body + filtered noise burst, 30 ms and 120 ms decays (a snare-ish transient); repeated every `gap` samples.
func drumSig(_ n: Int, gap: Int = 12000, rate: Double = 48000) -> [Float] {
    var out = [Float](repeating: 0, count: n); var s: UInt64 = 7
    var i0 = 2000
    while i0 < n {
        var lp = 0.0
        for i in 0..<min(9000, n - i0) {
            let t = Double(i) / rate
            s = s &* 6364136223846793005 &+ 1442695040888963407
            let nz = Double(Int64(bitPattern: s >> 11) % 2_000_001) / 1_000_000 - 1
            lp += 0.5 * (nz - lp)
            let body = 0.7 * sin(2 * Double.pi * 180 * t * (1 + 0.2 * exp(-t / 0.02))) * exp(-t / 0.06)
            out[i0 + i] += Float(body + 0.9 * (nz - lp) * exp(-t / 0.035))
        }
        i0 += gap
    }
    return out
}
func hatSig(_ n: Int, gap: Int = 6000, rate: Double = 48000) -> [Float] {
    var out = [Float](repeating: 0, count: n); var s: UInt64 = 99
    var i0 = 1000; var hp = 0.0, prev = 0.0
    while i0 < n { for i in 0..<min(5000, n - i0) { s = s &* 6364136223846793005 &+ 1442695040888963407
        let x = Double(Int64(bitPattern: s >> 11) % 2_000_001) / 1_000_000 - 1; hp = 0.85 * (hp + x - prev); prev = x
        out[i0 + i] += Float(hp * 0.45 * exp(-Double(i) / rate / 0.025)) }; i0 += gap }
    return out
}
func pluckSig(_ f: Double, _ n: Int, rate: Double = 48000, amp: Double = 0.5) -> [Float] {
    (0..<n).map { i in let t = Double(i) / rate; var s = 0.0; var k = 1
        while Double(k) * f < 14000 { s += sin(2 * Double.pi * Double(k) * f * t) / Double(k) * exp(-t * Double(k) * 1.4); k += 1 }
        return Float(amp * s * 0.9) }
}
func crest(_ x: [Float], _ a: Int = 0, _ b: Int? = nil) -> Double { let r = rms(x, a, b); return r > 0 ? db(peak(Array(x[a..<(b ?? x.count)])) / r) : 0 }
func corr(_ a: [Float], _ b: [Float]) -> Double {
    var ab = 0.0, aa = 0.0, bb = 0.0; for i in 0..<min(a.count, b.count) { ab += Double(a[i] * b[i]); aa += Double(a[i] * a[i]); bb += Double(b[i] * b[i]) }
    return aa > 0 && bb > 0 ? ab / (aa * bb).squareRoot() : 0
}
func mean(_ x: [Float], _ a: Int, _ b: Int) -> Double { var s = 0.0; for i in a..<b { s += Double(x[i]) }; return s / Double(b - a) }
