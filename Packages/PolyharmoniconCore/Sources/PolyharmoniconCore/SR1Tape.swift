import Foundation

// ============================================================
//  SR-1 tape path — a musical abstraction of recording the stereo output through a pristine, professionally
//  aligned late-1960s/1970s 2-inch studio machine (Ampex MM-1000/1200, Studer A80, 3M M79, MCI JH-16 family)
//  on a 456-class tape. Historical physical references: linux/TAPE_DSP_RESEARCH.md.
//  The current knee is an engineering tuning supported by the controlled ablations in linux/tape_lab/empirical;
//  it is not a claim of fitting one tape stock or a dynamic hysteresis/bias simulation.
//
//  Record gain → AC coupling/NAB LF record EQ → 16× record electronics, HF emphasis, smooth magnetic knee,
//  inverse emphasis/HF loss → 2× playback H2 and transport → base-rate coating noise/hiss, LF replay EQ,
//  head contour, transformer term and output coupling → inverse record gain. The existing 15/30 IPS head,
//  emphasis, noise and transport profiles are preserved. DRIVE raises record level; inverse trim compensates
//  small-signal gain, but compression can still reduce program loudness. On/off and speed changes crossfade.
//
//  Real-time: everything is allocated in init; process() only does arithmetic on preallocated memory. Coefficients
//  are pure math (recomputed on the render thread only if the sample rate changes — no allocation). Input is
//  sanitized (NaN/Inf → 0, clamped); state is checked every block and reset if it ever became non-finite;
//  recursive state is flushed below 1e-25 so silence never produces denormals.
// ============================================================

public enum SR1TapeSpeed: Int, Sendable, CaseIterable {
    case ips15 = 15
    case ips30 = 30
}

/// Speed profiles: physical motivation in TAPE_DSP_RESEARCH.md; knee tuning in tape_lab/empirical.
struct SR1TapeProfile {
    // Smooth odd magnetic knee, unit slope at zero, asymptotic magnitude s; p controls progression.
    // Broader onset and greater headroom than the original tape-data fit; x = 1 is the reference sine peak.
    var satS: Double
    var satP: Double
    // HF emphasis around the medium: zero at empZeroHz, pole at empPoleHz. Fit to SOL10 / SOL16 vs the 1 kHz
    // saturation level (HF saturates 6.5 / 9.4 dB earlier at 15 ips, 4.8 / 7.4 dB at 30 ips).
    var empZeroHz: Double
    var empPoleHz: Double
    // NAB (3180 µs) LF record boost + matching playback cut. 15 ips only (30 ips is AES/IEC2: no LF time constant).
    var nabLF: Bool
    // Playback head: LF contour (2nd-order high-pass), head bump and the dip above it. Scales one octave per speed.
    var hpHz: Double, hpQ: Double
    var bumpHz: Double, bumpDB: Double, bumpQ: Double
    var dipHz: Double, dipDB: Double, dipQ: Double
    // Residual HF loss after alignment (gap + spacing loss the record EQ does not fully compensate).
    var hfHz: Double, hfQ: Double
    // Tape hiss, A-weighted, relative to the reference-level sine (bias-noise data scaled to 2-inch track width).
    var hissDBA: Double
    var hissTiltHz: Double       // tilt zero of the hiss spectrum (the tape's noise spectrum moves up with speed)
    // Transport: rotational components (Hz) and peak fractional speed deviation for each.
    var reelAHz: Double, reelBHz: Double, reelDev: Double
    var capstanHz: Double, capstanDev: Double
    var rollerHz: Double, rollerDev: Double
    var driftDev: Double, driftHz: Double          // stochastic slow speed wander (rms), low-pass corner
    var flutterDev: Double, flutterLoHz: Double, flutterHiHz: Double   // stochastic flutter band (rms)
    var weaveSeconds: Double                       // inter-channel azimuth weave (rms time difference)
    // Modulation noise: the signal's gain fluctuates with the coating (rms), band-limited.
    var modNoiseRms: Double, modNoiseLoHz: Double, modNoiseHiHz: Double

    static func profile(_ s: SR1TapeSpeed) -> SR1TapeProfile {
        switch s {
        case .ips15:
            return SR1TapeProfile(
                satS: 14.3, satP: 1.4,
                empZeroHz: 5020, empPoleHz: 30000,
                nabLF: true,
                hpHz: 22, hpQ: 0.62,
                bumpHz: 48, bumpDB: 2.0, bumpQ: 1.1,
                dipHz: 104, dipDB: -0.6, dipQ: 1.4,
                hfHz: 27500, hfQ: 0.65,
                hissDBA: -59, hissTiltHz: 3000,
                reelAHz: 0.55, reelBHz: 0.78, reelDev: 0.000045,
                capstanHz: 4.85, capstanDev: 0.00008,
                rollerHz: 3.2, rollerDev: 0.00005,
                driftDev: 0.00006, driftHz: 0.9,
                flutterDev: 0.00004, flutterLoHz: 3, flutterHiHz: 30,
                weaveSeconds: 1.0e-6,
                modNoiseRms: 0.00025, modNoiseLoHz: 150, modNoiseHiHz: 3000)
        case .ips30:
            return SR1TapeProfile(
                satS: 13.1, satP: 1.6,
                empZeroHz: 6510, empPoleHz: 30000,
                nabLF: false,
                hpHz: 33, hpQ: 0.65,
                bumpHz: 95, bumpDB: 1.6, bumpQ: 1.1,
                dipHz: 205, dipDB: -0.7, dipQ: 1.4,
                hfHz: 40000, hfQ: 0.65,
                hissDBA: -62, hissTiltHz: 6000,
                reelAHz: 1.1, reelBHz: 1.56, reelDev: 0.00003,
                capstanHz: 9.7, capstanDev: 0.00008,
                rollerHz: 6.4, rollerDev: 0.00005,
                driftDev: 0.00004, driftHz: 1.8,
                flutterDev: 0.000035, flutterLoHz: 6, flutterHiHz: 60,
                weaveSeconds: 0.5e-6,
                modNoiseRms: 0.00025, modNoiseLoHz: 300, modNoiseHiHz: 6000)
        }
    }
}

