import Foundation

// =====================================================================================
// WAVE engine — the new wavetable voice (SubOscParams.voiceModel == 2). Research and measurements:
// linux/WAVETABLE_DSP_RESEARCH.md; lab: linux/wave_lab. The classic voice (voiceModel 0, Voices.swift
// renderCustomOscSample + WavetableData) is untouched and still renders every project saved before this voice existed.
//
// What the voice adds over the classic one, in one paragraph: the table position is a *signal*, not a number frozen at
// note-on. It is one smoothed value per chain, built from the panel position (live — knob, touch strip, LFO and MAP moves
// are heard on held notes), a per-note scan contour (SCAN ENV, on the filter-envelope clock), velocity (VEL>SCAN: harder
// notes start further along the table and sweep further) and MOTION (triangle travel, now also up to audio rate), folded
// back into the table at the ends. CHARACTER turns the liquid blend into a stepped one that switches frames only at the
// start of a cycle (no click). The oscillator itself starts every note at phase 0, is exactly in tune (no drift), and
// reads the WaveBank (band-limited, loudness-matched, phase-aligned, smooth mip crossfade).
// Filter, VCA and stereo plumbing are the existing ones (VoicePool.renderVoiceChainStandalone).
// Real-time contract: no allocation, no locks, bounded work per sample, NaN guard per block.
// =====================================================================================

/// Live-modulatable voice parameters (pushed per track while notes sound).
public struct WaveLive {
    public init() {}
    public var scan = 0.0            // 0…1 panel position
    public var unison = 0.0          // 0…1
    public var motion = 0.0          // −1…1 depth
    public var motionHz = 0.35       // travel rate (Hz)
    public var motionRatio = 0.0     // > 0: audio-rate travel at this ratio of the note's pitch instead (harmonic sidebands)
    public var scanEnv = 0.0         // −1…1 contour depth
    public var character = 0.0       // 0…1 liquid → stepped
    public init(_ p: SubOscParams) {
        scan = p.scan; unison = p.unison; motion = p.wtMotion; motionHz = p.wtMotionHz; motionRatio = p.wvMotionRatio
        scanEnv = p.wvScanEnv; character = p.wvCharacter
    }
}

public struct WaveChain {
    public init() {}
    var t = 0.0                      // rendered time since note start (s)
    var ph = 0.0, u1 = 0.31, u2 = 0.67
    var mph = 0.0                    // MOTION phase (cycles)
    var scanSm = 0.0, unisonSm = 0.0, motionSm = 0.0, scanEnvSm = 0.0, charSm = 0.0
    var prevScan = 0.0               // scan at the end of the previous control segment
    var latched = 0.0                // scan latched at the last cycle start (stepped mode)
    var started = false
}

public enum WaveVoice {
    /// The voice's name on the panel (FILT ▸ VOICE on a WAVE track). The classic voice is CLASSIC.
    public static let name = "FLOW"
    public static let controlFrames = 16
    /// Level match to the classic voice's default patch (wave_lab full-voice loudness).
    public static let outGain = 1.3
    /// Smoothing time of the live scan position (s). Lab-tunable; the shipped value is chosen in wave_lab `mod`.
    public static var scanTau = 0.008

    @inline(__always) static func fold(_ x: Double) -> Double {
        // triangle fold into 0…1: motion bounces off the ends of the table instead of sticking to them
        var y = x - 2 * floor(x / 2)
        if y > 1 { y = 2 - y }
        return y
    }
    @inline(__always) static func smooth(_ x: Double) -> Double { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }

    /// Seed the chain at note assign. The centre oscillator starts at phase 0 (a zero crossing for every sine-built
    /// table: identical attack every note); the side voices keep random phases so a unison attack does not comb.
    public static func noteOn(_ s: inout SubState, side1: Double, side2: Double) {
        var c = WaveChain()
        c.u1 = side1; c.u2 = side2
        c.scanSm = s.wvLive.scan; c.unisonSm = s.wvLive.unison; c.motionSm = s.wvLive.motion
        c.scanEnvSm = s.wvLive.scanEnv; c.charSm = s.wvLive.character
        c.prevScan = -1
        s.wv = c
    }

