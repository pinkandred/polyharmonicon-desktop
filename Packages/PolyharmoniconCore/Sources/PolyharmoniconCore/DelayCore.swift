import Foundation

// ============================================================
//  Delay family — shared building blocks: TAPE ECHO · MULTI-TAP · SLAPBACK · REVERSE · PITCH SHIFT · GRANULAR
//  (mode ids "tape2" "multitap2" "slap2" "reverse2" "pitch2" "gran2").
//  Research, sources and the reason for every number: linux/DELAY_DSP_RESEARCH.md. Measurements: linux/delay_lab.
//
//  Real-time contract (same as the reverb family): everything is allocated in init / prepare(mode:) on the main thread
//  (raw pointers owned by `RVMemory`); `process` only does arithmetic on that memory — no allocation, no locks, no
//  Swift arrays in the sample loops, bounded work per sample. Recirculating state is flushed below 1e-20 so a tail never
//  decays into denormals; input is sanitised by the wrapper.
//
//  The first delay engine (`PHDelay`, ids pingpong / slapback / multitap) is untouched and keeps serving every old project.
// ============================================================

public let dlFamilyModeIds = ["tape2", "multitap2", "slap2", "reverse2", "pitch2", "gran2"]
@inline(__always) public func dlFamilyCode(_ mode: String) -> Int {
    switch mode {
    case "tape2": return 0; case "multitap2": return 1; case "slap2": return 2
    case "reverse2": return 3; case "pitch2": return 4; case "gran2": return 5
    default: return -1
    }
}

/// Musical state the engines may use. Everything here is *known* by the instrument (sequencer clock, project scale, the
/// notes it has just played) — nothing is inferred from audio inside an effect.
public struct DLMusic {
    public var sampleTime: Int64 = 0            // absolute render-clock sample of the first frame of this block
    public var running = false                  // the sequencer is playing (the grid anchor is meaningful)
    public var gridAnchor: Int64 = 0            // render-clock sample of a 16th-note boundary
    public var samplesPer16th: Double = 0       // 0 = not known (derive from bpm)
    public var scaleMask: Int = 0b0101_1010_1101  // bit i set = scale contains the semitone i above the root (default: natural minor)
    public var rootPC: Int = 0                  // project root pitch class
    public var refNote: Double = -1             // MIDI note of the most recent note on this track (−1 = none yet)
    public init() {}
}

/// Everything an engine needs besides audio and the 0…100 parameter getter.
public struct DLContext {
    public var sr: Double
    public var bpm: Double
    public var synced: Bool
    public var music: DLMusic                   // `music.sampleTime` already advanced to this chunk
    public init(sr: Double, bpm: Double, synced: Bool, music: DLMusic) { self.sr = sr; self.bpm = bpm; self.synced = synced; self.music = music }
    /// Samples per 16th note of the running clock (falls back to the bpm).
    @inline(__always) var samples16: Double { music.samplesPer16th > 1 ? music.samplesPer16th : sr * 60 / max(1, bpm) / 4 }
}

// ------------------------------------------------------------
//  Knob → physical quantity maps. Public so the lab, the tests and the readouts quote the numbers the engines use.
// ------------------------------------------------------------
public enum DLMap {
    @inline(__always) static func k(_ v: Double) -> Double { rvClamp(v, 0, 100) / 100 }
    @inline(__always) static func logMap(_ v: Double, _ lo: Double, _ hi: Double) -> Double { lo * pow(hi / lo, k(v)) }

    // ---- time (free) ----
    public static func tapeT1(_ v: Double) -> Double { logMap(v, 0.045, 0.70) }       // head-1 delay at the set tape speed; heads 2, 3 = 2×, 3×
    public static func tapeT1Range() -> (Double, Double) { (0.045, 1.0) }
    public static func tapUnit(_ v: Double) -> Double { logMap(v, 0.030, 0.50) }       // pattern step
    public static func slapT(_ v: Double) -> Double { logMap(v, 0.020, 0.200) }
    public static func reverseW(_ v: Double) -> Double { logMap(v, 0.080, 2.0) }
    public static func pitchT(_ v: Double) -> Double { logMap(v, 0.100, 1.0) }       // the shifter's 85 ms latency is taken out of the delay line, so TIME ≥ 100 ms
    public static func granPos(_ v: Double) -> Double { 4.0 * k(v) * k(v) }           // 0 … 4 s (centre of the grain's source segment, in the past)
    public static func granLen(_ v: Double) -> Double { logMap(v, 0.005, 0.800) }
    /// Overlap factor O (average number of simultaneous grains): rate = O / grain length.
    public static func granOverlap(_ v: Double) -> Double { logMap(v, 0.2, 16) }

