import Foundation
import PolyharmoniconCore

// Drives the real M2DXVoiceBank (the engine the instrument uses) offline, in 256-frame blocks like the live callback.

struct Note { var hz: Double; var vel: Double; var at: Double; var dur: Double }

/// Renders notes through one FM track. Returns (mono bus, side bus). `dur < 0` = never released.
func renderFM(_ cfg: FMRuntimeConfig, notes: [Note], seconds: Double, rate: Double = fs, block: Int = 256, preroll: Double = 0.3,
              bank: M2DXVoiceBank? = nil) -> (mid: [Float], side: [Float]) {
    let b = bank ?? M2DXVoiceBank()
    // Pre-roll: the engine's parameter smoothers start at defaults and glide ~20 ms to the config; let them settle first
    // so a note starts on the exact commanded ratios (otherwise commensurate ratios carry a start-phase offset).
    if preroll > 0 {
        var pb = [Float](repeating: 0, count: block), ps = pb
        for _ in 0..<Int(preroll * rate / Double(block)) { for k in 0..<block { pb[k] = 0; ps[k] = 0 }
            b.renderTrack(cfg: cfg, frames: block, sampleRate: rate, bus: &pb, side: &ps) }
    }
    let total = Int(seconds * rate)
    var mid = [Float](repeating: 0, count: total), side = mid
    var bus = [Float](repeating: 0, count: block), sd = bus
    var on = [Bool](repeating: false, count: notes.count), off = on
    var f = 0
    while f < total {
        let n = min(block, total - f)
        // note events land on block boundaries (good enough for lab measurements)
        for (i, nt) in notes.enumerated() {
            if !on[i] && Int(nt.at * rate) <= f { b.noteOn(freq: nt.hz, level: nt.vel, track: 0, gateId: 100 + i); on[i] = true }
            if on[i] && !off[i] && nt.dur >= 0 && Int((nt.at + nt.dur) * rate) <= f { b.noteOff(gateId: 100 + i); off[i] = true }
        }
        for k in 0..<block { bus[k] = 0; sd[k] = 0 }
        b.renderTrack(cfg: cfg, frames: n, sampleRate: rate, bus: &bus, side: &sd)
        for k in 0..<n { mid[f + k] = bus[k]; side[f + k] = sd[k] }
        f += n
    }
    return (mid, side)
}

/// A config that holds still: constant envelopes (index = level, amplitude = sustain), no filter, no extras.
/// `levA` is the A-stack index knob (0…1), `levB` the B stack.
func steadyCfg(algo: Int, ratioA: Double = 1, ratioB1: Double = 1, ratioB2: Double = 1, levA: Double = 0, levB: Double = 0,
               feedback: Double = 0, model: Int = 0) -> FMRuntimeConfig {
    var c = FMRuntimeConfig()
    c.active = true; c.voiceModel = model
    c.algo = algo; c.ratioA = ratioA; c.ratioB1 = ratioB1; c.ratioB2 = ratioB2
    c.levA = levA; c.levB = levB; c.feedback = feedback
    c.aAtk = 0.001; c.aDec = 1; c.aEnd = 1; c.bAtk = 0.001; c.bDec = 1; c.bEnd = 1
    c.attack = 0.001; c.decay = 0.05; c.sustain = 1; c.release = 0.3
    c.carrierLevel = 0.5; c.phaseReset = true
    return c
}

func noteHz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

// MARK: Bessel functions of the first kind (integer order), by the convergent power series / Miller recurrence.

func besselJ(_ n: Int, _ x: Double) -> Double {
    if n < 0 { return (n % 2 == 0 ? 1.0 : -1.0) * besselJ(-n, x) }
    // series is accurate for x up to ~25 in Double for moderate n
    var term = 1.0, sum = 0.0
    // (x/2)^n / n!
    for k in 1...max(1, n) where n > 0 { term *= x / 2 / Double(k) }
    sum = term
    var m = 1
    while m < 200 {
        term *= -(x * x / 4) / (Double(m) * Double(m + n))
        sum += term
        if abs(term) < 1e-17 * max(1, abs(sum)) && m > Int(x) { break }
        m += 1
    }
    return sum
}

/// Hann-free single-bin amplitude helper over the settled part of a render.
func settled(_ x: [Float], _ t0: Double, _ t1: Double, rate: Double = fs) -> (Int, Int) { (Int(t0 * rate), Int(t1 * rate)) }
