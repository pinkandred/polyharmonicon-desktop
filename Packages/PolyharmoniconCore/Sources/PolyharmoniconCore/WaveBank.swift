import Foundation

// =====================================================================================
// WAVE engine — table bank for the new wavetable voice (SubOscParams.voiceModel == 2).
// Research, measurements and every decision: linux/WAVETABLE_DSP_RESEARCH.md; lab: linux/wave_lab.
//
// WavetableData (Wavetable.swift) is the classic bank and is untouched: it still renders every project saved before
// this voice existed. WaveBank is built from the same `Wavetable` frames, off the render thread, and holds:
//   • spectrally-built mip levels at a fine pitch grid with a smooth level crossfade (no brightness step at a boundary)
//   • frames that are loudness-matched (equal RMS) so scanning does not breathe, and a per-gap loudness-flattening
//     curve so a morph between two unlike frames keeps its level
//   • frames that are phase-aligned on their fundamental (a pure time shift, so each frame keeps its own waveform),
//     which stops a drawn table's frames from cancelling each other while they are blended
// Everything is immutable after init and read lock-free on the audio thread through raw pointers.
// =====================================================================================

public struct WaveBankOptions {
    public init() {}
    /// Mip levels per octave of pitch. 4 = a level every quarter octave.
    public var levelsPerOctave = 4.0
    /// Fraction of each level interval (at its top end) over which the level fades into the next, darker one.
    public var zone = 0.5
    /// Highest frequency any retained harmonic may reach (Hz). Safe for every sample rate ≥ 44.1 kHz.
    public var limitHz = 20000.0
    /// Rotate every frame (time shift only) so its fundamental has the reference phase of a sine series.
    public var alignPhase = true
    /// Give every frame the same RMS and flatten the loudness along each morph.
    public var flatLoudness = true
    /// RMS every frame is brought to (before the voice's own gain).
    public var targetRMS = 0.30
    /// Sample interpolation inside a frame: 0 = linear, 1 = 4-point cubic (Catmull-Rom). Cubic is used only below `cubicBelowHz`.
    public var cubic = true
    public var cubicBelowHz = 240.0
    /// 0 = RMS loudness matching; > 0 = match K-weighted loudness of a harmonic series at this pitch (Hz) instead,
    /// so a frame that is brighter does not also sound louder.
    public var loudnessRefHz = 330.0
    /// Morph between frames: 0 = linear (blend the waveforms), 1 = equal-power per harmonic (amplitude² interpolated,
    /// phase along the short arc) — built as dense intermediate frames, so the audio path is unchanged.
    public var morph = 0
    /// Intermediate frames per gap for morph != 0.
    public var density = 8
}

/// K-weighting magnitude (BS.1770 shelf + RLB high-pass, 48 kHz form) — a stand-in for "how loud a harmonic is".
func waveKWeight(_ f: Double) -> Double {
    func mag(_ b: (Double, Double, Double), _ a: (Double, Double)) -> Double {
        let w = 2 * Double.pi * f / 48000
        let c1 = cos(w), s1 = -sin(w), c2 = cos(2 * w), s2 = -sin(2 * w)
        let nr = b.0 + b.1 * c1 + b.2 * c2, ni = b.1 * s1 + b.2 * s2
        let dr = 1 + a.0 * c1 + a.1 * c2, di = a.0 * s1 + a.1 * s2
        return (nr * nr + ni * ni).squareRoot() / (dr * dr + di * di).squareRoot()
    }
    return mag((1.53512485958697, -2.69169618940638, 1.19839281085285), (-1.69065929318241, 0.73248077421585))
         * mag((1, -2, 1), (-1.99004745483398, 0.99007225036621))
}

public struct WaveSel {
    public var a: Int32 = 0
    public var b: Int32 = 0
    public var w: Float = 0            // weight of level b
    public var cubic = false
}

public final class WaveBank {
    public static let frameLen = 2048
    static let pad = 3                 // [x(N-1)] x(0…N-1) [x(0) x(1)]
    public static let compSteps = 32

    public private(set) var frameCount: Int = 1
    public let levelCount: Int
    public let options: WaveBankOptions
    let stride: Int
    let store: UnsafeMutablePointer<Float>
    let storeCount: Int
    let levelBase: UnsafeMutablePointer<Int32>      // per level: float offset of frame 0 in `store`
    let anchors: UnsafeMutablePointer<Double>       // a_i: highest pitch the level is alias-safe for
    let comp: UnsafeMutablePointer<Float>           // (frameCount-1) × (compSteps+1) gain multipliers
    let logStep: Double
    let a0: Double
    /// Highest harmonic present in any frame of the source table (before band-limiting).
    public let sourceHarmonics: Int
    /// RMS of each frame of the source table as stored (for lab reporting).
    public let frameRMS: [Double]

