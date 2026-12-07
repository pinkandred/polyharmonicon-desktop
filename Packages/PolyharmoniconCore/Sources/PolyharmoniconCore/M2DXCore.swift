import Foundation

// ============================================================
//  M2DX-Core mk2 — LostFrequencyModulator (Digitone-class 4-op FM)
//  Operators C, A, B1, B2 · 8 algorithms · X/Y output mix ·
//  HARM waveshaping · DTUN operator spread · dual mod envelopes
//  (atk/dec/end, Digitone SYN2 style) · per-algorithm feedback op
//  with 2-sample averaging · anti-alias depth taper · sine LUT.
//  Warm/weird extensions kept: haunt mode + 4×4 cross-mod matrix.
// ============================================================

/// Curated modulator:carrier ratios (Digitone-style clean integers + musical intermediates).
public enum FMRatioTable {
    public static let values: [Double] = [
        0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 5.0, 6.0, 7.0, 8.0,
        1.33, 1.67, 2.67, 3.33, 4.5, 5.5, 9.0, 10.0, 12.0, 16.0
    ]

    public static func ratio(knob0to100: Double) -> Double {
        let n = values.count
        guard n > 1 else { return 1.0 }
        let idx = min(n - 1, max(0, Int(round(knob0to100 / 100 * Double(n - 1)))))
        return values[idx]
    }

    public static func knobIndex(for ratio: Double) -> Double {
        let n = values.count
        guard n > 1 else { return 0 }
        var best = 0
        var bestD = abs(values[0] - ratio)
        for i in 1..<n {
            let d = abs(values[i] - ratio)
            if d < bestD { bestD = d; best = i }
        }
        return Double(best) / Double(n - 1) * 100
    }

    public static func label(knob0to100: Double) -> String {
        let r = ratio(knob0to100: knob0to100)
        if r == r.rounded() && r < 20 { return String(format: "%.0f", r) }
        if abs(r - 1.33) < 0.02 { return "4:3" }
        if abs(r - 1.67) < 0.02 { return "5:3" }
        if abs(r - 2.67) < 0.02 { return "8:3" }
        if abs(r - 3.33) < 0.02 { return "10:3" }
        return String(format: "%.2f", r)
    }
}

/// Coupled B1:B2 ratio pairs (Digitone's linked B-operator ratio stepping).
public enum FMRatioBTable {
    public static let pairs: [(b1: Double, b2: Double)] = [
        (0.25, 0.25), (0.5, 0.5), (0.5, 1.0), (0.75, 1.0), (1.0, 1.0),
        (1.0, 1.5), (1.0, 2.0), (1.5, 2.0), (2.0, 2.0), (2.0, 3.0),
        (2.5, 2.5), (3.0, 4.0), (4.0, 4.0), (4.0, 6.0), (5.0, 7.0),
        (6.0, 8.0), (8.0, 8.0), (8.0, 12.0), (12.0, 16.0), (16.0, 16.0)
    ]

    public static func pair(knob0to100: Double) -> (b1: Double, b2: Double) {
        let n = pairs.count
        guard n > 1 else { return (1, 1) }
        let idx = min(n - 1, max(0, Int(round(knob0to100 / 100 * Double(n - 1)))))
        return pairs[idx]
    }

    public static func knobIndex(forPair p: (Double, Double)) -> Double {
        let n = pairs.count
        guard n > 1 else { return 0 }
        var best = 0
        var bestD = Double.greatestFiniteMagnitude
        for i in 0..<n {
            let d = abs(pairs[i].b1 - p.0) + abs(pairs[i].b2 - p.1)
            if d < bestD { bestD = d; best = i }
        }
        return Double(best) / Double(n - 1) * 100
    }

    public static func label(knob0to100: Double) -> String {
        let p = pair(knob0to100: knob0to100)
        func f(_ r: Double) -> String {
            r == r.rounded() ? String(format: "%.0f", r) : String(format: "%.2g", r)
        }
        return "\(f(p.b1)):\(f(p.b2))"
    }
}

/// 8 algorithms over ops C(bit 1), A(bit 2), B1(bit 4), B2(bit 8).
/// maskX = which ops modulate op X. B2 is never modulated (top of every stack).
/// xMask/yMask = ops audible on the X and Y output taps (MIX crossfades X→Y).
public struct FMAlgo {
    let name: String
    let maskC: Int
    let maskA: Int
    let maskB1: Int
    let fbOp: Int          // 0=C 1=A 2=B1 3=B2
    let xMask: Int
    let yMask: Int
    let xNorm: Float
    let yNorm: Float
    let modSet: Int        // union of masks: ops acting as modulators (HARM+ side)

