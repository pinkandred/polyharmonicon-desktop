import Foundation

// =====================================================================================
// SUB engine — ANALOG voice (voiceModel 1). Research, measurements and every design decision are in
// linux/SUBTRACTIVE_DSP_RESEARCH.md; the lab that produced the numbers is linux/synth_lab.
//
// One voice = two chains (the panel's OSC 1 and OSC 2, each with its own filter and contours, blended by MORPH),
// and each chain is a small Moog signal path running at 2× the output rate:
//
//   VCO pair (free-running, band-limited, measured Moog saw shape) → output-stage droop → mixer level (DRIVE)
//     → transistor ladder (Ebers–Moll stages, zero-delay feedback) → passband make-up → AC coupling
//     → VCA (differential pair: tanh on the signal, gain from the loudness contour)
//   chains summed at 2× → half-band decimator → the track bus.
//
// The classic voice (voiceModel 0) is untouched and still renders every project saved before this voice existed.
// Real-time contract: no allocation, no locks, bounded work per sample, denormal flush and NaN recovery per block.
// =====================================================================================

// MARK: - numerics

/// tanh(x)/x from the Lambert continued fraction (7/6); |tanh error| < 2e-7 for |x| < 4.97, clamped beyond.
/// tanh(x) = x · ratio(x). One divide gives both the saturator and the secant slope the ZDF solve needs.
@inline(__always) func anTanhRatio(_ x: Double) -> Double {
    let x2 = x * x
    if x2 > 24.7009 { return 0.99990920 / abs(x) }
    return (135135 + x2 * (17325 + x2 * (378 + x2))) / (135135 + x2 * (62370 + x2 * (3150 + x2 * 28)))
}
@inline(__always) func anTanh(_ x: Double) -> Double { x * anTanhRatio(x) }

/// Two-sample polynomial band-limited step (Välimäki & Huovilainen 2007) — used at 2× the output rate.
@inline(__always) func anBlep(_ t: Double, _ dt: Double) -> Double {
    if t < dt { let x = t / dt; return x + x - x * x - 1 }
    if t > 1 - dt { let x = (t - 1) / dt; return x * x + x + x + 1 }
    return 0
}
/// Its integral (band-limited ramp), for slope discontinuities (triangle corners).
@inline(__always) func anBlamp(_ t: Double, _ dt: Double) -> Double {
    if t < dt { let x = t / dt - 1; return -x * x * x / 3 }
    if t > 1 - dt { let x = (t - 1) / dt + 1; return x * x * x / 3 }
    return 0
}

// MARK: - measured sawtooth signature

/// Low-harmonic signature of a real Moog sawtooth relative to a textbook ramp, measured in synth_lab from
/// Minimoog Voyager oscillator recordings (Pekonen et al., EURASIP JASP 2011 companion data), mean of the 98 Hz
/// and 220 Hz takes: fundamental +2.9…3.2 dB, H2 +1.2…1.4 dB, H3 +0.4…0.7 dB, flat above. Stored as the smooth
/// periodic waveform to add to 2φ−1 (only harmonics 1–3, so it is band-limited by construction).
public let analogSawSignature: [Double] = {
    let n = 2048
    let rs: [Double] = [-0.403, -0.082, -0.021], rc: [Double] = [-0.202, 0.021, 0.028]
    return (0...n).map { i in
        let ph = Double(i % n) / Double(n)
        var v = 0.0
        for k in 0..<3 {
            let a = 2 * Double.pi * Double(k + 1) * ph
            v += rs[k] * sin(a) + rc[k] * cos(a)
        }
        return v * 2 / Double.pi
    }
}()

/// Half-band decimator coefficients (the SR-1's 8-coefficient polyphase IIR: −99 dB stopband, flat to 20 kHz).
let anHalfband: SIMD8<Double> = {
    let c = SR1Halfband.design(8, 0.04)
    return SIMD8<Double>(c[0], c[1], c[2], c[3], c[4], c[5], c[6], c[7])
}()

// MARK: - voice card (per voice slot: component tolerances + slow thermal state)

