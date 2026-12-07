import Foundation

// ============================================================
//  SLAPBACK — the short-delay regime. linux/DELAY_DSP_RESEARCH.md §5.
//
//  Below ~40 ms a repeat is fused with the source by the precedence effect (it adds size, thickness and a comb, not an echo);
//  above ~60–100 ms (music) it is heard as a discrete event. One knob (TIME 20–200 ms) crosses that boundary, so the engine is
//  built for what each side needs, not as a long delay with a short range:
//    · NOT a recirculating delay: the sound is a shaped PRIMARY repeat (high-passed, tone-shaped so it recedes instead of
//      combing against the dry) plus a SECONDARY reflection at 1.6 × TIME, 10 dB down, darker, crossed to the other channel —
//      one slap with a little room around it. REGEN (FBACK, capped at 0.62) can still recirculate the primary for a classic
//      slap-and-a-half, but it is not the default mechanism.
//    · Width is inter-channel TIME offset (the primary of R trails L by up to 7 %), not pan alone: decorrelated, so it widens
//      without a hard mono comb.
//    · PUNCH is source-dependent: a fast/slow envelope ratio detects transients in the repeat and lifts only those (up to
//      ≈ +8 dB). Drums and plucks get a second, bigger hit; sustained material is left alone.
//  TIME changes glide (≈ 40 ms) like a tape slap would, instead of clicking.
// ============================================================

final class DLSlapEngine: PHDelayEngine {
    let sr: Double
    let mem = RVMemory()
    var ringL: DLRing, ringR: DLRing
    var tSm = 0.0
    var primed = false
    var hpL = DLOnePole(), hpR = DLOnePole(), hp2L = DLOnePole(), hp2R = DLOnePole()
    var lpL1 = DLOnePole(), lpL2 = DLOnePole(), lpR1 = DLOnePole(), lpR2 = DLOnePole()
    var sLP1L = DLOnePole(), sLP1R = DLOnePole(), sLP2L = DLOnePole(), sLP2R = DLOnePole()
    var fbL: Float = 0, fbR: Float = 0
    var ef: Float = 0, es: Float = 0
    var regS: Float = 0, widthS: Float = 0, punchS: Float = 0

    init(sampleRate: Double) {
        sr = max(8000, sampleRate)
        ringL = DLRing(mem, capacity: Int(sr * 0.5)); ringR = DLRing(mem, capacity: Int(sr * 0.5))
        super.init()
    }
    override func reset() {
        ringL.clear(); ringR.clear(); primed = false; fbL = 0; fbR = 0; ef = 0; es = 0
        hpL.reset(); hpR.reset(); hp2L.reset(); hp2R.reset(); lpL1.reset(); lpL2.reset(); lpR1.reset(); lpR2.reset()
        sLP1L.reset(); sLP1R.reset(); sLP2L.reset(); sLP2R.reset()
    }

    override func process(ctx: DLContext, P: (FXParam) -> Double,
                          inL: UnsafePointer<Float>, inR: UnsafePointer<Float>,
                          wetL: UnsafeMutablePointer<Float>, wetR: UnsafeMutablePointer<Float>, frames: Int) {
        let tTarget = DLMap.timeSeconds(mode: "slap2", knob: P(.time), synced: ctx.synced, bpm: ctx.bpm)
        if !primed { tSm = tTarget; primed = true }
        let ck: Float = 0.3
        dlSmooth(&regS, Float(rvClamp(P(.fback), 0, 100) / 100) * 0.62, ck)
        dlSmooth(&widthS, Float(rvClamp(P(.width), 0, 100) / 100), ck)
        dlSmooth(&punchS, Float(rvClamp(P(.punch), 0, 100) / 100), ck)
        // TONE: lowpass of the repeat, 2.2 kHz … 14 kHz (exponential), two one-poles ≈ 12 dB/oct
        let tone = rvClamp(P(.tone), 0, 100) / 100
        let fc = 2200 * pow(14000.0 / 2200.0, tone)
        let lpK = DLOnePole.k(fc, sr)
        let sLpK = DLOnePole.k(fc * 0.55, sr)
        let hpK = DLOnePole.k(120, sr)
        let kT = Float(1 - exp(-1 / (0.04 * sr)))
        let kfA = Float(1 - exp(-1 / (0.001 * sr))), kfR = Float(1 - exp(-1 / (0.015 * sr)))
        let ksA = Float(1 - exp(-1 / (0.020 * sr))), ksR = Float(1 - exp(-1 / (0.060 * sr)))
        let prim: Float = 0.85, sec: Float = 0.30
        for i in 0..<frames {
            tSm += (tTarget - tSm) * Double(kT)
            let t = tSm * sr
            let dL = max(2, t * (1 - 0.0 * Double(widthS))), dR = max(2, t * (1 + 0.07 * Double(widthS)))
            let d2 = t * 1.6
            // primary repeat per channel, high-passed (no LF build-up / comb), tone-shaped
            var pL = ringL.read(dL), pR = ringR.read(dR)
            pL -= hpL.lp(pL, hpK); pR -= hpR.lp(pR, hpK)
            pL = lpL2.lp(lpL1.lp(pL, lpK), lpK); pR = lpR2.lp(lpR1.lp(pR, lpK), lpK)
            // secondary reflection: crossed, later, darker, high-passed
            var sL = ringR.read(d2), sR = ringL.read(d2 * 1.03)
            sL -= hp2L.lp(sL, hpK); sR -= hp2R.lp(sR, hpK)
            sL = sLP2L.lp(sLP1L.lp(sL, sLpK), sLpK); sR = sLP2R.lp(sLP1R.lp(sR, sLpK), sLpK)
            // PUNCH: lift transients of the repeat only
            let mono = abs(pL) + abs(pR)
            ef += (mono - ef) * (mono > ef ? kfA : kfR)
            es += (mono - es) * (mono > es ? ksA : ksR)
            let ratio = ef / (es + 0.004)
            let gp = 1 + punchS * min(1.5, max(0, ratio - 1.4) * 0.6)      // up to ×2.5 (+8 dB) for sharp transients; level noise (ratio ≈ 1.3) is ignored
            wetL[i] = (pL * gp * prim + sL * sec * (0.6 + 0.4 * widthS))
            wetR[i] = (pR * gp * prim + sR * sec * (0.6 + 0.4 * widthS))
            // recirculation (optional, capped): the filtered primary re-enters, so each pass is darker
            fbL = rvFlush(dlTapeCurve(pL * regS * 1.0)); fbR = rvFlush(dlTapeCurve(pR * regS * 1.0))
            ringL.push(inL[i] + fbL); ringR.push(inR[i] + fbR)
        }
    }
}