    deinit {
        store.deallocate(); levelBase.deallocate(); anchors.deallocate(); comp.deallocate()
    }

    public init(_ wt: Wavetable, options: WaveBankOptions = WaveBankOptions()) {
        let N = WaveBank.frameLen
        let half = N / 2
        self.options = options
        var fc = max(1, wt.frames.count)
        stride = N + WaveBank.pad

        // ---- frame spectra (harmonics 1…half-1; DC and Nyquist dropped) ----
        var specRe = [[Double]](), specIm = [[Double]]()
        var srcHarm = 1
        for fi in 0..<fc {
            var x = [Double](repeating: 0, count: N)
            if fi < wt.frames.count {
                let f = wt.frames[fi]
                for i in 0..<min(N, f.count) { x[i] = Double(f[i]) }
                if f.count != N && f.count > 1 {           // resample foreign-length frames (never produced in-app)
                    let n = f.count
                    for i in 0..<N {
                        let p = Double(i) * Double(n) / Double(N)
                        let i0 = Int(p) % n
                        let fr = p - floor(p)
                        let a = Double(f[i0]), b = Double(f[(i0 + 1) % n])
                        x[i] = a * (1 - fr) + b * fr
                    }
                }
            }
            var im = [Double](repeating: 0, count: N)
            WavetableDSP.fft(&x, &im, inverse: false)
            var re = [Double](repeating: 0, count: half), ii = re
            for k in 1..<half { re[k] = x[k] / Double(half) ; ii[k] = im[k] / Double(half) }   // x[k]/half = peak amplitude of harmonic k
            specRe.append(re); specIm.append(ii)
        }
        // ---- phase alignment: fundamental to the sine-series reference phase (−π/2), a pure time shift ----
        if options.alignPhase {
            for fi in 0..<fc {
                let a1 = hypot(specRe[fi][1], specIm[fi][1])
                var mx = 0.0
                for k in 1..<half { mx = max(mx, hypot(specRe[fi][k], specIm[fi][k])) }
                guard a1 > 0.05 * mx, a1 > 1e-6 else { continue }
                let shift = atan2(specIm[fi][1], specRe[fi][1]) + Double.pi / 2     // φ1 − (−π/2)
                for k in 1..<half {
                    let ang = -Double(k) * shift
                    let c = cos(ang), s = sin(ang)
                    let r = specRe[fi][k], m = specIm[fi][k]
                    specRe[fi][k] = r * c - m * s; specIm[fi][k] = r * s + m * c
                }
            }
        }
        // ---- loudness: every frame to the same level (RMS, or K-weighted loudness at a reference pitch) ----
        let refHz = options.loudnessRefHz
        let weights: [Double] = (0..<half).map { k in
            guard refHz > 0, k > 0 else { return 1 }
            let f = Double(k) * refHz
            return f > 20000 ? 0 : waveKWeight(f)
        }
        func loud(_ re: [Double], _ im: [Double]) -> Double {
            var s = 0.0
            for k in 1..<half { s += (re[k] * re[k] + im[k] * im[k]) * weights[k] * weights[k] }
            return (s / 2).squareRoot()
        }
        // the target is expressed in the same unit, so the two modes land at comparable levels
        var unity = 1.0
        if refHz > 0 {
            var s = 0.0, w = 0.0
            for k in 1..<half { w += weights[k] * weights[k]; s += 1 }
            unity = (w / max(s, 1)).squareRoot()        // mean weight over the harmonic set — normalises the unit
            _ = unity
        }
        var rmsList = [Double]()
        for fi in 0..<fc {
            var r = 0.0
            for k in 1..<half { r += specRe[fi][k] * specRe[fi][k] + specIm[fi][k] * specIm[fi][k] }
            r = (r / 2).squareRoot()
            rmsList.append(r)
            var hi = 1
            for k in 1..<half where hypot(specRe[fi][k], specIm[fi][k]) > 1e-4 { hi = max(hi, k) }
            srcHarm = max(srcHarm, hi)
        }
        // reference loudness of a plain sine at the reference pitch, so a sine frame keeps exactly the RMS target
        let sineRef = refHz > 0 ? (weights[1] > 0 ? weights[1] : 1) : 1
        if options.flatLoudness {
            for fi in 0..<fc {
                let l = loud(specRe[fi], specIm[fi])
                guard l > 1e-9 else { continue }
                let g = options.targetRMS * (refHz > 0 ? sineRef : 1) / l
                for k in 1..<half { specRe[fi][k] *= g; specIm[fi][k] *= g }
            }
        }
        sourceHarmonics = srcHarm
        frameRMS = rmsList

        // ---- dense intermediate frames for non-linear morphs (built here so the audio path stays one linear blend) ----
        if options.morph != 0 && fc > 1 {
            var dRe = [[Double]](), dIm = [[Double]]()
            let d = max(1, options.density)
            for g in 0..<(fc - 1) {
                for j in 0..<d {
                    let t = Double(j) / Double(d)
                    var re = [Double](repeating: 0, count: half), im = re
                    for k in 1..<half {
                        let a0 = hypot(specRe[g][k], specIm[g][k]), a1 = hypot(specRe[g + 1][k], specIm[g + 1][k])
                        let p0 = atan2(specIm[g][k], specRe[g][k]), p1 = atan2(specIm[g + 1][k], specRe[g + 1][k])
                        var dp = p1 - p0
                        while dp > Double.pi { dp -= 2 * Double.pi }
                        while dp < -Double.pi { dp += 2 * Double.pi }
                        // a partial missing from one frame has no phase of its own: it takes the other frame's
                        let ph: Double
                        if a0 < 1e-7 { ph = p1 } else if a1 < 1e-7 { ph = p0 } else { ph = p0 + t * dp }
                        let a = ((1 - t) * a0 * a0 + t * a1 * a1).squareRoot()
                        re[k] = a * cos(ph); im[k] = a * sin(ph)
                    }
                    dRe.append(re); dIm.append(im)
                }
            }
            dRe.append(specRe[fc - 1]); dIm.append(specIm[fc - 1])
            specRe = dRe; specIm = dIm
        }
        let fcEff = specRe.count
        frameCount = fcEff

        // ---- morph loudness-flattening curve per gap (level-0 spectra: pitch independent) ----
        let cs = WaveBank.compSteps
        comp = UnsafeMutablePointer<Float>.allocate(capacity: max(1, (fcEff - 1)) * (cs + 1))
        comp.initialize(repeating: 1, count: max(1, (fcEff - 1)) * (cs + 1))
        if options.flatLoudness && fcEff > 1 {
            for g in 0..<(fcEff - 1) {
                for j in 0...cs {
                    let t = Double(j) / Double(cs)
                    var re = [Double](repeating: 0, count: half), im = re
                    for k in 1..<half {
                        re[k] = (1 - t) * specRe[g][k] + t * specRe[g + 1][k]
                        im[k] = (1 - t) * specIm[g][k] + t * specIm[g + 1][k]
                    }
                    let r = loud(re, im)
                    // endpoints are exactly 1; in between restore the level but never boost past +8 dB (an antiphase pair
                    // would otherwise be amplified into a spike)
                    let tgt = options.targetRMS * (refHz > 0 ? sineRef : 1)
                    comp[g * (cs + 1) + j] = r > 1e-9 ? Float(min(2.5, tgt / r)) : 1
                }
            }
        }

        // ---- mip levels ----
        let lpo = max(1.0, options.levelsPerOctave)
        logStep = log(2.0) / lpo
        let hMax = half - 1
        a0 = options.limitHz / Double(hMax)
        var hs = [Int](), anc = [Double]()
        var i = 0
        while true {
            let a = a0 * exp(logStep * Double(i))
            let h = max(1, min(hMax, Int(options.limitHz / a)))
            hs.append(h); anc.append(a)
            if h <= 1 { break }
            i += 1
        }
        levelCount = hs.count
        anchors = UnsafeMutablePointer<Double>.allocate(capacity: levelCount)
        levelBase = UnsafeMutablePointer<Int32>.allocate(capacity: levelCount)
        for l in 0..<levelCount { anchors[l] = anc[l] }
        // unique level storage: a level whose cutoff is ≥ the table's own top harmonic equals the level above it in brightness
        var uniq = [Int](), uniqOf = [Int](repeating: 0, count: levelCount)
        for l in 0..<levelCount {
            let eff = min(hs[l], srcHarm)
            if let u = uniq.firstIndex(where: { min(hs[$0], srcHarm) == eff }) { uniqOf[l] = u } else { uniq.append(l); uniqOf[l] = uniq.count - 1 }
        }
        fc = fcEff
        let frameFloats = stride
        storeCount = uniq.count * fc * frameFloats
        store = UnsafeMutablePointer<Float>.allocate(capacity: storeCount)
        store.initialize(repeating: 0, count: storeCount)
        for (u, l) in uniq.enumerated() {
            let h = hs[l]
            for fi in 0..<fc {
                var re = [Double](repeating: 0, count: N), im = re
                for k in 1...min(h, half - 1) {
                    // conjugate-symmetric fill; x = Σ A_k sin(kφ + …): X[k] = half·(re + i·im)
                    let r = specRe[fi][k] * Double(half), m = specIm[fi][k] * Double(half)
                    re[k] = r; im[k] = m; re[N - k] = r; im[N - k] = -m
                }
                WavetableDSP.fft(&re, &im, inverse: true)
                let base = (u * fc + fi) * frameFloats
                for n in 0..<N { store[base + 1 + n] = Float(re[n] / Double(N)) }
                store[base] = store[base + N]                     // x(N-1)
                store[base + N + 1] = store[base + 1]              // x(0)
                store[base + N + 2] = store[base + 2]              // x(1)
            }
        }
        for l in 0..<levelCount { levelBase[l] = Int32(uniqOf[l] * fc * frameFloats) }
    }

