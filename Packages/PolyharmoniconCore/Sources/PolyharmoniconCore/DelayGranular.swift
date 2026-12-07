import Foundation

// ============================================================
//  GRANULAR DELAY — recent musical history as a field of grains. linux/DELAY_DSP_RESEARCH.md §8.
//
//  Not QUANTA: QUANTA turns a source into a playable pitched instrument; this runs continuously on whatever passes through
//  the effect. The engine writes a stereo circular history (5.4 s) and schedules GRAINS that read it:
//    · position  TIME: where in the past (the centre of a grain's source segment), ms / divisions; grains can never read
//      the future — a position closer than the grain needs (reverse and pitched-up grains need more room) is clamped.
//    · size      GRAIN 5–800 ms; DENS = overlap (average simultaneous grains) 0.2…16, so continuity is independent of size.
//      ≤ 1 → separated fragments, ≈ 2 → a smooth delayed copy, ≫ 4 → a cloud.  Synced: size and period snap to divisions and
//      onsets sit ON the grid, so fragments land where the sequencer is.
//    · pitch     PITCH: unison, ±octave, ±fifth/fourth, interval sets, random chromatic, and project-SCALE modes
//      (random diatonic degrees / scale arpeggios relative to the note the track just played — Polyharmonicon's own state,
//      nothing is inferred from audio). A grain's pitch is its read RATE (exact; partials stay harmonic).
//    · direction DIR: probability of a REVERSED grain (a deterministic Bresenham pattern when SCATTER is low: 50 % = strict
//      alternation; random as SCATTER rises).
//    · ORDER (decided by measurement, §8): the window lives in SOURCE time and is applied before the direction/pitch
//      read — capture → window → reverse → pitch. A reversed grain therefore keeps its source shape flipped: a percussive
//      window (fast attack in source time) becomes a swell that ends right AFTER the original transient, so the reversed
//      climax is not windowed away. (Windowing in output time costs it: measured −6.4 dB vs −1.7 dB at SHAPE 60, −7.6 vs −2.9 dB at SHAPE 100.) Pitch is the read
//      rate, so reversal and pitch commute exactly; they cannot disagree.
//    · SCATTER   one macro: onset jitter + temporal spray + level spread (order → cloud). WIDTH the stereo scatter.
//    · FBACK     the grains' own output is written back into the history (HP 80 Hz, DAMP low-pass, soft limit): later
//      generations are made of transformed grains — a played note slowly becomes a backward/pitched memory of itself, bounded.
//    · FREEZE    stops writing; the grains keep playing the frozen history.
//  Real-time: pool of 96 grains, SoA, no allocation; a grain whose read would reach the write head is faded to silence.
// ============================================================

final class DLGranEngine: PHDelayEngine {
    let sr: Double
    let mem = RVMemory()
    let n: Int, mask: Int
    let rawL: UnsafeMutablePointer<Float>, rawR: UnsafeMutablePointer<Float>
    let aaL: UnsafeMutablePointer<Float>, aaR: UnsafeMutablePointer<Float>          // lowpassed ~10 kHz (reads at 1.15 < r ≤ 2.3)
    let bbL: UnsafeMutablePointer<Float>, bbR: UnsafeMutablePointer<Float>          // lowpassed ~5.2 kHz (r > 2.3)
    var wc = 0                                       // ring write count
    var own = 0                                      // engine sample count
    static let maxGrains = 96
    // grain pool (SoA)
    let gq: UnsafeMutablePointer<Double>, gstep: UnsafeMutablePointer<Double>, gn: UnsafeMutablePointer<Double>
    let glen: UnsafeMutablePointer<Float>, ginvL: UnsafeMutablePointer<Float>
    let gfi: UnsafeMutablePointer<Float>, gfo: UnsafeMutablePointer<Float>       // 1 / fade-in fraction, 1 / fade-out fraction
    let ggl: UnsafeMutablePointer<Float>, ggr: UnsafeMutablePointer<Float>
    let gsrc: UnsafeMutablePointer<Int>, grev: UnsafeMutablePointer<Int>
    let act: UnsafeMutablePointer<Int>               // active grain indices
    let freeList: UnsafeMutablePointer<Int>
    var nAct = 0, nFree = 0
    var spawned = 0, dropped = 0, killed = 0
    // scheduling
    var nextOnset = 0.0
    var lastPeriod = 0.0
    var rng = DLRand(0xBADC0DE5)
    var revAcc: Float = 0
    var arp = 0
    var wasSynced = false
    // anti-alias / feedback filters
    var aaA1L = DLBiquad(), aaA1R = DLBiquad(), aaA2L = DLBiquad(), aaA2R = DLBiquad()       // band-limiting for upward reads (10 kHz, 4th order)
    var aaB1L = DLBiquad(), aaB1R = DLBiquad(), aaB2L = DLBiquad(), aaB2R = DLBiquad()       // … and 5.2 kHz
    var lpFL = DLOnePole(), lpFR = DLOnePole(), hpFL = DLOnePole(), hpFR = DLOnePole()
    var fbL: Float = 0, fbR: Float = 0
    var fbS: Float = 0
    var frozen = false
    var posS = 0.0