// MARK: - small DSP parts (value types, mutated in place)

/// Transposed direct-form II biquad in Double (LF filters at 20–50 Hz need the precision).
struct SR1Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var z1 = 0.0, z2 = 0.0

    @inline(__always) mutating func run(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
    mutating func reset() { z1 = 0; z2 = 0 }
    mutating func flush() { if abs(z1) < 1e-25 { z1 = 0 }; if abs(z2) < 1e-25 { z2 = 0 } }
    var finite: Bool { z1.isFinite && z2.isFinite }

    /// Frequency response magnitude² at f (Hz) — used for the hiss calibration.
    func mag2(_ f: Double, _ fs: Double) -> Double {
        let w = 2 * Double.pi * f / fs
        let c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2)
        let dr = 1 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2)
        return (nr * nr + ni * ni) / max(dr * dr + di * di, 1e-300)
    }

    // RBJ cookbook designs
    static func lowpass(_ f: Double, _ q: Double, _ fs: Double) -> SR1Biquad {
        let w = 2 * Double.pi * min(f, fs * 0.49) / fs, al = sin(w) / (2 * q), c = cos(w), a0 = 1 + al
        return SR1Biquad(b0: (1 - c) / 2 / a0, b1: (1 - c) / a0, b2: (1 - c) / 2 / a0, a1: -2 * c / a0, a2: (1 - al) / a0)
    }
    static func highpass(_ f: Double, _ q: Double, _ fs: Double) -> SR1Biquad {
        let w = 2 * Double.pi * f / fs, al = sin(w) / (2 * q), c = cos(w), a0 = 1 + al
        return SR1Biquad(b0: (1 + c) / 2 / a0, b1: -(1 + c) / a0, b2: (1 + c) / 2 / a0, a1: -2 * c / a0, a2: (1 - al) / a0)
    }
    static func peak(_ f: Double, _ db: Double, _ q: Double, _ fs: Double) -> SR1Biquad {
        let A = pow(10, db / 40), w = 2 * Double.pi * f / fs, al = sin(w) / (2 * q), c = cos(w), a0 = 1 + al / A
        return SR1Biquad(b0: (1 + al * A) / a0, b1: -2 * c / a0, b2: (1 - al * A) / a0, a1: -2 * c / a0, a2: (1 - al / A) / a0)
    }
    /// First-order section (s + wz)/(s + wp) normalized to unity at high frequency, bilinear with pre-warping.
    /// wz > wp: low-frequency boost; wz < wp: high-frequency boost (then scaled to unity at DC by `unityDC`).
    static func firstOrder(zeroHz: Double, poleHz: Double, unityDC: Bool, _ fs: Double) -> SR1Biquad {
        let k = 2 * fs
        let wz = k * tan(Double.pi * min(zeroHz, fs * 0.49) / fs), wp = k * tan(Double.pi * min(poleHz, fs * 0.49) / fs)
        // H(s) = g (s + wz)/(s + wp); bilinear s = k (1 - z^-1)/(1 + z^-1)
        let g = unityDC ? wp / wz : 1.0
        let a0 = k + wp
        return SR1Biquad(b0: g * (k + wz) / a0, b1: g * (wz - k) / a0, b2: 0, a1: (wp - k) / a0, a2: 0)
    }
}

/// One-pole low-pass in Double.
struct SR1OnePole {
    var a = 0.0, z = 0.0
    init() {}
    init(_ f: Double, _ fs: Double) { a = 1 - exp(-2 * Double.pi * f / fs) }
    @inline(__always) mutating func run(_ x: Double) -> Double { z += a * (x - z); return z }
    mutating func flush() { if abs(z) < 1e-25 { z = 0 } }
}