    /// Allowed range of the synced time for each mode (the division is folded by octaves into it).
    public static func syncRange(_ mode: String) -> (Double, Double) {
        switch mode {
        case "tape2": return tapeT1Range()
        case "multitap2": return (0.030, 0.50)
        case "slap2": return (0.025, 0.180)
        case "reverse2": return (0.080, 2.0)
        case "pitch2": return (0.100, 1.0)
        case "gran2": return (0.0, 4.0)
        default: return (0.001, 2.0)
        }
    }
    public static func freeSeconds(_ mode: String, _ v: Double) -> Double {
        switch mode {
        case "tape2": return tapeT1(v); case "multitap2": return tapUnit(v); case "slap2": return slapT(v)
        case "reverse2": return reverseW(v); case "pitch2": return pitchT(v); case "gran2": return granPos(v)
        default: return 0.02 + k(v) * 0.68
        }
    }
    /// Time in seconds for a TIME knob value: free (ms law of the mode) or tempo-synced (division, folded into the mode's range).
    public static func timeSeconds(mode: String, knob v: Double, synced: Bool, bpm: Double) -> Double {
        guard synced else { return freeSeconds(mode, v) }
        var t = syncedDelaySeconds(syncDivFromKnob(v), bpm: Int(bpm.rounded()))
        let (lo, hi) = syncRange(mode)
        if lo > 0 { while t < lo && t < 8 { t *= 2 } }
        while t > hi && (lo <= 0 || t / 2 >= lo * 0.999) { t /= 2 }
        return t
    }

    // ---- TAPE ----
    public static let tapeHeadNames = ["1", "2", "3", "1+2", "2+3", "1+3", "1+2+3"]
    public static func tapeHeads(_ v: Double) -> Int { min(6, max(0, Int((k(v) * 6).rounded()))) }
    /// bit 0 = head 1 … bit 2 = head 3
    public static func tapeHeadMask(_ i: Int) -> Int { [1, 2, 4, 3, 6, 5, 7][min(6, max(0, i))] }
    public static func tapeFeedback(_ v: Double) -> Double { 1.16 * pow(k(v), 1.15) }            // loop gain before the loop's own losses

    // ---- MULTI-TAP ----
    public static let patternNames = ["EVEN", "DOTTED", "TRESILLO", "SON 3-2", "3 : 4", "5 : 4", "ACCEL", "DECEL", "BOUNCE", "GOLDEN", "SWUNG", "SCATTER"]
    public static func patternIndex(_ v: Double) -> Int { min(patternNames.count - 1, max(0, Int((k(v) * Double(patternNames.count - 1)).rounded()))) }
    public static func tapCount(_ v: Double) -> Int { 2 + Int((k(v) * 14).rounded()) }
    public static func shapeName(_ v: Double) -> String { v < 20 ? "RISE" : (v < 42 ? "SWELL" : (v < 58 ? "FLAT" : (v < 82 ? "FADE" : "DROP"))) }

    // ---- PITCH SHIFT DELAY ----
    public static let pitchDelayNames = ["OCT-", "5TH-", "4TH-", "3RD-", "3RD+", "4TH+", "5TH+", "OCT+", "OCT ±", "5TH ±"]
    public static let pitchDelaySemis: [Double] = [-12, -7, -5, -4, 4, 5, 7, 12, 12, 7]       // the last two: L up / R down by that interval
    public static let pitchDelaySemisR: [Double] = [-12, -7, -5, -4, 4, 5, 7, 12, -12, -5]    // right-channel interval (differs only for the two split settings)
    public static func pitchDelayIndex(_ v: Double) -> Int { min(9, max(0, Int((k(v) * 9).rounded()))) }
    public static let chainNames = ["FIXED", "STACK", "ALT"]
    public static func chainIndex(_ v: Double) -> Int { v < 34 ? 0 : (v < 67 ? 1 : 2) }

