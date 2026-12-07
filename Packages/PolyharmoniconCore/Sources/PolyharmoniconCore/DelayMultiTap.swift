import Foundation

// ============================================================
//  MULTI-TAP — precise rhythmic / spatial structures. Fully clean digital: no filtering, no saturation, no modulation.
//  linux/DELAY_DSP_RESEARCH.md §4.
//
//  Architecture: a WRITE-AHEAD scheduler. Every input sample is added, at the moment it arrives, into the output ring at
//  each tap's future position (with that tap's gain and pan). A tap is therefore an *event* placed on the timeline when the
//  sound is played, not a read position that chases the current setting:
//    · changing TIME / PATTERN / SHAPE never repitches or smears the echoes already on their way (they keep the tempo they
//      were played at, new sounds adopt the new one),
//    · tap times are exact integer samples (a tempo-synced pattern lands on the grid to < 0.5 sample),
//    · cost is N adds per sample, independent of time.
//  Feedback is around the WHOLE pattern: the sum that enters the pattern is also scheduled once at the pattern's length, so
//  the pattern as a whole repeats (period = last tap) instead of every tap smearing into a comb.
//  PATTERN picks a rhythmic structure from a small curated set, TAPS how many of its events are used, SHAPE the level
//  contour, SWING nudges off-beats, WIDTH places taps (alternating / two voices of a polyrhythm).
// ============================================================

public enum DLPatterns {
    /// Event times (in steps) of a pattern, first 16 events, plus the voice (0/1) of each event for polyrhythms.
    public static func events(_ idx: Int) -> (t: [Double], v: [Int]) {
        var t = [Double](), v = [Int]()
        func cum(_ dts: [Double]) { var a = 0.0; for d in dts { a += d; t.append(a); v.append(0) } }
        switch idx {
        case 0: for i in 1...16 { t.append(Double(i)); v.append(0) }                                            // EVEN
        case 1: for i in 1...16 { t.append(1.5 * Double(i)); v.append(0) }                                      // DOTTED
        case 2: cum([3, 3, 2, 3, 3, 2, 3, 3, 2, 3, 3, 2, 3, 3, 2, 3])                                          // TRESILLO 3+3+2
        case 3: cum([3, 3, 4, 2, 4, 3, 3, 4, 2, 4, 3, 3, 4, 2, 4, 3])                                          // SON CLAVE 3-2 (0 3 6 10 12 | 16 …)
        case 4:                                                                                                  // 3 : 4 (voice 0 every 4 steps, voice 1 every 3)
            var ev: [(Double, Int)] = []
            for k in 1...6 { ev.append((4 * Double(k), 0)) }
            for k in 1...8 { ev.append((3 * Double(k), 1)) }
            ev.sort { $0.0 < $1.0 || ($0.0 == $1.0 && $0.1 < $1.1) }
            for e in ev.prefix(16) { t.append(e.0); v.append(e.1) }
        case 5:                                                                                                  // 5 : 4
            var ev: [(Double, Int)] = []
            for k in 1...6 { ev.append((4 * Double(k), 0)) }
            for k in 1...6 { ev.append((5 * Double(k), 1)) }
            ev.sort { $0.0 < $1.0 || ($0.0 == $1.0 && $0.1 < $1.1) }
            for e in ev.prefix(16) { t.append(e.0); v.append(e.1) }
        case 6: cum((0..<16).map { 4 * pow(0.82, Double($0)) })                                                 // ACCEL: intervals shrink 18 % each
        case 7: cum((0..<16).map { 1 * pow(1.22, Double($0)) })                                                 // DECEL
        case 8: cum((0..<16).map { max(0.25, 4 * pow(0.70, Double($0))) })                                      // BOUNCE: a ball losing energy
        case 9: cum([0.5, 0.5, 1, 1.5, 2.5, 4, 6.5, 10.5, 17])                                                  // GOLDEN: Fibonacci spacing
        case 10: cum((0..<16).map { $0 % 2 == 0 ? 1.3333333 : 0.6666667 })                                      // SWUNG: triplet shuffle
        default: cum([1.5, 0.5, 1, 2, 0.5, 1.5, 1, 0.5, 2, 1, 1.5, 0.5, 1, 2, 1, 0.5])                         // SCATTER: fixed pseudo-random
        }
        return (t, v)
    }
    /// How many events a pattern has before it is no longer musical.
    public static func maxTaps(_ idx: Int) -> Int { idx == 9 ? 9 : 16 }
}

