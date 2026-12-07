import Foundation
import PolyharmoniconCore

// Drives the real engines exactly as TrackFXProcessor does: 256-frame blocks, per-block parameter reads through P(),
// stereo in place. Family = PHDelayFamily (tape2 … gran2); legacy = PHDelay (pingpong / slapback / multitap).

typealias Params = [FXParam: Double]

let familyModes = ["tape2", "multitap2", "slap2", "reverse2", "pitch2", "gran2"]
let legacyModes = ["pingpong", "slapback", "multitap"]
func isFamily(_ m: String) -> Bool { dlFamilyCode(m) >= 0 }
func niceName(_ m: String) -> String { fxMode("delay", m)?.label ?? m }

func defaultParams(_ mode: String, mix: Double = 100) -> Params {
    var p: Params = [:]
    for n in fxParams("delay", mode) { if let k = FXParam.allCases.first(where: { fxParamName($0) == n }) { p[k] = fxParamDefault(mode: mode, key: n) } }
    p[.mix] = mix
    return p
}

struct Rendered { var l: [Float]; var r: [Float] }
var lastFamily: PHDelayFamily? = nil

struct Rig {
    var sr = 48000.0
    var block = 256
    var bpm = 120
    var synced = false
    /// Music state per block (transport grid, scale, reference note). nil = defaults.
    var music: ((Int64) -> DLMusic)? = nil
}

/// Renders `inL/inR` through one delay instance. `ctl(blockIndex)` may return fresh parameters per block (automation).
func runDelay(_ mode: String, _ params: Params, _ inL: [Float], _ inR: [Float], rig: Rig = Rig(), tail: Int = 0, warm: Int = 0,
              ctl: ((Int) -> Params?)? = nil) -> Rendered {
    let total = inL.count + tail
    var l = [Float](repeating: 0, count: total), r = l
    for i in 0..<inL.count { l[i] = inL[i]; r[i] = inR[i] }
    var cur = params
    func P(_ k: FXParam) -> Double { cur[k] ?? 50 }
    let sr = rig.sr, block = rig.block
    let legacy = PHDelay(sampleRate: sr)
    let fam = PHDelayFamily(sampleRate: sr)
    lastFamily = fam
    if isFamily(mode) { fam.prepare(mode: mode) }
    func step(_ pl: UnsafeMutablePointer<Float>, _ pr: UnsafeMutablePointer<Float>, _ f: Int, _ at: Int64) {
        if isFamily(mode) {
            var m = rig.music?(at) ?? DLMusic(); m.sampleTime = at
            fam.process(mode: mode, P: P, synced: rig.synced, bpm: rig.bpm, music: m, outL: pl, outR: pr, frames: f)
        } else {
            let t = rig.synced ? syncedDelaySeconds(syncDivFromKnob(P(.time)), bpm: rig.bpm) : delayFreeTimeSeconds(mode: mode, knob0to100: P(.time))
            let aux = mode == "pingpong" ? P(.width) : (mode == "multitap" ? P(.spread) : P(.tone))
            legacy.process(mode: mode, timeSec: t, feedback: P(.fback) / 100, aux: aux / 100, mix: P(.mix) / 100, outL: pl, outR: pr, frames: f)
        }
    }
    var warmPos: Int64 = 0
    if warm > 0 {
        var z = [Float](repeating: 0, count: block), z2 = z
        for _ in 0..<(warm / block) {
            z.withUnsafeMutableBufferPointer { a in z2.withUnsafeMutableBufferPointer { b in step(a.baseAddress!, b.baseAddress!, block, warmPos) } }
            warmPos += Int64(block)
        }
    }
    var pos = 0, bi = 0
    while pos < total {
        let f = min(block, total - pos)
        if let c = ctl?(bi) { cur = c }
        l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in
            step(a.baseAddress! + pos, b.baseAddress! + pos, f, warmPos + Int64(pos)) } }
        pos += f; bi += 1
    }
    return Rendered(l: l, r: r)
}

let warmSamples = 96000       // a multiple of both 256 (block) and 6000 (a 16th at 120 bpm), so the render clock stays on the grid

func impulseResponse(_ mode: String, _ params: Params? = nil, seconds: Double = 6, rig: Rig = Rig(), keepMix: Bool = false) -> Rendered {
    let n = Int(seconds * rig.sr)
    var x = [Float](repeating: 0, count: n); x[0] = 1
    var p = params ?? defaultParams(mode); if !keepMix { p[.mix] = 100 }
    return runDelay(mode, p, x, x, rig: rig, warm: warmSamples)
}

// ---- signals ----
func whiteNoise(_ n: Int, seed: UInt64 = 1, amp: Float = 0.25) -> [Float] {
    var s = seed &* 6364136223846793005 &+ 1442695040888963407
    return (0..<n).map { _ in s = s &* 6364136223846793005 &+ 1442695040888963407; return (Float(Int32(truncatingIfNeeded: s >> 32)) / 2147483648) * amp * 1.7320508 }
}
func sine(_ f: Double, _ n: Int, amp: Float = 0.25, sr: Double = 48000) -> [Float] {
    (0..<n).map { amp * Float(sin(2 * Double.pi * f * Double($0) / sr)) }
}
func silence(_ n: Int) -> [Float] { [Float](repeating: 0, count: n) }
func burst(_ f: Double, ms: Double, total: Int, at: Int = 0, amp: Float = 0.4, sr: Double = 48000) -> [Float] {
    var x = silence(total); let n = Int(ms / 1000 * sr)
    for i in 0..<n where at + i < total { let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n)); x[at + i] = amp * Float(w * sin(2 * Double.pi * f * Double(i) / sr)) }
    return x
}
func click(_ total: Int, at: Int, amp: Float = 0.8) -> [Float] { var x = silence(total); x[at] = amp; return x }
func argMax(_ x: [Float], from: Int = 0, to: Int? = nil) -> Int {
    var bi = from, bv: Float = 0
    for i in from..<(to ?? x.count) where abs(x[i]) > bv { bv = abs(x[i]); bi = i }
    return bi
}