/// Deterministic xorshift64* noise; `gauss()` is an Irwin–Hall(4) approximation, unit variance.
struct SR1Noise {
    var s: UInt64
    init(seed: UInt64) { s = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    @inline(__always) mutating func uniform() -> Double {
        s ^= s >> 12; s ^= s << 25; s ^= s >> 27
        return Double((s &* 2685821657736338717) >> 11) * (1.0 / 9007199254740992.0)
    }
    @inline(__always) mutating func gauss() -> Double {
        (uniform() + uniform() + uniform() + uniform() - 2) * 1.7320508075688772
    }
}

/// Polyphase IIR half-band design (Laurent de Soras' HIIR method). linux/tape_lab/halfband_design.py prints the
/// same coefficients and checks the response. Stage A (1×↔2×): 8 coefficients, transition 0.04 → −99 dB stopband,
/// 20 kHz passband at 48 kHz. Stage B (2×↔4×): 6 coefficients, transition 0.125 → −115 dB.
enum SR1Halfband {
    static let countA = 8, countB = 6
    static let coefsA: [Double] = design(countA, 0.04)
    static let coefsB: [Double] = design(countB, 0.125)

    static func design(_ n: Int, _ tbw: Double) -> [Double] {
        var k = tan((1 - tbw * 2) * Double.pi / 4); k *= k
        let kk = pow(1 - k * k, 0.25)
        let e = 0.5 * (1 - kk) / (1 + kk), e4 = e * e * e * e
        let q = e * (1 + e4 * (2 + e4 * (15 + 150 * e4)))
        let order = Double(n * 2 + 1)
        return (0..<n).map { idx in
            let c = Double(idx + 1)
            var num = 0.0, den = 0.0
            var i = 0, j = 1.0
            while true {
                let v = pow(q, Double(i * (i + 1))) * sin(Double(i * 2 + 1) * c * Double.pi / order) * j
                num += v; j = -j; i += 1; if abs(v) <= 1e-100 { break }
            }
            i = 1; j = -1
            while true {
                let v = pow(q, Double(i * i)) * cos(Double(i * 2) * c * Double.pi / order) * j
                den += v; j = -j; i += 1; if abs(v) <= 1e-100 { break }
            }
            num *= pow(q, 0.25); den += 0.5
            let ww = num / den, w2 = ww * ww
            let x = sqrt((1 - w2 * k) * (1 - w2 / k)) / (1 + w2)
            return (1 - x) / (1 + x)
        }
    }
}

// MARK: - one tape deck at one speed (stereo)

/// Everything one channel owns. Held through an UnsafeMutablePointer so the render loop pays no array
/// uniqueness or exclusivity checks.
struct SR1Channel {
    var recDC = SR1Biquad(), nabRec = SR1Biquad()
    var emph = SR1Biquad(), deemph = SR1Biquad(), hfLoss = SR1Biquad()       // oversampled domain
    var nabPlay = SR1Biquad(), headHP = SR1Biquad(), bump = SR1Biquad(), dip = SR1Biquad()
    var hissTilt = SR1Biquad(), hissLP = SR1Biquad(), modHP = SR1Biquad(), modLP = SR1Biquad()
    var xfmr = SR1OnePole(), outDC = SR1Biquad()
    var hiss: SR1Noise, mod: SR1Noise

    init(seed: UInt64) { hiss = SR1Noise(seed: seed &* 31 &+ 7); mod = SR1Noise(seed: seed &* 131 &+ 3) }

    mutating func reset() {
        recDC.reset(); nabRec.reset(); emph.reset(); deemph.reset(); hfLoss.reset()
        nabPlay.reset(); headHP.reset(); bump.reset(); dip.reset()
        hissTilt.reset(); hissLP.reset(); modHP.reset(); modLP.reset(); outDC.reset(); xfmr.z = 0
    }
    /// Flush denormal-range state; returns false if any state is non-finite.
    mutating func hygiene() -> Bool {
        recDC.flush(); nabRec.flush(); emph.flush(); deemph.flush(); hfLoss.flush()
        nabPlay.flush(); headHP.flush(); bump.flush(); dip.flush(); outDC.flush(); xfmr.flush()
        return recDC.finite && nabRec.finite && emph.finite && deemph.finite && hfLoss.finite && nabPlay.finite
            && headHP.finite && bump.finite && dip.finite && outDC.finite && xfmr.z.isFinite
    }
}

/// Shared transport (one tape, one capstan → both channels move together).
struct SR1Transport {
    var noise = SR1Noise(seed: 0x7A9E)
    var phReelA = 0.13, phReelB = 0.61, phCap = 0.37, phRoll = 0.84    // cycles
    var wander = SR1OnePole(), drift1 = SR1OnePole(), drift2 = SR1OnePole()
    var flutHP = SR1Biquad(), flutLP = SR1Biquad(), weave1 = SR1OnePole(), weave2 = SR1OnePole()
    var tau = 0.0, tauPrev = 0.0, leak = 0.0
    var wanderNorm = 0.0, driftNorm = 0.0, flutNorm = 0.0, weaveNorm = 0.0
}

final class SR1TapeDeck {
    let speed: SR1TapeSpeed
    let p: SR1TapeProfile
    private(set) var fs: Double = 0

    // Calibration: a −26 dBFS RMS sine is the model reference at DRIVE 0.4. Actual operating level
    // depends on the arrangement and the host master gain; see the empirical live callback captures.
    static let referencePeak = pow(10.0, -26.0 / 20.0) * 2.0.squareRoot()

