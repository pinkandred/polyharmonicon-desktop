import Foundation

// ============================================================
//  PITCH SHIFT DELAY — discrete echoes that become a harmonic sequence. linux/DELAY_DSP_RESEARCH.md §7.
//
//  Not SHIMMER: SHIMMER shifts the diffuse tail of a reverb tank; here the repeats stay discrete, rhythmic events and each
//  one is a pitch-shifted copy of the last. Structure: input → delay line (TIME − shifter latency, so the echo still lands at
//  TIME) → stereo phase-vocoder shifter (Laroche–Dolson identity phase locking, per-channel ratio) → wet; feedback re-enters
//  the delay line, so (CHAIN = STACK) echo n is shifted n × the interval.
//    CHAIN FIXED : the shifter is on the OUTPUT only — every echo is the same interval above/below the dry sound.
//    CHAIN STACK : the shifter is IN the loop — echoes climb (or fall) by the interval each pass: a harmonic sequence.
//    CHAIN ALT   : ping-pong, +interval on the left pass, −interval on the right: the echoes alternate between shifted and unshifted.
//  Stacked/alternating passes are band-limited (HP 80 Hz, DAMP low-pass) and leveled in the loop so interval accumulation
//  stays bounded and intelligible.
//  The shifter is a phase vocoder (exact interval, deterministic latency, no aliasing: partials moved past Nyquist are dropped).
//  Rejected: the dual-tap Doppler shifter (interval error and — decisive for an echo — an onset time that wanders by up to a
//  whole window); see the experiments in the research note.
// ============================================================

/// Stereo phase-vocoder pitch shifter with a separate ratio per channel (copy of the SHIMMER engine's, which has one).
final class DLStereoPV {
    let mem = RVMemory()
    let n: Int, half: Int, hop: Int, mask: Int
    let sr: Double
    let win: UnsafeMutablePointer<Float>
    let inL: UnsafeMutablePointer<Float>, inR: UnsafeMutablePointer<Float>
    let outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>
    var iw = 0, ow = 0, count = 0
    // FFT tables / scratch
    let bitrev: UnsafeMutablePointer<Int>
    let twr: UnsafeMutablePointer<Float>, twi: UnsafeMutablePointer<Float>
    let zr: UnsafeMutablePointer<Float>, zi: UnsafeMutablePointer<Float>
    // per channel (0 = L, 1 = R) analysis / synthesis state
    let mag: UnsafeMutablePointer<Float>, ph: UnsafeMutablePointer<Float>, prevPh: UnsafeMutablePointer<Float>
    let psi: UnsafeMutablePointer<Float>, wasPeak: UnsafeMutablePointer<Float>
    let age: UnsafeMutablePointer<Float>, ageNew: UnsafeMutablePointer<Float>       // frames each source peak has existed (young peaks use the interpolated frequency, not the phase difference)
    let ymag: UnsafeMutablePointer<Float>, yph: UnsafeMutablePointer<Float>
    let peaks: UnsafeMutablePointer<Int>
    let omegaHat: UnsafeMutablePointer<Float>
    let yr: UnsafeMutablePointer<Float>, yi: UnsafeMutablePointer<Float>         // synthesised spectra (both channels, scratch)
    let scale: Float