    // ---- GRANULAR DELAY (grain pitch) ----
    public static let grainPitchNames = ["OCT-", "5TH-", "4TH-", "UNISON", "4TH+", "5TH+", "OCT+", "OCT ±", "OCT SET", "5TH SET", "SCALE", "ARP ▲", "ARP ▼", "CHROMA"]
    public static func grainPitchIndex(_ v: Double) -> Int { min(13, max(0, Int((k(v) * 13).rounded()))) }
    /// Fixed intervals of the first seven stops (semitones).
    public static let grainPitchFixed: [Double] = [-12, -7, -5, 0, 5, 7, 12]
}

// ------------------------------------------------------------
//  Readouts: the musician's unit for each knob (nil = show a plain percentage)
// ------------------------------------------------------------
public func dlValueLabel(mode: String, key: String, value: Double, synced: Bool, bpm: Int) -> String? {
    func ms(_ t: Double) -> String { t >= 1 ? String(format: "%.2fs", t) : "\(Int((t * 1000).rounded()))ms" }
    func timeLabel() -> String {
        let t = DLMap.timeSeconds(mode: mode, knob: value, synced: synced, bpm: Double(bpm))
        if !synced { return ms(t) }
        let nd = nearestSyncDiv(seconds: t, bpm: bpm)
        return "\(syncDivName(nd)) · \(ms(t))"
    }
    switch (mode, key) {
    case (_, "TIME"):
        if mode == "gran2" && !synced && value < 1 { return "NOW" }
        return timeLabel()
    case ("tape2", "HEADS"): return DLMap.tapeHeadNames[DLMap.tapeHeads(value)]
    case ("multitap2", "PATTERN"): return DLMap.patternNames[DLMap.patternIndex(value)]
    case ("multitap2", "TAPS"): return "\(DLMap.tapCount(value))"
    case ("multitap2", "SHAPE"): return DLMap.shapeName(value)
    case ("multitap2", "SWING"): return "\(Int(value))%"
    case ("pitch2", "PITCH"): return DLMap.pitchDelayNames[DLMap.pitchDelayIndex(value)]
    case ("pitch2", "CHAIN"): return DLMap.chainNames[DLMap.chainIndex(value)]
    case ("gran2", "PITCH"): return DLMap.grainPitchNames[DLMap.grainPitchIndex(value)]
    case ("gran2", "GRAIN"):
        if synced {
            let nd = nearestSyncDiv(seconds: DLMap.granLen(value), bpm: bpm); return syncDivName(nd)
        }
        return ms(DLMap.granLen(value))
    case ("gran2", "DENS"):
        let o = DLMap.granOverlap(value)
        if synced {
            let nd = nearestSyncDiv(seconds: DLMap.granLen(50) / o, bpm: bpm); return "×" + String(format: "%.1f", o) + " " + syncDivName(nd)
        }
        return "×" + String(format: o < 10 ? "%.1f" : "%.0f", o)
    case ("gran2", "DIR"): return value < 4 ? "FWD" : (value > 96 ? "REV" : "\(Int(value))% REV")
    case ("gran2", "FREEZE"): return value >= 50 ? "ON" : "OFF"
    case ("slap2", "WIDTH"), ("reverse2", "WIDTH"), ("tape2", "WIDTH"), ("pitch2", "WIDTH"), ("multitap2", "WIDTH"), ("gran2", "WIDTH"): return nil
    default: return nil
    }
}

/// Mode-aware time readout used by the panel for delay-family TIME knobs.
public func dlTimeLabel(mode: String, knob: Double, synced: Bool, bpm: Int) -> String {
    dlValueLabel(mode: mode, key: "TIME", value: knob, synced: synced, bpm: bpm) ?? "—"
}

