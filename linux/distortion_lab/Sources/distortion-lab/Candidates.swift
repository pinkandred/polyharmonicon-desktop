import Foundation

// Candidate mechanisms, run through the same measurements as the shipping code. Each makes a stateful per-sample ticker at the OVERSAMPLED rate;
// `candProc` wraps one into a Proc (mono whole-array) with the chosen oversampling factor.

func candProc(rate: Double = 48000, factor: Int = 4, pre: ((Double) -> Double)? = nil, post: ((Double) -> Double)? = nil,
              make: @escaping (Double) -> ((Double) -> Double)) -> Proc {
    { xf in
        let x = xf.map { Double($0) }
        let tick = make(rate * Double(factor))
        let a = pre != nil ? x.map { pre!($0) } : x
        let y = oversampled(a, factor: factor, tick)
        return (post != nil ? y.map { post!($0) } : y).map { Float($0) }
    }
}

// ============================ TAPE ============================
/// Insert tape saturation candidates. All: record emphasis (FOCUS) → [dead zone (under-bias)] → saturating medium curve (KNEE) → exact inverse emphasis.
struct TapeParams {
    var driveDB = 0.0        // record level re reference (reference peak = 0.1 ≈ −20 dBFS)
    var knee = 2.4           // curve sharpness p (SR-1: 2.44 @15 ips)
    var sat = 7.0            // saturation level relative to the reference peak (SR-1: 7.15)
    var bias = 0.0           // −1 starved … 0 nominal … +1 over-biased
    var focus = 0.0          // −1 LF-first … 0 HF-first (SR-1-like) … see makeTape
    var emphasis = true
    var dynHF = false        // level-dependent HF loss (self-erasure) candidate
}
func makeTape(_ P: TapeParams) -> (Double) -> ((Double) -> Double) {
    { fs in
        // emphasis: HF first-order lead (zero 5 kHz → pole 30 kHz) scaled by (1+focus)/..., LF shelf scaled by -focus
        let hfAmt = P.emphasis ? max(0, 1 - max(0, -P.focus)) : 0, lfAmt = P.emphasis ? max(0, -P.focus) : 0
        var pre = [BQ](), post = [BQ]()
        if hfAmt > 0 { let g = 15.0 * hfAmt; pre.append(BQ.highShelf(6500, g, fs)); post.append(BQ.highShelf(6500, -g, fs)) }
        if lfAmt > 0 { let g = 9.0 * lfAmt; pre.append(BQ.lowShelf(90, g, fs)); post.append(BQ.lowShelf(90, -g, fs)) }
        let under = max(0, -P.bias), over = max(0, P.bias)
        let p = P.knee + 1.2 * over
        let d = 0.35 * under                       // dead-zone width, in reference peaks
        var hfCut = BQ.highShelf(9000, -6 * over, fs)
        let g = 0.1 * pow(10, P.driveDB / 20)       // reference peak 0.1
        var env = 0.0; let envK = 1 - exp(-1 / (0.004 * fs))
        var lpDyn = 0.0
        return { x in
            var v = x / 0.1                          // in reference units
            for i in pre.indices { v = pre[i].run(v) }
            v *= pow(10, P.driveDB / 20)
            if d > 0 { let a = abs(v); v = v * (a * a / (a * a + d * d)) }
            var y = softCurve(v, s: P.sat, p: p)
            if P.dynHF { env += envK * (abs(y) - env); let k = 1 - exp(-2 * Double.pi * (16000 / (1 + 0.45 * env * env)) / fs); lpDyn += k * (y - lpDyn); y = lpDyn }
            y /= pow(10, P.driveDB / 20)
            for i in post.indices { y = post[i].run(y) }
            if over > 0 { y = hfCut.run(y) }
            _ = g
            return y * 0.1
        }
    }
}

// ============================ DISTORTION ============================
/// D1 baseline: tanh (the first SOFT CLIP). D2: Tube-Screamer-like — the clipped path is high-passed so bass stays in the dry path. D3: op-amp hard clip with a gain-stage
/// band-pass and a post diode RC. D4: two cascaded soft stages with interstage high-pass (big-fuzz-ish smoothness). D5: split-band "tight".
struct DistParams { var driveDB = 20.0; var tightHz = 0.0; var toneHz = 6000.0; var hard = 0.0; var asym = 0.0 }
func makeDist(_ kind: Int, _ P: DistParams) -> (Double) -> ((Double) -> Double) {
    { fs in
        let g = pow(10, P.driveDB / 20)
        switch kind {
        case 1:  // tanh
            return { tanh($0 * g) }
        case 2:  // TS-like: x + clip(hp(x)*g) with a mid hump; the clip is diode-ish soft
            var hp = BQ.hp(max(20, 400 + P.tightHz), 0.7, fs), hp2 = BQ.hp(20, 0.7, fs), lp = BQ.lp(P.toneHz, 0.7, fs)
            var pk = BQ.peak(720, 6, 0.8, fs)
            return { x in
                let c = pk.run(hp.run(x)) * g
                let clipped = tanh(c * 0.8) * 0.9 / 0.8 * 0.8
                return lp.run(hp2.run(x * 0.5 + clipped * 0.5)) }
        case 3:  // op-amp hard clip (asymmetric optional) with gain stage pole at ~600 Hz and diode RC low-pass after
            var hp = BQ.hp(max(30, 150 + P.tightHz), 0.7, fs), lpPre = BQ.lp(8000, 0.7, fs), lpPost = BQ.lp(P.toneHz, 0.7, fs)
            return { x in
                let v = lpPre.run(hp.run(x)) * g
                let a = 1 + P.asym
                let c = v >= 0 ? min(v * a, 1.0) : max(v, -1.0 / a)
                return lpPost.run(c * 0.6) }
        case 4:  // two cascaded soft stages, high-pass between them
            var hp1 = BQ.hp(max(25, 60 + P.tightHz), 0.7, fs), hpI = BQ.hp(180, 0.7, fs), hp3 = BQ.hp(25, 0.7, fs), lp = BQ.lp(P.toneHz, 0.7, fs)
            let g1 = pow(g, 0.5)
            return { x in
                var v = tanh(hp1.run(x) * g1)
                v = tanh(hpI.run(v) * g1 * 1.2)
                return lp.run(hp3.run(v) * 0.75) }
        default: // D5 split-band: low band lightly driven, upper band hard
            var lo = BQ.lp(max(60, 220 + P.tightHz), 0.7, fs), lo2 = BQ.lp(max(60, 220 + P.tightHz), 0.7, fs), lp = BQ.lp(P.toneHz, 0.7, fs)
            return { x in
                let l = lo.run(lo2.run(x)); let h = x - l
                return lp.run(tanh(l * g * 0.35) / (g * 0.35) * 0.5 + tanh(h * g) * 0.7) }
        }
    }
}