/// What makes voice slot n a slightly different instrument from slot m, and how its oscillators wander. Lives in
/// the `Voice` object (persistent across notes, like a voice card in a polysynth), advanced by render time.
/// Magnitudes are for a well-maintained, recently calibrated instrument (see the research doc §8).
public struct VoiceCard {
    public init(seed: UInt64 = 0x51ED270B27A1C0DE) {
        rng = seed == 0 ? 0x9E3779B97F4A7C15 : seed
        for i in 0..<4 {
            calCents[i] = (uniform() * 2 - 1) * 0.8          // tuned to ≈ zero beat against a reference
            trackCents[i] = (uniform() * 2 - 1) * 0.35       // residual scale error per octave from C4
        }
        for c in 0..<2 {
            cutTrimOct[c] = (uniform() * 2 - 1) * 0.04       // ±3 % filter calibration
            resTrim[c] = 1 + (uniform() * 2 - 1) * 0.02      // ±2 % regeneration trim
            envTrim[c] = 1 + (uniform() * 2 - 1) * 0.03      // ±3 % contour capacitor tolerance
        }
        thermalCommon = gauss() * 0.8
        for i in 0..<4 { thermalOwn[i] = gauss() * 0.45; jitter[i] = gauss() * 0.12 }
    }
    public var rng: UInt64
    public var calCents = SIMD4<Double>(), trackCents = SIMD4<Double>()
    public var cutTrimOct = SIMD2<Double>(), resTrim = SIMD2<Double>(1, 1), envTrim = SIMD2<Double>(1, 1)
    public var thermalCommon = 0.0                       // board temperature: all four VCOs together
    public var thermalOwn = SIMD4<Double>()              // each VCO's own slow wander
    public var jitter = SIMD4<Double>()                  // short-term instability (expo-converter noise)
    public var lastTime = -1.0                           // render-clock seconds of the last update

    @inline(__always) mutating func uniform() -> Double {
        rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27
        return Double((rng &* 2685821657736338717) >> 11) * (1.0 / 9007199254740992.0)
    }
    @inline(__always) mutating func gauss() -> Double {
        (uniform() + uniform() + uniform() + uniform() - 2) * 1.7320508075688772
    }
    /// Exact Ornstein–Uhlenbeck steps over `dt` seconds (any dt: a block, or the idle gap before a note).
    public mutating func advance(to now: Double) {
        let dt = lastTime < 0 ? 0 : max(0, now - lastTime)
        lastTime = now
        guard dt > 0 else { return }
        func ou(_ x: Double, _ tau: Double, _ sigma: Double) -> Double {
            let a = exp(-dt / tau)
            return x * a + sigma * (1 - a * a).squareRoot() * gauss()
        }
        thermalCommon = ou(thermalCommon, 60, 0.8)
        let aT = exp(-dt / 20), aJ = exp(-dt / 0.15)
        let sT = 0.45 * (1 - aT * aT).squareRoot(), sJ = 0.12 * (1 - aJ * aJ).squareRoot()
        for i in 0..<4 {
            thermalOwn[i] = thermalOwn[i] * aT + sT * gauss()
            jitter[i] = jitter[i] * aJ + sJ * gauss()
        }
    }
    /// Pitch offset of VCO i (0,1 = chain A pair; 2,3 = chain B pair) in cents at `octFromC4` octaves from C4.
    @inline(__always) func cents(_ i: Int, octFromC4: Double) -> Double {
        calCents[i] + trackCents[i] * octFromC4 + thermalCommon + thermalOwn[i] + jitter[i]
    }
}

// MARK: - chain state