    static let table: [FMAlgo] = [
        // 0 CHAIN — B2→B1→A→C, the deep 4-op stack
        FMAlgo(name: "CHAIN", maskC: 2, maskA: 4, maskB1: 8, fbOp: 3, xMask: 1, yMask: 2, xNorm: 1, yNorm: 1, modSet: 14),
        // 1 PAIRS — A→C and B2→B1, two independent 2-op pairs
        FMAlgo(name: "PAIRS", maskC: 2, maskA: 0, maskB1: 8, fbOp: 3, xMask: 1, yMask: 4, xNorm: 1, yNorm: 1, modSet: 10),
        // 2 FORK — B1 and B2 both feed A, A feeds C
        FMAlgo(name: "FORK", maskC: 2, maskA: 12, maskB1: 0, fbOp: 3, xMask: 1, yMask: 2, xNorm: 1, yNorm: 1, modSet: 14),
        // 3 DUAL — A and B1 both mod C, B2 mods B1
        FMAlgo(name: "DUAL", maskC: 6, maskA: 0, maskB1: 8, fbOp: 3, xMask: 1, yMask: 4, xNorm: 1, yNorm: 1, modSet: 14),
        // 4 ORGAN — A→C plus B1/B2 as plain detunable sines on Y
        FMAlgo(name: "ORGAN", maskC: 2, maskA: 0, maskB1: 0, fbOp: 3, xMask: 1, yMask: 12, xNorm: 1, yNorm: 0.707, modSet: 2),
        // 5 CROSS — B2→A→C with B1 modding C from the side
        FMAlgo(name: "CROSS", maskC: 6, maskA: 8, maskB1: 0, fbOp: 2, xMask: 1, yMask: 2, xNorm: 1, yNorm: 1, modSet: 14),
        // 6 TRI — A, B1, B2 all mod C (dense clangorous stack)
        FMAlgo(name: "TRI", maskC: 14, maskA: 0, maskB1: 0, fbOp: 3, xMask: 1, yMask: 8, xNorm: 1, yNorm: 1, modSet: 14),
        // 7 ADD4 — no FM routing: four parallel voiced ops (additive / organ / chime)
        FMAlgo(name: "ADD4", maskC: 0, maskA: 0, maskB1: 0, fbOp: 3, xMask: 3, yMask: 12, xNorm: 0.707, yNorm: 0.707, modSet: 0)
    ]

    public static let names: [String] = table.map { $0.name }

    /// Routing of algorithm `i` for display: which operators modulate which (bit 1 = C, 2 = A, 4 = B1, 8 = B2),
    /// the feedback operator, and which operators are audible on the X and Y taps.
    public static func routing(_ i: Int) -> (name: String, masks: [Int], fbOp: Int, xMask: Int, yMask: Int) {
        let a = table[min(table.count - 1, max(0, i))]
        return (a.name, [a.maskC, a.maskA, a.maskB1, 0], a.fbOp, a.xMask, a.yMask)
    }
}

public struct FMRuntimeConfig {
    public init() {}
    public var active = false
    public var algo = 0
    public var ratioC = 1.0
    public var ratioA = 1.0
    public var ratioB1 = 1.0
    public var ratioB2 = 1.0
    public var harm = 0.0               // −1…+1: − shapes carriers, + shapes modulators
    public var detune = 0.0             // −1…+1 operator spread (B2 up to ±22¢)
    public var feedback = 0.0           // 0…1 on the algorithm's feedback op
    public var mix = 0.0                // 0…1 output X → Y
    public var levA = 0.5               // A modulator level ("depth" of the A stack)
    public var levB = 0.35              // B1/B2 modulator level
    public var aAtk = 0.002, aDec = 0.4, aEnd = 0.0
    public var bAtk = 0.002, bDec = 0.35, bEnd = 0.0
    public var carrierLevel: Float = 0.75
    public var haunt = 0.0
    public var attack = 0.01
    public var decay = 0.4
    public var sustain = 0.7
    public var release = 0.5
    public var phaseReset = true
    // ---- per-voice lowpass filter (post-FM, pre-clip) ----
    public var cutoff = 1.0             // 0…1 → 60 Hz…16 kHz exponential; 1 = wide open (bypass)
    public var resonance = 0.0          // 0…1
    public var filterEnv = 0.0          // 0…1: amp envelope opens the cutoff upward
    // ---- voice-quality extensions (all defaults = exact legacy sound) ----
    public var width = 0.0              // 0…1 per-voice stereo spread (0 = mono, legacy)
    public var keyTrack = 0.0           // 0…1 brightness follows the keyboard (highs soften, lows bloom)
    public var offsetHz = 0.0           // ±8 Hz fixed offset on the B ops (constant beat rate: EPs, bells)
    public var growl = 0.0              // 0…1 extended feedback range + tanh drive (saw → growl → noise)
    /// Flat [source*4 + dest] 0…1. Sources: ENV, WOB, GHOST, VEL. Dest: RATIO, DEPTH, FDBK, HARM.
    public var matrix = [Float](repeating: 0, count: 16)
    // ---- PRISM voice (voiceModel 1) — ignored by CLASSIC (voiceModel 0, bit-identical to every older project) ----
    public var voiceModel = 0           // 0 = CLASSIC (M2DX mk2), 1 = PRISM (FMPrism.swift)
    public var strike = 0.0             // 0…1 fast index burst at the attack (mallet / tine / pluck "hit")
    public var touch = 0.0              // 0…1 how much velocity opens the spectrum (brightness, not just level)
    public var modRelease = 0.3         // seconds: the modulators' own release (spectrum darkens / keeps ringing)
}

