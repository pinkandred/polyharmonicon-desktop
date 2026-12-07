import Foundation

// ============================================================
//  FM voice model 1 — PRISM
//
//  Same four operators, eight algorithms and panel as the M2DX mk2 voice (CLASSIC, M2DXCore.swift, untouched), with
//  the things the audit of CLASSIC found missing, each measured in linux/fm_lab and written up in
//  linux/FM_DSP_RESEARCH.md:
//
//   · punch      no 5 ms fade-in and no 8 ms level glide: a 0.5 ms attack really is 0.5 ms (CLASSIC: 28 ms 10→90 %)
//   · velocity   velocity opens the spectrum (TOUCH), and feeds the STRIKE burst — a soft note and a hard note are
//                different gestures, not the same note at two volumes (CLASSIC: centroid identical at every velocity)
//   · contour    modulator envelopes get a real release (M REL was a dead knob), the upper stack decays faster, and
//                STRIKE adds a fast index burst at the attack — the mallet / tine / pluck hit
//   · bandwidth  Carson-rule spectral bandwidth estimate per voice: indices ease off before sidebands reach the
//                Nyquist fold-back zone; notes that still need more run their operators at 2× with a half-band
//                decimator (the SR-1/ANALOG design). Chosen per note, so the sound never changes mid-note.
//   · feedback   β in radians on a perceptual curve, same delay in *time* at 1× and 2× (1.5 base samples)
//   · control    envelopes/indices are evaluated every 16 samples and ramped (CLASSIC re-evaluates ~35 smoothers
//                and allocates a config struct per sample); ≈ 4–6× cheaper per voice
//   · soft clip  C¹ knee (CLASSIC's jumps 0.9 → 0.66 at |x| = 0.9)
//
//  Operators stay ideal sines (table + lerp, −140 dB THD measured): see the research doc for why no alternate
//  waveforms and no "vintage dirt".
// ============================================================

enum PrismTable {
    static let size = 4096
    /// 4097 + guard entries; allocated once, never freed (process lifetime).
    static let sine: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: size + 2)
        for i in 0...(size + 1) { p[i] = Float(sin(Double(i) / Double(size) * 2 * Double.pi)) }
        return p
    }()
}

/// Sine of a phase in cycles. Non-finite or absurd phases return 0 instead of trapping.
@inline(__always) func psin(_ phase: Double, _ t: UnsafeMutablePointer<Float>) -> Float {
    guard abs(phase) < 1.0e6 else { return 0 }
    var p = phase - Double(Int(phase))
    if p < 0 { p += 1 }
    let x = p * 4096
    let i = Int(x)
    let f = Float(x - Double(i))
    let a = t[i]
    return a + (t[i + 1] - a) * f
}

/// C¹ soft clip: identity below 0.8, smooth saturation to ±1.
@inline(__always) func prismSoftClip(_ x: Float) -> Float {
    let a = abs(x)
    if a <= 0.8 { return x }
    let y = 0.8 + 0.2 * tanh((a - 0.8) * 5)
    return x < 0 ? -y : y
}

/// Feedback curve: FDBK 0…1 → β in radians (single-operator self-feedback). Measured in fm_lab: 0…~1 rad harmonic enrichment,
/// ~1…2.1 rad saw-like, chaos (noise floor −8…−14 dB) from β ≈ 2.1, i.e. from FDBK ≈ 85 %.
@inline(__always) func prismFeedbackBeta(_ f: Double) -> Double { 2.6 * pow(max(0, min(1, f)), 1.15) }

struct PrismVoice {
    var active = false
    var gated = false
    var gateId = 0
    var releaseAt = -1.0
    var elapsed = 0.0
    var level = 1.0
    var hzTarget = 440.0, hzSmooth = 440.0
    var onRamp = 1.0, onInc = 0.0
    var ph0 = 0.0, ph1 = 0.0, ph2 = 0.0, ph3 = 0.0
    var fbh = SIMD8<Float>(repeating: 0)             // feedback history, newest first (8 operator samples)
    var pan: Float = 0, spreadPan: Float = 0
    var iLow: Float = 0, iBand: Float = 0          // TPT SVF state (ic1eq / ic2eq)
    var hauntPhase = 0.0, hauntDrift = 0.0
    var rng: UInt64 = 0xF00D_BEEF_CAFE
    var os = false, osDecided = false
    var dec = SIMD16<Double>(repeating: 0)         // half-band decimator state
    // control-rate values, ramped across each 16-sample block
    var amp = 0.0, iA = 0.0, iB1 = 0.0, iB2 = 0.0, fbAmt = 0.0, gain = 0.0
    var g0 = 1.0, g1 = 1.0, g2 = 1.0, g3 = 1.0     // alias-guard gains on the audible taps
    var taper = 1.0                                // smoothed bandwidth-management scale
    var started = false
}