final class DLMultiTapEngine: PHDelayEngine {
    let sr: Double
    let mem = RVMemory()
    let n: Int, mask: Int
    let accL: UnsafeMutablePointer<Float>, accR: UnsafeMutablePointer<Float>, fbA: UnsafeMutablePointer<Float>
    var w = 0
    var unitSm = 0.0
    var primed = false
    // per-tap smoothed gains and pans (16 slots); times are recomputed per chunk
    let gain: UnsafeMutablePointer<Float>         // [16] smoothed level
    let tgain: UnsafeMutablePointer<Float>        // [16] target
    let panL: UnsafeMutablePointer<Float>, panR: UnsafeMutablePointer<Float>   // [16] smoothed pan gains (multiplied by gain at use)
    let tpL: UnsafeMutablePointer<Float>, tpR: UnsafeMutablePointer<Float>
    let tsamp: UnsafeMutablePointer<Int>          // [16] tap delay in samples
    var nTaps = 0
    var cycle = 1                                  // feedback tap delay (samples)
    var fbS: Float = 0
    var dampLP = DLOnePole(), dampHP = DLOnePole()
    var dampLPR = DLOnePole(), dampHPR = DLOnePole()
    var fbHPk: Float
    let patT: UnsafeMutablePointer<Double>, patV: UnsafeMutablePointer<Int>, patN: UnsafeMutablePointer<Int>   // the 12 patterns, built once in init (no allocation per block)
    let ttBuf: UnsafeMutablePointer<Double>
    static let patternCount = 12

    init(sampleRate: Double) {
        sr = max(8000, sampleRate)
        n = rvPow2(Int(sr * 5.0) + 16); mask = n - 1
        accL = mem.floats(n); accR = mem.floats(n); fbA = mem.floats(n)
        gain = mem.floats(16); tgain = mem.floats(16); panL = mem.floats(16); panR = mem.floats(16); tpL = mem.floats(16); tpR = mem.floats(16)
        tsamp = mem.ints(16)
        fbHPk = DLOnePole.k(40, sampleRate)
        patT = UnsafeMutablePointer<Double>.allocate(capacity: 12 * 16); patT.initialize(repeating: 0, count: 12 * 16)
        patV = mem.ints(12 * 16); patN = mem.ints(12); ttBuf = UnsafeMutablePointer<Double>.allocate(capacity: 16); ttBuf.initialize(repeating: 0, count: 16)
        super.init()
        for p in 0..<12 {
            let e = DLPatterns.events(p)
            patN[p] = min(16, e.t.count)
            for i in 0..<min(16, e.t.count) { patT[p * 16 + i] = e.t[i]; patV[p * 16 + i] = e.v[i] }
        }
    }
    deinit { patT.deallocate(); ttBuf.deallocate() }

    override func reset() {
        accL.update(repeating: 0, count: n); accR.update(repeating: 0, count: n); fbA.update(repeating: 0, count: n)
        gain.update(repeating: 0, count: 16); w = 0; primed = false; fbS = 0
        dampLP.reset(); dampHP.reset(); dampLPR.reset(); dampHPR.reset()
    }