// ============================================================
//  Sine LUT — the 4-op loop makes 6–10 oscillator reads per
//  voice-sample; table + lerp keeps that cheap on the audio thread.
// ============================================================
enum M2DXTable {
    static let size = 4096
    static let sine: [Float] = (0...size).map {
        Float(sin(Double($0) / Double(size) * 2 * Double.pi))
    }
}

/// Sine of a phase expressed in cycles (0…1 = one period). Any real input.
@inline(__always) func lutSin(_ phase: Double) -> Float {
    let p = phase - floor(phase)
    let x = p * Double(M2DXTable.size)
    let i = Int(x)
    let f = Float(x - Double(i))
    let t = M2DXTable.sine
    return t[i] + (t[i + 1] - t[i]) * f
}

// ============================================================
//  Parameter ramping — prevents zipper noise / clicks on knob
//  turns, note on/off, and voice stealing (same lesson as the
//  subtractive synth migration and FXParamRamp).
// ============================================================
enum M2DXRamp {
    static let paramSec  = 0.020   // ~20 ms — matches FXParamRamp settling time
    static let noteOnSec = 0.005   // 5 ms output fade-in after note on / steal
    static let pitchSec  = 0.010   // 10 ms carrier frequency glide
    static let levelSec  = 0.008   // 8 ms velocity / level glide
    static let minHoldFrac = 0.35  // fraction of attack before release (pad taps)

    @inline(__always)
    static func coef(_ sec: Double, _ sr: Double) -> Double {
        guard sec > 0, sr > 0 else { return 1 }
        return 1.0 - exp(-1.0 / (sec * sr))
    }

    @inline(__always)
    static func approach(_ current: Double, _ target: Double, _ k: Double) -> Double {
        abs(target - current) < 1e-9 ? target : current + (target - current) * k
    }

    @inline(__always)
    static func approachF(_ current: Float, _ target: Float, _ k: Double) -> Float {
        let d = Double(target - current)
        if abs(d) < 1e-9 { return target }
        return current + Float(d * k)
    }
}

/// Per-track smoothed mirror of FMRuntimeConfig — approaches targets sample-by-sample.
struct M2DXSmoothCfg {
    var algo = 0                  // snaps (discrete)
    var ratioC = 1.0
    var ratioA = 1.0
    var ratioB1 = 1.0
    var ratioB2 = 1.0
    var harm = 0.0
    var detune = 0.0
    var feedback = 0.0
    var mix = 0.0
    var levA = 0.5
    var levB = 0.35
    var aAtk = 0.002, aDec = 0.4, aEnd = 0.0
    var bAtk = 0.002, bDec = 0.35, bEnd = 0.0
    var carrierLevel: Float = 0.75
    var haunt = 0.0
    var attack = 0.01
    var decay = 0.4
    var sustain = 0.7
    var release = 0.5
    var phaseReset = true         // snaps (discrete)
    var cutoff = 1.0
    var resonance = 0.0
    var filterEnv = 0.0
    var width = 0.0
    var keyTrack = 0.0
    var offsetHz = 0.0
    var growl = 0.0
    var matrix = [Float](repeating: 0, count: 16)
    var strike = 0.0, touch = 0.0, modRelease = 0.3
    var voiceModel = 0            // snaps (discrete)

    mutating func approach(_ t: FMRuntimeConfig, _ k: Double) {
        algo = t.algo
        phaseReset = t.phaseReset
        voiceModel = t.voiceModel
        strike = M2DXRamp.approach(strike, t.strike, k)
        touch = M2DXRamp.approach(touch, t.touch, k)
        modRelease = M2DXRamp.approach(modRelease, t.modRelease, k)
        ratioC = M2DXRamp.approach(ratioC, t.ratioC, k)
        ratioA = M2DXRamp.approach(ratioA, t.ratioA, k)
        ratioB1 = M2DXRamp.approach(ratioB1, t.ratioB1, k)
        ratioB2 = M2DXRamp.approach(ratioB2, t.ratioB2, k)
        harm = M2DXRamp.approach(harm, t.harm, k)
        detune = M2DXRamp.approach(detune, t.detune, k)
        feedback = M2DXRamp.approach(feedback, t.feedback, k)
        mix = M2DXRamp.approach(mix, t.mix, k)
        levA = M2DXRamp.approach(levA, t.levA, k)
        levB = M2DXRamp.approach(levB, t.levB, k)
        aAtk = M2DXRamp.approach(aAtk, t.aAtk, k)
        aDec = M2DXRamp.approach(aDec, t.aDec, k)
        aEnd = M2DXRamp.approach(aEnd, t.aEnd, k)
        bAtk = M2DXRamp.approach(bAtk, t.bAtk, k)
        bDec = M2DXRamp.approach(bDec, t.bDec, k)
        bEnd = M2DXRamp.approach(bEnd, t.bEnd, k)
        carrierLevel = M2DXRamp.approachF(carrierLevel, t.carrierLevel, k)
        haunt = M2DXRamp.approach(haunt, t.haunt, k)
        attack = M2DXRamp.approach(attack, t.attack, k)
        decay = M2DXRamp.approach(decay, t.decay, k)
        sustain = M2DXRamp.approach(sustain, t.sustain, k)
        release = M2DXRamp.approach(release, t.release, k)
        cutoff = M2DXRamp.approach(cutoff, t.cutoff, k)
        resonance = M2DXRamp.approach(resonance, t.resonance, k)
        filterEnv = M2DXRamp.approach(filterEnv, t.filterEnv, k)
        width = M2DXRamp.approach(width, t.width, k)
        keyTrack = M2DXRamp.approach(keyTrack, t.keyTrack, k)
        offsetHz = M2DXRamp.approach(offsetHz, t.offsetHz, k)
        growl = M2DXRamp.approach(growl, t.growl, k)
        for i in 0..<16 {
            matrix[i] = M2DXRamp.approachF(matrix[i], t.matrix[i], k)
        }
    }