    // Cover record-amplifier output plus HF emphasis without the old endpoint clipping.
    // Preserve the original 1/128 lookup spacing; the wider range costs memory, not per-sample work.
    static let tableMax = 256.0
    static let tableSize = 32768
    private let table: UnsafeMutablePointer<Float>
    private let tableScale: Double

    // delay line (oversampled domain), per channel
    static let dlLen = 512, dlMask = 511
    private let dl: UnsafeMutablePointer<Float>        // [2 * dlLen]
    private var wpos = 0
    private var baseDelay = 16.0                       // oversampled samples

    private let hbA: UnsafeMutablePointer<Double>      // half-band coefficients, stage A (8) and B (6)
    private let hbB: UnsafeMutablePointer<Double>
    private let hb: UnsafeMutablePointer<Double>       // half-band state, 128 per channel:
                                                       // A up/down [0,32), B [32,56), C [56,80), D [80,104)
    private let ch: UnsafeMutablePointer<SR1Channel>   // [2]
    private let tr: UnsafeMutablePointer<SR1Transport> // [1]
    private var hissGain = 0.0, modScale = 0.0

    // drive smoothing
    private var gain = 1.0, gainCoef = 0.0
    private var primed = false
    /// Measurement switches (linux/tape_lab only; the instrument never changes them).
    var noiseOn = true, transportOn = true

    // electronics constants (research doc §7.6)
    static let recHeadroom = 24.0          // +27.6 dB over reference peak; leaves room for the broader medium knee
    static let recH2 = 0.0005              // record electronics second-harmonic term
    static let playH2 = 0.0004             // playback electronics second-harmonic term
    static let xfmrK = 0.03                // output transformer flux (LF) third-order term

    init(speed: SR1TapeSpeed) {
        self.speed = speed
        p = SR1TapeProfile.profile(speed)
        table = .allocate(capacity: Self.tableSize + 2)
        tableScale = Double(Self.tableSize) / Self.tableMax
        for i in 0...(Self.tableSize + 1) {
            let x = Double(i) / tableScale
            // epsilon = 1 model unit regularizes the fractional-power knee at zero.
            let smoothPower = (pow(x * x + 1, p.satP / 2) - 1) / pow(p.satS, p.satP)
            table[i] = Float(x / pow(1 + smoothPower, 1 / p.satP))
        }
        dl = .allocate(capacity: 2 * Self.dlLen); dl.initialize(repeating: 0, count: 2 * Self.dlLen)
        hbA = .allocate(capacity: SR1Halfband.countA); hbB = .allocate(capacity: SR1Halfband.countB)
        for i in 0..<SR1Halfband.countA { hbA[i] = SR1Halfband.coefsA[i] }
        for i in 0..<SR1Halfband.countB { hbB[i] = SR1Halfband.coefsB[i] }
        hb = .allocate(capacity: 256); hb.initialize(repeating: 0, count: 256)
        ch = .allocate(capacity: 2)
        ch.initialize(to: SR1Channel(seed: 0x51A1 &+ UInt64(speed.rawValue)))
        (ch + 1).initialize(to: SR1Channel(seed: 0x51A2 &+ UInt64(speed.rawValue)))
        tr = .allocate(capacity: 1); tr.initialize(to: SR1Transport())
    }

    deinit {
        table.deallocate(); dl.deallocate(); hbA.deallocate(); hbB.deallocate(); hb.deallocate()
        ch.deinitialize(count: 2); ch.deallocate(); tr.deinitialize(count: 1); tr.deallocate()
    }

    /// Record level for a DRIVE value (0…1): −12 dB … 0 dB (at 0.4, the default) … +16 dB re the reference level.
    static func driveDB(_ d: Double) -> Double {
        let d = d.isFinite ? max(0, min(1, d)) : 0.4
        return d < 0.4 ? -12 + 30 * d : (d - 0.4) / 0.6 * 16
    }
    static func recordGain(_ drive: Double) -> Double { pow(10, driveDB(drive) / 20) / referencePeak }

    /// power response of two cascaded identical one-poles
    private static func onePole2(_ a: Double, _ f: Double, _ fs: Double) -> Double {
        let w = 2 * Double.pi * f / fs, h = a * a / (1 - 2 * (1 - a) * cos(w) + (1 - a) * (1 - a))
        return h * h
    }