    init(sampleRate: Double, frameSeconds: Double = 0.0427) {
        sr = sampleRate
        var nn = frameSeconds < 0.03 ? 256 : 2048; while Double(nn) < frameSeconds * sampleRate * 0.95 { nn <<= 1 }       // default (0.0427 s) is exactly the first reverb family's frame
        n = nn; half = nn / 2; hop = nn / 4; mask = nn - 1
        win = mem.floats(nn)
        inL = mem.floats(nn); inR = mem.floats(nn); outL = mem.floats(2 * nn); outR = mem.floats(2 * nn)
        bitrev = mem.ints(nn); twr = mem.floats(nn / 2); twi = mem.floats(nn / 2)
        zr = mem.floats(nn); zi = mem.floats(nn)
        mag = mem.floats(2 * (half + 1)); ph = mem.floats(2 * (half + 1)); prevPh = mem.floats(2 * (half + 1))
        psi = mem.floats(2 * (half + 1)); wasPeak = mem.floats(2 * (half + 1)); age = mem.floats(2 * (half + 1)); ageNew = mem.floats(2 * (half + 1))
        ymag = mem.floats(2 * (half + 1)); yph = mem.floats(2 * (half + 1))
        peaks = mem.ints(half + 1); omegaHat = mem.floats(2 * (half + 1))
        yr = mem.floats(nn); yi = mem.floats(nn)
        for i in 0..<nn { win[i] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(nn))) }
        var bits = 0; while (1 << bits) < nn { bits += 1 }
        for i in 0..<nn { var r = 0; for b in 0..<bits where (i >> b) & 1 == 1 { r |= 1 << (bits - 1 - b) }; bitrev[i] = r }
        for i in 0..<(nn / 2) { twr[i] = Float(cos(2 * Double.pi * Double(i) / Double(nn))); twi[i] = Float(-sin(2 * Double.pi * Double(i) / Double(nn))) }
        // Hann² at 75 % overlap sums to 1.5; the unnormalised inverse FFT carries a factor N
        scale = Float(1.0 / (1.5 * Double(nn)))
    }

    func reset() {
        let m = mem
        _ = m
        for i in 0..<n { inL[i] = 0; inR[i] = 0 }
        for i in 0..<(2 * n) { outL[i] = 0; outR[i] = 0 }
        for i in 0..<(2 * (half + 1)) { prevPh[i] = 0; psi[i] = 0; wasPeak[i] = 0; age[i] = 0; ageNew[i] = 0 }
        iw = 0; ow = 0; count = 0
    }

    /// In-place forward complex FFT. (The inverse is conj(FFT(conj z)); the 1/N is folded into `scale`.)
    private func fft(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>) {
        for i in 0..<n { let j = bitrev[i]; if j > i { let a = re[i]; re[i] = re[j]; re[j] = a; let b = im[i]; im[i] = im[j]; im[j] = b } }
        var len = 2
        while len <= n {
            let h = len / 2, step = n / len
            var s = 0
            while s < n {
                var k = 0
                for j in s..<(s + h) {
                    let wr = twr[k], wi = twi[k]
                    let xr = re[j + h], xi = im[j + h]
                    let tr = xr * wr - xi * wi, ti = xr * wi + xi * wr
                    re[j + h] = re[j] - tr; im[j + h] = im[j] - ti
                    re[j] += tr; im[j] += ti
                    k += step
                }
                s += len
            }
            len <<= 1
        }
    }
    private func wrap(_ x: Float) -> Float { x - 6.2831853 * floorf(x / 6.2831853 + 0.5) }

    @inline(__always) func tick(_ xl: Float, _ xr: Float, ratioL: Float, ratioR: Float, _ l: inout Float, _ r: inout Float) {
        inL[iw] = xl; inR[iw] = xr
        iw = (iw + 1) & mask
        count += 1
        if count >= hop { count = 0; frame(ratioL, ratioR) }
        l = rvFlush(outL[ow]); r = rvFlush(outR[ow])
        outL[ow] = 0; outR[ow] = 0
        ow = (ow + 1) & (2 * n - 1)
    }

    private func frame(_ ratioL: Float, _ ratioR: Float) {
        // windowed frame (oldest first) → z = L + iR
        var p = iw
        for i in 0..<n { zr[i] = inL[p] * win[i]; zi[i] = inR[p] * win[i]; p = (p + 1) & mask }
        fft(zr, zi)
        // split the two real signals' spectra: X_L = (Z[k] + conj Z[N−k])/2, X_R = (Z[k] − conj Z[N−k])/(2i)
        let w1 = 6.2831853 * Float(hop) / Float(n)
        for c in 0..<2 {
            let o = c * (half + 1)
            for k in 0...half {
                let k2 = (n - k) & mask
                let ar = zr[k], ai = zi[k], br = zr[k2], bi = -zi[k2]          // Z[k], conj Z[N−k]
                let re: Float, im: Float
                if c == 0 { re = 0.5 * (ar + br); im = 0.5 * (ai + bi) } else { re = 0.5 * (ai - bi); im = -0.5 * (ar - br) }
                mag[o + k] = (re * re + im * im).squareRoot()
                ph[o + k] = atan2f(im, re)
                // phase advance per hop of the sinusoid living in this bin
                let d = wrap(ph[o + k] - prevPh[o + k] - w1 * Float(k))
                omegaHat[o + k] = w1 * Float(k) + d
                prevPh[o + k] = ph[o + k]
            }
        }
        // synthesis spectra
        for i in 0..<n { yr[i] = 0; yi[i] = 0 }
        for c in 0..<2 {
            let ratio = c == 0 ? ratioL : ratioR
            let o = c * (half + 1)
            for k in 0...half { ymag[o + k] = 0; yph[o + k] = 0 }
            // peaks
            var np = 0
            var k = 2
            var top: Float = 0
            for q in 1..<half where mag[o + q] > top { top = mag[o + q] }
            let floorMag = top * 1e-4
            while k < half - 1 {
                let m = mag[o + k]
                if m > floorMag && m >= mag[o + k - 1] && m >= mag[o + k + 1] && m >= mag[o + k - 2] && m >= mag[o + k + 2] { peaks[np] = k; np += 1; k += 2 } else { k += 1 }
            }
            for pi in 0..<np {
                let pk = peaks[pi]
                let lo = pi == 0 ? 1 : (peaks[pi - 1] + pk) / 2 + 1
                let hi = pi == np - 1 ? half - 1 : (pk + peaks[pi + 1]) / 2
                // A peak that has existed for fewer than 2 frames has no trustworthy phase difference (the previous frame held only
                // the onset's edge): use the frequency interpolated from the magnitude peak instead (parabola through the log
                // magnitudes, error ≪ 1 cent for a Hann window). Older peaks use the phase-difference estimate as before.
                var oh = omegaHat[o + pk]
                var ageHere: Float = 0
                for dk in -1...1 { ageHere = max(ageHere, age[o + pk + dk]) }
                ageNew[o + pk] = ageHere + 1
                if ageHere < 2 {
                    let la = logf(max(mag[o + pk - 1], 1e-20)), lb = logf(max(mag[o + pk], 1e-20)), lc = logf(max(mag[o + pk + 1], 1e-20))
                    let den = la - 2 * lb + lc
                    if den < -1e-6 { oh = w1 * (Float(pk) + max(-0.5, min(0.5, 0.5 * (la - lc) / den))) }
                }
                let tb = ratio * oh / w1                                           // shifted frequency in bins
                let pk2 = Int(tb.rounded())
                if pk2 < 1 || pk2 > half - 1 { continue }
                // phase of the shifted peak: continue from last frame if this bin was a peak, else start from the analysis phase
                let adv = ratio * oh
                let base: Float = wasPeak[o + pk2] > 0 ? psi[o + pk2] + adv : ph[o + pk]
                psi[o + pk2] = wrap(base)
                wasPeak[o + pk2] = 2
                let shift = pk2 - pk
                for kk in lo...hi {
                    let k2 = kk + shift
                    if k2 < 1 || k2 > half - 1 { continue }
                    if mag[o + kk] >= ymag[o + k2] {
                        ymag[o + k2] = mag[o + kk]
                        yph[o + k2] = psi[o + pk2] + (ph[o + kk] - ph[o + pk])
                    }
                }
            }
            for k in 0...half { if wasPeak[o + k] > 0 { wasPeak[o + k] -= 1 } }        // a peak bin stays "alive" for one frame after it vanishes
            for k in 0...half { age[o + k] = ageNew[o + k]; ageNew[o + k] = 0 }
        }
        // rebuild Z = Y_L + i·Y_R with Hermitian symmetry for each, inverse FFT
        for k in 1..<half {
            let aL = ymag[k], pL = yph[k], aR = ymag[half + 1 + k], pR = yph[half + 1 + k]
            let lr = aL * cosf(pL), li = aL * sinf(pL), rr = aR * cosf(pR), ri = aR * sinf(pR)
            // Z[k] = L[k] + i R[k];  Z[N−k] = conj L[k] + i conj R[k]
            zr[k] = lr - ri;  zi[k] = li + rr
            zr[n - k] = lr + ri; zi[n - k] = -li + rr
        }
        zr[0] = 0; zi[0] = 0; zr[half] = 0; zi[half] = 0
        for i in 0..<n { zi[i] = -zi[i] }
        fft(zr, zi)
        for i in 0..<n {
            let o = (ow + i) & (2 * n - 1)
            outL[o] += zr[i] * win[i] * scale
            outR[o] -= zi[i] * win[i] * scale                    // conj of the transform: R is minus the imaginary part
        }
    }
}