    func runtime() -> FMRuntimeConfig {
        var c = FMRuntimeConfig()
        c.active = true
        c.algo = algo
        c.ratioC = ratioC; c.ratioA = ratioA; c.ratioB1 = ratioB1; c.ratioB2 = ratioB2
        c.harm = harm; c.detune = detune; c.feedback = feedback; c.mix = mix
        c.levA = levA; c.levB = levB
        c.aAtk = aAtk; c.aDec = aDec; c.aEnd = aEnd
        c.bAtk = bAtk; c.bDec = bDec; c.bEnd = bEnd
        c.carrierLevel = carrierLevel
        c.haunt = haunt
        c.attack = attack; c.decay = decay; c.sustain = sustain; c.release = release
        c.phaseReset = phaseReset
        c.cutoff = cutoff; c.resonance = resonance; c.filterEnv = filterEnv
        c.width = width; c.keyTrack = keyTrack; c.offsetHz = offsetHz; c.growl = growl
        c.matrix = matrix
        c.voiceModel = voiceModel; c.strike = strike; c.touch = touch; c.modRelease = modRelease
        return c
    }
}

private struct M2DXVoice {
    var active = false
    var track = 0
    var gateId = 0
    var gated = false
    var releaseAt = -1.0
    var elapsed = 0.0
    var level = 1.0
    var carrierHz = 440.0
    var velBias: Float = 0.5

    var hzTarget = 440.0
    var hzSmooth = 440.0
    var levelTarget = 1.0
    var levelSmooth = 1.0
    var onRamp = 1.0               // 0…1 fade-in after note on / voice steal

    // Operator phases in cycles (0…1): C, A, B1, B2
    var ph0 = 0.0, ph1 = 0.0, ph2 = 0.0, ph3 = 0.0
    var pan: Float = 0                   // this note's place in the field (−1…1, scaled by WIDTH)
    var spreadPan: Float = 0             // track SPREAD offset (independent of WIDTH), 0 = centre
    var fb1: Float = 0, fb2: Float = 0   // feedback op's last two outputs
    var fLow: Float = 0, fBand: Float = 0   // per-voice SVF lowpass state
    var hauntPhase = 0.0
    var hauntDrift = 0.0
    var rng: UInt64 = 0xF00D_BEEF_CAFE
}

enum M2DXConst {
    // 16 (was 8): a chord strummed with sustain/hold quickly stacks past 8 voices, forcing a steal of a
    // still-loud voice — whose output drops full→0 in one sample (the "pop" in FM chord+strum). The
    // onRamp/glide only declicks the incoming note, not the stolen one, so the real remedy is enough
    // headroom that active loud voices are rarely stolen. Only active voices cost CPU, so idle slots are
    // ~free; stealing still prefers releasing/quiet voices (bestVoiceIndex) when it must happen.
    static let voicesPerTrack = 16
    static let twoPi = Double.pi * 2
    static let maxIndex = 1.30       // per-modulator index in cycles (≈8.2 rad)
    static let indexCap = 2.2        // hard per-route cap after matrix boosts
    static let fbCycles = 0.30       // feedback gain at fb = 1 (≈1.9 rad)
}

/// Fades a route out as the operator approaches Nyquist so extreme
/// ratio × pitch settings roll off instead of folding back (alias guard).
@inline(__always) func m2dxAliasGuard(_ hz: Double, _ nyq: Double) -> Double {
    let g = (0.95 * nyq - hz) / (0.40 * nyq)
    return g >= 1 ? 1 : (g <= 0 ? 0 : g)
}

@inline(__always) func m2dxRand(_ s: inout UInt64) -> Double {
    s ^= s << 13; s ^= s >> 7; s ^= s << 17
    return Double(s & 0xFFFFFFFFFFFFFF) / Double(0x100000000000000)
}

@inline(__always) private func m2dxSoftClip(_ x: Float) -> Float {
    let a = abs(x)
    if a < 0.9 { return x }
    return tanh(x * 0.88)
}

public final class M2DXVoiceBank {
    public init() {}
    private var voices = [M2DXVoice](repeating: M2DXVoice(), count: M2DXConst.voicesPerTrack)
    private var wobPhase = 0.0
    private var ghostMaster = 0.0
    private var targetCfg = FMRuntimeConfig()
    private var smoothCfg = M2DXSmoothCfg()
    private var normSmooth = 1.0   // smoothed 1/√(active voices) — raw value steps ±3 dB per voice change
    private var panFlip = false    // successive notes alternate sides so chords bloom across the field
    private let prism = PrismBank()
    private var classicHasVoices = true
    private var model = 0          // voice model the next note-on goes to (set from the config at render / by the pool)