public final class PrismBank {
    /// Lab only: bandwidth limits and the 2× decision use this rate instead of the real one (so a 192 kHz reference render
    /// makes the same managed-spectrum decisions as the 48 kHz render it is compared with).
    public nonisolated(unsafe) static var labNominalRate: Double? = nil
    /// Lab only: 0 = never oversample, 1 = always 2×, nil = automatic (per note).
    public nonisolated(unsafe) static var labForceOS: Int? = nil
    public nonisolated(unsafe) static var labOSVoices = 0
    static let voiceCount = 16
    static let ctl = 32                            // control block (base-rate samples)
    private let voices: UnsafeMutablePointer<PrismVoice>
    private let tab = PrismTable.sine
    private var targetCfg = FMRuntimeConfig()
    private var smooth = M2DXSmoothCfg()
    private var wobPhase = 0.0, ghostMaster = 0.0
    private var normSmooth = 1.0
    private var panFlip = false
    private var sr = 48000.0
    private let scratchM = UnsafeMutablePointer<Float>.allocate(capacity: 64)
    private let scratchS = UnsafeMutablePointer<Float>.allocate(capacity: 64)

    init() {
        voices = .allocate(capacity: PrismBank.voiceCount)
        voices.initialize(repeating: PrismVoice(), count: PrismBank.voiceCount)
    }
    deinit { voices.deallocate(); scratchM.deallocate(); scratchS.deallocate() }

    var anyActive: Bool { for i in 0..<PrismBank.voiceCount where voices[i].active { return true }; return false }
    func stopAll() { for i in 0..<PrismBank.voiceCount { voices[i].active = false } }

    @inline(__always) private func useOSpre(_ v: PrismVoice) -> Bool { v.os }

    // MARK: envelopes (analytic in elapsed time, like CLASSIC; same shapes for the amplitude)

    @inline(__always) private func decayCurve(_ x: Double) -> Double { (exp(-3.0 * x) - 0.0497871) * (1.0 / 0.9502129) }
    @inline(__always) private func releaseCurve(_ x: Double) -> Double { (exp(-4.2 * x) - 0.0149956) * (1.0 / 0.9850044) }

    @inline(__always) private func ampHeld(_ t: Double) -> Double {
        let c = smooth
        if t < c.attack { return c.attack > 0 ? t / c.attack : 1 }
        if t < c.attack + c.decay { return c.sustain + (1 - c.sustain) * decayCurve((t - c.attack) / max(c.decay, 1e-9)) }
        return c.sustain
    }
    private func ampEnv(_ v: PrismVoice) -> Double {
        let c = smooth
        if v.gated {
            if v.releaseAt < 0 || v.elapsed < v.releaseAt { return ampHeld(v.elapsed) }
            let x = c.release > 0 ? (v.elapsed - v.releaseAt) / c.release : 1
            return x >= 1 ? 0 : ampHeld(v.releaseAt) * releaseCurve(x)
        }
        let t = v.elapsed, total = c.attack + c.decay + c.release
        if t >= total { return 0 }
        if t < c.attack + c.decay { return ampHeld(t) }
        let x = c.release > 0 ? (t - c.attack - c.decay) / c.release : 1
        return c.sustain * releaseCurve(min(1, x))
    }
    /// Operator (index) envelope: rise over atk, fall to `end` over dec, then — new — its own release.
    @inline(__always) private func modEnv(_ v: PrismVoice, _ atk: Double, _ dec: Double, _ end: Double) -> Double {
        let relAt = v.gated ? v.releaseAt : smooth.attack + smooth.decay
        let t = relAt >= 0 ? min(v.elapsed, relAt) : v.elapsed
        var e: Double
        if t < atk { e = atk > 0 ? t / atk : 1 } else { e = end + (1 - end) * exp(-3.2 * (t - atk) / max(dec, 1e-4)) }
        if relAt >= 0 && v.elapsed > relAt {
            let x = (v.elapsed - relAt) / max(smooth.modRelease, 1e-3)
            e *= x >= 1 ? 0 : releaseCurve(x)
        }
        return e
    }

    // MARK: spectral bandwidth (rms-frequency rule): top partial of each operator's output, Hz