    /// Coefficients for a sample rate. Math only — safe on the render thread.
    func prepare(sampleRate: Double) {
        let fs = max(8000, sampleRate), fo = 2 * fs, fm = 16 * fs
        self.fs = fs
        for c in 0..<2 {
            let mm = c == 0 ? 1.0 : 1.015           // alignment is never perfect: R's head bump sits 1.5 % higher…
            let hm = c == 0 ? 1.0 : 0.985           // …and its HF loss corner 1.5 % lower
            ch[c].recDC = .firstOrder(zeroHz: 0.0001, poleHz: 4, unityDC: false, fs)      // AC coupling (high-pass ≈ 4 Hz)
            if p.nabLF {
                // NAB: record boost (s + w1)/(s + w0), tau1 = 3180 µs (50.05 Hz), boost limited at 12 Hz (+12.4 dB)
                ch[c].nabRec = .firstOrder(zeroHz: 50.05, poleHz: 12, unityDC: false, fs)
                ch[c].nabPlay = .firstOrder(zeroHz: 12, poleHz: 50.05, unityDC: false, fs)
            } else { ch[c].nabRec = SR1Biquad(); ch[c].nabPlay = SR1Biquad() }
            ch[c].emph = .firstOrder(zeroHz: p.empZeroHz, poleHz: p.empPoleHz, unityDC: true, fm)
            ch[c].deemph = .firstOrder(zeroHz: p.empPoleHz, poleHz: p.empZeroHz, unityDC: true, fm)
            ch[c].hfLoss = .lowpass(p.hfHz * hm, p.hfQ, fm)
            ch[c].headHP = .highpass(p.hpHz * mm, p.hpQ, fs)
            ch[c].bump = .peak(p.bumpHz * mm, p.bumpDB, p.bumpQ, fs)
            ch[c].dip = .peak(p.dipHz * mm, p.dipDB, p.dipQ, fs)
            ch[c].hissTilt = .firstOrder(zeroHz: p.hissTiltHz, poleHz: p.hissTiltHz * 2, unityDC: true, fs)     // +6 dB treble tilt
            ch[c].hissLP = .lowpass(min(p.hfHz * 0.8, fs * 0.45), 0.6, fs)
            ch[c].modHP = .highpass(p.modNoiseLoHz, 0.6, fs)
            ch[c].modLP = .lowpass(min(p.modNoiseHiHz, fs * 0.45), 0.6, fs)
            ch[c].xfmr = SR1OnePole(10, fs)
            ch[c].outDC = .firstOrder(zeroHz: 0.0001, poleHz: 3, unityDC: false, fs)
        }
        // transport; each noise source is normalized to unit rms so the profile's deviations are what you get
        let t = tr
        t.pointee.wander = SR1OnePole(0.15, fs)
        t.pointee.drift1 = SR1OnePole(p.driftHz, fs); t.pointee.drift2 = SR1OnePole(p.driftHz, fs)
        t.pointee.flutHP = .highpass(p.flutterLoHz, 0.6, fs); t.pointee.flutLP = .lowpass(p.flutterHiHz, 0.6, fs)
        t.pointee.weave1 = SR1OnePole(1.5, fs); t.pointee.weave2 = SR1OnePole(1.5, fs)
        t.pointee.leak = 2 * Double.pi * 0.05 / fs
        let wa = t.pointee.wander.a
        t.pointee.wanderNorm = 1 / (wa / (2 - wa)).squareRoot()
        let da = t.pointee.drift1.a, va = t.pointee.weave1.a
        t.pointee.driftNorm = 1 / Self.rmsOfShaped(fs: fs) { f in Self.onePole2(da, f, fs) }
        t.pointee.weaveNorm = 1 / Self.rmsOfShaped(fs: fs) { f in Self.onePole2(va, f, fs) }
        let fh = t.pointee.flutHP, fl = t.pointee.flutLP
        t.pointee.flutNorm = 1 / Self.rmsOfShaped(fs: fs) { f in fh.mag2(f, fs) * fl.mag2(f, fs) }
        let mh = ch[0].modHP, ml = ch[0].modLP
        modScale = p.modNoiseRms / Self.rmsOfShaped(fs: fs) { f in mh.mag2(f, fs) * ml.mag2(f, fs) }
        baseDelay = 150e-6 * fo
        // hiss: white → tilt → HF loss → NAB playback cut → head HP / bump / dip. Scaled so its A-weighted rms is
        // hissDBA below the reference sine rms (1/√2 in tape units).
        let c0 = ch[0]
        let aw = Self.rmsOfShaped(fs: fs) { f in
            c0.hissTilt.mag2(f, fs) * c0.hissLP.mag2(f, fs) * c0.nabPlay.mag2(f, fs) * c0.headHP.mag2(f, fs)
                * c0.bump.mag2(f, fs) * c0.dip.mag2(f, fs) * Self.aWeight2(f)
        }
        hissGain = pow(10, p.hissDBA / 20) / 2.0.squareRoot() / aw
        gainCoef = 1 - exp(-1 / (0.025 * fs))
        primed = false
    }

    /// rms of unit-variance white noise after a filter with power response h2(f): (2/fs)·∫₀^{fs/2} h2 df,
    /// integrated on a log-spaced grid so sub-hertz filters (drift, weave) are resolved.
    static func rmsOfShaped(fs: Double, _ h2: (Double) -> Double) -> Double {
        let n = 1200, f0 = 0.002, f1 = fs / 2, r = pow(f1 / f0, 1 / Double(n))
        var acc = h2(f0) * f0, fPrev = f0, hPrev = h2(f0)
        for i in 1...n {
            let f = f0 * pow(r, Double(i)), h = h2(f)
            acc += 0.5 * (h + hPrev) * (f - fPrev)
            fPrev = f; hPrev = h
        }
        return (acc * 2 / fs).squareRoot()
    }
    /// IEC 61672 A-weighting, power.
    static func aWeight2(_ f: Double) -> Double {
        let f2 = f * f
        let ra = 12194.0 * 12194.0 * f2 * f2 / ((f2 + 20.6 * 20.6) * ((f2 + 107.7 * 107.7) * (f2 + 737.9 * 737.9)).squareRoot() * (f2 + 12194.0 * 12194.0))
        let a = ra * 1.2589254117941673            // +2.0 dB normalization at 1 kHz
        return a * a
    }