    /// Called by the voice pool with the track's latest config before it drains note-ons, so a note that arrives in
    /// the same block as a voice-model switch goes to the right voice.
    public func announceModel(_ m: Int) { model = m }

    public func noteOn(freq: Double, level: Double, track: Int, gateId: Int, spread: Float = 0) {
        if model == 1 { prism.noteOn(freq: freq, level: level, gateId: gateId, spread: spread); return }
        let idx = bestVoiceIndex()
        let stolen = voices[idx].active
        let hz = max(20, min(12000, freq))
        let lvl = min(1, max(0, level))

        voices[idx].active = true
        voices[idx].track = track
        voices[idx].gateId = gateId
        voices[idx].gated = gateId != 0
        voices[idx].releaseAt = -1
        voices[idx].elapsed = 0
        voices[idx].level = lvl
        voices[idx].carrierHz = hz
        voices[idx].velBias = Float(lvl)
        voices[idx].hzTarget = hz
        // Glide from the previous pitch when stealing; snap on a fresh slot.
        voices[idx].hzSmooth = stolen ? voices[idx].hzSmooth : hz
        voices[idx].levelTarget = lvl
        voices[idx].levelSmooth = 0
        voices[idx].onRamp = 0
        if targetCfg.phaseReset {
            voices[idx].ph0 = 0; voices[idx].ph1 = 0
            voices[idx].ph2 = 0; voices[idx].ph3 = 0
            voices[idx].fb1 = 0; voices[idx].fb2 = 0
        }
        voices[idx].fLow = 0; voices[idx].fBand = 0
        voices[idx].hauntPhase = m2dxRand(&voices[idx].rng) * M2DXConst.twoPi
        voices[idx].hauntDrift = (m2dxRand(&voices[idx].rng) * 2 - 1) * 0.012
        // Stereo spread: alternate sides note-to-note with a little random depth, so a chord
        // strum walks across the field instead of clumping. WIDTH scales it at render time.
        panFlip.toggle()
        let mag = 0.55 + m2dxRand(&voices[idx].rng) * 0.45
        voices[idx].pan = Float(panFlip ? mag : -mag)
        voices[idx].spreadPan = spread.isFinite ? max(-1, min(1, spread)) : 0
    }

    public func noteOff(gateId: Int) {
        guard gateId != 0 else { return }
        prism.noteOff(gateId: gateId)
        let cfg = smoothCfg.runtime()
        let minHold = max(0.012, cfg.attack * M2DXRamp.minHoldFrac)
        for i in 0..<voices.count {
            guard voices[i].active, voices[i].gated, voices[i].gateId == gateId, voices[i].releaseAt < 0 else { continue }
            voices[i].releaseAt = max(voices[i].elapsed, minHold)
        }
    }

    /// Prefer a free slot; otherwise steal the quietest / releasing voice.
    private func bestVoiceIndex() -> Int {
        if let idx = voices.firstIndex(where: { !$0.active }) { return idx }
        let cfg = smoothCfg.runtime()
        var best = 0
        var bestScore = Double.greatestFiniteMagnitude
        for i in 0..<voices.count {
            let v = voices[i]
            var score = ampEnv(v, cfg)
            if v.releaseAt >= 0 { score *= 0.3 }
            score += max(0, 1.0 - v.elapsed * 2.0) * 0.02
            if score < bestScore { bestScore = score; best = i }
        }
        return best
    }

    /// Decay/release exponentials normalised to land exactly on their endpoint —
    /// the raw exp() tails left a step at each segment boundary (audible tick).
    @inline(__always) private func decayCurve(_ x: Double) -> Double {
        (exp(-3.0 * x) - 0.0497871) * (1.0 / 0.9502129)     // 1 at x=0, 0 at x=1
    }
    @inline(__always) private func releaseCurve(_ x: Double) -> Double {
        (exp(-4.2 * x) - 0.0149956) * (1.0 / 0.9850044)     // 1 at x=0, 0 at x=1
    }

    private func ampHeld(_ t: Double, _ cfg: FMRuntimeConfig) -> Double {
        if t < cfg.attack { return cfg.attack > 0 ? t / cfg.attack : 1 }
        if t < cfg.attack + cfg.decay {
            let x = (t - cfg.attack) / max(cfg.decay, 1e-9)
            return cfg.sustain + (1 - cfg.sustain) * decayCurve(x)
        }
        return cfg.sustain
    }