// ------------------------------------------------------------
//  Small DSP pieces
// ------------------------------------------------------------
/// Power-of-two ring with 4-point Hermite (Catmull-Rom) fractional read. `read(d)`: d samples behind the newest push (d ≥ 1).
struct DLRing {
    let buf: UnsafeMutablePointer<Float>
    let mask: Int
    var w = 0
    init(_ mem: RVMemory, capacity: Int) { let n = rvPow2(capacity + 8); buf = mem.floats(n); mask = n - 1 }
    var capacity: Int { mask + 1 }
    @inline(__always) mutating func push(_ x: Float) { buf[w] = x; w = (w + 1) & mask }
    @inline(__always) func read(_ d: Double) -> Float {
        let di = Int(d)
        let f = Float(d - Double(di))
        let i = w - 1 - di
        let ym1 = buf[(i + 1) & mask], y0 = buf[i & mask], y1 = buf[(i - 1) & mask], y2 = buf[(i - 2) & mask]
        let c1 = 0.5 * (y1 - ym1)
        let c2 = ym1 - 2.5 * y0 + 2 * y1 - 0.5 * y2
        let c3 = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1)
        return ((c3 * f + c2) * f + c1) * f + y0
    }
    @inline(__always) func readInt(_ d: Int) -> Float { buf[(w - 1 - d) & mask] }
    func clear() { buf.update(repeating: 0, count: mask + 1) }
}