/// Pitch shifter kinds the lab compares (the instrument ships one).
enum DLShifterKind { case pv(Double), doppler(Double) }

/// Common face of the two shifter families for the engine and the lab.
final class DLShifter {
    let pv: DLStereoPV?
    let dl: RVShifter?, dr: RVShifter?
    let latency: Int
    init(sampleRate: Double, kind: DLShifterKind) {
        switch kind {
        case .pv(let fs):
            let p = DLStereoPV(sampleRate: sampleRate, frameSeconds: fs); pv = p; dl = nil; dr = nil; latency = p.n
        case .doppler(let w):
            pv = nil; dl = RVShifter(sampleRate: sampleRate, windowSeconds: w, phase0: 0); dr = RVShifter(sampleRate: sampleRate, windowSeconds: w, phase0: 0.31)
            latency = Int(w * sampleRate * 0.5)
        }
    }
    func reset() { pv?.reset(); dl?.reset(); dr?.reset() }
    @inline(__always) func tick(_ l: Float, _ r: Float, ratioL: Float, ratioR: Float, _ ol: inout Float, _ or: inout Float) {
        if let p = pv { p.tick(l, r, ratioL: ratioL, ratioR: ratioR, &ol, &or) }
        else { ol = dl!.tick(l, ratio: Double(ratioL)); or = dr!.tick(r, ratio: Double(ratioR)) }
    }
}