    /// Clear all audio state (no allocation). The next process() starts from silence with the gain at its target.
    func reset() {
        ch[0].reset(); ch[1].reset()
        hb.update(repeating: 0, count: 256)
        dl.update(repeating: 0, count: 2 * Self.dlLen)
        tr.pointee.tau = 0; tr.pointee.tauPrev = 0
        primed = false
    }

    @inline(__always) private func curve(_ x: Double) -> Double {
        let ax = min(abs(x), Self.tableMax - 1e-6)
        let pos = ax * tableScale
        let i = Int(pos), f = Float(pos - Double(i))
        let y = Double(table[i] + (table[i + 1] - table[i]) * f)
        return x < 0 ? -y : y
    }

    /// Half-band 2× up: one input → two outputs (HIIR polyphase structure). `h`: 2·n states (x then y), `k`: n coefs.
    @inline(__always) private func up(_ h: UnsafeMutablePointer<Double>, _ k: UnsafeMutablePointer<Double>, _ n: Int, _ x: Double) -> (Double, Double) {
        var even = x, odd = x
        var i = 0
        while i < n {
            let x0 = h[i], x1 = h[i + 1]
            h[i] = even; h[i + 1] = odd
            even = (even - h[n + i]) * k[i] + x0
            odd = (odd - h[n + i + 1]) * k[i + 1] + x1
            h[n + i] = even; h[n + i + 1] = odd
            i += 2
        }
        return (even, odd)
    }
    /// Half-band 2× down: two inputs (older first) → one output.
    @inline(__always) private func down(_ h: UnsafeMutablePointer<Double>, _ k: UnsafeMutablePointer<Double>, _ n: Int, _ a: Double, _ b: Double) -> Double {
        var s0 = b, s1 = a
        var i = 0
        while i < n {
            let x0 = h[i], x1 = h[i + 1]
            h[i] = s0; h[i + 1] = s1
            s0 = (s0 - h[n + i]) * k[i] + x0
            s1 = (s1 - h[n + i + 1]) * k[i + 1] + x1
            h[n + i] = s0; h[n + i + 1] = s1
            i += 2
        }
        return 0.5 * (s0 + s1)
    }

    /// The record amp and the medium at 16×: existing H2 and amplifier headroom, then HF
    /// emphasis → transfer curve → de-emphasis → residual HF loss.
    @inline(__always) private func medium(_ C: UnsafeMutablePointer<SR1Channel>, _ x: Double) -> Double {
        var v = x + Self.recH2 * x * x
        let q = v / Self.recHeadroom, q2 = q * q
        v /= (1 + q2 * q2).squareRoot().squareRoot()
        return C.pointee.hfLoss.run(C.pointee.deemph.run(curve(C.pointee.emph.run(v))))
    }
    /// One 2× sample through the 16× record/medium section, then playback H2 at 2×.
    @inline(__always) private func quad(_ C: UnsafeMutablePointer<SR1Channel>, _ H: UnsafeMutablePointer<Double>, _ x: Double) -> Double {
        let nb = SR1Halfband.countB
        let (b0, b1) = up(H + 32, hbB, nb, x)
        let y = down(H + 44, hbB, nb, process8x(C, H, b0), process8x(C, H, b1))
        return y + Self.playH2 * y * y          // existing playback electronics at 2×
    }

    @inline(__always) private func process8x(_ C: UnsafeMutablePointer<SR1Channel>, _ H: UnsafeMutablePointer<Double>, _ x: Double) -> Double {
        let n = SR1Halfband.countB
        let (c0, c1) = up(H + 56, hbB, n, x)
        return down(H + 68, hbB, n, process16x(C, H, c0), process16x(C, H, c1))
    }
    @inline(__always) private func process16x(_ C: UnsafeMutablePointer<SR1Channel>, _ H: UnsafeMutablePointer<Double>, _ x: Double) -> Double {
        let n = SR1Halfband.countB
        let (d0, d1) = up(H + 80, hbB, n, x)
        return down(H + 92, hbB, n, medium(C, d0), medium(C, d1))
    }

    /// 4-point Hermite read `d` oversampled samples behind write position `w`.
    @inline(__always) private func readDelay(_ o: Int, _ w: Int, _ d: Double) -> Double {
        let dd = min(max(d, 3), Double(Self.dlLen - 4))
        let pos = Double(w) - dd
        let fl = pos.rounded(.down)
        let ip = Int(fl), t = pos - fl
        let ym1 = Double(dl[o + ((ip - 1) & Self.dlMask)]), y0 = Double(dl[o + (ip & Self.dlMask)])
        let y1 = Double(dl[o + ((ip + 1) & Self.dlMask)]), y2 = Double(dl[o + ((ip + 2) & Self.dlMask)])
        let c1 = 0.5 * (y1 - ym1), c2 = ym1 - 2.5 * y0 + 2 * y1 - 0.5 * y2, c3 = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1)
        return ((c3 * t + c2) * t + c1) * t + y0
    }

