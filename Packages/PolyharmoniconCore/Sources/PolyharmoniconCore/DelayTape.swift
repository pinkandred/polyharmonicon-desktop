import Foundation

// ============================================================
//  TAPE ECHO — a circulating tape-echo machine (record head → moving tape → three playback heads → feedback to the record
//  head), not a delay with a lowpass.  linux/DELAY_DSP_RESEARCH.md §3.
//
//  The medium is modelled by its COORDINATE: the tape position P(t) = ∫ v dt advances at the capstan speed v(t); a sample
//  recorded at time t_w sits at P(t_w). Playback head k reads whatever is at P(t) − k·L1 (heads equally spaced: 1 : 2 : 3, as on
//  the Roland RE-201). So when the speed changes or wobbles, every repeat is re-pitched/re-timed *exactly* as a real tape
//  would (read speed ÷ write speed), and a repeat that crosses the machine n times has accumulated n times the wow.
//  Time knob = tape speed (head-1 delay T1 = L1 / v). The speed follows the knob through a measured ballistic
//  (time constants ≈ 1.07 s / 1.89 s for ±range, Downing & Terjesen after Arnardóttir/Abel/Smith): a TIME change repitches the
//  repeats still on the tape.
//
//  Every trip round the loop passes: playback head (head bump, gap/spacing loss that follows the tape speed, LF contour) →
//  preamp noise → intensity → record electronics (HF pre-emphasis → tape transfer curve at 2× oversampling → matching
//  de-emphasis → head loss) → tape. So the spectrum, level, noise and wobble of repeat n are the product of n traversals.
//  Tone controls sit on the OUTPUT only (as on the machine): they colour the sound without changing how repeats age.
// ============================================================

/// Per-channel state of the tape electronics (feedback and output playback banks, record chain, noise, tone).
struct DLTapeChan {
    var hp = DLBiquad(), bump = DLBiquad(), lp = DLBiquad()            // playback chain feeding the loop
    var ohp = DLBiquad(), obump = DLBiquad(), olp = DLBiquad()         // identical chain for the (head-swapped) output branch
    var recLP = DLOnePole(), emLP = DLOnePole(), noiseHP = DLOnePole()
    var dePrev: Float = 0
    var toneLo = DLBiquad(), toneHi = DLBiquad()
    var nr: DLRand
    var os: UnsafeMutablePointer<Float>                                 // 24 floats: oversampler histories
    init(seed: UInt32, os: UnsafeMutablePointer<Float>) { nr = DLRand(seed); self.os = os }
    mutating func reset() {
        hp.reset(); bump.reset(); lp.reset(); ohp.reset(); obump.reset(); olp.reset()
        recLP.reset(); emLP.reset(); noiseHP.reset(); dePrev = 0; toneLo.reset(); toneHi.reset()
        os.update(repeating: 0, count: 24)
    }
    mutating func setPlayback(fc: Double, speed: Double, sr: Double) {
        lp.lowpass(fc, 0.62, sr); hp.highpass(45, 0.7, sr); bump.peak(95 * min(2, max(0.6, speed)), 2.0, 1.1, sr)
        olp = DLBiquad.coeffsOf(lp, keepingState: olp); ohp = DLBiquad.coeffsOf(hp, keepingState: ohp); obump = DLBiquad.coeffsOf(bump, keepingState: obump)
    }
}

extension DLBiquad {
    /// `src`'s coefficients with `state`'s memory (so two chains share a design but not their signal history).
    static func coeffsOf(_ src: DLBiquad, keepingState state: DLBiquad) -> DLBiquad {
        var d = src; d.z1 = state.z1; d.z2 = state.z2; return d
    }
}

final class DLTapeEngine: PHDelayEngine {
    let sr: Double
    let mem = RVMemory()
    let n: Int, mask: Int
    let bufL: UnsafeMutablePointer<Float>, bufR: UnsafeMutablePointer<Float>
    let pos: UnsafeMutablePointer<Double>           // tape coordinate of every recorded sample
    var wc = 0                                       // samples written since reset
    var pNow = 0.0
    var j1 = 0, j2 = 0, j3 = 0                       // per-head read pointer (absolute sample count)
    static let L1 = 0.30                             // tape length between the record head and playback head 1, in tape-seconds at speed 1
    static let os2Lat = 7.5                          // latency of the 2× oversampler path (samples; measured, delay_lab `tape`)

    // transport
    var tSm: Double
    var primed = false
    var rng = DLRand(0xC0FFEE11)
    var wowLP = 0.0, flutA = 0.0, flutB = 0.0
    var capPh = 0.0, pinPh = 0.0
    let kWow: Double, kFlA: Double, kFlB: Double
    // parameters (smoothed per chunk)
    var fbS: Float = 0, driveS: Float = 0.35, ageS: Float = 0.25, wowS: Float = 0.25, toneS: Float = 0.5, widthS: Float = 0.4
    var cL: DLTapeChan, cR: DLTapeChan
    var coefTone: Float = -9, coefFc: Float = -1
    let emK: Float
    let g0: Float, g1: Float, g2: Float, g3: Float
    var act: Float = 0
    var actRelease: Float = 0