/// Everything one analog chain owns (all scalars: copying it into a steal tail allocates nothing).
public struct AnalogChain {
    public init() {}
    // VCO pair
    public var ph1 = 0.0, ph2 = 0.0
    public var inc1 = 0.0, inc2 = 0.0            // phase increments at the internal (2×) rate
    public var pairLevel = 0.0, pairNorm = 1.0   // second VCO's level (DETUNE) and loudness normalisation
    // output-stage droop (biquad, internal rate)
    public var dz1 = 0.0, dz2 = 0.0
    public var db0 = 1.0, db1 = 0.0, db2 = 0.0, da1 = 0.0, da2 = 0.0
    // mixer
    public var mix = 1.0
    // ladder (ZDF, trapezoidal) + slopes for the one-pass secant solve
    public var s0 = 0.0, s1 = 0.0, s2 = 0.0, s3 = 0.0
    public var t0 = 1.0, t1 = 1.0, t2 = 1.0, t3 = 1.0, tu = 1.0
    public var g = 0.0, gStep = 0.0, k = 0.0, kStep = 0.0, makeup = 1.0, makeupStep = 0.0
    public var cutOct = -100.0, resSm = -1.0     // smoothed knob positions (octaves re 20 Hz, 0…1)
    public var ctlCountdown = 0                  // output frames until the next control update
    // AC coupling after the ladder
    public var hpX = 0.0, hpY = 0.0, hpA = 0.9996
    // contours (recursive, per output sample)
    public var env = 0.0, envStage = 0          // 0 attack, 1 decay/sustain, 2 release, 3 done
    public var attT = 1.3, attA = 0.0, decB = 0.0, relC = 0.0, relEps = 0.004
    public var envTime = 1.0                     // card tolerance on contour times
    // decimator (chain A carries the voice's; chain B's is unused)
    public var dec = SIMD16<Double>()
}

/// Constants of the analog voice. Tagged [DOC]/[DSP]/[DESIGN] in the research doc.
public enum AnalogVoice {
    public static let keyTrack = 2.0 / 3.0            // Minimoog KEYBOARD CONTROL "L" (2/3) [DOC switch, DESIGN pick]
    public static let refHz = 130.8127826502993       // cutoff knob is calibrated at C3
    public static let droopHz = 9400.0                // measured Moog VCO output droop (2nd-order corner)
    public static let couplingHz = 5.0                // AC coupling ladder → VCA
    public static let vcaHeadroom = 2.2               // VCA differential pair, in ladder units (2·Vt)
    public static let outGain = 2.06                  // level match to the classic voice's default patch (voice.txt §1)
    public static let attackTarget = 1.3              // attack charges toward 1.3 and turns at 1.0 (RC contour)
    public static let releaseEps = 0.004              // release discharges toward −0.004: reaches 0 in finite time
    public static let releaseTail = 1.15              // voice lifetime after gate off, × RELEASE