    /// Speed deviation → tape delay τ (seconds) for one base-rate sample. Tape running fast (positive deviation)
    /// brings the signal early: less delay. Periodic parts (reels, capstan, pinch roller) wander in amplitude;
    /// stochastic parts are slow drift and a flutter band.
    @inline(__always) private func transportStep(_ t: UnsafeMutablePointer<SR1Transport>) -> Double {
        let twoPi = 2 * Double.pi, inv = 1 / fs
        let w = 1 + 0.3 * max(-1.5, min(1.5, t.pointee.wanderNorm * t.pointee.wander.run(t.pointee.noise.gauss())))
        var v = p.reelDev * 0.5 * (sin(twoPi * t.pointee.phReelA) + sin(twoPi * t.pointee.phReelB)) * w
        v += p.capstanDev * sin(twoPi * t.pointee.phCap) * w
        v += p.rollerDev * sin(twoPi * t.pointee.phRoll) * w
        v += p.driftDev * t.pointee.driftNorm * t.pointee.drift2.run(t.pointee.drift1.run(t.pointee.noise.gauss()))
        v += p.flutterDev * t.pointee.flutNorm * t.pointee.flutLP.run(t.pointee.flutHP.run(t.pointee.noise.gauss()))
        t.pointee.phReelA += p.reelAHz * inv; t.pointee.phReelB += p.reelBHz * inv
        t.pointee.phCap += p.capstanHz * inv; t.pointee.phRoll += p.rollerHz * inv
        if t.pointee.phReelA >= 1 { t.pointee.phReelA -= 1 }
        if t.pointee.phReelB >= 1 { t.pointee.phReelB -= 1 }
        if t.pointee.phCap >= 1 { t.pointee.phCap -= 1 }
        if t.pointee.phRoll >= 1 { t.pointee.phRoll -= 1 }
        var tau = t.pointee.tau * (1 - t.pointee.leak) - v * inv
        tau = max(-120e-6, min(120e-6, tau))
        t.pointee.tau = tau
        return tau
    }

    /// Process a block in place. `drive` is the DRIVE knob (0…1).
    func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, frames n: Int, drive: Double) {
        let gainTarget = Self.recordGain(drive)
        if !primed { gain = gainTarget; primed = true }
        let fo = 2 * fs, t = tr
        var g = gain, w = wpos
        let hissG = noiseOn ? hissGain : 0, modS = noiseOn ? modScale : 0, base = baseDelay
        let tOn = transportOn ? 1.0 : 0.0
        for i in 0..<n {
            g += (gainTarget - g) * gainCoef
            let trim = 1 / g
            // transport (shared by both channels), interpolated across the two oversampled sub-samples
            let t0 = t.pointee.tauPrev, t1 = transportStep(t) * tOn
            t.pointee.tauPrev = t1
            let wv = p.weaveSeconds * t.pointee.weaveNorm * t.pointee.weave2.run(t.pointee.weave1.run(t.pointee.noise.gauss())) * 0.5 * tOn
            for c in 0..<2 {
                let C = ch + c
                var x = Double(c == 0 ? l[i] : r[i])
                if !x.isFinite { x = 0 }
                x = max(-64, min(64, x)) * g
                // record electronics input coupling, then the LF part of the record EQ (NAB at 15 ips: bass is
                // recorded hotter and saturates earlier). The record amp's nonlinearity runs oversampled, in medium().
                x = C.pointee.nabRec.run(C.pointee.recDC.run(x))
                // record/medium runs at 16×; playback H2 and transport remain at 2×
                let H = hb + 128 * c
                let (ua, ub) = up(H, hbA, SR1Halfband.countA, x)
                let o = c * Self.dlLen
                let sk = c == 0 ? wv : -wv
                dl[o + w] = Float(quad(C, H, ua))
                let ya = readDelay(o, w, base + (0.5 * (t0 + t1) + sk) * fo)
                let w1 = (w + 1) & Self.dlMask
                dl[o + w1] = Float(quad(C, H, ub))
                let yb = readDelay(o, w1, base + (t1 + sk) * fo)
                var y = down(H + 16, hbA, SR1Halfband.countA, ya, yb)
                // modulation noise (the coating's gain fluctuation), then hiss (on the tape, so it is played back too)
                y *= 1 + modS * C.pointee.modLP.run(C.pointee.modHP.run(C.pointee.mod.gauss()))
                y += hissG * C.pointee.hissLP.run(C.pointee.hissTilt.run(C.pointee.hiss.gauss()))
                // playback: NAB LF cut, head contour + bump, electronics, output transformer, coupling
                y = C.pointee.dip.run(C.pointee.bump.run(C.pointee.headHP.run(C.pointee.nabPlay.run(y))))
                let phi = C.pointee.xfmr.run(y)
                y -= Self.xfmrK * phi * phi * phi
                y = C.pointee.outDC.run(y) * trim
                if c == 0 { l[i] = Float(y) } else { r[i] = Float(y) }
            }
            w = (w + 2) & Self.dlMask
        }
        gain = g; wpos = w
        // hygiene: flush tiny state, reset if anything went non-finite
        var ok = ch[0].hygiene() && ch[1].hygiene() && t.pointee.tau.isFinite && gain.isFinite
        for i in 0..<256 {
            if !hb[i].isFinite { ok = false } else if abs(hb[i]) < 1e-25 { hb[i] = 0 }
        }
        if !ok {
            reset()
            for i in 0..<n { l[i] = 0; r[i] = 0 }
        }
    }
}