    // MARK: lookup

    /// Two adjacent levels and the crossfade weight for a pitch. Per block, not per sample (one `log`).
    @inline(__always) public func select(freq f: Double) -> WaveSel {
        var s = WaveSel()
        let last = Int32(levelCount - 1)
        s.cubic = options.cubic && f < options.cubicBelowHz
        if f <= a0 || levelCount < 2 { return s }
        let pos = log(f / a0) / logStep
        let j = Int32(pos.rounded(.up))                        // interval (a_{j-1}, a_j]
        if j >= last { s.a = last; s.b = last; return s }
        let frac = pos - Double(j - 1)
        let z = options.zone
        let u = z < 1e-6 ? (frac >= 1 ? 1.0 : 0.0) : min(1, max(0, (frac - (1 - z)) / z))
        s.a = j; s.b = j + 1; s.w = Float(u)
        return s
    }

    /// Frame pair, blend and loudness gain for a scan position 0…1. `sharp` < 1 steepens the blend around the middle of
    /// each gap (1 = linear, small = nearly a hard switch).
    @inline(__always) public func resolve(scan: Double, sharp: Double = 1) -> (fa: Int, fb: Int, t: Float, g: Float) {
        if frameCount < 2 { return (0, 0, 0, 1) }
        let x = min(1, max(0, scan)) * Double(frameCount - 1)
        var fa = Int(x)
        if fa >= frameCount - 1 { fa = frameCount - 2 }
        var t = x - Double(fa)
        let cs = WaveBank.compSteps
        let cj = t * Double(cs)
        let c0 = Int(cj)
        let cf = Float(cj - Double(c0))
        let cp = comp + fa * (cs + 1)
        let g = cp[c0] + (cp[min(cs, c0 + 1)] - cp[c0]) * cf
        if sharp < 0.999 { t = min(1, max(0, (t - 0.5) / sharp + 0.5)) }
        return (fa, fa + 1, Float(t), g)
    }

