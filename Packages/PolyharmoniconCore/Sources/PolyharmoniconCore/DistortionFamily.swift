import Foundation

// ------------------------------------------------------------
//  Slot-level wrapper of the distortion family: dry/wet law, a latency-matched dry path, engine switching with a cross-fade, chunked processing.
//  Engines write WET only. Allocation happens in init / prepare(mode:) (main thread) — never in process().
//
//  MIX law: out = dry·(1−m) + wet·m, where `dry` is the input delayed by the engine's own latency (oversampling filter) so the blend never combs.
//  m reaches 0 and 1 EXACTLY (the smoother snaps within 1e-3): MIX 0 is the delayed dry signal, MIX 100 is the processed signal and nothing else.
// ------------------------------------------------------------
public final class PHDistortionFamily {
    public let sampleRate: Double
    private var engines: [DSEngine?] = [nil, nil, nil, nil]
    private let mem = RVMemory()
    private let chunk = DSOversampler.chunk
    private let inL: UnsafeMutablePointer<Float>, inR: UnsafeMutablePointer<Float>
    private let wL: UnsafeMutablePointer<Float>, wR: UnsafeMutablePointer<Float>
    private let aL: UnsafeMutablePointer<Float>, aR: UnsafeMutablePointer<Float>
    private let dryL: UnsafeMutablePointer<Float>, dryR: UnsafeMutablePointer<Float>
    private let mixA: UnsafeMutablePointer<Float>
    private var eg: [Float] = [0, 0, 0, 0]
    private var dryW = 0
    private var mixSm: Float = 0
    private var primed = false
    /// The slot was (re)activated: start at the MIX it is set to instead of fading from a stale value.
    public func rearm() { primed = false }

    public init(sampleRate: Double) {
        self.sampleRate = max(8000, sampleRate)
        inL = mem.floats(chunk); inR = mem.floats(chunk); wL = mem.floats(chunk); wR = mem.floats(chunk); aL = mem.floats(chunk); aR = mem.floats(chunk)
        dryL = mem.floats(512); dryR = mem.floats(512); mixA = mem.floats(chunk)
    }

    /// Main-thread only: allocate the engine for `mode` (an id of `dsFamilyModeIds`) if it does not exist yet.
    public func prepare(mode: String) {
        let c = dsFamilyCode(mode)
        guard c >= 0, engines[c] == nil else { return }
        switch c {
        case 0: engines[c] = DSTapeEngine(sr: sampleRate)
        case 1: engines[c] = DSDistEngine(sr: sampleRate)
        case 2: engines[c] = DSFuzzEngine(sr: sampleRate)
        default: engines[c] = DSCrushEngine(sr: sampleRate)
        }
    }
    /// Samples between an input event and the same event in the wet (and dry) output.
    public func latencySamples(mode: String) -> Int { engines[dsFamilyCode(mode)]?.latency ?? 0 }

    /// In place. `r == nil`: a mono slot (channel 0 only); otherwise a stereo pair, each channel through its own engine state.
    public func process(mode: String, P: (FXParam) -> Double, l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>?, frames: Int) {
        let active = dsFamilyCode(mode)
        guard active >= 0, engines[active] != nil else { return }
        let stereo = r != nil
        let mixTarget = Float(rvClamp(P(.mix), 0, 100) / 100)
        if !primed {
            mixSm = mixTarget; primed = true
            for e in 0..<4 { eg[e] = e == active ? 1 : 0 }
            engines[active]?.rearm()
        }
        let fadeK = Float(1.0 / (0.020 * sampleRate))
        let mixK: Float = 0.0015
        var done = 0
        while done < frames {
            let f = min(chunk, frames - done)
            for i in 0..<f {
                let a = l[done + i]; let sa = a.isFinite ? a : 0
                inL[i] = sa; dryL[(dryW + i) & 511] = sa
                if let r { let b = r[done + i]; let sb = b.isFinite ? b : 0; inR[i] = sb; dryR[(dryW + i) & 511] = sb }
                aL[i] = 0; aR[i] = 0
                mixSm += (mixTarget - mixSm) * mixK
                if abs(mixTarget - mixSm) < 1e-3 { mixSm = mixTarget }
                mixA[i] = mixSm
            }
            for e in 0..<4 {
                let target: Float = e == active ? 1 : 0
                var g = eg[e]
                if g == 0 && target == 0 { continue }
                guard let eng = engines[e] else { continue }
                if g == 0 { eng.reset(); eng.rearm() }                                  // an engine waking up starts from silence, at its controls
                if e == active { eng.control(P) }
                eng.process(0, inL, wL, f)
                if stereo { eng.process(1, inR, wR, f) }
                let lat = eng.latency
                for i in 0..<f {
                    if g != target { g += max(-fadeK, min(fadeK, target - g)) }
                    let m = mixA[i], dI = (dryW + i - lat) & 511
                    aL[i] += g * (dryL[dI] * (1 - m) + wL[i] * m)
                    if stereo { aR[i] += g * (dryR[dI] * (1 - m) + wR[i] * m) }
                }
                eg[e] = g
            }
            for i in 0..<f { l[done + i] = aL[i]; if let r { r[done + i] = aR[i] } }
            dryW = (dryW + f) & 511
            done += f
        }
    }
}

// MARK: readouts (musician's units)

/// Value label for a distortion-family parameter (nil → plain percent).
public func dsValueLabel(mode: String, key: String, value v: Double, sr: Double = 48000) -> String? {
    func db(_ x: Double) -> String { String(format: "%+.0f dB", x.rounded() == 0 ? 0 : x) }          // never "-0 dB"
    switch key {
    case "LEVEL": return db(DSMap.levelDB(v))
    case "DRIVE":
        switch mode { case "tapesat2": return db(DSMap.tapeDriveDB(v)); case "dist2": return db(DSMap.distDriveDB(v)); case "crush2": return db(DSMap.crushDriveDB(v)); default: return nil }
    case "GAIN": return db(DSMap.fuzzGainDB(v))
    case "BIAS":
        let b = (v - 50) / 50
        if mode == "tapesat2" { return abs(b) < 0.04 ? "NOMINAL" : (b < 0 ? "UNDER \(Int(-b * 100))" : "OVER \(Int(b * 100))") }
        return abs(b) < 0.04 ? "NOMINAL" : (b < 0 ? "STARVED \(Int(-b * 100))" : "RICH \(Int(b * 100))")
    case "FOCUS": let f = (v - 50) / 50; return abs(f) < 0.04 ? "BALANCED" : (f < 0 ? "BASS \(Int(-f * 100))" : "TREBLE \(Int(f * 100))")
    case "KNEE": return String(format: "%.1f", DSMap.tapeKneeP(v))
    case "CLIP": return v < 20 ? "DIODE" : (v > 80 ? "HARD" : "\(Int(v))%")
    case "TIGHT": return String(format: "%.0f Hz", mode == "fuzz2" ? DSMap.fuzzTightHz(v) : DSMap.distTightHz(v))
    case "BITS": return String(format: "%.1f BIT", DSMap.crushBits(v))
    case "RATE": let r = DSMap.crushRateHz(v, sr: sr); return r >= 1000 ? String(format: "%.1f kHz", r / 1000) : String(format: "%.0f Hz", r)
    case "TONE": let t = v - 50; return abs(t) < 2 ? "FLAT" : (t < 0 ? "DARK \(Int(-t * 2))" : "BRIGHT \(Int(t * 2))")
    default: return nil
    }
}