    /// Cutoff knob 0…1 → Hz at C3: 20 Hz · 2^(10·c), exponential like the 1 V/oct control [DOC], 20 Hz…20 kHz.
    @inline(__always) public static func cutoffOct(_ c: Double) -> Double { 10 * min(1, max(0, c)) }
    /// The same filter frequency on the other voice's knob (VOICE switch keeps the filter where it was, at C3).
    /// Classic: 180 Hz + 10 kHz·c (no key tracking).
    public static func analogCutoff(fromClassic c: Double) -> Double {
        let hz = min(16000, 180 + min(1, max(0, c)) * 10000)
        return min(1, max(0, log2(hz / 20) / 10))
    }
    public static func classicCutoff(fromAnalog a: Double) -> Double {
        min(1, max(0, (20 * pow(2, 10 * min(1, max(0, a))) - 180) / 10000))
    }
    /// RESO knob 0…1 → ladder feedback k. Regeneration starts at ¾ of the knob (Minimoog calibration: EMPHASIS
    /// between 7 and 8 [DOC, Folkman service manual]); full knob drives the loop 33 % past the oscillation point.
    @inline(__always) public static func feedback(_ r: Double) -> Double { 4.0 * min(1, max(0, r)) / 0.75 }
    /// DRIVE knob 0…1 → mixer level into the ladder (peak of one VCO in 2·Vt units): 0.08 … 4.8, exponential
    /// like an audio-taper volume pot. Around 40–50 % the ladder input is alive but clean (a sine: 2–4 % THD);
    /// the top is the overdriven-filter-input sound (≈ 23 % THD, compressed, dense).
    @inline(__always) public static func mixerLevel(_ d: Double) -> Double { 0.08 * pow(60.0, min(1, max(0, d))) }
    /// Output-level compensation for DRIVE, applied after the VCA (like riding the output volume) and only ABOVE
    /// the default DRIVE (40 %): turning DRIVE up changes character more than loudness (the filter input saturates
    /// toward a fixed level, so the compensation follows m/√(1+(m/1.2)²), not m); turning it down is a plain
    /// mixer level — quieter and cleaner — and never boosts what the mixer does not feed (self-oscillation).
    @inline(__always) public static func driveMakeup(_ d: Double) -> Double {
        func eff(_ m: Double) -> Double { m / (1 + (m / 1.2) * (m / 1.2)).squareRoot() }
        return min(1, eff(mixerLevel(0.4)) / eff(mixerLevel(d)))
    }
    /// DETUNE knob 0…1 → spread between the two VCOs of a chain in cents (0 = one VCO).
    @inline(__always) public static func detuneCents(_ d: Double) -> Double { 25 * d * d }
    /// Self-oscillation pitch calibration: the large-signal ladder oscillates below its small-signal cutoff; a
    /// technician trims the filter so EMPHASIS-10 regeneration is in tune [DOC Folkman: Filter Range/Scale]. Cents
    /// to add to the cutoff for feedback k (fitted in synth_lab `selfosc`).
    @inline(__always) public static func selfOscTrimCents(_ k: Double) -> Double {
        let x = min(1.5, max(0, k - 4))
        return x * (96.78 - 24.79 * x)          // least-squares fit, k 4.05…5.4, 110 Hz…1.76 kHz (selfosc.txt)
    }
}

// MARK: - note on / pitch / control

extension AnalogVoice {
    /// Prepare both chains for a new note. `phases` are four fresh uniform randoms: the oscillators free-run
    /// [DOC: "independent and non-synchronous"], so a note starts wherever they happen to be.
    public static func noteOn(_ a: inout SubState, _ b: inout SubState, card: inout VoiceCard, noteFreq: Double,
                              now: Double, sr: Double, phases: SIMD4<Double>) {
        card.advance(to: now)
        let R = 2 * sr
        for c in 0..<2 {
            var s = c == 0 ? a : b
            s.noteFreq = noteFreq
            var ch = AnalogChain()
            ch.ph1 = phases[2 * c]; ch.ph2 = phases[2 * c + 1]
            // Output-stage droop: 2nd-order Butterworth low-pass (RBJ) at the internal rate.
            let w = 2 * Double.pi * min(droopHz, R * 0.45) / R, alpha = sin(w) / (2 * 0.7071067811865476), cw = cos(w)
            let a0 = 1 + alpha
            ch.db0 = (1 - cw) / 2 / a0; ch.db1 = (1 - cw) / a0; ch.db2 = ch.db0
            ch.da1 = -2 * cw / a0; ch.da2 = (1 - alpha) / a0
            ch.hpA = exp(-2 * Double.pi * couplingHz / R)
            ch.mix = mixerLevel(s.p.drive) * s.p.vcoLevel
            let det = s.p.vcoDetune
            ch.pairLevel = min(1, det / 0.08)
            ch.pairNorm = 1 / (1 + ch.pairLevel * ch.pairLevel).squareRoot()
            // Contours: recursive one-poles per output sample. Times follow the classic voice's knob→seconds
            // semantics: attack reaches the peak at ATTACK, decay is ≈98 % done at DECAY, release ≈ at RELEASE.
            ch.envTime = card.envTrim[c]
            let T = attackTarget
            let tauA = max(1e-4, s.p.attack * ch.envTime) / log(T / (T - 1))
            ch.attT = T; ch.attA = exp(-1 / (tauA * sr))
            ch.decB = exp(-1 / (max(1e-4, s.p.decay * ch.envTime / 4) * sr))
            ch.relC = exp(-1 / (max(1e-4, s.p.release * ch.envTime / 5) * sr))
            ch.relEps = releaseEps
            s.an = ch
            if c == 0 { a = s } else { b = s }
        }
        updatePitch(&a, &b, card: card, sr: sr)
    }