    @inline(__always) func read(_ base: Int, _ phase: Double, _ cubic: Bool) -> Float {
        let pf = phase * Double(WaveBank.frameLen)
        let ip = Int(pf)
        let fr = Float(pf - Double(ip))
        let p = store + base + 1 + ip
        if cubic {
            let y0 = p[-1], y1 = p[0], y2 = p[1], y3 = p[2]
            let c1 = 0.5 * (y2 - y0), c2 = y0 - 2.5 * y1 + 2 * y2 - 0.5 * y3, c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2)
            return ((c3 * fr + c2) * fr + c1) * fr + y1
        }
        return p[0] + (p[1] - p[0]) * fr
    }

    /// One output sample. `phase` 0 ≤ p < 1.
    @inline(__always) public func sample(phase: Double, fa: Int, fb: Int, t: Float, gain: Float, sel: WaveSel) -> Float {
        let fl = stride
        let nf = frameCount
        let ba = Int(levelBase[Int(sel.a)]), bb = Int(levelBase[Int(sel.b)])
        var v = read(ba + fa * fl, phase, sel.cubic)
        if t > 0 { v += (read(ba + fb * fl, phase, sel.cubic) - v) * t }
        if sel.w > 0 && bb != ba {
            var u = read(bb + fa * fl, phase, sel.cubic)
            if t > 0 { u += (read(bb + fb * fl, phase, sel.cubic) - u) * t }
            v += (u - v) * sel.w
        }
        _ = nf
        return v * gain
    }

    /// Convenience for the lab and tests: band-limited sample at a pitch.
    public func sample(phase: Double, scan: Double, freq: Double, sharp: Double = 1) -> Float {
        let r = resolve(scan: scan, sharp: sharp)
        return sample(phase: phase, fa: r.fa, fb: r.fb, t: r.t, gain: r.g, sel: select(freq: freq))
    }

    /// Lab: the stored single cycle (level `l`, frame `f`) as Doubles.
    public func cycle(level l: Int, frame f: Int) -> [Float] {
        let base = Int(levelBase[l]) + f * stride + 1
        return (0..<WaveBank.frameLen).map { store[base + $0] }
    }
    public func anchor(_ l: Int) -> Double { anchors[l] }
    public var memoryBytes: Int { storeCount * 4 }
}