    /// Render `frames` samples of the oscillator into `out` (and the stereo-side difference into `side` when unison is on).
    /// Returns the side-signal flag. `elapsed` is the note time at the start of the block.
    public static func render(_ s: inout SubState, frames: Int, sr: Double, elapsed: Double,
                              out: UnsafeMutablePointer<Float>, side: UnsafeMutablePointer<Float>) -> Bool {
        guard let bank = s.p.wb else { for i in 0..<frames { out[i] = 0; side[i] = 0 }; return false }
        var c = s.wv
        let live = s.wvLive
        let freq = s.freq
        let dt = freq / sr
        let cf = controlFrames
        let kScan = scanTau <= 0 ? 1.0 : 1 - exp(-Double(cf) / (sr * scanTau))   // a 60 Hz push becomes a glide
        let kSlow = 1 - exp(-Double(cf) / (sr * 0.03))
        let dec = s.p.fenvDecay < 0 ? s.p.decay : s.p.fenvDecay
        let vs = s.p.wvVelScan, vel = s.noteVel
        let velShift = vs * (vel - 0.5) * 0.6
        let velDepth = 1 + vs * (vel - 0.5) * 1.0
        var anySide = false
        var i = 0
        while i < frames {
            let n = min(cf, frames - i)
            // ---- control segment ----
            c.scanSm += (live.scan - c.scanSm) * kScan
            c.unisonSm += (live.unison - c.unisonSm) * kSlow
            c.motionSm += (live.motion - c.motionSm) * kSlow
            c.scanEnvSm += (live.scanEnv - c.scanEnvSm) * kSlow
            c.charSm += (live.character - c.charSm) * kSlow
            let tNote = elapsed + Double(i) / sr
            var target = c.scanSm + velShift
            if c.scanEnvSm != 0 { target += c.scanEnvSm * velDepth * exp(-4 * tNote / max(dec, 0.02)) }
            let sEnd = fold(target)
            let sStart = c.prevScan < 0 ? sEnd : c.prevScan
            c.prevScan = sEnd
            // MOTION runs per sample: at audio rate a control-rate triangle would alias (16-sample segments are a 3 kHz clock)
            let mOn = abs(c.motionSm) > 0.001
            let mHzNow = live.motionRatio > 0 ? freq * live.motionRatio : live.motionHz
            let mInc = mHzNow / sr
            // a triangle scan faster than ~6 kHz only makes sidebands that fold back: fade the depth out by 12 kHz
            let mDepth = c.motionSm * min(1, max(0, (12000 - mHzNow) / 6000))
            // pitch-dependent band selection, once per segment
            let ratio: Double
            let uOn = c.unisonSm > 0.01
            var uGain = 0.0, uNorm = 1.0, uOff = 0.0
            var r1 = 1.0, r2 = 1.0
            if uOn {
                let u = c.unisonSm
                let cents = 4.0 + u * 26.0
                ratio = pow(2.0, cents / 1200.0)
                r1 = ratio; r2 = 1 / ratio
                uGain = 0.45 + 0.30 * u
                uNorm = 1.0 / (1.0 + 2.0 * uGain * uGain).squareRoot()
                uOff = 0.08 * u
            }
            let selC = bank.select(freq: freq)
            let sel1 = uOn ? bank.select(freq: freq * r1) : selC
            let sel2 = uOn ? bank.select(freq: freq * r2) : selC
            let stepAmt = smooth((c.charSm - 0.04) / 0.5)
            let sharp = c.charSm < 0.04 ? 1.0 : max(0.02, 1 - 0.98 * pow(c.charSm, 0.6))
            let inv = 1.0 / Double(n)
            // ---- samples ----
            for j in 0..<n {
                let f = Double(j) * inv
                var sc = sStart + (sEnd - sStart) * f
                if mOn {
                    c.mph += mInc; c.mph -= floor(c.mph)
                    sc = fold(sc + mDepth * (1 - abs(1 - 2 * c.mph)))
                }
                let raw = sc
                if c.charSm >= 0.04 {
                    // stepped: the scan position is sampled at the start of each cycle
                    sc = sc + (c.latched - sc) * stepAmt
                }
                let rc = bank.resolve(scan: sc, sharp: sharp)
                var o = Double(bank.sample(phase: c.ph, fa: rc.fa, fb: rc.fb, t: rc.t, gain: rc.g, sel: selC))
                if uOn {
                    let ra = bank.resolve(scan: fold(sc + uOff), sharp: sharp)
                    let rb = bank.resolve(scan: fold(sc - uOff), sharp: sharp)
                    let s1 = Double(bank.sample(phase: c.u1, fa: ra.fa, fb: ra.fb, t: ra.t, gain: ra.g, sel: sel1))
                    let s2 = Double(bank.sample(phase: c.u2, fa: rb.fa, fb: rb.fb, t: rb.t, gain: rb.g, sel: sel2))
                    side[i + j] = Float((s1 - s2) * uGain * uNorm * outGain)
                    o = (o + (s1 + s2) * uGain) * uNorm
                    c.u1 += dt * r1; c.u1 -= floor(c.u1)
                    c.u2 += dt * r2; c.u2 -= floor(c.u2)
                    anySide = true
                } else { side[i + j] = 0 }
                out[i + j] = Float(o * outGain)
                c.ph += dt
                if c.ph >= 1 { c.ph -= 1; if c.charSm >= 0.04 { c.latched = raw } }
            }
            i += n
        }
        c.t += Double(frames) / sr
        if !(c.ph.isFinite && c.u1.isFinite && c.u2.isFinite && c.scanSm.isFinite) { c = WaveChain(); c.prevScan = -1 }
        s.wv = c
        return anySide
    }

    /// Audio-rate MOTION ratios (× the note's pitch), selected by the top band of M RATE.
    public static let trackRatios: [Double] = [0.5, 1, 1.5, 2, 3, 4, 6, 8]
}