// MARK: - the SR-1 tape path: on/off, speed change and drive, click-free

public final class SR1Tape: @unchecked Sendable {
    private let decks: [SR1TapeDeck]
    private var active = 0                  // index into decks (0 = 15 ips, 1 = 30 ips)
    private var fading = -1                 // deck being faded out, or −1
    private var speedMix = 1.0              // 0 → 1 while cross-fading from `fading` to `active`
    private var mix = 0.0                   // 0 = clean, 1 = tape
    private var fs = 0.0
    private static let chunk = 1024
    private let dryL: UnsafeMutablePointer<Float>, dryR: UnsafeMutablePointer<Float>
    private let oldL: UnsafeMutablePointer<Float>, oldR: UnsafeMutablePointer<Float>
    /// On/off and speed-change fade time.
    public static let fadeSeconds = 0.04

    public init() {
        decks = [SR1TapeDeck(speed: .ips15), SR1TapeDeck(speed: .ips30)]
        dryL = .allocate(capacity: Self.chunk); dryR = .allocate(capacity: Self.chunk)
        oldL = .allocate(capacity: Self.chunk); oldR = .allocate(capacity: Self.chunk)
        for b in [dryL, dryR, oldL, oldR] { b.initialize(repeating: 0, count: Self.chunk) }
    }
    deinit { for b in [dryL, dryR, oldL, oldR] { b.deallocate() } }

    /// Measurement switches for linux/tape_lab (hiss + modulation noise; wow/flutter/weave). Always on in the instrument.
    public func setLabOptions(noise: Bool, transport: Bool) {
        for d in decks { d.noiseOn = noise; d.transportOn = transport }
    }
    /// Whether the tape path is (still) audible — false once TAPE OFF has fully faded out.
    public var engaged: Bool { mix > 0 }

    /// Process in place. With `on` false and the fade finished the audio is not touched at all (a true bypass).
    /// Compute coefficients for a sample rate. Call from a control thread before audio starts (it takes about a
    /// millisecond); process() only falls back to doing it itself if the rate changes under it.
    public func prepare(sampleRate: Double) {
        guard sampleRate != fs, sampleRate > 0 else { return }
        fs = sampleRate
        for d in decks { d.prepare(sampleRate: fs); d.reset() }
    }

    public func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, frames n: Int,
                        sampleRate: Double, on: Bool, drive: Double, speed: SR1TapeSpeed) {
        if sampleRate != fs { prepare(sampleRate: sampleRate) }
        if !on && mix <= 0 { mix = 0; return }                    // clean bypass
        let want = speed == .ips15 ? 0 : 1
        if mix <= 0 {                                             // switching on: start from a clean tape
            active = want; fading = -1; speedMix = 1
            decks[active].reset()
        } else if want != active && fading < 0 {                  // speed change: cross-fade the two machines
            fading = active; active = want; speedMix = 0
            decks[active].reset()
        }
        let step = 1 / (Self.fadeSeconds * fs)
        let target = on ? 1.0 : 0.0
        var done = 0
        while done < n {
            let m = min(Self.chunk, n - done)
            let L = l + done, R = r + done
            dryL.update(from: L, count: m); dryR.update(from: R, count: m)
            if fading >= 0 {
                oldL.update(from: L, count: m); oldR.update(from: R, count: m)
                decks[fading].process(oldL, oldR, frames: m, drive: drive)
            }
            decks[active].process(L, R, frames: m, drive: drive)
            for i in 0..<m {
                var wl = Double(L[i]), wr = Double(R[i])
                if fading >= 0 {
                    speedMix = min(1, speedMix + step)
                    wl = Double(oldL[i]) + (wl - Double(oldL[i])) * speedMix
                    wr = Double(oldR[i]) + (wr - Double(oldR[i])) * speedMix
                }
                mix = mix < target ? min(target, mix + step) : max(target, mix - step)
                let dl = Double(dryL[i]).isFinite ? Double(dryL[i]) : 0, dr = Double(dryR[i]).isFinite ? Double(dryR[i]) : 0
                L[i] = Float(dl + (wl - dl) * mix)
                R[i] = Float(dr + (wr - dr) * mix)
                // Recursive state is Double; also prevent subnormal Float output when a host
                // supplies subnormal input. Leave fully dry bypass bit-exact, including tiny input.
                if mix > 0 {
                    if abs(L[i]) < Float.leastNormalMagnitude { L[i] = 0 }
                    if abs(R[i]) < Float.leastNormalMagnitude { R[i] = 0 }
                }
            }
            if fading >= 0 && speedMix >= 1 { fading = -1 }
            done += m
        }
    }
}