    /// Root-mean-square frequency of the output of an operator whose phase is modulated by others:
    /// f_rms² = f² + ½ Σ β_i² f_rms,i²  (exact for one modulator: sqrt(f_c² + β² f_m²/2)). The top of the spectrum is
    /// `margin(depth)` × f_rms, the margin growing with the number of modulation stages above the operator (measured in
    /// fm_lab against leak-free fold-back: a single pair needs ≈ 3, a three-deep cascade ≈ 4.5).
    nonisolated(unsafe) static var bwMargin = 4.5        // margin at depth 3 (and cap); depth 1 = 3.0
    nonisolated(unsafe) static var osThresh = 0.15       // × sample rate: 2× if the note's peak top partial is above this
    nonisolated(unsafe) static var osLimit = 0.8         // × sample rate: top-partial budget of a 2× note
    nonisolated(unsafe) static var limit1x = 0.40        // same for a 1× note
    public static func labTune(margin: Double, osThresh: Double, osLimit: Double, limit1x: Double) {
        bwMargin = margin; self.osThresh = osThresh; self.osLimit = osLimit; self.limit1x = limit1x
    }
    @inline(__always) private static func margin(_ depth: Int) -> Double {
        depth <= 0 ? 1 : (depth == 1 ? 3.0 : (depth == 2 ? 0.5 * (3.0 + bwMargin) : bwMargin))
    }
    /// `b1…b3` = modulation index radians of A, B1, B2 as modulators; `s` = global scale.
    @inline(__always) private func bandwidth(_ algo: FMAlgo, _ f0: Double, _ f1: Double, _ f2: Double, _ f3: Double,
                                             _ b1: Double, _ b2: Double, _ b3: Double, _ fbBeta: Double, _ s: Double) -> Double {
        let fbw = (1 + 12 * fbBeta) / 2.4          // feedback operators: power-law spectrum; edge f·(1+12β)
        let r3 = f3 * (algo.fbOp == 3 ? fbw : 1)
        let d3 = algo.fbOp == 3 && fbBeta > 0.05 ? 1 : 0
        var q2 = f2 * f2 * (algo.fbOp == 2 ? fbw * fbw : 1)
        var d2 = algo.fbOp == 2 && fbBeta > 0.05 ? 1 : 0
        if algo.maskB1 & 8 != 0 && b3 > 0 { q2 += 0.5 * b3 * s * b3 * s * r3 * r3; d2 = max(d2, 1 + d3) }
        let r2 = q2.squareRoot()
        var qA = f1 * f1 * (algo.fbOp == 1 ? fbw * fbw : 1)
        var dA = algo.fbOp == 1 && fbBeta > 0.05 ? 1 : 0
        if algo.maskA & 8 != 0 && b3 > 0 { qA += 0.5 * b3 * s * b3 * s * r3 * r3; dA = max(dA, 1 + d3) }
        if algo.maskA & 4 != 0 && b2 > 0 { qA += 0.5 * b2 * s * b2 * s * q2; dA = max(dA, 1 + d2) }
        let rA = qA.squareRoot()
        var qC = f0 * f0
        var dC = 0
        if algo.maskC & 8 != 0 && b3 > 0 { qC += 0.5 * b3 * s * b3 * s * r3 * r3; dC = max(dC, 1 + d3) }
        if algo.maskC & 4 != 0 && b2 > 0 { qC += 0.5 * b2 * s * b2 * s * q2; dC = max(dC, 1 + d2) }
        if algo.maskC & 2 != 0 && b1 > 0 { qC += 0.5 * b1 * s * b1 * s * qA; dC = max(dC, 1 + dA) }
        let rC = qC.squareRoot()
        var need = 0.0
        let taps = algo.xMask | algo.yMask
        if taps & 1 != 0 { need = max(need, rC * PrismBank.margin(dC)) }
        if taps & 2 != 0 { need = max(need, rA * PrismBank.margin(dA)) }
        if taps & 4 != 0 { need = max(need, r2 * PrismBank.margin(d2)) }
        if taps & 8 != 0 { need = max(need, r3 * PrismBank.margin(d3)) }
        return need
    }

    // MARK: notes