/// Lab access to the shifters on their own (interval accuracy, transient behaviour, latency) without the delay around them.
public final class DLShifterProbe {
    private let s: DLShifter
    public let latencySamples: Int
    /// kind: 0 = phase vocoder 2048 @ 48 k (0.0427 s), 1 = phase vocoder 1024 (0.0213 s), 2 = Doppler 40 ms, 3 = Doppler 25 ms, 4 = phase vocoder 4096
    public init(sampleRate: Double, kind: Int) {
        let k: DLShifterKind = kind == 0 ? .pv(0.0427) : (kind == 1 ? .pv(0.0213) : (kind == 2 ? .doppler(0.040) : (kind == 3 ? .doppler(0.025) : .pv(0.0853))))
        s = DLShifter(sampleRate: sampleRate, kind: k); latencySamples = s.latency
    }
    public func process(_ x: Float, ratio: Double) -> Float {
        var l: Float = 0, r: Float = 0
        s.tick(x, x, ratioL: Float(ratio), ratioR: Float(ratio), &l, &r)
        return l
    }
}

final class DLPitchEngine: PHDelayEngine {
    let sr: Double
    let mem = RVMemory()
    var ringL: DLRing, ringR: DLRing
    let sh: DLShifter
    let lat: Int
    var tSm = 0.0
    var primed = false
    var fbS: Float = 0, widthS: Float = 0, dampS: Float = 0.35
    var lpL = DLOnePole(), lpR = DLOnePole(), hpL = DLOnePole(), hpR = DLOnePole()
    var rL: Float = 1, rR: Float = 1
    var fbL: Float = 0, fbR: Float = 0