    /// Recompute the four VCO phase increments from the voice card (calibration + tracking + drift). Per block.
    public static func updatePitch(_ a: inout SubState, _ b: inout SubState, card: VoiceCard, sr: Double) {
        let R = 2 * sr
        for c in 0..<2 {
            var s = c == 0 ? a : b
            let f = s.noteFreq * s.p.octMult
            let oct = log2(max(1, f) / refHz)
            // The four VCOs spread evenly over DETUNE: A1 −½, B1 −⅙, A2 +⅙, B2 +½. Chains A and B always sound
            // together on the SUB engine, so no two VCOs share a pitch (coincident VCOs at a random phase can
            // cancel for seconds); each chain still gets a ⅔-DETUNE pair through its own ladder.
            let d = detuneCents(s.p.vcoDetune)
            let c1 = card.cents(2 * c, octFromC4: oct) + d * (c == 0 ? -0.5 : -1.0 / 6)
            let c2 = card.cents(2 * c + 1, octFromC4: oct) + d * (c == 0 ? 1.0 / 6 : 0.5)
            s.an.inc1 = min(0.45, f * pow(2, c1 / 1200) / R)
            s.an.inc2 = min(0.45, f * pow(2, c2 / 1200) / R)
            if c == 0 { a = s } else { b = s }
        }
    }

    /// Filter contour in octaves at note time t (seconds). Negative ENV: a pluck — a quick rise over the chain's
    /// attack time from the closed position to the knob, then an exponential fall of |ENV| octaves (RC decay).
    /// Positive ENV: an RC charge upward. ≈98 % of the travel is done after F.DEC (as in the classic voice).
    @inline(__always) public static func contourOct(_ s: SubState, t: Double) -> Double {
        let amt = s.fenvEff
        if amt == 0 { return 0 }
        let dec = (s.p.fenvDecay < 0 ? s.p.decay : s.p.fenvDecay) * s.an.envTime
        let tau = max(1e-3, dec) / 4
        if amt < 0 {
            let att = max(1e-4, s.p.attack * s.an.envTime)
            if t < att {
                let T = attackTarget, L = log(T / (T - 1))
                let shape = min(1, (1 - exp(-t / att * L)) * T)
                return amt * (1 - shape)
            }
            return amt * (1 - exp(-(t - att) / tau))
        }
        return amt * (1 - exp(-t / tau))
    }

    /// Set the ladder coefficient targets for the next `span` internal samples (per 16 output frames).
    @inline(__always) static func control(_ s: inout SubState, t: Double, sr: Double, card: VoiceCard, chain c: Int, span: Int) {
        let R = 2 * sr
        let first = s.an.resSm < 0
        let cutT = cutoffOct(s.liveCutoff), resT = min(1, max(0, s.liveRes))
        if first { s.an.cutOct = cutT; s.an.resSm = resT } else {
            s.an.cutOct += (cutT - s.an.cutOct) * 0.06       // ≈ 5 ms knob smoothing
            s.an.resSm += (resT - s.an.resSm) * 0.06
        }
        let k = feedback(s.an.resSm) * card.resTrim[c]
        let oct = s.an.cutOct + keyTrack * log2(max(1, s.noteFreq) / refHz) + contourOct(s, t: t)
            + card.cutTrimOct[c] + selfOscTrimCents(k) / 1200
        let fc = min(R * 0.45, max(8, 20 * pow(2, oct)))
        let g = tan(Double.pi * fc / R)
        let mk = (min(1 + k, 5)).squareRoot()      // half the ladder's passband loss 1/(1+k) is given back
        if first {
            s.an.g = g; s.an.k = k; s.an.makeup = mk
            s.an.gStep = 0; s.an.kStep = 0; s.an.makeupStep = 0
        } else {
            let inv = 1 / Double(span)
            s.an.gStep = (g - s.an.g) * inv; s.an.kStep = (k - s.an.k) * inv; s.an.makeupStep = (mk - s.an.makeup) * inv
        }
    }
}