    private func ampEnv(_ v: M2DXVoice, _ cfg: FMRuntimeConfig) -> Double {
        if v.gated {
            if v.releaseAt < 0 { return ampHeld(v.elapsed, cfg) }
            // Still climbing toward the min-hold point: keep the held curve. Feeding a
            // negative x to the release exp() jumped the amplitude UP on short pad taps.
            if v.elapsed < v.releaseAt { return ampHeld(v.elapsed, cfg) }
            let x = cfg.release > 0 ? (v.elapsed - v.releaseAt) / cfg.release : 1
            if x >= 1 { return 0 }
            return ampHeld(v.releaseAt, cfg) * releaseCurve(x)
        }
        let t = v.elapsed
        let total = cfg.attack + cfg.decay + cfg.release
        if t >= total { return 0 }
        if t < cfg.attack { return cfg.attack > 0 ? t / cfg.attack : 1 }
        if t < cfg.attack + cfg.decay {
            let x = cfg.decay > 0 ? (t - cfg.attack) / cfg.decay : 1
            return cfg.sustain + (1 - cfg.sustain) * decayCurve(x)
        }
        let x = cfg.release > 0 ? (t - cfg.attack - cfg.decay) / cfg.release : 1
        return cfg.sustain * releaseCurve(min(1, x))
    }

    /// Digitone-style operator envelope: rise to 1 over atk, fall to `end` over dec, hold.
    @inline(__always) private func modEnvAB(_ t: Double, _ atk: Double, _ dec: Double, _ end: Double) -> Double {
        if t < atk { return atk > 0 ? t / atk : 1 }
        let x = (t - atk) / max(dec, 1e-4)
        return end + (1 - end) * exp(-3.2 * x)
    }