    init(sampleRate: Double) {
        sr = max(8000, sampleRate)
        n = rvPow2(Int(sr * 5.0) + 64); mask = n - 1
        rawL = mem.floats(n); rawR = mem.floats(n); aaL = mem.floats(n); aaR = mem.floats(n); bbL = mem.floats(n); bbR = mem.floats(n)
        let G = DLGranEngine.maxGrains
        gq = UnsafeMutablePointer<Double>.allocate(capacity: G); gq.initialize(repeating: 0, count: G)
        gstep = UnsafeMutablePointer<Double>.allocate(capacity: G); gstep.initialize(repeating: 0, count: G)
        gn = UnsafeMutablePointer<Double>.allocate(capacity: G); gn.initialize(repeating: 0, count: G)
        glen = mem.floats(G); ginvL = mem.floats(G); gfi = mem.floats(G); gfo = mem.floats(G); ggl = mem.floats(G); ggr = mem.floats(G)
        gsrc = mem.ints(G); grev = mem.ints(G); act = mem.ints(G); freeList = mem.ints(G)
        super.init()
        for i in 0..<G { freeList[i] = G - 1 - i }; nFree = G
        aaA1L.lowpass(10000, 0.5412, sr); aaA2L.lowpass(10000, 1.3066, sr); aaB1L.lowpass(5200, 0.5412, sr); aaB2L.lowpass(5200, 1.3066, sr)
        aaA1R = aaA1L; aaA2R = aaA2L; aaB1R = aaB1L; aaB2R = aaB2L
    }
    deinit { gq.deallocate(); gstep.deallocate(); gn.deallocate() }

    override func reset() {
        for p in [rawL, rawR, aaL, aaR, bbL, bbR] { p.update(repeating: 0, count: n) }
        wc = 0; own = 0; nAct = 0; nFree = DLGranEngine.maxGrains
        for i in 0..<DLGranEngine.maxGrains { freeList[i] = DLGranEngine.maxGrains - 1 - i }
        nextOnset = 0; lastPeriod = 0; fbL = 0; fbR = 0; fbS = 0; frozen = false
        aaA1L.reset(); aaA2L.reset(); aaB1L.reset(); aaB2L.reset(); aaA1R.reset(); aaA2R.reset(); aaB1R.reset(); aaB2R.reset()
        lpFL.reset(); lpFR.reset(); hpFL.reset(); hpFR.reset(); wasSynced = false
    }
    /// (grains started, starts refused because the pool was full, grains stopped at the write head) since reset — lab/test access.
    var stats: (Int, Int, Int) { (spawned, dropped, killed) }
    var activeGrains: Int { nAct }