// MARK: - render

extension AnalogVoice {
    public static let controlFrames = 16

    /// Render one analog voice (both chains) and ADD it into `mid` (and `side` × pan). Returns false if the voice
    /// state had to be reset (non-finite); the block's output for this voice is then silence.
    @discardableResult
    public static func render(_ a: inout SubState, _ b: inout SubState, card: VoiceCard,
                              weightA: Double, weightB: Double, elapsed: Double, gated: Bool, releaseAt: Double,
                              level: Double, pan: Float, fadeStart: Float = 1, fadeEnd: Float = 1,
                              sr: Double, frames: Int,
                              mid: UnsafeMutablePointer<Float>, side: UnsafeMutablePointer<Float>?) -> Bool {
        guard frames > 0 else { return true }
        let invSr = 1 / sr
        let outScale = level * outGain * driveMakeup(a.p.drive)
        let H = vcaHeadroom, invH = 1 / H
        let sigN = Double(analogSawSignature.count - 1)
        let fadeStep = frames > 1 ? (fadeEnd - fadeStart) / Float(frames - 1) : 0
        var fade = fadeStart
        let oneShotEndA = a.p.attack + a.p.decay, oneShotEndB = b.p.attack + b.p.decay
        let typeA = a.p.type, typeB = b.p.type, susA = a.p.sustain, susB = b.p.sustain
        var ok = true
        analogSawSignature.withUnsafeBufferPointer { sig in
            for i in 0..<frames {
                if a.an.ctlCountdown <= 0 {
                    let t = elapsed + Double(i) * invSr
                    control(&a, t: t + Double(controlFrames) * invSr, sr: sr, card: card, chain: 0, span: 2 * controlFrames)
                    control(&b, t: t + Double(controlFrames) * invSr, sr: sr, card: card, chain: 1, span: 2 * controlFrames)
                    a.an.ctlCountdown = controlFrames
                }
                a.an.ctlCountdown -= 1
                // contours (per output sample)
                let t = elapsed + Double(i) * invSr
                let rel = gated ? (releaseAt >= 0 && t >= releaseAt) : false
                stepEnv(&a.an, sustain: susA, release: rel || (!gated && t >= oneShotEndA))
                stepEnv(&b.an, sustain: susB, release: rel || (!gated && t >= oneShotEndB))
                let eA = a.an.env * weightA, eB = b.an.env * weightB
                var o0 = 0.0, o1 = 0.0
                for os in 0..<2 {
                    let vA = vco(&a.an, typeA, sig, sigN), vB = vco(&b.an, typeB, sig, sigN)
                    let yA = ladder(&a.an, vA), yB = ladder(&b.an, vB)
                    let sA = coupling(&a.an, yA), sB = coupling(&b.an, yB)
                    let out = eA * H * anTanh(sA * invH) + eB * H * anTanh(sB * invH)
                    if os == 0 { o0 = out } else { o1 = out }
                }
                let y = Float(decimate(&a.an.dec, o0, o1) * outScale) * fade
                mid[i] += y
                if let side { side[i] += y * pan }
                fade += fadeStep
            }
        }
        // hygiene: denormals and non-finite recovery
        for c in 0..<2 {
            var s = c == 0 ? a.an : b.an
            let sum = s.s0 + s.s1 + s.s2 + s.s3 + s.dz1 + s.dz2 + s.hpX + s.hpY + s.dec.sum() + s.g + s.k
            if !sum.isFinite {
                s.s0 = 0; s.s1 = 0; s.s2 = 0; s.s3 = 0; s.t0 = 1; s.t1 = 1; s.t2 = 1; s.t3 = 1; s.tu = 1
                s.dz1 = 0; s.dz2 = 0; s.hpX = 0; s.hpY = 0; s.dec = SIMD16<Double>(); ok = false
            }
            if abs(s.s0) < 1e-20 { s.s0 = 0 }; if abs(s.s1) < 1e-20 { s.s1 = 0 }
            if abs(s.s2) < 1e-20 { s.s2 = 0 }; if abs(s.s3) < 1e-20 { s.s3 = 0 }
            if abs(s.dz1) < 1e-20 { s.dz1 = 0 }; if abs(s.dz2) < 1e-20 { s.dz2 = 0 }
            if abs(s.hpY) < 1e-20 { s.hpY = 0 }
            if c == 0 { a.an = s } else { b.an = s }
        }
        return ok
    }