    public func renderTrack(cfg: FMRuntimeConfig, frames: Int, sampleRate: Double,
                     bus: inout [Float], side: inout [Float]) {
        if cfg.voiceModel == 1 {
            if model != 1 || classicHasVoices { for i in 0..<voices.count { voices[i].active = false }; classicHasVoices = false }
            model = 1
            prism.renderTrack(cfg: cfg, frames: frames, sampleRate: sampleRate, bus: &bus, side: &side)
            return
        }
        if model == 1 || prism.anyActive { prism.stopAll() }
        model = 0
        targetCfg = cfg
        guard sampleRate > 0, frames > 0 else {
            for i in 0..<voices.count { voices[i].active = false }
            return
        }

        let sr = sampleRate
        let nyq = sr * 0.5
        let paramK = M2DXRamp.coef(M2DXRamp.paramSec, sr)
        let hzK = M2DXRamp.coef(M2DXRamp.pitchSec, sr)
        let levelK = M2DXRamp.coef(M2DXRamp.levelSec, sr)
        let onInc = 1.0 / max(1.0, M2DXRamp.noteOnSec * sr)

        guard cfg.active else {
            smoothCfg.approach(cfg, 1.0)
            for i in 0..<voices.count { voices[i].active = false }
            normSmooth = 1.0
            return
        }

        let wobInc = M2DXConst.twoPi * 0.31 / sr
        let ghostInc = M2DXConst.twoPi * 0.07 / sr
        let dt = 1.0 / sr

        for fi in 0..<frames {
            smoothCfg.approach(targetCfg, paramK)
            let scfg = smoothCfg.runtime()
            let algo = FMAlgo.table[min(FMAlgo.table.count - 1, max(0, scfg.algo))]

            wobPhase += wobInc
            if wobPhase > M2DXConst.twoPi { wobPhase -= M2DXConst.twoPi }
            ghostMaster += ghostInc
            if ghostMaster > M2DXConst.twoPi { ghostMaster -= M2DXConst.twoPi }

            let wob = sin(wobPhase)
            let ghostLfo = sin(ghostMaster) * 0.5 + sin(ghostMaster * 2.13) * 0.3
            // DTUN: spread the ops against each other (C stays put → tuning holds)
            let dtn = scfg.detune
            let dtA = pow(2.0, dtn * 6.0 / 1200.0)
            let dtB1 = pow(2.0, -dtn * 14.0 / 1200.0)
            let dtB2 = pow(2.0, dtn * 22.0 / 1200.0)

            var mix: Float = 0
            var sideMix: Float = 0
            let widthF = Float(scfg.width) * 0.60        // side gain at full spread
            let kt = scfg.keyTrack
            let offs = scfg.offsetHz
            let growl = scfg.growl
            var activeCount = 0

            for vi in 0..<voices.count {
                guard voices[vi].active else { continue }
                var v = voices[vi]

                // Safety net (mirrors the subtractive voices): a gated note whose noteOff
                // was lost can't drone forever.
                if v.gated && v.releaseAt < 0 && v.elapsed > 30 { v.releaseAt = v.elapsed }

                v.hzSmooth = M2DXRamp.approach(v.hzSmooth, v.hzTarget, hzK)
                v.levelSmooth = M2DXRamp.approach(v.levelSmooth, v.levelTarget, levelK)
                if v.onRamp < 1.0 { v.onRamp = min(1.0, v.onRamp + onInc) }

                let amp = ampEnv(v, scfg)
                if amp <= 1e-6 && v.onRamp >= 1.0 {
                    if v.gated && v.releaseAt >= 0 && v.elapsed - v.releaseAt > scfg.release + 0.02 {
                        voices[vi].active = false
                    } else if !v.gated && v.elapsed > scfg.attack + scfg.decay + scfg.release + 0.02 {
                        voices[vi].active = false
                    }
                    v.elapsed += dt
                    voices[vi] = v
                    continue
                }

                let envA = modEnvAB(v.elapsed, scfg.aAtk, scfg.aDec, scfg.aEnd)
                let envB = modEnvAB(v.elapsed, scfg.bAtk, scfg.bDec, scfg.bEnd)

                let hauntAmt = scfg.haunt
                v.hauntPhase += (0.4 + hauntAmt * 2.2) / sr
                if v.hauntPhase > M2DXConst.twoPi { v.hauntPhase -= M2DXConst.twoPi }
                let hauntSig = sin(v.hauntPhase + v.hauntDrift * 8) * hauntAmt

                // ---- 4×4 cross-mod matrix: ENV/WOB/GHOST/VEL → RATIO/DEPTH/FDBK/HARM ----
                var ratioMulA = 1.0
                var depthMul = 1.0
                var fbAmt = scfg.feedback
                var harm = scfg.harm
                let m = scfg.matrix
                let s0 = amp, s1 = wob, s2 = ghostLfo + hauntSig, s3 = Double(v.velBias)
                for (row, src) in [(0, s0), (1, s1), (2, s2), (3, s3)] {
                    ratioMulA += Double(m[row * 4 + 0]) * src * 1.5
                    depthMul += Double(m[row * 4 + 1]) * src * 2.0
                    fbAmt += Double(m[row * 4 + 2]) * src * 0.35
                    harm += Double(m[row * 4 + 3]) * src * 0.9
                }
                ratioMulA = max(0.1, min(8.0, ratioMulA))
                depthMul = max(0, min(6.0, depthMul))
                // GROWL extends the polite classic feedback into saw → growl → shaped noise.
                // Offline-tuned law (growl_tune2 sim): extra feedback CAPPED below the sine-map
                // chaos flip (raw chaos is loud at mid-knob then collapses to locked cycles —
                // non-monotonic, feels broken), a gentle tanh drive for color, and g²-scaled
                // injected phase grit so the noise rises BY CONSTRUCTION as the knob opens.
                // growl 0 = the exact legacy feedback path.
                fbAmt = min(0.40, max(0, min(1.0, fbAmt)) * M2DXConst.fbCycles + growl * 0.22)
                harm = max(-1.0, min(1.0, harm))
                let fbRaw = Double(v.fb1 + v.fb2) * 0.5
                var fbDrv = fbRaw
                if growl > 0.003 {
                    fbDrv = tanh(fbRaw * (1.0 + growl * 1.2))
                        + (m2dxRand(&v.rng) * 2 - 1) * growl * growl * 0.20
                }
                let kMod = max(0.0, harm) * 0.16
                let kCar = max(0.0, -harm) * 0.13

                // ---- operator frequencies (haunt keeps its pitch-wander + ratio smear) ----
                // OFFSET pushes the B pair apart by a FIXED Hz amount — the beat rate stays
                // constant across the keyboard, which is the whole secret of FM EPs and bells.
                let baseHz = v.hzSmooth * (1.0 + hauntSig * hauntAmt * 0.006)
                let rA = max(0.1, scfg.ratioA * ratioMulA + hauntSig * hauntAmt * 0.6)
                let f0 = baseHz * scfg.ratioC
                let f1 = baseHz * rA * dtA
                let f2 = max(0.0, baseHz * scfg.ratioB1 * dtB1 - offs * 0.5)
                let f3 = max(0.0, baseHz * scfg.ratioB2 * dtB2 + offs)

                let g0 = m2dxAliasGuard(f0, nyq)
                let g1 = m2dxAliasGuard(f1, nyq)
                let g2 = m2dxAliasGuard(f2, nyq)
                let g3 = m2dxAliasGuard(f3, nyq)

                // KEY TRACK: brightness follows the keyboard — the DX7 trick the Digitone
                // skipped. Above middle C the modulation index eases off (no shrieking highs);
                // below it, it blooms (basses keep their teeth). 0 = exact legacy behavior.
                var ktScale = 1.0
                if kt > 0.003 {
                    ktScale = pow(261.626 / max(30.0, v.hzSmooth), kt * 0.55)
                    ktScale = max(0.30, min(1.85, ktScale))
                }

                let idxA = min(M2DXConst.indexCap, scfg.levA * envA * depthMul * ktScale * M2DXConst.maxIndex) * g1
                let idxB1 = min(M2DXConst.indexCap, scfg.levB * envB * depthMul * ktScale * M2DXConst.maxIndex) * g2
                let idxB2 = min(M2DXConst.indexCap, scfg.levB * envB * depthMul * ktScale * M2DXConst.maxIndex) * g3

                // ---- render ops top-down: B2 → B1 → A → C ----
                @inline(__always) func opOut(_ ph: Double, _ pm: Double, _ shaped: Bool) -> Float {
                    let arg = ph + pm
                    let k = shaped ? kMod : kCar
                    if k > 0.003 {
                        return lutSin(arg + Double(lutSin(arg * 2)) * k)
                    }
                    return lutSin(arg)
                }

                var pm = 0.0
                if algo.fbOp == 3 { pm = fbDrv * fbAmt }
                let out3 = opOut(v.ph3, pm, algo.modSet & 8 != 0)
                if algo.fbOp == 3 { v.fb2 = v.fb1; v.fb1 = out3 }

                pm = 0
                if algo.maskB1 & 8 != 0 { pm += Double(out3) * idxB2 }
                if algo.fbOp == 2 { pm += fbDrv * fbAmt }
                let out2 = opOut(v.ph2, pm, algo.modSet & 4 != 0)
                if algo.fbOp == 2 { v.fb2 = v.fb1; v.fb1 = out2 }

                pm = 0
                if algo.maskA & 8 != 0 { pm += Double(out3) * idxB2 }
                if algo.maskA & 4 != 0 { pm += Double(out2) * idxB1 }
                if algo.fbOp == 1 { pm += fbDrv * fbAmt }
                let out1 = opOut(v.ph1, pm, algo.modSet & 2 != 0)
                if algo.fbOp == 1 { v.fb2 = v.fb1; v.fb1 = out1 }

                pm = 0
                if algo.maskC & 8 != 0 { pm += Double(out3) * idxB2 }
                if algo.maskC & 4 != 0 { pm += Double(out2) * idxB1 }
                if algo.maskC & 2 != 0 { pm += Double(out1) * idxA }
                let out0 = opOut(v.ph0, pm, false)

                // ---- X / Y output taps (alias-guarded so high taps fade, not fold) ----
                var x: Float = 0
                var y: Float = 0
                if algo.xMask & 1 != 0 { x += out0 * Float(g0) }
                if algo.xMask & 2 != 0 { x += out1 * Float(g1) }
                if algo.xMask & 4 != 0 { x += out2 * Float(g2) }
                if algo.xMask & 8 != 0 { x += out3 * Float(g3) }
                if algo.yMask & 1 != 0 { y += out0 * Float(g0) }
                if algo.yMask & 2 != 0 { y += out1 * Float(g1) }
                if algo.yMask & 4 != 0 { y += out2 * Float(g2) }
                if algo.yMask & 8 != 0 { y += out3 * Float(g3) }
                let mixF = Float(scfg.mix)
                var sample = x * algo.xNorm * (1 - mixF) + y * algo.yNorm * mixF

                if hauntAmt > 0.04 {
                    let ghost = lutSin(v.ph0 * 1.002 + Double(out1) * idxA * 0.7)
                    sample += ghost * Float(hauntAmt * 0.18)
                }

                // ---- per-voice lowpass (Chamberlin SVF, 12 dB/oct) ----
                // Bypassed while the knob sits fully open with no env sweep, so
                // existing patches are untouched. F.ENV rides the amp envelope:
                // the cutoff opens upward from its base as each note swells.
                if scfg.cutoff < 0.995 || scfg.filterEnv > 0.003 {
                    let fcNorm = min(1.0, max(0.0, scfg.cutoff + scfg.filterEnv * amp))
                    // Cap fc at fs/6 so the Chamberlin coefficient stays < 1.0 — above that this
                    // topology is unstable at low damping and diverges to Inf/NaN (which poisoned
                    // the whole mix). 0.99 hard-limits the coefficient as a final guard.
                    let fcHz = min(sr / 6.0, 60.0 * pow(16000.0 / 60.0, fcNorm))
                    let f = min(0.99, Float(2.0 * sin(Double.pi * fcHz / sr)))
                    let d = Float(1.35 - scfg.resonance * 1.10)     // damping: res 0…1 → 1.35…0.25
                    v.fLow += f * v.fBand
                    let high = sample - v.fLow - d * v.fBand
                    v.fBand += f * high
                    sample = v.fLow
                    // Flush any divergence so a single unstable block can't latch the voice into NaN.
                    if !v.fLow.isFinite || !v.fBand.isFinite { v.fLow = 0; v.fBand = 0; sample = 0 }
                }

                let gain = Float(amp) * Float(v.levelSmooth) * scfg.carrierLevel * Float(v.onRamp)
                let vOut = m2dxSoftClip(sample * gain)
                mix += vOut
                sideMix += vOut * (v.pan * widthF + v.spreadPan)   // WIDTH 0 + SPREAD 0 → exact legacy mono
                activeCount += 1

                // Phase increments in cycles; wrap keeps precision over long holds.
                v.ph0 += min(0.5, f0 / sr); if v.ph0 >= 1 { v.ph0 -= 1 }
                v.ph1 += min(0.5, f1 / sr); if v.ph1 >= 1 { v.ph1 -= 1 }
                v.ph2 += min(0.5, f2 / sr); if v.ph2 >= 1 { v.ph2 -= 1 }
                v.ph3 += min(0.5, f3 / sr); if v.ph3 >= 1 { v.ph3 -= 1 }
                v.elapsed += dt
                voices[vi] = v
            }

            // Smoothed normalisation: the raw 1/√n jumped the whole track's gain the
            // instant a voice started or a release tail ended — a click per note overlap.
            let normTarget = activeCount > 0 ? 1.0 / Double(activeCount).squareRoot() : 1.0
            normSmooth = M2DXRamp.approach(normSmooth, normTarget, paramK)
            if activeCount > 0 {
                bus[fi] += mix * Float(normSmooth) * 1.08
                side[fi] += sideMix * Float(normSmooth) * 1.08
            }
        }
    }
}
