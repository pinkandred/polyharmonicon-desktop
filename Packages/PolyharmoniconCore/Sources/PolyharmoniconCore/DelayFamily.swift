import Foundation

// ------------------------------------------------------------
//  Slot-level wrapper of the delay family: dry/wet law, engine switching with a crossfade, chunked processing.
//  Engines write WET only. Allocation happens in init / prepare(mode:) (main thread) — never in process().
//
//  MIX law (all six): wet = min(1, 2·mix), dry = min(1, 2·(1−mix)).  Dry stays at unity up to 50 %, then fades; the wet
//  level rises to the dry level by 50 % and stays. (The first delay used a plain linear crossfade, so MIX 50 % was 6 dB
//  down on both — echoes only reach the dry level at 100 %, where the dry is gone.)
// ------------------------------------------------------------
public final class PHDelayFamily {
    public let sampleRate: Double
    private var engines: [PHDelayEngine?] = [nil, nil, nil, nil, nil, nil]
    private let mem = RVMemory()
    private let chunk = 512
    private let inL: UnsafeMutablePointer<Float>, inR: UnsafeMutablePointer<Float>
    private let zero: UnsafeMutablePointer<Float>
    private let wL: UnsafeMutablePointer<Float>, wR: UnsafeMutablePointer<Float>
    private let aL: UnsafeMutablePointer<Float>, aR: UnsafeMutablePointer<Float>
    private let eg: UnsafeMutablePointer<Float>                  // per-engine output gain (crossfade state)
    private var mixSm: Float = 0
    private var primed = false
    /// The slot was (re)activated: start at the MIX it is set to instead of fading from a stale value.
    public func rearm() { primed = false }

    public init(sampleRate: Double) {
        self.sampleRate = max(8000, sampleRate)
        inL = mem.floats(chunk); inR = mem.floats(chunk); zero = mem.floats(chunk)
        wL = mem.floats(chunk); wR = mem.floats(chunk); aL = mem.floats(chunk); aR = mem.floats(chunk)
        eg = mem.floats(6)
    }

    /// Main-thread only: allocate the engine for `mode` (an id of `dlFamilyModeIds`) if it does not exist yet.
    public func prepare(mode: String) {
        let c = dlFamilyCode(mode)
        guard c >= 0, engines[c] == nil else { return }
        switch c {
        case 0: engines[c] = DLTapeEngine(sampleRate: sampleRate)
        case 1: engines[c] = DLMultiTapEngine(sampleRate: sampleRate)
        case 2: engines[c] = DLSlapEngine(sampleRate: sampleRate)
        case 3: engines[c] = DLReverseEngine(sampleRate: sampleRate)
        case 4: engines[c] = DLPitchEngine(sampleRate: sampleRate)
        default: engines[c] = DLGranEngine(sampleRate: sampleRate)
        }
    }

    /// Latency (samples) between an input event and the earliest wet sound it can cause, for the lab and the readouts.
    public func latencySamples(mode: String) -> Int { engines[dlFamilyCode(mode)]?.latencySamples ?? 0 }

    /// GRANULAR statistics since the engine was last reset (grains started, starts refused because the pool was full, grains stopped at the write head), active grains.
    public func granularStats() -> (started: Int, refused: Int, stopped: Int, active: Int) {
        guard let e = engines[5] as? DLGranEngine else { return (0, 0, 0, 0) }
        return (e.stats.0, e.stats.1, e.stats.2, e.activeGrains)
    }

    /// In place on the stereo pair: out = dry·dryGain + wet·wetGain.
    public func process(mode: String, P: (FXParam) -> Double, synced: Bool, bpm: Int, music: DLMusic,
                        outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>, frames: Int) {
        let active = dlFamilyCode(mode)
        let mixTarget = Float(rvClamp(P(.mix), 0, 100) / 100)
        if !primed { mixSm = mixTarget; primed = true }
        let fadeK = Float(1.0 / (0.040 * sampleRate))
        let mixK: Float = 0.0015
        var done = 0
        var ctx = DLContext(sr: sampleRate, bpm: Double(max(20, bpm)), synced: synced, music: music)
        while done < frames {
            let f = min(chunk, frames - done)
            ctx.music.sampleTime = music.sampleTime + Int64(done)
            for i in 0..<f {
                aL[i] = 0; aR[i] = 0
                let a = outL[done + i], b = outR[done + i]
                inL[i] = a.isFinite ? a : 0; inR[i] = b.isFinite ? b : 0       // a NaN/Inf may never reach an engine (or the dry path)
            }
            for c in 0..<6 {
                let target: Float = c == active ? 1 : 0
                var g = eg[c]
                if g == 0 && target == 0 { continue }
                guard let e = engines[c] else { continue }
                let src: UnsafePointer<Float> = c == active ? UnsafePointer(inL) : UnsafePointer(zero)
                let srcR: UnsafePointer<Float> = c == active ? UnsafePointer(inR) : UnsafePointer(zero)
                e.process(ctx: ctx, P: P, inL: src, inR: srcR, wetL: wL, wetR: wR, frames: f)
                for i in 0..<f {
                    if g < target { g = min(target, g + fadeK) } else if g > target { g = max(target, g - fadeK) }
                    aL[i] += wL[i] * g * e.trim; aR[i] += wR[i] * g * e.trim
                }
                eg[c] = g
                if g == 0 && target == 0 { e.reset() }                       // fully faded out: next visit starts silent
            }
            for i in 0..<f {
                mixSm += (mixTarget - mixSm) * mixK
                if abs(mixTarget - mixSm) < 1e-3 { mixSm = mixTarget }          // endpoints are EXACT: MIX 100 never keeps a trace of dry
                var wl = aL[i], wr = aR[i]
                if !wl.isFinite { wl = 0 }; if !wr.isFinite { wr = 0 }
                let wetG = min(1, 2 * mixSm), dryG = min(1, 2 * (1 - mixSm))
                outL[done + i] = inL[i] * dryG + wl * wetG
                outR[done + i] = inR[i] * dryG + wr * wetG
            }
            done += f
        }
    }
}