    @inline(__always) static func stepEnv(_ c: inout AnalogChain, sustain: Double, release: Bool) {
        if release && c.envStage < 2 { c.envStage = 2 }
        switch c.envStage {
        case 0:
            c.env = c.attT - (c.attT - c.env) * c.attA
            if c.env >= 1 { c.env = 1; c.envStage = 1 }
        case 1:
            c.env = sustain + (c.env - sustain) * c.decB
        case 2:
            c.env = -c.relEps + (c.env + c.relEps) * c.relC
            if c.env <= 0 { c.env = 0; c.envStage = 3 }
        default:
            c.env = 0
        }
    }

    /// One internal-rate sample of the chain's VCO pair, through the output-stage droop and the mixer.
    @inline(__always) static func vco(_ ch: inout AnalogChain, _ type: Int, _ sig: UnsafeBufferPointer<Double>, _ sigN: Double) -> Double {
        @inline(__always) func wave(_ t: Double, _ dt: Double) -> Double {
            switch type {
            case 0:                                         // measured Moog saw: textbook ramp + signature
                let pf = t * sigN, ip = Int(pf), fr = pf - Double(ip)
                return 2 * t - 1 - anBlep(t, dt) + sig[ip] + (sig[ip + 1] - sig[ip]) * fr
            case 1:                                         // square (comparator on the saw core)
                var t2 = t + 0.5; if t2 >= 1 { t2 -= 1 }
                return (t < 0.5 ? 1 : -1) + anBlep(t, dt) - anBlep(t2, dt)
            case 2:                                         // triangle (folded saw core)
                var t2 = t + 0.5; if t2 >= 1 { t2 -= 1 }
                return 1 - 4 * abs(t - 0.5) + 4 * dt * (anBlamp(t, dt) - anBlamp(t2, dt))
            default:
                return sin(2 * Double.pi * t)
            }
        }
        var v = wave(ch.ph1, ch.inc1)
        ch.ph1 += ch.inc1; if ch.ph1 >= 1 { ch.ph1 -= 1 }
        if ch.pairLevel > 0 {
            v += ch.pairLevel * wave(ch.ph2, ch.inc2)
            v *= ch.pairNorm
        }
        ch.ph2 += ch.inc2; if ch.ph2 >= 1 { ch.ph2 -= 1 }   // the second VCO free-runs even when muted
        let y = ch.db0 * v + ch.dz1
        ch.dz1 = ch.db1 * v - ch.da1 * y + ch.dz2
        ch.dz2 = ch.db2 * v - ch.da2 * y
        return y * ch.mix
    }