    init(sampleRate: Double) {
        sr = max(8000, sampleRate)
        n = rvPow2(Int(sr * 4.4) + 16); mask = n - 1
        bufL = mem.floats(n); bufR = mem.floats(n)
        pos = UnsafeMutablePointer<Double>.allocate(capacity: n)
        pos.initialize(repeating: 0, count: n)
        let os = mem.floats(48)
        cL = DLTapeChan(seed: 0x1234567, os: os); cR = DLTapeChan(seed: 0x7654321, os: os + 24)
        tSm = DLMap.tapeT1(65)
        kWow = 1 - exp(-2 * Double.pi * 0.9 / sr)
        kFlA = 1 - exp(-2 * Double.pi * 28 / sr)
        kFlB = 1 - exp(-2 * Double.pi * 6 / sr)
        emK = DLOnePole.k(4000, sr)
        actRelease = Float(1 - exp(-1 / (1.5 * sr)))
        let h = DLTapeEngine.halfband()
        g0 = h.0; g1 = h.1; g2 = h.2; g3 = h.3
        super.init()
    }
    deinit { pos.deallocate() }

    /// Halfband taps at ±1, ±3, ±5, ±7 (Kaiser β = 7, 15 taps).
    static func halfband() -> (Float, Float, Float, Float) {
        func i0(_ x: Double) -> Double { var s = 1.0, tm = 1.0; for k in 1..<30 { tm *= (x / 2) / Double(k); s += tm * tm }; return s }
        func tap(_ o: Int) -> Float {
            let nn = Double(o)
            let ideal = sin(Double.pi * nn / 2) / (Double.pi * nn)
            let r = nn / 7.0
            return Float(ideal * i0(7 * (1 - r * r).squareRoot()) / i0(7))
        }
        return (tap(1), tap(3), tap(5), tap(7))
    }

    override func reset() {
        if wc > 0 {
            bufL.update(repeating: 0, count: n); bufR.update(repeating: 0, count: n)
            pos.update(repeating: 0, count: n)
        }
        wc = 0; pNow = 0; j1 = 0; j2 = 0; j3 = 0; primed = false
        wowLP = 0; flutA = 0; flutB = 0; act = 0
        cL.reset(); cR.reset()
        coefTone = -9; coefFc = -1
    }

    /// 2× oversampled tape transfer curve (up → curve → down) on one channel.
    @inline(__always) private func saturate(_ x: Float, _ c: inout DLTapeChan, gain g: Float, makeup: Float) -> Float {
        let b = c.os                                   // [0..7] input history, [8..15] even-phase history, [16..20] odd-phase history
        var i = 7
        while i > 0 { b[i] = b[i - 1]; i -= 1 }
        b[0] = x
        let e = b[4]
        let o = 2 * (g3 * b[0] + g2 * b[1] + g1 * b[2] + g0 * b[3] + g0 * b[4] + g1 * b[5] + g2 * b[6] + g3 * b[7])
        let se = dlTapeCurve(e * g), so = dlTapeCurve(o * g)
        i = 15; while i > 8 { b[i] = b[i - 1]; i -= 1 }
        b[8] = se
        i = 20; while i > 16 { b[i] = b[i - 1]; i -= 1 }
        b[16] = so
        let z = g3 * b[8] + g2 * b[9] + g1 * b[10] + g0 * b[11] + g0 * b[12] + g1 * b[13] + g2 * b[14] + g3 * b[15] + 0.5 * b[20]
        return z * makeup
    }

    /// Record electronics for one channel: HF pre-emphasis → tape curve → exact inverse emphasis → record-head loss.
    @inline(__always) private func record(_ x: Float, _ c: inout DLTapeChan, g: Float, makeup: Float, recK: Float) -> Float {
        let a: Float = 1.6
        let lpv = c.emLP.lp(x, emK)
        let y = x + a * (x - lpv)                       // ≈ +8 dB above ~4 kHz: treble saturates earlier, as on tape
        let s = saturate(y, &c, gain: g, makeup: makeup)
        let st = c.dePrev
        let q = a * (1 - emK)
        let xr = (s + q * st) / (1 + q)                 // inverse of the emphasis, solved per sample
        c.dePrev = rvFlush(st + emK * (xr - st))
        return c.recLP.lp(xr, recK)
    }