    public func noteOn(freq: Double, level: Double, gateId: Int, spread: Float) {
        var idx = -1
        for i in 0..<PrismBank.voiceCount where !voices[i].active { idx = i; break }
        let stolen = idx < 0
        if stolen { idx = bestVoiceIndex() }
        let hz = max(16, min(16000, freq))
        let lvl = min(1, max(0, level))
        let v = voices + idx
        let oldHz = v.pointee.hzSmooth
        v.pointee.active = true
        v.pointee.gated = gateId != 0
        v.pointee.gateId = gateId
        v.pointee.releaseAt = -1
        v.pointee.elapsed = 0
        v.pointee.level = lvl
        v.pointee.hzTarget = hz
        v.pointee.hzSmooth = stolen ? oldHz : hz
        v.pointee.onRamp = 0
        v.pointee.onInc = 1.0 / max(1.0, (stolen ? 0.003 : 0.0004) * sr)
        if targetCfg.phaseReset || !stolen {
            v.pointee.ph0 = 0; v.pointee.ph1 = 0; v.pointee.ph2 = 0; v.pointee.ph3 = 0
            v.pointee.fbh = SIMD8<Float>(repeating: 0)
        }
        v.pointee.iLow = 0; v.pointee.iBand = 0
        v.pointee.dec = SIMD16<Double>(repeating: 0)
        v.pointee.osDecided = false; v.pointee.os = false; v.pointee.started = false
        v.pointee.taper = 1
        v.pointee.hauntPhase = m2dxRand(&v.pointee.rng) * M2DXConst.twoPi
        v.pointee.hauntDrift = (m2dxRand(&v.pointee.rng) * 2 - 1) * 0.012
        panFlip.toggle()
        let mag = 0.55 + m2dxRand(&v.pointee.rng) * 0.45
        v.pointee.pan = Float(panFlip ? mag : -mag)
        v.pointee.spreadPan = spread.isFinite ? max(-1, min(1, spread)) : 0
    }

    public func noteOff(gateId: Int) {
        guard gateId != 0 else { return }
        let minHold = max(0.012, smooth.attack * M2DXRamp.minHoldFrac)
        for i in 0..<PrismBank.voiceCount {
            let v = voices + i
            guard v.pointee.active, v.pointee.gated, v.pointee.gateId == gateId, v.pointee.releaseAt < 0 else { continue }
            v.pointee.releaseAt = max(v.pointee.elapsed, minHold)
        }
    }

    private func bestVoiceIndex() -> Int {
        var best = 0, bestScore = Double.greatestFiniteMagnitude
        for i in 0..<PrismBank.voiceCount {
            let v = voices[i]
            var score = ampEnv(v)
            if v.releaseAt >= 0 { score *= 0.3 }
            score += max(0, 1.0 - v.elapsed * 2.0) * 0.02
            if score < bestScore { bestScore = score; best = i }
        }
        return best
    }

    // MARK: render