    /// Transistor ladder, trapezoidal ZDF, Ebers–Moll stages dy/dt = ωc(tanh(in) − tanh(y)); the delay-free loop
    /// is solved with each tanh replaced by its secant at the previous sample, then evaluated with the true tanh.
    @inline(__always) static func ladder(_ c: inout AnalogChain, _ x: Double) -> Double {
        c.g += c.gStep; c.k += c.kStep; c.makeup += c.makeupStep
        let g = c.g, k = c.k
        let e0 = 1 + g * c.t0, e1 = 1 + g * c.t1, e2 = 1 + g * c.t2, e3 = 1 + g * c.t3
        let e01 = e0 * e1, e23 = e2 * e3
        let inv = 1 / (e01 * e23)
        let d0 = inv * e1 * e23, d1 = inv * e0 * e23, d2 = inv * e01 * e3, d3 = inv * e01 * e2
        let G0 = g * c.tu * d0, G1 = g * c.t0 * d1, G2 = g * c.t1 * d2, G3 = g * c.t2 * d3
        let St = G3 * (G2 * (G1 * c.s0 * d0 + c.s1 * d1) + c.s2 * d2) + c.s3 * d3
        let u = (x - k * St) / (1 + k * G3 * G2 * G1 * G0)
        c.tu = anTanhRatio(u)
        let y0 = (g * c.tu * u + c.s0) * d0; c.s0 = 2 * y0 - c.s0; c.t0 = anTanhRatio(y0)
        let y1 = (g * c.t0 * y0 + c.s1) * d1; c.s1 = 2 * y1 - c.s1; c.t1 = anTanhRatio(y1)
        let y2 = (g * c.t1 * y1 + c.s2) * d2; c.s2 = 2 * y2 - c.s2; c.t2 = anTanhRatio(y2)
        let y3 = (g * c.t2 * y2 + c.s3) * d3; c.s3 = 2 * y3 - c.s3; c.t3 = anTanhRatio(y3)
        return y3 * c.makeup
    }

    /// AC coupling between the filter and the VCA (first-order high-pass): no DC reaches the VCA, so contours
    /// cannot thump.
    @inline(__always) static func coupling(_ c: inout AnalogChain, _ x: Double) -> Double {
        let y = c.hpA * (c.hpY + x - c.hpX)
        c.hpX = x; c.hpY = y
        return y
    }

    /// Half-band 2× → 1× (polyphase allpass pair). `a` is the older sample.
    @inline(__always) static func decimate(_ h: inout SIMD16<Double>, _ a: Double, _ b: Double) -> Double {
        let k = anHalfband
        var s0 = b, s1 = a
        var i = 0
        while i < 8 {
            let x0 = h[i], x1 = h[i + 1]
            h[i] = s0; h[i + 1] = s1
            s0 = (s0 - h[8 + i]) * k[i] + x0
            s1 = (s1 - h[8 + i + 1]) * k[i + 1] + x1
            h[8 + i] = s0; h[8 + i + 1] = s1
            i += 2
        }
        return 0.5 * (s0 + s1)
    }
}

// MARK: - lab hooks (synth_lab; not used by the instrument)

extension AnalogVoice {
    /// The chain-A VCO pair (+ optional output-stage droop) alone, decimated to `sr`: oscillator measurements.
    public static func labOscillator(_ p: SubOscParams, freq: Double, sr: Double, frames: Int, droop: Bool,
                                     card: VoiceCard = VoiceCard(seed: 1), phase: Double = 0.1) -> [Float] {
        var a = SubState(), b = SubState()
        var q = p; q.voiceModel = 1; q.drive = 0.5
        a.p = q; b.p = q
        var cd = card
        noteOn(&a, &b, card: &cd, noteFreq: freq, now: 0, sr: sr, phases: SIMD4(phase, phase + 0.37, 0, 0))
        if !droop { a.an.db0 = 1; a.an.db1 = 0; a.an.db2 = 0; a.an.da1 = 0; a.an.da2 = 0 }
        let mixInv = 1 / a.an.mix
        var out = [Float](repeating: 0, count: frames)
        analogSawSignature.withUnsafeBufferPointer { sig in
            let n = Double(analogSawSignature.count - 1)
            for i in 0..<frames {
                let v0 = vco(&a.an, q.type, sig, n) * mixInv, v1 = vco(&a.an, q.type, sig, n) * mixInv
                out[i] = Float(decimate(&a.an.dec, v0, v1))
            }
        }
        return out
    }
    /// One ladder, driven with `input` at the internal (2×) rate, fixed cutoff/feedback: filter measurements on
    /// the exact production code.
    public static func labLadder(_ input: [Double], fc: Double, k: Double, rate: Double) -> [Double] {
        var c = AnalogChain()
        c.g = tan(Double.pi * min(fc, rate * 0.45) / rate); c.k = k; c.makeup = 1
        return input.map { ladder(&c, $0) }
    }
}