    @inline(__always) static func hermite(_ ym1: Float, _ y0: Float, _ y1: Float, _ y2: Float, _ f: Float) -> Float {
        let c1 = 0.5 * (y1 - ym1)
        let c2 = ym1 - 2.5 * y0 + 2 * y1 - 0.5 * y2
        let c3 = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1)
        return ((c3 * f + c2) * f + c1) * f + y0
    }

    override func process(ctx: DLContext, P: (FXParam) -> Double,
                          inL: UnsafePointer<Float>, inR: UnsafePointer<Float>,
                          wetL: UnsafeMutablePointer<Float>, wetR: UnsafeMutablePointer<Float>, frames: Int) {
        let L1 = DLTapeEngine.L1
        // ---- block parameters ----
        let tTarget = rvClamp(DLMap.timeSeconds(mode: "tape2", knob: P(.time), synced: ctx.synced, bpm: ctx.bpm), 0.045, 1.0)
        if !primed { tSm = tTarget; primed = true }
        let hm = DLMap.tapeHeadMask(DLMap.tapeHeads(P(.heads)))
        let nHeads = Float((hm & 1) + ((hm >> 1) & 1) + ((hm >> 2) & 1))
        let headNorm = 1 / nHeads.squareRoot()
        let ck: Float = 0.25
        dlSmooth(&fbS, Float(DLMap.tapeFeedback(P(.fback))), ck)
        dlSmooth(&driveS, Float(rvClamp(P(.drive), 0, 100) / 100), ck)
        dlSmooth(&ageS, Float(rvClamp(P(.age), 0, 100) / 100), ck)
        dlSmooth(&wowS, Float(rvClamp(P(.wow), 0, 100) / 100), ck)
        dlSmooth(&toneS, Float(rvClamp(P(.tone), 0, 100) / 100), ck)
        dlSmooth(&widthS, Float(rvClamp(P(.width), 0, 100) / 100), ck)
        let fb = fbS * headNorm
        let gRec = Float(0.55 * pow(7.0, Double(driveS)))                    // 0.55 … 3.85: how hard the record level drives the tape curve
        let makeup = powf(gRec, -0.75)                                          // small-signal gain g^0.25: loudness stays within ±1.4 dB across DRIVE
        let tt = Double(toneS) * 2 - 1
        if abs(Float(tt) - coefTone) > 0.01 {
            coefTone = Float(tt)
            cL.toneLo.lowShelf(180, -tt * 6, sr); cL.toneHi.highShelf(3500, tt * 8, sr)
            cR.toneLo.lowShelf(180, -tt * 6, sr); cR.toneHi.highShelf(3500, tt * 8, sr)
        }
        // playback bandwidth follows the tape speed (gap + spacing loss); wear lowers it further
        let vNow = L1 / tSm
        let fcPB = min(17000, max(2500, 12000 * pow(vNow, 0.5) * (1 - 0.55 * Double(ageS))))
        if abs(Float(fcPB) - coefFc) > 25 {
            coefFc = Float(fcPB)
            cL.setPlayback(fc: fcPB, speed: vNow, sr: sr); cR.setPlayback(fc: fcPB, speed: vNow, sr: sr)
        }
        let recK = DLOnePole.k(min(18000, fcPB * 1.25), sr)
        let noiseAmp = Float(pow(10, (-88 + 32 * Double(ageS)) / 20))
        let noiseK = DLOnePole.k(1200, sr)
        let wowRms = Double(wowS)
        let wowGain = 0.0040 * wowRms / (0.5773 * (kWow / (2 - kWow)).squareRoot())
        let fluGain = 0.0014 * wowRms / (0.5773 * 0.6)
        let capAmp = 0.0007 * wowRms, pinAmp = 0.0005 * wowRms
        let kInc = 1 - exp(-1 / (0.95 * sr))             // delay increasing (tape slowing): ≈ 1.9 s to 86 %
        let kDec = 1 - exp(-1 / (0.55 * sr))             // delay decreasing (tape speeding up): ≈ 1.1 s to 86 %
        let wid = widthS
        let (panL1, panR1) = dlPan(-0.8), (panL2, panR2) = dlPan(0.8)
        let comp = DLTapeEngine.os2Lat / sr

        for i in 0..<frames {
            // ---- transport speed ----
            tSm += (tTarget - tSm) * (tTarget > tSm ? kInc : kDec)
            wowLP += kWow * (Double(rng.next()) - wowLP)
            let wn = Double(rng.next())
            flutA += kFlA * (wn - flutA); flutB += kFlB * (wn - flutB)
            capPh += 13.0 * (L1 / tSm) / sr; capPh -= floor(capPh)
            pinPh += 4.3 * (L1 / tSm) / sr; pinPh -= floor(pinPh)
            let mod = wowLP * wowGain + (flutA - flutB) * fluGain + capAmp * sin(2 * Double.pi * capPh) + pinAmp * sin(2 * Double.pi * pinPh)
            let v = (L1 / tSm) * (1 + mod)
            pNow += v / sr

            // ---- playback heads (tape coordinate P − k·L1) ----
            var sumL: Float = 0, sumR: Float = 0          // unswapped sum: what goes round the loop
            var outL: Float = 0, outR: Float = 0          // after the per-head stereo placement: what is heard
            let newest = wc - 1
            let oldest = max(0, wc - n + 8)
            var k = 1
            while k <= 3 {
                if hm & (1 << (k - 1)) != 0 {
                    let target = pNow - Double(k) * L1 + v * comp
                    var j = k == 1 ? j1 : (k == 2 ? j2 : j3)
                    if j < oldest { j = oldest }
                    while j + 1 <= newest && pos[(j + 1) & mask] <= target { j += 1 }
                    if k == 1 { j1 = j } else if k == 2 { j2 = j } else { j3 = j }
                    var hl: Float = 0, hr: Float = 0
                    if wc > 8 && j + 2 <= newest && pos[j & mask] <= target {
                        let p0 = pos[j & mask], p1 = pos[(j + 1) & mask]
                        let fr = Float(rvClamp((target - p0) / max(1e-12, p1 - p0), 0, 1))
                        let i0 = (j - 1) & mask, i1 = j & mask, i2 = (j + 1) & mask, i3 = (j + 2) & mask
                        hl = DLTapeEngine.hermite(bufL[i0], bufL[i1], bufL[i2], bufL[i3], fr)
                        hr = DLTapeEngine.hermite(bufR[i0], bufR[i1], bufR[i2], bufR[i3], fr)
                    }
                    // stereo placement of the head (WIDTH): head 1 leans left, head 2 right, head 3 stays central — a pan of the head's mono
                    // sum blended with its own stereo; at WIDTH 0 every head keeps the tape's channels
                    let hm = (hl + hr) * 0.70710678
                    let gl = k == 1 ? panL1 : (k == 2 ? panL2 : 1), gr = k == 1 ? panR1 : (k == 2 ? panR2 : 1)
                    sumL += hl; sumR += hr
                    outL += hl * (1 - wid) + hm * gl * wid
                    outR += hr * (1 - wid) + hm * gr * wid
                }
                k += 1
            }
            // playback electronics: LF contour → head bump → HF loss, then preamp hiss (it recirculates with the signal)
            var fL = cL.lp.run(cL.bump.run(cL.hp.run(sumL * headNorm)))
            var fR = cR.lp.run(cR.bump.run(cR.hp.run(sumR * headNorm)))
            var oL = cL.olp.run(cL.obump.run(cL.ohp.run(outL * headNorm)))
            var oR = cR.olp.run(cR.obump.run(cR.ohp.run(outR * headNorm)))
            // preamp hiss, present while there is something on the tape (an idle, empty machine adds nothing: silence stays silence)
            let loopAct = max(abs(sumL), abs(sumR), abs(inL[i]), abs(inR[i]))
            act += (loopAct - act) * (loopAct > act ? 0.05 : actRelease)
            let gate = min(1, act * 1000)
            let nzL = cL.noiseHP.lp(cL.nr.next(), noiseK), nzR = cR.noiseHP.lp(cR.nr.next(), noiseK)
            let hissL = (cL.nr.next() * 0.5 - nzL * 0.5) * noiseAmp * 1.7 * gate, hissR = (cR.nr.next() * 0.5 - nzR * 0.5) * noiseAmp * 1.7 * gate
            fL += hissL; fR += hissR; oL += hissL; oR += hissR
            fL = 0.5 * dlTapeCurve(fL * 2); fR = 0.5 * dlTapeCurve(fR * 2)   // loop return can never exceed ±0.5: self-oscillation is bounded and grows smoothly from threshold

            // ---- record: input + intensity × playback → tape ----
            let rl = record(inL[i] + fL * fb, &cL, g: gRec, makeup: makeup, recK: recK)
            let rr = record(inR[i] + fR * fb, &cR, g: gRec, makeup: makeup, recK: recK)
            let w = wc & mask
            bufL[w] = rl; bufR[w] = rr
            pos[w] = pNow
            wc += 1

            // output: tone (output branch only) and a level guard so controlled self-oscillation can never exceed full scale
            oL = cL.toneHi.run(cL.toneLo.run(oL)); oR = cR.toneHi.run(cR.toneLo.run(oR))
            wetL[i] = dlGuard(oL); wetR[i] = dlGuard(oR)
        }
    }
}

/// Output guard: transparent below 0.85, smoothly bounded at ±1 (only ever engages in runaway self-oscillation).
@inline(__always) func dlGuard(_ x: Float) -> Float {
    let a = abs(x)
    if a < 0.85 { return x }
    let t = (a - 0.85) / 0.15
    let y = 0.85 + 0.15 * (t / (1 + t))
    return x < 0 ? -y : y
}