    @inline(__always) private func hermite(_ p: UnsafeMutablePointer<Float>, _ q: Double) -> Float {
        let i = Int(q); let f = Float(q - Double(i))
        let ym1 = p[(i - 1) & mask], y0 = p[i & mask], y1 = p[(i + 1) & mask], y2 = p[(i + 2) & mask]
        let c1 = 0.5 * (y1 - ym1)
        let c2 = ym1 - 2.5 * y0 + 2 * y1 - 0.5 * y2
        let c3 = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1)
        return ((c3 * f + c2) * f + c1) * f + y0
    }
    @inline(__always) private func smooth(_ x: Float) -> Float { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }

    /// Semitone shift for the next grain according to the PITCH stop.
    private func nextSemis(_ idx: Int, _ music: DLMusic) -> Double {
        switch idx {
        case 0...6: return DLMap.grainPitchFixed[idx]
        case 7: return rng.next() < 0 ? -12 : 12
        case 8: let u = rng.unit(); return u < 0.33 ? -12 : (u < 0.66 ? 0 : 12)
        case 9: let u = rng.unit(); return u < 0.25 ? 0 : (u < 0.5 ? 7 : (u < 0.75 ? 12 : -5))
        case 10:
            let d: Int
            switch min(5, Int(rng.unit() * 6)) { case 0: d = -7; case 1: d = -4; case 2: d = -2; case 3: d = 2; case 4: d = 4; default: d = 7 }
            return DLScale.degreeShift(d, music: music)
        case 11, 12:
            let k = idx == 11 ? (arp & 3) : 3 - (arp & 3)
            arp += 1
            let d: Int
            switch k { case 0: d = 0; case 1: d = 2; case 2: d = 4; default: d = 7 }
            return DLScale.degreeShift(d, music: music)
        default: return Double(Int(rng.unit() * 25) - 12)
        }
    }

    override func process(ctx: DLContext, P: (FXParam) -> Double,
                          inL: UnsafePointer<Float>, inR: UnsafePointer<Float>,
                          wetL: UnsafeMutablePointer<Float>, wetR: UnsafeMutablePointer<Float>, frames: Int) {
        let synced = ctx.synced
        let bpmI = Int(ctx.bpm.rounded())
        // ---- block parameters ----
        let lenKnob = P(.grain)
        var lenSec = DLMap.granLen(lenKnob)
        if synced { lenSec = syncedDelaySeconds(nearestSyncDiv(seconds: lenSec, bpm: bpmI), bpm: bpmI) }
        let L = max(32.0, lenSec * sr)
        let O = DLMap.granOverlap(P(.dens))
        var period = L / O
        if synced {
            let d = nearestSyncDiv(seconds: period / sr, bpm: bpmI)
            period = syncedDelaySeconds(d, bpm: bpmI) * sr
        }
        period = max(period, sr / 800)                                           // ≤ 800 onsets/s
        let posSec = DLMap.timeSeconds(mode: "gran2", knob: P(.time), synced: synced, bpm: ctx.bpm)
        dlSmooth(&posS, posSec, 0.15)
        let c0 = posS * sr
        let sc = rvClamp(P(.scatter), 0, 100) / 100
        let wid = Float(rvClamp(P(.width), 0, 100) / 100)
        let pIdx = DLMap.grainPitchIndex(P(.pitch))
        let revP = Float(rvClamp(P(.dir), 0, 100) / 100)
        let shapeA = Float(rvClamp(P(.shape), 0, 100) / 100)
        let wantFreeze = P(.freeze) >= 50
        let damp = rvClamp(P(.damp), 0, 100) / 100
        let dampK = DLOnePole.k(16000 * pow(0.08, damp), sr)
        let hpK = DLOnePole.k(80, sr)
        let fbT = Float(rvClamp(P(.fback), 0, 100) / 100) * 0.85
        // grain gain: overlapping grains that read the same forward, unshifted audio at the same age add COHERENTLY (amplitude ∝ O·mean w);
        // anything else (pitch, reversal, spray) adds as uncorrelated power (∝ √(O·mean w²)). Blend between the two normalisations by how
        // coherent the settings are. mean w = 1 − (Fin+Fout)/2, mean w² = 1 − 0.6286 (Fin+Fout) for the smoothstep ramps.
        let finN = Double(max(Float(0.5 * pow(1 - Double(shapeA), 1.5)), 0.02))
        let fsum = min(1.0, finN + (1 - finN))
        let meanW = 1 - 0.5 * fsum, meanW2 = 1 - 0.6286 * fsum
        let coh = (pIdx == 3 && revP < 0.02) ? max(0, 1 - 1.6 * sc) : 0
        let gCoh = 1 / max(1.0, O * meanW), gInc = 1 / max(1.0, O * meanW2).squareRoot()
        let gGrain = Float(pow(gCoh, coh) * pow(gInc, 1 - coh))
        // grid mapping (own count ↔ render clock)
        let offset = Int(ctx.music.sampleTime) - own
        let anchorOwn = Double(Int(ctx.music.gridAnchor) - offset)
        if synced != wasSynced || abs(period - lastPeriod) > 0.5 {
            lastPeriod = period
            if synced { nextOnset = anchorOwn + ceil((Double(own) - anchorOwn) / period) * period } else { nextOnset = max(nextOnset, Double(own)) }
            wasSynced = synced
        }
        let margin = 96.0
        let cap = Double(n) - 2048
        let G = DLGranEngine.maxGrains
        _ = G

        for i in 0..<frames {
            let t = Double(own + i)
            // ---- freeze: stop writing, keep reading ----
            let wasFrozen = frozen
            frozen = wantFreeze
            _ = wasFrozen
            // ---- onsets ----
            while nextOnset <= t {
                let frac = t - nextOnset
                if wc > 2048 { spawnGrain(L: L, c0: c0, sc: sc, wid: wid, pIdx: pIdx, revP: revP, shapeA: shapeA, gGrain: gGrain, frac: frac, margin: margin, cap: cap, music: ctx.music) }
                var step = period
                if !synced { let j = Double(min(0.95, sc * 1.2)); step *= 1 + j * Double(rng.next()) }
                else { step *= 1 + Double(sc * sc) * 0.25 * Double(rng.next()) * 0 }       // grid-locked: no jitter in time (SCATTER spreads position/level/pan instead)
                nextOnset += max(2, step)
            }
            // ---- grains ----
            var wl: Float = 0, wr: Float = 0
            var k = 0
            let newest = Double(wc - 1)
            while k < nAct {
                let g = act[k]
                let nn = gn[g]
                let q = gq[g]
                var dead = nn >= Double(glen[g])
                if !dead && (q > newest - 6 || q < Double(max(0, wc - n + 8))) { dead = true; killed += 1 }
                if dead { act[k] = act[nAct - 1]; nAct -= 1; freeList[nFree] = g; nFree += 1; continue }
                // window (source-time coordinate u: 0 oldest … 1 newest)
                var u = Float(nn) * ginvL[g]
                if grev[g] != 0 && DLLab.granOrder == 0 { u = 1 - u }
                var w: Float = 1
                let a = u * gfi[g]
                if a < 1 { w = smooth(a) }
                let b = (1 - u) * gfo[g]
                if b < 1 { w *= smooth(b) }
                let src = gsrc[g]
                let sl: Float, srr: Float
                if src == 0 { sl = hermite(rawL, q); srr = hermite(rawR, q) }
                else if src == 1 { sl = hermite(aaL, q); srr = hermite(aaR, q) }
                else { sl = hermite(bbL, q); srr = hermite(bbR, q) }
                wl += sl * w * ggl[g]; wr += srr * w * ggr[g]
                gq[g] = q + gstep[g]; gn[g] = nn + 1
                k += 1
            }
            wetL[i] = dlGuard(wl); wetR[i] = dlGuard(wr)
            // ---- feedback bus (the grains' own output re-enters the history) ----
            dlSmooth(&fbS, fbT, 0.002)
            var fl = lpFL.lp(wl, dampK), fr = lpFR.lp(wr, dampK)
            fl -= hpFL.lp(fl, hpK); fr -= hpFR.lp(fr, hpK)
            fbL = rvFlush(dlTapeCurve(fl * fbS)); fbR = rvFlush(dlTapeCurve(fr * fbS))
            // ---- write the history (+ band-limited copies for upward reads) ----
            if !frozen {
                let xl = inL[i] + fbL, xr = inR[i] + fbR
                let w0 = wc & mask
                rawL[w0] = xl; rawR[w0] = xr
                let a1 = aaA2L.run(aaA1L.run(xl)), a2 = aaA2R.run(aaA1R.run(xr))
                aaL[w0] = a1; aaR[w0] = a2
                bbL[w0] = aaB2L.run(aaB1L.run(a1)); bbR[w0] = aaB2R.run(aaB1R.run(a2))
                wc += 1
            }
        }
        own += frames
    }

    private func spawnGrain(L: Double, c0: Double, sc: Double, wid: Float, pIdx: Int, revP: Float, shapeA: Float, gGrain: Float,
                            frac: Double, margin: Double, cap: Double, music: DLMusic) {
        guard nFree > 0 else { dropped += 1; return }
        // direction: deterministic Bresenham accumulator, randomised as SCATTER rises
        var rev = false
        if Double(rng.unit()) < sc * 0.9 { rev = rng.unit() < revP }
        else { revAcc += revP; if revAcc >= 1 { revAcc -= 1; rev = true } }
        let semis = nextSemis(pIdx, music)
        let r = pow(2, semis / 12)
        // position: centre age with temporal spray, clamped so the grain never reads closer than `margin` to the write head
        let spray = sc > 0 ? pow(sc, 1.6) * 0.6 * sr : 0
        var c = c0 + Double(rng.next()) * spray
        let span = r * L                                          // source samples covered
        let cMin = margin + (rev ? (1 + r) * L / 2 : max(0, r - 1) * L / 2) + (frozen ? span / 2 : 0)
        let cMax = cap - (1 + r) * L / 2
        c = min(max(c, cMin), max(cMin, cMax))
        let wNow = Double(wc) - frac
        let q0: Double, step: Double
        if !rev {
            q0 = wNow - c - (r - 1) * L / 2
            step = r
        } else {
            q0 = (wNow + L / 2 - c) + r * L / 2
            step = -r
        }
        let g = freeList[nFree - 1]; nFree -= 1
        act[nAct] = g; nAct += 1
        gq[g] = q0 + step * frac; gstep[g] = step; gn[g] = frac
        glen[g] = Float(L); ginvL[g] = Float(1 / L); grev[g] = rev ? 1 : 0
        let minFin = Float(min(0.5, 0.002 * sr / L))
        let fin = max(minFin, Float(0.5) * powf(1 - shapeA, 1.5))
        gfi[g] = 1 / fin; gfo[g] = 1 / max(0.02, 1 - fin)
        gsrc[g] = r <= 1.15 ? 0 : (r <= 2.3 ? 1 : 2)
        // stereo scatter + level spread
        let pan = Float(rng.next()) * wid
        let (gl, gr) = dlPan(pan)
        let lv = Float(1 + sc * 0.35 * Double(rng.next()))
        ggl[g] = gl * gGrain * lv; ggr[g] = gr * gGrain * lv
        spawned += 1
    }
}