    /// Recompute the tap table for this chunk.
    private func design(_ P: (FXParam) -> Double, _ ctx: DLContext) {
        let pat = DLMap.patternIndex(P(.pattern))
        var count = min(DLMap.tapCount(P(.taps)), DLPatterns.maxTaps(pat))
        count = min(count, patN[pat])
        var unit = DLMap.timeSeconds(mode: "multitap2", knob: P(.time), synced: ctx.synced, bpm: ctx.bpm)
        let firstTime = !primed
        if firstTime { unitSm = unit; primed = true }
        unitSm += (unit - unitSm) * 0.2           // a swept TIME is slewed (≈ 4 chunks) so a continuous input is not torn; a sync change lands within ~20 ms
        unit = unitSm
        let swing = rvClamp(P(.swing), 0, 100) / 100 * 0.3333
        // positions in steps with swing on the odd (off-beat) integer positions
        let tt = ttBuf
        for i in 0..<count {
            var t = patT[pat * 16 + i]
            let r = t.rounded()
            if abs(t - r) < 1e-6, Int(r) % 2 != 0 { t += swing }
            tt[i] = t
        }
        // keep the whole pattern inside the ring: taps beyond 4.5 s are dropped (never rescaled — that would break the grid)
        while count > 1 && tt[count - 1] * unit > 4.5 { count -= 1 }
        nTaps = count
        // shape: d > 0 fades, d < 0 swells
        let d = (rvClamp(P(.shape), 0, 100) - 50) / 50
        let width = Float(rvClamp(P(.width), 0, 100) / 100)
        let poly = pat == 4 || pat == 5
        for i in 0..<count {
            let x = count > 1 ? Double(i) / Double(count - 1) : 0
            let g = d >= 0 ? exp(-d * 2.6 * x) : exp(-(-d) * 2.6 * (1 - x))
            tgain[i] = Float(0.85 * g)
            // placement: alternate sides (voice sides for polyrhythms), width scales the offset; mono at 0
            let side: Float = poly ? (patV[pat * 16 + i] == 0 ? -1 : 1) : (i % 2 == 0 ? -1 : 1)
            let (gl, gr) = dlPan(side * width * 0.9)
            tpL[i] = gl * 0.7071; tpR[i] = gr * 0.7071
            tsamp[i] = max(1, min(n - 8, Int((tt[i] * unit * sr).rounded())))
        }
        for i in count..<16 { tgain[i] = 0 }
        if firstTime { for i in 0..<16 { gain[i] = tgain[i] } }
        cycle = count > 0 ? tsamp[count - 1] : 1
    }

    override func process(ctx: DLContext, P: (FXParam) -> Double,
                          inL: UnsafePointer<Float>, inR: UnsafePointer<Float>,
                          wetL: UnsafeMutablePointer<Float>, wetR: UnsafeMutablePointer<Float>, frames: Int) {
        design(P, ctx)
        let fbT = Float(rvClamp(P(.fback), 0, 100) / 100) * 0.95
        let damp = rvClamp(P(.damp), 0, 100) / 100
        let useDamp = damp > 0.005
        let dampK = DLOnePole.k(20000 * pow(0.04, damp), sr)
        let gk: Float = 0.002
        let cnt = nTaps
        for i in 0..<frames {
            dlSmooth(&fbS, fbT, 0.001)
            // what re-enters the pattern (the whole pattern recirculates)
            var fbv = fbA[w]; fbA[w] = 0
            if useDamp { fbv = dampLP.lp(fbv, dampK) }
            fbv -= dampHP.lp(fbv, fbHPk)
            fbv = rvFlush(fbv)
            let m = (inL[i] + inR[i]) * 0.70710678 + fbv * fbS
            for t in 0..<cnt {
                gain[t] += (tgain[t] - gain[t]) * gk
                let g = gain[t] * m
                let p = (w + tsamp[t]) & mask
                accL[p] += g * tpL[t]
                accR[p] += g * tpR[t]
            }
            for t in cnt..<16 where gain[t] != 0 { gain[t] += (0 - gain[t]) * gk; if gain[t] < 1e-9 { gain[t] = 0 } }
            fbA[(w + cycle) & mask] += m
            wetL[i] = accL[w]; wetR[i] = accR[w]
            accL[w] = 0; accR[w] = 0
            w = (w + 1) & mask
        }
    }
}
