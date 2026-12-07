import Foundation
import PolyharmoniconCore

// Full-voice measurements through the instrument's real VoicePool (scheduler, allocation, both voices), captured from
// the track bus before insert FX.

struct Knobs { var wave = 0.0, oct = 50.0, cut = 84.0, res = 20.0, att = 8.0, dec = 55.0, sus = 45.0, rel = 40.0 }

func resolveKnobs(_ o: Knobs, detune: Double) -> SubOscParams {
    var s = SubOscParams()
    s.type = Int(floor(o.wave / 26)) % 4
    s.octMult = pow(2.0, Double(Int(floor(o.oct / 20)) - 2))
    s.detune = detune
    s.cutoff = o.cut / 100; s.resonance = o.res / 100
    s.attack = 0.005 + (o.att / 100) * 0.5
    s.decay = 0.05 + (o.dec / 100) * 1.5
    s.sustain = o.sus / 100
    s.release = 0.05 + (o.rel / 100) * 2
    return s
}

nonisolated(unsafe) var bankCache: [String: WaveBank] = [:]
func cachedBank(_ wt: Wavetable, _ o: WaveBankOptions, key: String) -> WaveBank {
    if let b = bankCache[key] { return b }
    let b = WaveBank(wt, options: o); bankCache[key] = b; return b
}

/// A WAVE patch as AppState would stamp it onto the two chains.
struct WPatch {
    var table: Wavetable
    var tableKey = "t"
    var model = 2                              // 0 classic bank + classic voice, 2 new
    var bankOptions = WaveBankOptions()
    var o1 = Knobs(), o2 = Knobs(cut: 80)
    var table2: Wavetable? = nil
    var scan1 = 0.3, scan2 = 0.3
    var morph: Float = 0.0
    var unison = 0.25, motion = 0.0, motionHz = 0.35, motionRatio = 0.0
    var scanEnv = 0.0, velScan = 0.0, character = 0.0
    var env = 50.0, fdec = 0.0, velF = 0.0, velA = 100.0      // FILT page: ENV 50 = filter static
    func params() -> (SubOscParams, SubOscParams) {
        var out: [SubOscParams] = []
        for i in 0..<2 {
            var s = resolveKnobs(i == 0 ? o1 : o2, detune: (i == 1 && model == 0) ? 1.01 : 1.0)
            let envOct = (env - 50) / 50 * 5
            s.fenvOct = abs(envOct) < 0.1 ? 0 : envOct
            s.fenvDecay = fdec < 2 ? -1.0 : 0.05 + fdec / 100 * 3
            s.velToFilt = velF / 100; s.velToAmp = velA / 100
            s.oscType = 1
            let t = i == 0 ? table : (table2 ?? table)
            s.scan = i == 0 ? scan1 : scan2
            s.unison = unison
            s.wtMotion = abs(motion) < 0.04 ? 0 : motion
            s.wtMotionHz = motionHz
            if model == 0 { s.wt = WavetableData(t) }
            else {
                s.voiceModel = 2
                s.wb = cachedBank(t, bankOptions, key: tableKey + "\(i)" + "\(bankOptions.morph)\(bankOptions.alignPhase)\(bankOptions.flatLoudness)\(bankOptions.levelsPerOctave)\(bankOptions.zone)\(bankOptions.cubic)\(bankOptions.loudnessRefHz)" + (i == 1 && table2 != nil ? "b" : ""))
                s.wvScanEnv = scanEnv; s.wvVelScan = velScan; s.wvCharacter = character; s.wvMotionRatio = motionRatio
            }
            out.append(s)
        }
        return (out[0], out[1])
    }
}

struct NoteEv { var at: Double; var freq: Double; var level: Double = 0.8; var len: Double? = 0.8; var pan: Float = 0 }

func renderPool(_ patch: WPatch, _ notes: [NoteEv], seconds: Double, block: Int = 256, rate: Double = fs,
                pool existing: VoicePool? = nil, side: UnsafeMutablePointer<[Float]>? = nil,
                tweak: ((VoicePool, Int) -> Void)? = nil) -> [Float] {
    let pool = existing ?? VoicePool(maxVoices: 16)
    if existing == nil { pool.sampleRate = rate }
    pool.setMorph([Float](repeating: patch.morph, count: 8))
    var out = [Float](); out.reserveCapacity(Int(seconds * rate) + block)
    pool.labPreFXTap = { t, bus in if t == 0 { out.append(contentsOf: bus) } }
    let (p1, p2) = patch.params()
    let start = pool.sampleTime()
    var gid = 1000
    for n in notes {
        gid += 1
        let r = TriggerReq(freq: n.freq, level: n.level, track: 0, p1: p1, p2: p2, gateId: n.len == nil ? 0 : gid, pan: n.pan)
        pool.schedule(.trig(r), at: start + Int64(n.at * rate))
        if let l = n.len { pool.schedule(.off(gid), at: start + Int64((n.at + l) * rate)) }
    }
    var l = [Float](repeating: 0, count: block), r = [Float](repeating: 0, count: block)
    let blocks = Int(seconds * rate) / block
    for b in 0..<blocks {
        tweak?(pool, b)
        pool.render(left: &l, right: &r, frames: block)
    }
    pool.labPreFXTap = nil
    return out
}

func energyAbove(_ x: [Float], _ hz: Double, from a: Int, to b: Int) -> Double {
    let ps = powerSpectrum(x, from: a, to: b, n: 8192)
    var hi = 0.0, all = 0.0
    for k in 1..<ps.count { all += ps[k]; if Double(k) * fs / 8192 >= hz { hi += ps[k] } }
    return 10 * log10(max(hi, 1e-30) / max(all, 1e-30))
}
func centroid(_ x: [Float], from a: Int, to b: Int) -> Double {
    let ps = powerSpectrum(x, from: a, to: b, n: 8192)
    var num = 0.0, den = 0.0
    for k in 1..<ps.count { let f = Double(k) * fs / 8192; num += f * ps[k]; den += ps[k] }
    return num / max(den, 1e-30)
}
func monoLufs(_ x: [Float]) -> Double { lufs(x, x) }