    init(sampleRate: Double) {
        sr = max(8000, sampleRate)
        ringL = DLRing(mem, capacity: Int(sr * 1.4)); ringR = DLRing(mem, capacity: Int(sr * 1.4))
        sh = DLShifter(sampleRate: sr, kind: DLLab.pitchShifter == 1 ? .doppler(0.040) : .pv(0.0853))
        lat = sh.latency
        super.init()
    }
    override func reset() {
        ringL.clear(); ringR.clear(); sh.reset(); primed = false; fbL = 0; fbR = 0
        lpL.reset(); lpR.reset(); hpL.reset(); hpR.reset()
    }
    override var latencySamples: Int { lat }

    override func process(ctx: DLContext, P: (FXParam) -> Double,
                          inL: UnsafePointer<Float>, inR: UnsafePointer<Float>,
                          wetL: UnsafeMutablePointer<Float>, wetR: UnsafeMutablePointer<Float>, frames: Int) {
        let tTarget = DLMap.timeSeconds(mode: "pitch2", knob: P(.time), synced: ctx.synced, bpm: ctx.bpm)
        if !primed { tSm = tTarget; primed = true }
        let ck: Float = 0.3
        dlSmooth(&fbS, Float(rvClamp(P(.fback), 0, 100) / 100) * 0.88, ck)
        dlSmooth(&widthS, Float(rvClamp(P(.width), 0, 100) / 100), ck)
        let damp = rvClamp(P(.damp), 0, 100) / 100
        let ii = DLMap.pitchDelayIndex(P(.pitch))
        let chain = DLMap.chainIndex(P(.chain))
        var semisL = DLMap.pitchDelaySemis[ii], semisR = DLMap.pitchDelaySemisR[ii]
        let split = ii >= 8
        if chain == 2 && !split { semisR = -semisL }                  // ALT: up on the left pass, back down on the right
        if chain == 0 && !split { semisR = semisL }
        let rLt = Float(pow(2, semisL / 12)), rRt = Float(pow(2, semisR / 12))
        let dampK = DLOnePole.k(12000 * pow(0.12, damp), sr)
        let hpK = DLOnePole.k(80, sr)
        let kT = Float(1 - exp(-1 / (0.03 * sr)))
        let latD = Double(lat)
        let fbG = fbS
        for i in 0..<frames {
            tSm += (tTarget - tSm) * Double(kT)
            rL += (rLt - rL) * 0.002; rR += (rRt - rR) * 0.002                  // a changed interval glides (≈ 10 ms), never jumps
            let dL = max(2.0, tSm * sr - latD)
            let dR = max(2.0, tSm * sr * (1 + 0.10 * Double(widthS)) - latD)
            let tapL = ringL.read(dL), tapR = ringR.read(dR)
            var sl: Float = 0, srr: Float = 0
            sh.tick(tapL, tapR, ratioL: rL, ratioR: rR, &sl, &srr)
            wetL[i] = sl; wetR[i] = srr
            // what re-enters the delay line
            var srcL: Float, srcR: Float
            switch chain {
            case 0: srcL = ringL.read(max(2.0, tSm * sr)); srcR = ringR.read(max(2.0, tSm * sr * (1 + 0.10 * Double(widthS))))   // FIXED: the unshifted echo (at the full TIME) recirculates
            case 2: srcL = srr; srcR = sl                                       // ALT: cross-fed ping-pong of the shifted echoes
            default: srcL = sl; srcR = srr                                      // STACK: shifted echoes recirculate → every pass climbs
            }
            srcL = lpL.lp(srcL, dampK); srcR = lpR.lp(srcR, dampK)
            srcL -= hpL.lp(srcL, hpK); srcR -= hpR.lp(srcR, hpK)
            fbL = rvFlush(dlTapeCurve(srcL * fbG)); fbR = rvFlush(dlTapeCurve(srcR * fbG))
            if chain == 2 {                                                      // input only on the left so the first echo starts the ping-pong
                ringL.push((inL[i] + inR[i]) * 0.5 + fbL); ringR.push(fbR)
            } else {
                ringL.push(inL[i] + fbL); ringR.push(inR[i] + fbR)
            }
        }
    }
}