    public func renderTrack(cfg: FMRuntimeConfig, frames: Int, sampleRate: Double, bus: inout [Float], side: inout [Float]) {
        targetCfg = cfg
        guard sampleRate > 0, frames > 0 else { stopAll(); return }
        sr = sampleRate
        guard cfg.active else { smooth.approach(cfg, 1.0); stopAll(); normSmooth = 1; return }
        let ctl = PrismBank.ctl
        let nyq = sr * 0.5
        let blockK = M2DXRamp.coef(M2DXRamp.paramSec, sr / Double(ctl))     // smoothing constant per control block
        let hzK = M2DXRamp.coef(M2DXRamp.pitchSec, sr / Double(ctl))
        let normK = M2DXRamp.coef(0.04, sr / Double(ctl))
        let dtc = Double(ctl) / sr
        let invCtl = 1.0 / Double(ctl)
        let tab = self.tab
        var fi = 0
        while fi < frames {
            let n = min(ctl, frames - fi)
            smooth.approach(cfg, blockK)
            let algo = FMAlgo.table[min(FMAlgo.table.count - 1, max(0, smooth.algo))]
            wobPhase += M2DXConst.twoPi * 0.31 * dtc; if wobPhase > M2DXConst.twoPi { wobPhase -= M2DXConst.twoPi }
            ghostMaster += M2DXConst.twoPi * 0.07 * dtc; if ghostMaster > M2DXConst.twoPi { ghostMaster -= M2DXConst.twoPi }
            let wob = sin(wobPhase)
            let ghostLfo = sin(ghostMaster) * 0.5 + sin(ghostMaster * 2.13) * 0.3
            let dtn = smooth.detune
            let dtA = pow(2.0, dtn * 6.0 / 1200.0), dtB1 = pow(2.0, -dtn * 14.0 / 1200.0), dtB2 = pow(2.0, dtn * 22.0 / 1200.0)
            let widthF = Float(smooth.width) * 0.60
            let offs = smooth.offsetHz
            let growl = smooth.growl
            let touch = smooth.touch, strike = smooth.strike
            let harmBase = smooth.harm
            let cutoffOn = smooth.cutoff < 0.995 || smooth.filterEnv > 0.003
            var sumAmp2 = 0.0
            // per-voice accumulators for this block are written straight into bus/side below

            // block-local output scratch (stack): 16 samples max
            let outM = scratchM, outS = scratchS
            for k in 0..<n { outM[k] = 0; outS[k] = 0 }
            var active = 0

            for vi in 0..<PrismBank.voiceCount {
                let vp = voices + vi
                guard vp.pointee.active else { continue }
                var v = vp.pointee
                if v.gated && v.releaseAt < 0 && v.elapsed > 30 { v.releaseAt = v.elapsed }
                v.hzSmooth = M2DXRamp.approach(v.hzSmooth, v.hzTarget, hzK)

                // ---------- control-rate evaluation (centre of the block) ----------
                let tMid = v.elapsed + dtc * 0.5
                let saveElapsed = v.elapsed; v.elapsed = tMid
                let ampNew = ampEnv(v)
                if ampNew <= 1e-6 && v.onRamp >= 1 {
                    if v.gated && v.releaseAt >= 0 && saveElapsed - v.releaseAt > smooth.release + 0.02 { vp.pointee.active = false; continue }
                    if !v.gated && saveElapsed > smooth.attack + smooth.decay + smooth.release + 0.02 { vp.pointee.active = false; continue }
                }
                var envA = modEnv(v, smooth.aAtk, smooth.aDec, smooth.aEnd)
                var envB = modEnv(v, smooth.bAtk, smooth.bDec, smooth.bEnd)
                v.elapsed = saveElapsed
                let vel = v.level

                // matrix (ENV/WOB/GHOST/VEL → RATIO/DEPTH/FDBK/HARM) and haunt
                let hauntAmt = smooth.haunt
                v.hauntPhase += (0.4 + hauntAmt * 2.2) * dtc
                if v.hauntPhase > M2DXConst.twoPi { v.hauntPhase -= M2DXConst.twoPi }
                let hauntSig = sin(v.hauntPhase + v.hauntDrift * 8) * hauntAmt
                var ratioMulA = 1.0, depthMul = 1.0, fbSel = smooth.feedback, harm = harmBase
                smooth.matrix.withUnsafeBufferPointer { m in
                    let s0 = ampNew, s1 = wob, s2 = ghostLfo + hauntSig, s3 = vel
                    for row in 0..<4 {
                        let src = row == 0 ? s0 : (row == 1 ? s1 : (row == 2 ? s2 : s3))
                        ratioMulA += Double(m[row * 4 + 0]) * src * 1.5
                        depthMul += Double(m[row * 4 + 1]) * src * 2.0
                        fbSel += Double(m[row * 4 + 2]) * src * 0.35
                        harm += Double(m[row * 4 + 3]) * src * 0.9
                    }
                }
                ratioMulA = max(0.1, min(8.0, ratioMulA)); depthMul = max(0, min(6.0, depthMul))
                harm = max(-1, min(1, harm))
                let kMod = max(0.0, harm) * 0.16, kCar = max(0.0, -harm) * 0.13

                // feedback β (rad) → cycles. GROWL pushes past the curve's end and adds grit (below).
                var fbBeta = prismFeedbackBeta(fbSel) + growl * 1.6
                fbBeta = min(6.0, fbBeta)

                let baseHz = v.hzSmooth * (1.0 + hauntSig * hauntAmt * 0.006)
                let rA = max(0.1, smooth.ratioA * ratioMulA + hauntSig * hauntAmt * 0.6)
                let f0 = baseHz * smooth.ratioC
                let f1 = baseHz * rA * dtA
                let f2 = max(0.0, baseHz * smooth.ratioB1 * dtB1 - offs * 0.5)
                let f3 = max(0.0, baseHz * smooth.ratioB2 * dtB2 + offs)

                // KEY TRACK, VELOCITY → brightness, STRIKE burst
                var ktScale = 1.0
                if smooth.keyTrack > 0.003 {
                    ktScale = pow(261.626 / max(30.0, v.hzSmooth), smooth.keyTrack * 0.55)
                    ktScale = max(0.30, min(1.85, ktScale))
                }
                let velScale = max(0.15, 1 + touch * 1.4 * (vel - 0.6))
                let burst = 1 + 1.6 * strike * (0.35 + 0.65 * vel) * exp(-v.elapsed / 0.018)
                envA *= velScale * burst; envB *= velScale * burst

                // operator Nyquist guard is relative to the rate the operators actually run at
                // (decision: 2× for this note if its peak bandwidth would reach the fold-back zone)
                var guardNyq = v.os ? nyq * 2 : nyq
                var gg0 = m2dxAliasGuard(f0, guardNyq), gg1 = m2dxAliasGuard(f1, guardNyq)
                var gg2 = m2dxAliasGuard(f2, guardNyq), gg3 = m2dxAliasGuard(f3, guardNyq)
                let depth = depthMul * ktScale * M2DXConst.maxIndex
                var iAn = min(M2DXConst.indexCap, smooth.levA * envA * depth) * gg1
                var iB1n = min(M2DXConst.indexCap, smooth.levB * envB * depth) * gg2
                var iB2n = min(M2DXConst.indexCap, smooth.levB * envB * depth) * gg3
                var fbCyc = fbBeta / M2DXConst.twoPi

                if !v.osDecided {
                    // peak index this note will reach: envelopes are 1 at the attack peak (+ strike burst, velocity)
                    let pk = depth * velScale * (1 + 1.6 * strike)
                    let bwPk = bandwidth(algo, f0, f1, f2, f3, M2DXConst.twoPi * min(M2DXConst.indexCap, smooth.levA * pk),
                                         M2DXConst.twoPi * min(M2DXConst.indexCap, smooth.levB * pk),
                                         M2DXConst.twoPi * min(M2DXConst.indexCap, smooth.levB * pk), fbBeta, 1)
                    v.os = bwPk > PrismBank.osThresh * (PrismBank.labNominalRate ?? sr)
                    if let f = PrismBank.labForceOS { v.os = f == 1 }
                    v.osDecided = true
                    PrismBank.labOSVoices += v.os ? 1 : 0
                    guardNyq = v.os ? nyq * 2 : nyq
                    gg0 = m2dxAliasGuard(f0, guardNyq); gg1 = m2dxAliasGuard(f1, guardNyq)
                    gg2 = m2dxAliasGuard(f2, guardNyq); gg3 = m2dxAliasGuard(f3, guardNyq)
                    iAn = min(M2DXConst.indexCap, smooth.levA * envA * depth) * gg1
                    iB1n = min(M2DXConst.indexCap, smooth.levB * envB * depth) * gg2
                    iB2n = min(M2DXConst.indexCap, smooth.levB * envB * depth) * gg3
                }
                // bandwidth management: ease every index by one factor so the estimated top partial stays inside the limit
                let limit = (v.os ? PrismBank.osLimit : PrismBank.limit1x) * (PrismBank.labNominalRate ?? sr)
                let twoPi = M2DXConst.twoPi
                var want = 1.0
                let bw1 = bandwidth(algo, f0, f1, f2, f3, twoPi * iAn, twoPi * iB1n, twoPi * iB2n, fbBeta, 1)
                if bw1 > limit {
                    var lo = 0.0, hi = 1.0
                    for _ in 0..<6 {
                        let mid = 0.5 * (lo + hi)
                        if bandwidth(algo, f0, f1, f2, f3, twoPi * iAn, twoPi * iB1n, twoPi * iB2n, fbBeta, mid) > limit { hi = mid } else { lo = mid }
                    }
                    want = lo
                    // feedback alone (no modulators to scale) is eased toward the limit as well
                    let fbOpHz = algo.fbOp == 3 ? f3 : (algo.fbOp == 2 ? f2 : f1)
                    if fbBeta > 0 && fbOpHz * (1 + 12 * fbBeta) > limit {
                        fbCyc *= max(0.05, min(1, (limit / max(fbOpHz, 1) - 1) / (12 * fbBeta)))
                    }
                }
                v.taper += (want - v.taper) * (want < v.taper ? 0.5 : 0.15)
                let tp = v.taper
                iAn *= tp; iB1n *= tp; iB2n *= tp

                // operators whose output is actually used this block (a silent modulator costs nothing)
                let eps = 1e-5
                var needOps = algo.xMask | algo.yMask
                if hauntAmt > 0.04 { needOps |= 3 }
                if needOps & 1 != 0 {
                    if algo.maskC & 2 != 0 && max(iAn, v.iA) > eps { needOps |= 2 }
                    if algo.maskC & 4 != 0 && max(iB1n, v.iB1) > eps { needOps |= 4 }
                    if algo.maskC & 8 != 0 && max(iB2n, v.iB2) > eps { needOps |= 8 }
                }
                if needOps & 2 != 0 {
                    if algo.maskA & 4 != 0 && max(iB1n, v.iB1) > eps { needOps |= 4 }
                    if algo.maskA & 8 != 0 && max(iB2n, v.iB2) > eps { needOps |= 8 }
                }
                if needOps & 4 != 0 && algo.maskB1 & 8 != 0 && max(iB2n, v.iB2) > eps { needOps |= 8 }
                let gainNew = ampNew * v.level * Double(smooth.carrierLevel)
                if !v.started {      // first block: start from the commanded values, not from zero
                    v.iA = iAn; v.iB1 = iB1n; v.iB2 = iB2n; v.fbAmt = fbCyc; v.gain = gainNew
                    v.g0 = gg0; v.g1 = gg1; v.g2 = gg2; v.g3 = gg3
                    v.started = true
                }
                var iA = v.iA, iB1 = v.iB1, iB2 = v.iB2, fbA = v.fbAmt, gn = v.gain
                let dIA = (iAn - iA) * invCtl, dIB1 = (iB1n - iB1) * invCtl, dIB2 = (iB2n - iB2) * invCtl
                let dFB = (fbCyc - fbA) * invCtl, dG = (gainNew - gn) * invCtl
                var t0 = v.g0, t1 = v.g1, t2 = v.g2, t3 = v.g3
                let dt0 = (gg0 - t0) * invCtl, dt1 = (gg1 - t1) * invCtl, dt2 = (gg2 - t2) * invCtl, dt3 = (gg3 - t3) * invCtl

                // per-sample phase increments (cycles per *operator* sample)
                let osMul = v.os ? 0.5 : 1.0
                let inc0 = min(0.5, f0 / sr * osMul), inc1 = min(0.5, f1 / sr * osMul)
                let inc2 = min(0.5, f2 / sr * osMul), inc3 = min(0.5, f3 / sr * osMul)

                // filter coefficients (TPT SVF)
                var fG = 0.0, fK = 0.0, fA1 = 0.0, fA2 = 0.0, fA3 = 0.0
                if cutoffOn {
                    let fcNorm = min(1.0, max(0.0, smooth.cutoff + smooth.filterEnv * ampNew))
                    let fcHz = min(sr * 0.45, 60.0 * pow(16000.0 / 60.0, fcNorm))
                    fG = tan(Double.pi * fcHz / sr); fK = 1.35 - smooth.resonance * 1.10
                    fA1 = 1 / (1 + fG * (fG + fK)); fA2 = fG * fA1; fA3 = fG * fA2
                }
                let mk = algo
                let fbOp = mk.fbOp
                let shapedMod = mk.modSet
                let xMask = mk.xMask, yMask = mk.yMask
                let mixF = Float(smooth.mix), xN = mk.xNorm * (1 - mixF), yN = mk.yNorm * mixF
                let maskC = mk.maskC, maskA = mk.maskA, maskB1 = mk.maskB1
                let ghostOn = hauntAmt > 0.04
                let growlOn = growl > 0.003
                let rampRate = v.onInc
                var ramp = v.onRamp
                var ph0 = v.ph0, ph1 = v.ph1, ph2 = v.ph2, ph3 = v.ph3
                var fbh = v.fbh
                // feedback taps: y[n−m] and y[n−2m] (m = operator-rate / 48 kHz, 1…4): the same 1.5-base-sample delay in
                // *time* at 1×, at 2× and at any host rate
                let fbm = max(1, min(4, Int((sr * (useOSpre(v) ? 2 : 1) / 48000).rounded())))
                var rng = v.rng
                var il = v.iLow, ib = v.iBand
                let useOS = v.os
                var decState = v.dec

                for k in 0..<n {
                    iA += dIA; iB1 += dIB1; iB2 += dIB2; fbA += dFB; gn += dG
                    t0 += dt0; t1 += dt1; t2 += dt2; t3 += dt3
                    var sample: Float = 0
                    var pass = 0
                    var prev = 0.0
                    // one (or two, at 2×) operator evaluations per output sample
                    while pass < (useOS ? 2 : 1) {
                        // feedback: average of two past outputs that are 1.5 base samples back (same time at 1× and 2×)
                        var fbRaw = Double(fbh[fbm - 1] + fbh[2 * fbm - 1]) * 0.5
                        if growlOn { fbRaw = tanh(fbRaw * (1.0 + growl * 1.2)) + (m2dxRand(&rng) * 2 - 1) * growl * growl * 0.20 }
                        let fbPM = fbRaw * fbA
                        @inline(__always) func opOut(_ ph: Double, _ pm: Double, _ shaped: Bool) -> Float {
                            let arg = ph + pm
                            let kk = shaped ? kMod : kCar
                            if kk > 0.003 { return psin(arg + Double(psin(arg * 2, tab)) * kk, tab) }
                            return psin(arg, tab)
                        }
                        let out3 = needOps & 8 != 0 ? opOut(ph3, fbOp == 3 ? fbPM : 0, shapedMod & 8 != 0) : 0
                        var pm = 0.0
                        if maskB1 & 8 != 0 { pm += Double(out3) * iB2 }
                        if fbOp == 2 { pm += fbPM }
                        let out2 = needOps & 4 != 0 ? opOut(ph2, pm, shapedMod & 4 != 0) : 0
                        pm = 0
                        if maskA & 8 != 0 { pm += Double(out3) * iB2 }
                        if maskA & 4 != 0 { pm += Double(out2) * iB1 }
                        if fbOp == 1 { pm += fbPM }
                        let out1 = needOps & 2 != 0 ? opOut(ph1, pm, shapedMod & 2 != 0) : 0
                        pm = 0
                        if maskC & 8 != 0 { pm += Double(out3) * iB2 }
                        if maskC & 4 != 0 { pm += Double(out2) * iB1 }
                        if maskC & 2 != 0 { pm += Double(out1) * iA }
                        let out0 = needOps & 1 != 0 ? opOut(ph0, pm, false) : 0
                        // feedback history (newest first)
                        let fbNew = fbOp == 3 ? out3 : (fbOp == 2 ? out2 : out1)
                        fbh = SIMD8<Float>(fbNew, fbh[0], fbh[1], fbh[2], fbh[3], fbh[4], fbh[5], fbh[6])
                        var x: Float = 0, y: Float = 0
                        if xMask & 1 != 0 { x += out0 * Float(t0) }
                        if xMask & 2 != 0 { x += out1 * Float(t1) }
                        if xMask & 4 != 0 { x += out2 * Float(t2) }
                        if xMask & 8 != 0 { x += out3 * Float(t3) }
                        if yMask & 1 != 0 { y += out0 * Float(t0) }
                        if yMask & 2 != 0 { y += out1 * Float(t1) }
                        if yMask & 4 != 0 { y += out2 * Float(t2) }
                        if yMask & 8 != 0 { y += out3 * Float(t3) }
                        var s = x * xN + y * yN
                        if ghostOn {
                            s += psin(ph0 * 1.002 + Double(out1) * iA * 0.7, tab) * Float(hauntAmt * 0.18)
                        }
                        ph0 += inc0; if ph0 >= 1 { ph0 -= 1 }
                        ph1 += inc1; if ph1 >= 1 { ph1 -= 1 }
                        ph2 += inc2; if ph2 >= 1 { ph2 -= 1 }
                        ph3 += inc3; if ph3 >= 1 { ph3 -= 1 }
                        if useOS {
                            if pass == 0 { prev = Double(s) } else { sample = Float(AnalogVoice.decimate(&decState, prev, Double(s))) }
                        } else { sample = s }
                        pass += 1
                    }
                    if cutoffOn {
                        let v3 = Double(sample) - Double(ib)
                        let v1 = fA1 * Double(il) + fA2 * v3
                        let v2 = Double(ib) + fA2 * Double(il) + fA3 * v3
                        il = Float(2 * v1 - Double(il)); ib = Float(2 * v2 - Double(ib))
                        sample = Float(v2)
                        if !il.isFinite || !ib.isFinite { il = 0; ib = 0; sample = 0 }
                    }
                    ramp = min(1, ramp + rampRate)
                    var o = prismSoftClip(sample * Float(gn) * Float(ramp))
                    if !o.isFinite { o = 0; ph0 = 0; ph1 = 0; ph2 = 0; ph3 = 0; fbh = SIMD8<Float>(repeating: 0) }
                    outM[k] += o
                    let pp = v.pan * widthF + v.spreadPan
                    outS[k] += o * pp
                }
                v.iA = iA; v.iB1 = iB1; v.iB2 = iB2; v.fbAmt = fbA; v.gain = gn
                v.g0 = t0; v.g1 = t1; v.g2 = t2; v.g3 = t3
                v.ph0 = ph0; v.ph1 = ph1; v.ph2 = ph2; v.ph3 = ph3
                v.fbh = fbh
                v.rng = rng; v.iLow = il; v.iBand = ib; v.dec = decState
                v.onRamp = ramp
                v.amp = ampNew
                v.elapsed += dtc * Double(n) / Double(ctl)
                vp.pointee = v
                sumAmp2 += ampNew * ampNew * v.level * v.level
                active += 1
            }
            // loudness normalisation: 1/√(Σ level²·env²) once it exceeds 1 — a single note is never attenuated, a
            // chord of n equal notes is 1/√n, and released tails stop counting as they fade (no pumping at note ends)
            let normTarget = 1.0 / max(1.0, sumAmp2.squareRoot())
            normSmooth += (normTarget - normSmooth) * normK
            if active > 0 {
                let nf = Float(normSmooth) * 0.86        // 1.08 (CLASSIC) − 2 dB: PRISM's punch and brightness read ≈ 2.7 LU louder at equal level
                for k in 0..<n { bus[fi + k] += outM[k] * nf; side[fi + k] += outS[k] * nf }
            }
            fi += n
        }
    }
}