/// RBJ biquad, transposed direct form II, Float state (flush on every update).
struct DLBiquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var z1: Float = 0, z2: Float = 0
    @inline(__always) mutating func run(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = rvFlush(b1 * x - a1 * y + z2)
        z2 = rvFlush(b2 * x - a2 * y)
        return y
    }
    mutating func reset() { z1 = 0; z2 = 0 }
    private mutating func set(_ nb0: Double, _ nb1: Double, _ nb2: Double, _ na0: Double, _ na1: Double, _ na2: Double) {
        b0 = Float(nb0 / na0); b1 = Float(nb1 / na0); b2 = Float(nb2 / na0); a1 = Float(na1 / na0); a2 = Float(na2 / na0)
    }
    mutating func lowpass(_ f: Double, _ q: Double, _ sr: Double) {
        let w0 = 2 * Double.pi * min(f, sr * 0.47) / sr, c = cos(w0), a = sin(w0) / (2 * q)
        set((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + a, -2 * c, 1 - a)
    }
    mutating func highpass(_ f: Double, _ q: Double, _ sr: Double) {
        let w0 = 2 * Double.pi * min(f, sr * 0.47) / sr, c = cos(w0), a = sin(w0) / (2 * q)
        set((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + a, -2 * c, 1 - a)
    }
    mutating func peak(_ f: Double, _ gainDB: Double, _ q: Double, _ sr: Double) {
        let A = pow(10, gainDB / 40), w0 = 2 * Double.pi * min(f, sr * 0.47) / sr, c = cos(w0), a = sin(w0) / (2 * q)
        set(1 + a * A, -2 * c, 1 - a * A, 1 + a / A, -2 * c, 1 - a / A)
    }
    mutating func lowShelf(_ f: Double, _ gainDB: Double, _ sr: Double) {
        let A = pow(10, gainDB / 40), w0 = 2 * Double.pi * min(f, sr * 0.47) / sr, c = cos(w0), s = sin(w0)
        let al = s / 2 * (2.0).squareRoot(), t = 2 * A.squareRoot() * al
        set(A * ((A + 1) - (A - 1) * c + t), 2 * A * ((A - 1) - (A + 1) * c), A * ((A + 1) - (A - 1) * c - t),
            (A + 1) + (A - 1) * c + t, -2 * ((A - 1) + (A + 1) * c), (A + 1) + (A - 1) * c - t)
    }
    mutating func highShelf(_ f: Double, _ gainDB: Double, _ sr: Double) {
        let A = pow(10, gainDB / 40), w0 = 2 * Double.pi * min(f, sr * 0.47) / sr, c = cos(w0), s = sin(w0)
        let al = s / 2 * (2.0).squareRoot(), t = 2 * A.squareRoot() * al
        set(A * ((A + 1) + (A - 1) * c + t), -2 * A * ((A - 1) + (A + 1) * c), A * ((A + 1) + (A - 1) * c - t),
            (A + 1) - (A - 1) * c + t, 2 * ((A - 1) - (A + 1) * c), (A + 1) - (A - 1) * c - t)
    }
    mutating func identity() { b0 = 1; b1 = 0; b2 = 0; a1 = 0; a2 = 0 }
}

/// One-pole lowpass (Float).
struct DLOnePole {
    var z: Float = 0
    @inline(__always) mutating func lp(_ x: Float, _ k: Float) -> Float { z += k * (x - z); z = rvFlush(z); return z }
    mutating func reset() { z = 0 }
    @inline(__always) static func k(_ hz: Double, _ sr: Double) -> Float { Float(1 - exp(-2 * Double.pi * min(hz, sr * 0.45) / sr)) }
}

/// A tiny xorshift for noise / scheduling (deterministic).
struct DLRand {
    var s: UInt32
    init(_ seed: UInt32) { s = seed == 0 ? 0x9E3779B9 : seed }
    @inline(__always) mutating func next() -> Float {              // −1…1
        s ^= s << 13; s ^= s >> 17; s ^= s << 5
        return Float(Int32(bitPattern: s)) * (1.0 / 2147483648.0)
    }
    @inline(__always) mutating func unit() -> Float { next() * 0.5 + 0.5 }   // 0…1
}

/// Soft saturator with a continuous derivative: x / (1 + |x/s|^p)^(1/p) — the same family SR-1 fits to measured tape data.
@inline(__always) func dlTapeCurve(_ x: Float) -> Float {
    x / (1 + x * x).squareRoot()                                   // p = 2
}

/// Equal-power pan gains for a position −1…1 (L, R).
@inline(__always) func dlPan(_ p: Float) -> (Float, Float) {
    let a = (rvClamp(p, -1, 1) + 1) * 0.25 * Float.pi
    return (cosf(a) * 1.4142135, sinf(a) * 1.4142135)
}

/// Base class of the six engines. `process` reads the stereo input and writes the WET signal only (no dry); `frames` ≤ 512.
public class PHDelayEngine {
    public var trim: Float = 1
    public func process(ctx: DLContext, P: (FXParam) -> Double,
                        inL: UnsafePointer<Float>, inR: UnsafePointer<Float>,
                        wetL: UnsafeMutablePointer<Float>, wetR: UnsafeMutablePointer<Float>, frames: Int) {}
    public func reset() {}
    /// Latency in samples between an input event and the earliest possible wet sound it can cause (0 for pure delays).
    public var latencySamples: Int { 0 }
}

/// Smoothed parameter helper: one-pole toward a target, per call.
@inline(__always) func dlSmooth(_ cur: inout Float, _ target: Float, _ k: Float) { cur += (target - cur) * k }
@inline(__always) func dlSmooth(_ cur: inout Double, _ target: Double, _ k: Double) { cur += (target - cur) * k }

// ------------------------------------------------------------
//  Scale-aware transposition (project scale + the reference note the instrument has just played)
// ------------------------------------------------------------
enum DLScale {
    /// Semitone shift that moves `ref` (MIDI, fractional ok; the track's most recent note, or the root if none is known yet) by
    /// `degrees` steps of the project scale. The reference is first snapped to its nearest scale tone, so a slightly out-of-scale
    /// note still harmonises inside the key. `mask` bit i = the scale contains the semitone i above the root.
    static func degreeShift(_ degrees: Int, music: DLMusic) -> Double {
        let ref = music.refNote >= 0 ? music.refNote : Double(60 + music.rootPC)
        let mask = music.scaleMask == 0 ? 0b0101_1010_1101 : music.scaleMask
        let refRel = ref - Double(music.rootPC)                      // reference measured from the root
        let rel = Int(refRel.rounded())
        var best = rel, bestD = Int.max
        for d in -6...6 {
            let n = rel + d
            let pc = ((n % 12) + 12) % 12
            if mask & (1 << pc) != 0, abs(d) < bestD { best = n; bestD = abs(d) }
        }
        var n = best
        var step = degrees
        let dir = step >= 0 ? 1 : -1
        var guardCount = 0
        while step != 0 && guardCount < 128 {
            n += dir; guardCount += 1
            let pc = ((n % 12) + 12) % 12
            if mask & (1 << pc) != 0 { step -= dir }
        }
        return Double(n) - refRel                                    // from the sounding pitch to the target scale tone
    }
}

/// Switches used only by the lab to compare the alternatives that were rejected (never touched by the instrument).
public enum DLLab {
    public static var reverseRingFeedback = false      // REVERSE: recirculate into the capture (alternating) instead of the forward comb
    public static var granOrder = 0                    // GRANULAR: 0 shipping (window in source time → reverse → pitch), 1 = window in output time
    public static var pitchShifter = 0                 // PITCH SHIFT: 0 shipping, 1 = dual-tap Doppler, 2 = phase vocoder N=1024
}
