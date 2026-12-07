import Foundation

public enum FXParam: Int, CaseIterable {
    case amount, atk, bias, bits, bright, damp, decay, diff, drive, fback, gain,
         makeup, mix, pitch, rate, ratio, rel, reso, sat, shape, size, spread,
         sus, sym, thresh, time, tone, width,
         predly, length, chirp,           // reverb family (appended: raw values of the older cases never move)
         heads, age, wow, pattern, taps, swing, punch, blend, chain, grain, dens, dir, scatter, freeze,   // delay family (appended)
         focus, knee, tight, body, clip, starve, cut, level, dither, filter, oct   // distortion family (appended)
}

@inline(__always) public func fxParamName(_ key: FXParam) -> String {
    switch key {
    case .amount: return "AMOUNT"; case .atk: return "ATK"; case .bias: return "BIAS"
    case .bits: return "BITS"; case .bright: return "BRIGHT"; case .damp: return "DAMP"
    case .decay: return "DECAY"; case .diff: return "DIFF"; case .drive: return "DRIVE"
    case .fback: return "FBACK"; case .gain: return "GAIN"; case .makeup: return "MAKEUP"
    case .mix: return "MIX"; case .pitch: return "PITCH"; case .rate: return "RATE"
    case .ratio: return "RATIO"; case .rel: return "REL"; case .reso: return "RESO"
    case .sat: return "SAT"; case .shape: return "SHAPE"; case .size: return "SIZE"
    case .spread: return "SPREAD"; case .sus: return "SUS"; case .sym: return "SYM"
    case .thresh: return "THRESH"; case .time: return "TIME"; case .tone: return "TONE"
    case .width: return "WIDTH"
    case .predly: return "PREDLY"; case .length: return "LENGTH"; case .chirp: return "CHIRP"
    case .heads: return "HEADS"; case .age: return "AGE"; case .wow: return "WOW"; case .pattern: return "PATTERN"
    case .taps: return "TAPS"; case .swing: return "SWING"; case .punch: return "PUNCH"; case .blend: return "BLEND"
    case .chain: return "CHAIN"; case .grain: return "GRAIN"; case .dens: return "DENS"; case .dir: return "DIR"
    case .scatter: return "SCATTER"; case .freeze: return "FREEZE"
    case .focus: return "FOCUS"; case .knee: return "KNEE"; case .tight: return "TIGHT"; case .body: return "BODY"; case .clip: return "CLIP"
    case .starve: return "STARVE"; case .cut: return "CUT"; case .level: return "LEVEL"; case .dither: return "DITHER"; case .filter: return "FILTER"; case .oct: return "OCT"
    }
}

// Shared config types (also used by AppState).
// `mode` is new in v2 — empty string means "first mode of the type" so older
// saved snapshots (which lack the field) decode cleanly to a valid default.
public struct FXSlotConfig: Codable {
    public var type: String = "none"
    public var mode: String = ""               // mode id; empty = first mode of type
    public var params: [String: Double] = [:]
    // ---- v5 Phase 4 (tempo sync) + Phase 5 (per-FX tone) ----
    public var synced: Bool = false            // delay slots: lock repeats to the song clock
    public var syncDiv: Int = 3                // index into syncDivisions (default 1/4 note)
    public var bypass: Bool = false            // module power: true = slot skipped entirely (saved with the project; absent = on)
    public var tone: Double = 50               // bipolar tone, 0…100: <50 darken (LP), 50 = bypass, >50 brighten (HP)
    // Prepared on the main thread before the snapshot crosses into the render path.
    public var runtimeParams: [Double] = Array(repeating: 50, count: FXParam.allCases.count)
    // Prepared mode code; avoids String work in the compressor render path.
    public var runtimeMode: UInt8 = 0

    public init(type: String = "none", mode: String = "", params: [String: Double] = [:],
         synced: Bool = false, syncDiv: Int = 3, tone: Double = 50) {
        self.type = type; self.mode = mode; self.params = params
        self.synced = synced; self.syncDiv = syncDiv; self.tone = tone
    }

    // Backward-compatible decode: pre-v2 snapshots have no `mode`, and the old
    // flat "tape-echo" / "multi-tap" types fold into the new "delay" type.
    public enum CodingKeys: String, CodingKey { case type, mode, params, synced, syncDiv, tone, bypass }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawType = (try? c.decode(String.self, forKey: .type)) ?? "none"
        params = (try? c.decode([String: Double].self, forKey: .params)) ?? [:]
        var m = (try? c.decode(String.self, forKey: .mode)) ?? ""
        switch rawType {
        case "tape-echo": type = "delay"; if m.isEmpty { m = "slapback" }
        case "multi-tap": type = "delay"; if m.isEmpty { m = "multitap" }
            if params["FEEDBACK"] != nil, params["FBACK"] == nil { params["FBACK"] = params["FEEDBACK"] }
        default: type = rawType
        }
        // Retired modes fold to a surviving sibling. (Shimmer is BACK — the old fold is gone;
        // legacy shimmer slots wake up on the true pitch-feedback shimmer with sane defaults.)
        if m == "tapeflutter" { m = "slapback" }
        if type == "distortion" && m.isEmpty { m = "soft" }   // pre-family saves: the first processor's first mode
        if type == "reverb" && m.isEmpty { m = "hall" }     // pre-v2 saves: the first (and only) reverb engine = HALL v1
        mode = m
        synced = (try? c.decode(Bool.self, forKey: .synced)) ?? false
        syncDiv = (try? c.decode(Int.self, forKey: .syncDiv)) ?? 3
        tone = (try? c.decode(Double.self, forKey: .tone)) ?? 50
        bypass = (try? c.decode(Bool.self, forKey: .bypass)) ?? false
    }
}

public struct LFOConfig: Codable {
    public var rate: Double = 50
    public var depth: Double = 0
    public var targetId: String = ""
    public var waveform: Int = 0       // 0 sine · 1 triangle · 2 saw · 3 square · 4 random (S&H)
    // ---- v5 Phase 4 (tempo sync) ----
    public var synced: Bool = false    // ride the song clock instead of the free rate knob
    public var syncDiv: Int = 2        // index into syncDivisions (default DOT 1/4)
    public var enabled: Bool = true    // module power: false = LFO contributes nothing (absent in old saves = on)
    // Prepared target code; excluded from persistence and compared without String work in DSP.
    public var runtimeTarget: Int = -1

    public init(rate: Double = 50, depth: Double = 0, targetId: String = "", waveform: Int = 0,
         synced: Bool = false, syncDiv: Int = 2) {
        self.rate = rate; self.depth = depth; self.targetId = targetId; self.waveform = waveform
        self.synced = synced; self.syncDiv = syncDiv
    }
    // Custom decode so older snapshots (no synced/syncDiv) load cleanly.
    public enum CodingKeys: String, CodingKey { case rate, depth, targetId, waveform, synced, syncDiv, enabled }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        rate = (try? c.decode(Double.self, forKey: .rate)) ?? 50
        depth = (try? c.decode(Double.self, forKey: .depth)) ?? 0
        targetId = (try? c.decode(String.self, forKey: .targetId)) ?? ""
        waveform = (try? c.decode(Int.self, forKey: .waveform)) ?? 0
        synced = (try? c.decode(Bool.self, forKey: .synced)) ?? false
        syncDiv = (try? c.decode(Int.self, forKey: .syncDiv)) ?? 2
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
    }
}

// ============================================================
//  v5 Phase 4 — tempo-sync division table (quarter-note multiples)
// ============================================================
public struct SyncDivision {
    public let name: String; public let mult: Double
    public init(name: String, mult: Double) { self.name = name; self.mult = mult }
}
public let syncDivisions: [SyncDivision] = [
    SyncDivision(name: "1/1",      mult: 4.0),
    SyncDivision(name: "1/2",      mult: 2.0),
    SyncDivision(name: "DOT 1/4",  mult: 1.5),
    SyncDivision(name: "1/4",      mult: 1.0),
    SyncDivision(name: "DOT 1/8",  mult: 0.75),
    SyncDivision(name: "1/8",       mult: 0.5),
    SyncDivision(name: "TRI 1/8",   mult: 1.0 / 3.0),
    SyncDivision(name: "1/16",      mult: 0.25),
    SyncDivision(name: "DOT 1/16", mult: 0.375),
    SyncDivision(name: "TRI 1/16", mult: 1.0 / 6.0),
    SyncDivision(name: "1/32",      mult: 0.125),
]
@inline(__always) public func syncMult(_ idx: Int) -> Double {
    syncDivisions[max(0, min(syncDivisions.count - 1, idx))].mult
}
public func syncDivName(_ idx: Int) -> String {
    syncDivisions[max(0, min(syncDivisions.count - 1, idx))].name
}
/// Map a 0…100 knob position to a tempo-sync division index (stepped).
@inline(__always) public func syncDivFromKnob(_ knob0to100: Double) -> Int {
    let n = syncDivisions.count
    guard n > 1 else { return 0 }
    return min(n - 1, max(0, Int(round(knob0to100 / 100 * Double(n - 1)))))
}
/// Knob position for a given division index.
@inline(__always) public func knobFromSyncDiv(_ idx: Int) -> Double {
    let n = syncDivisions.count
    guard n > 1 else { return 0 }
    return Double(max(0, min(n - 1, idx))) / Double(n - 1) * 100
}
/// Nearest division index for a delay time in seconds at the current BPM.
public func nearestSyncDiv(seconds: Double, bpm: Int) -> Int {
    let beat = 60.0 / Double(max(1, bpm))
    guard beat > 0 else { return 3 }
    let target = seconds / beat
    var best = 0
    var bestD = abs(syncDivisions[0].mult - target)
    for i in 1..<syncDivisions.count {
        let d = abs(syncDivisions[i].mult - target)
        if d < bestD { bestD = d; best = i }
    }
    return best
}
/// Synced delay time in seconds (60/BPM × quarter-note multiple).
@inline(__always) public func syncedDelaySeconds(_ idx: Int, bpm: Int) -> Double {
    (60.0 / Double(max(1, bpm))) * syncMult(idx)
}
/// Free-mode delay time in seconds from the TIME knob (0…100).
public func delayFreeTimeSeconds(mode: String, knob0to100: Double) -> Double {
    switch mode {
    case "slapback": return 0.04 + knob0to100 / 100 * 0.08
    case "pingpong": return 0.05 + knob0to100 / 100 * 0.35
    default:
        if dlFamilyCode(mode) >= 0 { return DLMap.freeSeconds(mode, knob0to100) }
        return 0.02 + knob0to100 / 100 * 0.68
    }
}
/// Human-readable free delay time for the UI.
public func delayFreeTimeLabel(mode: String, knob0to100: Double) -> String {
    let ms = delayFreeTimeSeconds(mode: mode, knob0to100: knob0to100) * 1000
    return ms >= 1000 ? String(format: "%.2fs", ms / 1000) : "\(Int(ms.rounded()))ms"
}
/// Human-readable synced delay time for the UI.
public func delaySyncTimeLabel(divIdx: Int, bpm: Int) -> String {
    let ms = syncedDelaySeconds(divIdx, bpm: bpm) * 1000
    let msStr = ms >= 1000 ? String(format: "%.2fs", ms / 1000) : "\(Int(ms.rounded()))ms"
    return "\(syncDivName(divIdx)) · \(msStr)"
}
/// LFO frequency in Hz — synced rides the song clock; free uses the rate-knob curve.
@inline(__always) public func lfoFrequency(_ lfo: LFOConfig, bpm: Int) -> Double {
    if lfo.synced { return (Double(max(1, bpm)) / 60.0) / syncMult(lfo.syncDiv) }
    return 0.1 + pow(lfo.rate / 100, 2) * 19.9
}

public let lfoWaveNames = ["SINE", "TRI", "SAW", "SQR", "RND"]

/// Bipolar LFO shape (-1...1) for a given (possibly >1) phase.
public func lfoShape(_ wave: Int, _ phase: Double) -> Double {
    let ph = phase - floor(phase)
    switch wave {
    case 1: return 1 - 4 * abs(ph - 0.5)                 // triangle
    case 2: return 2 * ph - 1                            // saw
    case 3: return ph < 0.5 ? 1 : -1                     // square
    case 4:                                              // sample & hold (stepped pseudo-random)
        let s = sin(floor(phase) * 12.9898) * 43758.5453
        return (s - floor(s)) * 2 - 1
    default: return sin(2 * .pi * ph)                    // sine
    }
}

// ============================================================
//  Mode-aware FX type model (v2)
// ============================================================
public struct FXMode {
    public let id: String          // "hall", "plate", "shimmer", ...
    public let label: String       // "HALL"
    public let params: [String]    // ["DECAY", "SIZE", "DAMP", "MIX"]
}

public struct FXType {
    public let id: String          // "reverb"
    public let label: String       // "REVERB"
    public let modes: [FXMode]
}

public let fxTypes: [FXType] = [
    FXType(id: "none", label: "--- NONE ---", modes: []),

    // SHIMMER is a true pitch-feedback shimmer now (Eventide/Valhalla topology): the tank's
    // own output is granular-shifted an interval and re-fed, so every pass climbs. The 2019
    // fake (retired v13) was chorus on a preset — this one is the real machine.
    // The reverb family (2026-10): HALL · PLATE · SPRING · SHIMMER are four different mechanisms (ReverbFamily.swift,
    // linux/REVERB_DSP_RESEARCH.md). The first reverb engine stays as the "v1" modes below, with their old ids and
    // parameters, so every project saved before the family existed sounds exactly as it did.
    FXType(id: "reverb", label: "REVERB", modes: [
        FXMode(id: "hall2",    label: "HALL",    params: ["DECAY", "SIZE", "PREDLY", "DAMP", "MIX"]),
        FXMode(id: "plate2",   label: "PLATE",   params: ["DECAY", "PREDLY", "DAMP", "WIDTH", "MIX"]),
        FXMode(id: "spring2",  label: "SPRING",  params: ["DECAY", "LENGTH", "CHIRP", "DAMP", "MIX"]),
        FXMode(id: "shimmer2", label: "SHIMMER", params: ["DECAY", "PITCH", "AMOUNT", "DAMP", "MIX"]),
        FXMode(id: "hall",    label: "HALL v1",    params: ["DECAY", "SIZE", "DAMP", "MIX"]),
        FXMode(id: "plate",   label: "PLATE v1",   params: ["DECAY", "BRIGHT", "DIFF", "MIX"]),
        FXMode(id: "spring",  label: "SPRING v1",  params: ["RESO", "DECAY", "BRIGHT", "MIX"]),
        FXMode(id: "shimmer", label: "SHIM v1",    params: ["DECAY", "PITCH", "AMOUNT", "MIX"]),
    ]),

    // The distortion family (2026-10): TAPE SAT · DISTORTION · FUZZ · BIT CRUSH are four different mechanisms (DistortionEngines.swift,
    // linux/DISTORTION_DSP_RESEARCH.md). The first processors stay as the "v1" modes with their old ids and parameters, so every project saved
    // before the family existed sounds exactly as it did. (BIT CRUSH replaces the separate BIT CRUSHER type for new work; that type is kept as v1.)
    FXType(id: "distortion", label: "DISTORTION", modes: [
        FXMode(id: "tapesat2",   label: "TAPE SAT",    params: ["DRIVE", "KNEE", "BIAS", "FOCUS", "TONE", "MIX", "LEVEL"]),
        FXMode(id: "dist2",      label: "DISTORTION",  params: ["DRIVE", "CLIP", "TIGHT", "BODY", "TONE", "MIX", "LEVEL", "SYM"]),
        FXMode(id: "fuzz2",      label: "FUZZ",        params: ["GAIN", "BIAS", "STARVE", "CUT", "TONE", "MIX", "LEVEL", "TIGHT", "OCT"]),
        FXMode(id: "crush2",     label: "BIT CRUSH",   params: ["BITS", "RATE", "DRIVE", "FILTER", "DITHER", "MIX", "LEVEL", "TONE"]),
        FXMode(id: "soft",       label: "SOFT CLIP v1",  params: ["DRIVE", "TONE", "MIX"]),
        FXMode(id: "tapesat",    label: "TAPE SAT v1",   params: ["SAT", "BIAS", "TONE", "MIX"]),
        FXMode(id: "waveshaper", label: "WAVESHAPER v1", params: ["SHAPE", "SYM", "MIX"]),
        FXMode(id: "fuzz",       label: "FUZZ v1",       params: ["GAIN", "TONE", "SUS", "MIX"]),
    ]),

    // (TAPE FLUTTER retired with SHIMMER — the wow-warble sounded broken, not vintage.)
    // The delay family (2026-10): TAPE ECHO · MULTI-TAP · SLAPBACK · REVERSE · PITCH SHIFT · GRANULAR are six different mechanisms
    // (DelayFamily.swift, linux/DELAY_DSP_RESEARCH.md). They carry up to 12 parameters: the first six are encoder bank A, the rest bank B.
    // The first engine stays under its old ids/parameters so every project saved before the family existed sounds exactly as it did.
    FXType(id: "delay", label: "DELAY", modes: [
        FXMode(id: "tape2",       label: "TAPE ECHO",    params: ["TIME", "HEADS", "FBACK", "DRIVE", "AGE", "MIX", "WOW", "WIDTH", "TONE"]),
        FXMode(id: "multitap2",   label: "MULTI-TAP",    params: ["TIME", "PATTERN", "TAPS", "SHAPE", "FBACK", "MIX", "WIDTH", "DAMP", "SWING"]),
        FXMode(id: "slap2",       label: "SLAPBACK",     params: ["TIME", "FBACK", "TONE", "WIDTH", "PUNCH", "MIX"]),
        FXMode(id: "reverse2",    label: "REVERSE",      params: ["TIME", "FBACK", "BLEND", "WIDTH", "TONE", "MIX"]),
        FXMode(id: "pitch2",      label: "PITCH SHIFT",  params: ["TIME", "PITCH", "FBACK", "CHAIN", "DAMP", "MIX", "WIDTH"]),
        FXMode(id: "gran2",       label: "GRANULAR",     params: ["TIME", "GRAIN", "DENS", "PITCH", "DIR", "MIX", "FBACK", "SCATTER", "SHAPE", "FREEZE", "DAMP", "WIDTH"]),
        FXMode(id: "pingpong",    label: "PING-PONG",    params: ["TIME", "FBACK", "WIDTH", "MIX"]),
        FXMode(id: "slapback",    label: "SLAPBACK v1",  params: ["TIME", "FBACK", "TONE", "MIX"]),
        FXMode(id: "multitap",    label: "MULTI-TAP v1", params: ["TIME", "SPREAD", "FBACK", "MIX"]),
    ]),

    FXType(id: "compression", label: "COMPRESSION", modes: [
        FXMode(id: "smooth",  label: "SMOOTH",  params: ["THRESH", "RATIO", "ATK", "REL", "MAKEUP"]),
        FXMode(id: "punch",   label: "PUNCH",   params: ["THRESH", "RATIO", "ATK", "REL", "MAKEUP"]),
        FXMode(id: "limiter", label: "LIMITER", params: ["THRESH", "ATK", "REL", "MAKEUP"]),
    ]),

    FXType(id: "bit-crusher", label: "BIT CRUSHER v1", modes: [
        FXMode(id: "sampleonly", label: "SAMPLE-ONLY", params: ["RATE", "MIX"]),
        FXMode(id: "bitonly",    label: "BIT-ONLY",    params: ["BITS", "MIX"]),
        FXMode(id: "both",       label: "BOTH",        params: ["RATE", "BITS", "MIX"]),
        FXMode(id: "lofisat",    label: "LO-FI + SAT", params: ["RATE", "BITS", "SAT", "MIX"]),
    ]),
]

// ---- lookup helpers ----
public func fxType(_ id: String) -> FXType? { fxTypes.first { $0.id == id } }

/// Resolve a slot's effective mode (empty/unknown -> first mode of its type).
public func fxMode(_ type: String, _ mode: String) -> FXMode? {
    guard let t = fxType(type), !t.modes.isEmpty else { return nil }
    // A reverb slot with no mode is an old save/preset: it always meant the first engine ("hall", now HALL v1).
    if type == "reverb" && mode.isEmpty { return t.modes.first { $0.id == "hall" } }
    // Likewise a delay slot with no mode is an old save: it always meant the first engine's first mode (PING-PONG).
    if type == "delay" && mode.isEmpty { return t.modes.first { $0.id == "pingpong" } }
    // A distortion slot with no mode is an old save: it always meant the first processor's first mode (SOFT CLIP).
    if type == "distortion" && mode.isEmpty { return t.modes.first { $0.id == "soft" } }
    return t.modes.first { $0.id == mode } ?? t.modes.first
}

/// Param list for a (type, mode) pair — used to seed defaults and build the UI.
public func fxParams(_ type: String, _ mode: String) -> [String] { fxMode(type, mode)?.params ?? [] }

/// Default value for a freshly-seeded param: MIX sits lower so wet doesn't drown dry.
public func fxParamDefault(_ key: String) -> Double { key == "MIX" ? 35 : 50 }

/// Mode-aware default (the reverb family has its own musical starting points; everything else keeps the generic one).
public func fxParamDefault(mode: String, key: String) -> Double {
    switch (mode, key) {
    case ("hall2", "DECAY"): return 50;  case ("hall2", "SIZE"): return 55;  case ("hall2", "PREDLY"): return 20
    case ("hall2", "DAMP"): return 25;   case ("hall2", "MIX"): return 30
    case ("plate2", "DECAY"): return 45; case ("plate2", "PREDLY"): return 12; case ("plate2", "DAMP"): return 20
    case ("plate2", "WIDTH"): return 70; case ("plate2", "MIX"): return 30
    case ("spring2", "DECAY"): return 50; case ("spring2", "LENGTH"): return 45; case ("spring2", "CHIRP"): return 55
    case ("spring2", "DAMP"): return 40; case ("spring2", "MIX"): return 30
    case ("shimmer2", "DECAY"): return 60; case ("shimmer2", "PITCH"): return 50; case ("shimmer2", "AMOUNT"): return 50
    case ("shimmer2", "DAMP"): return 40; case ("shimmer2", "MIX"): return 35
    // delay family (see DELAY_DSP_RESEARCH.md §10 for the reasons)
    case ("tape2", "TIME"): return 65;  case ("tape2", "HEADS"): return 50; case ("tape2", "FBACK"): return 35; case ("tape2", "DRIVE"): return 35
    case ("tape2", "AGE"): return 25;   case ("tape2", "MIX"): return 35;   case ("tape2", "WOW"): return 25;   case ("tape2", "WIDTH"): return 40
    case ("multitap2", "TIME"): return 75; case ("multitap2", "PATTERN"): return 0; case ("multitap2", "TAPS"): return 28; case ("multitap2", "SHAPE"): return 65
    case ("multitap2", "FBACK"): return 25; case ("multitap2", "MIX"): return 35; case ("multitap2", "WIDTH"): return 60; case ("multitap2", "DAMP"): return 0; case ("multitap2", "SWING"): return 0
    case ("slap2", "TIME"): return 68; case ("slap2", "FBACK"): return 10; case ("slap2", "TONE"): return 42; case ("slap2", "WIDTH"): return 50
    case ("slap2", "PUNCH"): return 40; case ("slap2", "MIX"): return 30
    case ("reverse2", "TIME"): return 50; case ("reverse2", "FBACK"): return 25; case ("reverse2", "BLEND"): return 40; case ("reverse2", "WIDTH"): return 25
    case ("reverse2", "TONE"): return 50; case ("reverse2", "MIX"): return 40
    case ("pitch2", "TIME"): return 40; case ("pitch2", "PITCH"): return 78; case ("pitch2", "FBACK"): return 45; case ("pitch2", "CHAIN"): return 50
    case ("pitch2", "DAMP"): return 35; case ("pitch2", "MIX"): return 35; case ("pitch2", "WIDTH"): return 50
    case ("gran2", "TIME"): return 25; case ("gran2", "GRAIN"): return 55; case ("gran2", "DENS"): return 53; case ("gran2", "PITCH"): return 23
    case ("gran2", "DIR"): return 0; case ("gran2", "MIX"): return 40; case ("gran2", "FBACK"): return 20; case ("gran2", "SCATTER"): return 20
    case ("gran2", "SHAPE"): return 40; case ("gran2", "FREEZE"): return 0; case ("gran2", "DAMP"): return 0; case ("gran2", "WIDTH"): return 50
    // distortion family (see DISTORTION_DSP_RESEARCH.md §11)
    case ("tapesat2", "DRIVE"): return 40; case ("tapesat2", "KNEE"): return 35; case ("tapesat2", "BIAS"): return 50; case ("tapesat2", "FOCUS"): return 50
    case ("tapesat2", "TONE"): return 50; case ("tapesat2", "MIX"): return 100; case ("tapesat2", "LEVEL"): return 50
    case ("dist2", "DRIVE"): return 45; case ("dist2", "CLIP"): return 40; case ("dist2", "TIGHT"): return 30; case ("dist2", "BODY"): return 30
    case ("dist2", "TONE"): return 50; case ("dist2", "MIX"): return 100; case ("dist2", "LEVEL"): return 50; case ("dist2", "SYM"): return 0
    case ("fuzz2", "GAIN"): return 60; case ("fuzz2", "BIAS"): return 50; case ("fuzz2", "STARVE"): return 25; case ("fuzz2", "CUT"): return 40
    case ("fuzz2", "TONE"): return 50; case ("fuzz2", "MIX"): return 100; case ("fuzz2", "LEVEL"): return 50; case ("fuzz2", "TIGHT"): return 30; case ("fuzz2", "OCT"): return 0
    case ("crush2", "BITS"): return 47; case ("crush2", "RATE"): return 70; case ("crush2", "DRIVE"): return 33; case ("crush2", "FILTER"): return 0
    case ("crush2", "DITHER"): return 0; case ("crush2", "MIX"): return 100; case ("crush2", "LEVEL"): return 50; case ("crush2", "TONE"): return 50
    default: return fxParamDefault(key)
    }
}

/// Unity-small-signal soft saturator — the workhorse for analog "warming".
@inline(__always)
public func softSat(_ x: Float, _ drive: Float) -> Float {
    return tanh(x * drive) / drive
}

// ============================================================
//  PHReverb — custom 8-line FDN reverb (replaces AVAudioUnitReverb;
//  the factory presets were the weakest-sounding link in the chain).
//  Householder feedback (energy-preserving) + rotation for mixing,
//  per-line damping lowpass, 4 input-diffusion allpasses, and two
//  slowly-modulated lines to kill metallic ringing. All state lives
//  on the audio thread; zero allocation after init.
//  Modes: HALL (big/dark), PLATE (dense/bright), SPRING (short/boingy).
// ============================================================
public final class PHReverb {
    public let sampleRate: Double
    // Mutually-prime line lengths @48 k reference; scaled by sr × mode SIZE.
    private static let baseLines: [Double] = [1123, 1447, 1801, 2099, 2531, 2909, 3323, 3797]
    private static let apLens: [Double] = [142, 277, 379, 522]      // diffusion allpasses @48 k
    private var lines: [[Float]]
    private var cap: Int
    private var w = [Int](repeating: 0, count: 8)
    private var lpState = [Float](repeating: 0, count: 8)
    private var curLen: [Double]
    private var apBuf: [[Float]]
    private var apW = [Int](repeating: 0, count: 4)
    private var apLen: [Int]
    private var modPhase = 0.0
    private var hpState: Float = 0          // input high-pass keeps DC/mud out of the tank
    private var mixSm: Float = 0
    /// Instrument-level endpoint support (the engine's own `process` is untouched): start a (re)activated slot AT its MIX, and make a MIX of exactly 0 / 100 settle to exactly that.
    public func primeMix(_ m: Double) { mixSm = Float(min(1, max(0, m))) }
    public func settleMix(_ m: Double) { let t = Float(min(1, max(0, m))); if abs(mixSm - t) < 2e-3 { mixSm = t } }

    // ---- SHIMMER: granular pitch shifter living inside the feedback loop ----
    // Dual-tap Doppler shifter (the H910 trick): two read taps sweep a ~85 ms window at the
    // transposition rate, equal-power crossfaded so grain seams vanish. The shifted tank
    // output is bandpassed, tamed, and re-injected — each round trip climbs the interval.
    private var shimBuf: [Float]
    private var shimCap: Int
    private var shimWin: Double
    private var shimW = 0
    private var shimPhase = 0.0
    private var shimLP: Float = 0
    private var shimHP: Float = 0
    private var shimAmtSm: Float = 0        // smoothed AMOUNT so the knob doesn't zipper the loop
    private var shimFB: Float = 0           // last shifted sample, injected next tick

    public init(sampleRate: Double) {
        let sr = max(8000, sampleRate)
        self.sampleRate = sr
        let scale = sr / 48000.0
        let c = Int(3797.0 * scale * 1.75) + 64                     // SIZE 1.6 max + mod margin
        let al = PHReverb.apLens.map { max(8, Int($0 * scale)) }
        cap = c
        lines = (0..<8).map { _ in [Float](repeating: 0, count: c) }
        curLen = PHReverb.baseLines.map { $0 * scale }
        apLen = al
        apBuf = al.map { [Float](repeating: 0, count: $0) }
        shimWin = 0.085 * sr
        shimCap = Int(shimWin) + 8
        shimBuf = [Float](repeating: 0, count: shimCap)
    }

    public func process(mode: String, P: (FXParam) -> Double,
                 outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>, frames: Int) {
        let sr = sampleRate
        let scale = sr / 48000.0

        // ---- mode voicing (per block) ----
        let t60: Double, sizeScale: Double, dampHz: Double, apG: Float, modDepth: Double, modHz: Double
        switch mode {
        case "plate":
            t60 = 0.4 + pow(P(.decay) / 100, 1.6) * 5.6
            sizeScale = 0.62
            dampHz = 2500 + P(.bright) / 100 * 12000
            apG = Float(0.35 + P(.diff) / 100 * 0.37)
            modDepth = 4 * scale; modHz = 0.9
        case "spring":
            t60 = 0.3 + pow(P(.decay) / 100, 1.5) * 3.2
            sizeScale = 0.34
            dampHz = 1800 + P(.bright) / 100 * 6500
            apG = Float(0.55 + P(.reso) / 100 * 0.30)              // RESO = chirpy allpass regen
            modDepth = (9 + P(.reso) / 100 * 14) * scale; modHz = 3.1
        case "shimmer":
            // Big, slow, bright-but-not-harsh tank: the shim path's own bandpass does the
            // voicing, the tank just has to hold the choir. Decay reaches ~19 s.
            t60 = 1.2 + pow(P(.decay) / 100, 1.7) * 17.8
            sizeScale = 1.30
            dampHz = 7800
            apG = 0.62
            modDepth = 7 * scale; modHz = 0.35
        default:                                                     // hall
            t60 = 0.6 + pow(P(.decay) / 100, 1.7) * 11.4
            sizeScale = 0.72 + P(.size) / 100 * 0.88
            dampHz = 12000 - P(.damp) / 100 * 10200
            apG = 0.55
            modDepth = 6 * scale; modHz = 0.5
        }

        // ---- shimmer voicing (per block) ----
        let isShim = mode == "shimmer"
        var shimRatio = 1.0
        var shimAmtTarget: Float = 0
        var shimLPK: Float = 0, shimHPK: Float = 0, shimInc = 0.0
        if isShim {
            // PITCH thirds: 5TH↑ (+7) · OCT↑ (+12, the classic — default 50 lands here) · OCT↓ (−12)
            let pk = P(.pitch)
            let semis: Double = pk < 34 ? 7 : (pk <= 66 ? 12 : -12)
            shimRatio = pow(2.0, semis / 12.0)
            shimAmtTarget = Float(min(1, max(0, P(.amount) / 100))) * 0.78
            shimLPK = Float(1 - exp(-2 * Double.pi * 8500 / sr))     // sweet top, no screech
            shimHPK = Float(1 - exp(-2 * Double.pi * 240 / sr))      // octaves stack — mud may not
            shimInc = (shimRatio - 1.0) / shimWin                    // tap sweep rate (phase/sample)
        } else {
            shimFB = 0; shimAmtSm = 0                                // leaving shimmer: loop opens
        }

        let mixTarget = Float(min(1, max(0, P(.mix) / 100)))
        let dampK = Float(1 - exp(-2 * Double.pi * min(dampHz, sr * 0.45) / sr))
        let hpK = Float(1 - exp(-2 * Double.pi * 90 / sr))
        let lenK = 1 - exp(-1.0 / (0.12 * sr))                       // SIZE slew ≈ 120 ms (tape-ish)
        let mixK: Float = 0.0015                                     // wet/dry zipper guard
        let modInc = 2 * Double.pi * modHz / sr

        var target = [Double](repeating: 0, count: 8)
        var g = [Float](repeating: 0, count: 8)
        for i in 0..<8 {
            target[i] = min(Double(cap - 12) - modDepth, PHReverb.baseLines[i] * scale * sizeScale)
            g[i] = Float(pow(10.0, -3.0 * curLen[i] / (t60 * sr)))
        }

        for n in 0..<frames {
            mixSm += (mixTarget - mixSm) * mixK
            modPhase += modInc
            if modPhase > 2 * Double.pi { modPhase -= 2 * Double.pi }
            let mod1 = sin(modPhase) * modDepth
            let mod2 = sin(modPhase + 1.57) * modDepth

            let dryL = outL[n], dryR = outR[n]
            var x = (dryL + dryR) * 0.5
            hpState += hpK * (x - hpState)
            x -= hpState

            // input diffusion: 4 series allpasses
            for a in 0..<4 {
                let b = apBuf[a][apW[a]]
                let y = b - apG * x
                apBuf[a][apW[a]] = x + apG * y
                apW[a] += 1; if apW[a] >= apLen[a] { apW[a] = 0 }
                x = y
            }

            // read + damp the 8 lines
            var outs = (Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0))
            var sum: Float = 0
            for i in 0..<8 {
                curLen[i] += (target[i] - curLen[i]) * lenK
                var rl = curLen[i]
                if i == 1 { rl += mod1 } else if i == 5 { rl += mod2 }
                var rp = Double(w[i]) - rl
                if rp < 0 { rp += Double(cap) }
                let i0 = Int(rp)
                let fr = Float(rp - Double(i0))
                let i1 = i0 + 1 >= cap ? 0 : i0 + 1
                var v = lines[i][i0] * (1 - fr) + lines[i][i1] * fr
                lpState[i] += dampK * (v - lpState[i])
                v = lpState[i] * g[i]
                sum += v
                switch i {
                case 0: outs.0 = v; case 1: outs.1 = v; case 2: outs.2 = v; case 3: outs.3 = v
                case 4: outs.4 = v; case 5: outs.5 = v; case 6: outs.6 = v; default: outs.7 = v
                }
            }

            // SHIMMER: shift the tank's own energy and fold it back — the ascending choir.
            // (Runs on last tick's window so the loop has exactly one sample of extra delay,
            // which a 6000-sample tank never hears.)
            if isShim {
                shimAmtSm += (shimAmtTarget - shimAmtSm) * 0.002
                shimBuf[shimW] = sum * 0.35
                shimW += 1; if shimW >= shimCap { shimW = 0 }
                shimPhase -= shimInc
                shimPhase -= floor(shimPhase)
                var p2 = shimPhase + 0.5
                p2 -= floor(p2)
                // tap 1
                var rp = Double(shimW) - 1 - shimPhase * (shimWin - 2)
                rp -= floor(rp / Double(shimCap)) * Double(shimCap)
                var i0 = Int(rp)
                var fr = Float(rp - Double(i0))
                var i1 = i0 + 1 >= shimCap ? 0 : i0 + 1
                let t1 = shimBuf[i0] * (1 - fr) + shimBuf[i1] * fr
                // tap 2 (half a window behind, equal-power crossfade kills the grain seams)
                rp = Double(shimW) - 1 - p2 * (shimWin - 2)
                rp -= floor(rp / Double(shimCap)) * Double(shimCap)
                i0 = Int(rp)
                fr = Float(rp - Double(i0))
                i1 = i0 + 1 >= shimCap ? 0 : i0 + 1
                let t2 = shimBuf[i0] * (1 - fr) + shimBuf[i1] * fr
                var sh = t1 * Float(sin(Double.pi * shimPhase)) + t2 * Float(sin(Double.pi * p2))
                // voice the return: HP keeps stacked octaves out of the mud, LP keeps the top
                // sweet, Padé tanh turns a hot loop into bloom instead of runaway
                shimHP += shimHPK * (sh - shimHP); sh -= shimHP
                shimLP += shimLPK * (sh - shimLP); sh = shimLP
                sh = max(-3, min(3, sh))
                sh = sh * (27 + sh * sh) / (27 + 9 * sh * sh)
                if abs(sh) < 1e-15 { sh = 0 }
                shimFB = sh * shimAmtSm
            }

            // Householder feedback (y_i = x_i − S/4) + rotate-by-3 for cross-line mixing
            let hh = sum * 0.25
            let inj = x * 0.4 + shimFB * 0.6
            let fb: [Float] = [outs.3, outs.4, outs.5, outs.6, outs.7, outs.0, outs.1, outs.2]
            for i in 0..<8 {
                var wv = fb[i] - hh + inj
                if abs(wv) < 1e-15 { wv = 0 }                        // denormal flush
                lines[i][w[i]] = wv
                w[i] += 1; if w[i] >= cap { w[i] = 0 }
            }

            let wetL = (outs.0 - outs.2 + outs.4 - outs.6) * 0.4
            let wetR = (outs.1 - outs.3 + outs.5 - outs.7) * 0.4
            outL[n] = dryL * (1 - mixSm) + wetL * mixSm
            outR[n] = dryR * (1 - mixSm) + wetR * mixSm
        }
    }
}

// ============================================================
//  PHDelay — analog-voiced stereo delay (replaces AVAudioUnitDelay).
//  Feedback path runs through a lowpass + highpass + soft saturator
//  (tape-machine voicing: repeats darken and compress instead of
//  ringing digitally), and the delay time SLEWS tape-style — turning
//  TIME repitches instead of clicking.
//  Modes: PING-PONG (WIDTH = cross amount), SLAPBACK (TONE voices the
//  repeat), MULTI-TAP (SPREAD staggers 3 taps).
// ============================================================
public final class PHDelay {
    public let sampleRate: Double
    private var bufL: [Float]
    private var bufR: [Float]
    private var cap: Int
    private var w = 0
    private var timeSm: Double
    private var lpL: Float = 0, lpR: Float = 0                       // feedback lowpass
    private var hpL: Float = 0, hpR: Float = 0                       // feedback highpass
    private var mixSm: Float = 0
    /// Instrument-level endpoint support (the engine's own `process` is untouched): start a (re)activated slot AT its MIX, and make a MIX of exactly 0 / 100 settle to exactly that.
    public func primeMix(_ m: Double) { mixSm = Float(min(1, max(0, m))) }
    public func settleMix(_ m: Double) { let t = Float(min(1, max(0, m))); if abs(mixSm - t) < 2e-3 { mixSm = t } }

    public init(sampleRate: Double) {
        let sr = max(8000, sampleRate)
        self.sampleRate = sr
        cap = Int(sr * 2.05) + 8
        bufL = [Float](repeating: 0, count: cap)
        bufR = [Float](repeating: 0, count: cap)
        timeSm = 0.25 * sr
    }

    @inline(__always) private func read(_ buf: [Float], _ delay: Double) -> Float {
        var rp = Double(w) - delay
        if rp < 0 { rp += Double(cap) }
        // Hardening (2026-10, no audible change): `cap + tiny negative` rounds to exactly `cap`, which indexed one past the end and
        // trapped the render thread (found by the delay lab's hash stimulus on MULTI-TAP). Every case that did not trap is untouched.
        let i0 = min(Int(rp), cap - 1)
        let fr = Float(rp - Double(i0))
        let i1 = i0 + 1 >= cap ? 0 : i0 + 1
        return buf[i0] * (1 - fr) + buf[i1] * fr
    }

    /// `aux` is the third knob 0…1: WIDTH (pingpong), TONE (slapback), SPREAD (multitap).
    public func process(mode: String, timeSec: Double, feedback: Double, aux: Double, mix: Double,
                 outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>, frames: Int) {
        let sr = sampleRate
        let targetSamps = min(Double(cap - 4), max(8, timeSec * sr))
        let timeK = 1 - exp(-1.0 / (0.09 * sr))                      // ~90 ms repitch glide
        let fb = Float(min(0.95, max(0, feedback)) * 0.92)
        let mixTarget = Float(min(1, max(0, mix)))
        let mixK: Float = 0.0015

        // feedback voicing: slapback's TONE sweeps the repeat colour; others sit tape-dark
        let lpHz = mode == "slapback" ? 1200 + aux * 7800 : 5500.0
        let lpK = Float(1 - exp(-2 * Double.pi * min(lpHz, sr * 0.45) / sr))
        let hpK = Float(1 - exp(-2 * Double.pi * 110 / sr))
        let cross = Float(mode == "pingpong" ? aux : 0)              // WIDTH → L/R bounce
        let spread = 0.3 + aux * 0.9                                 // MULTI-TAP stagger

        for n in 0..<frames {
            mixSm += (mixTarget - mixSm) * mixK
            timeSm += (targetSamps - timeSm) * timeK

            let dryL = outL[n], dryR = outR[n]
            let tapL = read(bufL, timeSm)
            let tapR = read(bufR, timeSm)

            var wetL = tapL, wetR = tapR
            if mode == "multitap" {
                let t2 = min(Double(cap - 4), timeSm * (1 + 0.5 * spread))
                let t3 = min(Double(cap - 4), timeSm * (1 + spread))
                wetL = tapL + 0.68 * read(bufR, t2) + 0.45 * read(bufL, t3)
                wetR = tapR + 0.68 * read(bufL, t2) + 0.45 * read(bufR, t3)
            }

            // feedback path: cross-mix (ping-pong) → HP → LP → soft saturation
            var fbL = (tapR * cross + tapL * (1 - cross)) * fb
            var fbR = (tapL * cross + tapR * (1 - cross)) * fb
            hpL += hpK * (fbL - hpL); fbL -= hpL
            hpR += hpK * (fbR - hpR); fbR -= hpR
            lpL += lpK * (fbL - lpL); fbL = lpL
            lpR += lpK * (fbR - lpR); fbR = lpR
            fbL = softSat(fbL, 1.25)
            fbR = softSat(fbR, 1.25)

            // ping-pong at full WIDTH: input enters L only, then bounces via the cross-feed
            let inMono = (dryL + dryR) * 0.5
            var wl = dryL * (1 - cross) + inMono * cross + fbL
            var wr = dryR * (1 - cross) + fbR
            if abs(wl) < 1e-15 { wl = 0 }
            if abs(wr) < 1e-15 { wr = 0 }
            bufL[w] = wl
            bufR[w] = wr
            w += 1; if w >= cap { w = 0 }

            outL[n] = dryL * (1 - mixSm) + wetL * mixSm
            outR[n] = dryR * (1 - mixSm) + wetR * mixSm
        }
    }
}

// ============================================================
//  PHShaper — own-brand waveshaper (replaces AVAudioUnitDistortion,
//  the last Apple AU in the insert chain; its factory presets aliased
//  hard when driven). The nonlinearity runs 2x oversampled behind
//  linear-phase halfband filters so fold-over lands above Nyquist and
//  the decimator removes it. Dry is delayed to match the FIR latency
//  so the MIX knob never combs.
//  Modes: SOFT CLIP (tanh, TONE tilt), TAPE SAT (biased tanh — BIAS
//  adds even harmonics), WAVESHAPER (tanh→sine-fold morph, SYM skews
//  the halves), FUZZ (envelope-sustain into hard-ish clip).
//  Every listed knob is live — under the Apple AU only DRIVE/MIX did
//  anything.
// ============================================================
private struct Halfband {
    // 79-tap Kaiser (β≈9) halfband lowpass, linear phase — 39 samples group delay.
    // Stopband −90 dB from ~0.29 fs: at 96 k that's everything above ~28 kHz, so
    // decimation leaves nothing audible behind and the interpolation image is too
    // weak to intermodulate through the clipper.
    static let taps: [Float] = [
        -0.00000775, 0, 0.00003485, 0, -0.00009370, 0, 0.00020421, 0,
        -0.00039315, 0, 0.00069501, 0, -0.00115282, 0, 0.00181911, 0,
        -0.00275729, 0, 0.00404409, 0, -0.00577442, 0, 0.00807070, 0,
        -0.01110169, 0, 0.01512060, 0, -0.02054764, 0, 0.02816499, 0,
        -0.03964864, 0, 0.05937790, 0, -0.10348181, 0, 0.31742741, 0.50000002,
         0.31742741, 0, -0.10348181, 0, 0.05937790, 0, -0.03964864, 0,
         0.02816499, 0, -0.02054764, 0, 0.01512060, 0, -0.01110169, 0,
         0.00807070, 0, -0.00577442, 0, 0.00404409, 0, -0.00275729, 0,
         0.00181911, 0, -0.00115282, 0, 0.00069501, 0, -0.00039315, 0,
         0.00020421, 0, -0.00009370, 0, 0.00003485, 0, -0.00000775]
    var z = [Float](repeating: 0, count: 79)
    var w = 0
    @inline(__always) mutating func push(_ x: Float) -> Float {
        w -= 1; if w < 0 { w = 78 }
        z[w] = x
        var acc: Float = 0
        var j = w
        for i in 0..<79 {
            acc += Halfband.taps[i] * z[j]
            j += 1; if j >= 79 { j = 0 }
        }
        return acc
    }
}

public final class PHShaper {
    public let sampleRate: Double
    private var up: [Halfband] = [Halfband(), Halfband()]
    private var dn: [Halfband] = [Halfband(), Halfband()]
    // Dry-path compensation: two halfband FIRs = 78 samples @2x = 39 samples dry delay.
    private var dryBuf = [[Float]](repeating: [Float](repeating: 0, count: 40), count: 2)
    private var dryW = [0, 0]
    private var dcState: [Float] = [0, 0]        // post-shape DC blocker (BIAS/SYM leave offsets)
    private var toneLP: [Float] = [0, 0]
    private var fuzzEnv: Float = 0
    // Per-block smoothed controls — the same anti-zipper behavior as the former ramp helper.
    private var smA: Float = -1, smB: Float = -1, smMix: Float = -1

    public init(sampleRate: Double) { self.sampleRate = max(8000, sampleRate) }
    /// A (re)activated slot starts its controls where they are set (no fade from a stale value).
    public func rearm() { smA = -1; smB = -1; smMix = -1 }

    @inline(__always) private func smooth(_ sm: inout Float, _ target: Float) -> Float {
        if sm < 0 { sm = target }
        sm += (target - sm) * 0.35
        return sm
    }

    /// Mono: pass `r` = nil (processes `l` in place). Stereo: both in place.
    public func process(mode: String, P: (FXParam) -> Double,
                 l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>?, frames: Int) {
        let sr = sampleRate
        let mix = smooth(&smMix, Float(P(.mix) / 100))

        // ---- mode voicing (per block) ----
        // a = primary drive/amount, b = secondary character control
        let a: Float, b: Float
        var toneK: Float = 0        // >0 darkens (one-pole LP), 0 = bypass tilt
        var toneHP = false          // true = tilt brightens instead
        switch mode {
        case "tapesat":
            a = smooth(&smA, Float(1.0 + P(.sat) / 100 * 5.0))          // gentle 1…6x
            b = smooth(&smB, Float(P(.bias) / 100 * 0.55))              // asymmetry → even harmonics
        case "waveshaper":
            a = smooth(&smA, Float(2.0 + P(.shape) / 100 * 6.0))
            b = smooth(&smB, Float(P(.sym) / 100))
        case "fuzz":
            a = smooth(&smA, Float(4.0 + P(.gain) / 100 * 36.0))        // pedal-hot 4…40x
            b = smooth(&smB, Float(P(.sus) / 100))
        default:                                                          // soft clip
            a = smooth(&smA, Float(1.0 + P(.drive) / 100 * 9.0))
            b = smooth(&smB, 0)
        }
        // TONE (soft/tapesat/fuzz): 50 = flat, low = dark LP sweep, high = presence lift
        if mode != "waveshaper" {
            let tone = Float(P(.tone))
            if tone < 48 {
                let fc = 700 + (tone / 48) * 11000
                toneK = 1 - expf(-2 * .pi * fc / Float(sr))
            } else if tone > 52 {
                let fc = 200 + ((tone - 52) / 48) * 2800
                toneK = 1 - expf(-2 * .pi * fc / Float(sr))
                toneHP = true
            }
        }
        let makeup: Float = 1 / powf(a, 0.3)         // level-matched-ish: drive raises density, not volume
        let dcK = Float(1 - exp(-2 * Double.pi * 12 / sr))
        let envRelK = Float(1 - exp(-1.0 / (0.20 * sr)))
        let shapeF: Float = mode == "waveshaper" ? min(1, max(0, Float(P(.shape) / 100))) : 0

        let chans: [UnsafeMutablePointer<Float>] = r != nil ? [l, r!] : [l]
        for (c, buf) in chans.enumerated() {
            var dc = dcState[c]
            var lp = toneLP[c]
            var env = fuzzEnv
            for n in 0..<frames {
                let dry = buf[n]

                var x = dry
                if mode == "fuzz" {
                    // SUS: envelope-levelled input — quiet tails get pushed back into the clip
                    let ax = abs(x)
                    if ax > env { env = ax } else { env += envRelK * (ax - env) }
                    if env < 1e-9 { env = 0 }
                    let lift = 1 + b * (0.3 / max(env, 0.05) - 1)
                    x *= max(1, min(1 + b * 9, lift))
                }

                // ---- 2x oversampled nonlinearity ----
                let u0 = up[c].push(x * 2)           // ×2 compensates zero-stuffing loss
                let u1 = up[c].push(0)
                var s0 = shapeSample(u0, mode: mode, a: a, b: b, fold: shapeF)
                var s1 = shapeSample(u1, mode: mode, a: a, b: b, fold: shapeF)
                s0 = dn[c].push(s0)
                s1 = dn[c].push(s1)
                var wet = s1 * makeup                // every 2nd output = decimation

                // DC blocker (bias/asymmetry offsets), then TONE tilt
                dc += dcK * (wet - dc)
                wet -= dc
                if toneK > 0 {
                    lp += toneK * (wet - lp)
                    wet = toneHP ? wet + (wet - lp) * 0.9 : lp
                }

                // latency-matched dry so MIX doesn't comb
                let dw = dryW[c]
                let delayedDry = dryBuf[c][dw]
                dryBuf[c][dw] = dry
                dryW[c] = dw + 1 >= 39 ? 0 : dw + 1

                buf[n] = delayedDry * (1 - mix) + wet * mix
            }
            dcState[c] = abs(dc) < 1e-15 ? 0 : dc
            toneLP[c] = abs(lp) < 1e-15 ? 0 : lp
            if c == 0 { fuzzEnv = env }
        }
    }

    @inline(__always) private func shapeSample(_ x: Float, mode: String, a: Float, b: Float, fold: Float) -> Float {
        switch mode {
        case "tapesat":
            // biased tanh, re-centred: soft even-harmonic tape colour
            return tanhf(x * a + b) - tanhf(b)
        case "waveshaper":
            // SYM drives the halves unevenly; SHAPE morphs soft clip → sine fold
            let g = x >= 0 ? 1 + b : 1 / (1 + b * 0.7)
            let xa = x * a * g
            let soft = tanhf(xa)
            let folded = sinf(max(-9.42, min(9.42, xa)))
            return soft + (folded - soft) * fold
        case "fuzz":
            // hard-ish pedal clip, rounded so the top doesn't buzz digitally
            let h = max(-1.0, min(1.0, x * a))
            return tanhf(h * 1.6)
        default:
            return tanhf(x * a)
        }
    }
}

// ============================================================
//  Owned dynamics processor.
//  The previous implementation wrapped Apple's DynamicsProcessor and wrote five AU
//  parameters from processCompression() every render block. Compressor LFOs are genuinely
//  block-rate in this app, so moving those writes to a control queue would change behavior
//  (and queue an unsafe/unbounded stream). This small owned processor keeps the same control
//  mappings and block-rate smoothing without AU mutation, allocation, locks, or Objective-C
//  work in process().
// ============================================================
public final class PHDynamics {
    public init() {}
    private var initialized = false
    private var thresholdDB: Float = -40
    private var attackSec: Float = 0.001
    private var releaseSec: Float = 0.01
    private var ratio: Float = 1
    private var makeup: Float = 1
    private var detectorGain: Float = 1
    private var sampleRate: Float = 48000

    public func setSampleRate(_ sr: Double) { sampleRate = Float(max(1, sr)) }

    @inline(__always) private func ramp(_ current: inout Float, _ target: Float) {
        if !initialized { current = target }
        else { current += (target - current) * 0.35 }
    }

    @inline(__always) public func update(mode: UInt8, P: (FXParam) -> Double) {
        let thresh = Float(-40 + P(.thresh) / 100 * 40)
        let makeupDB = Float(P(.makeup) / 100 * 24)
        let punch = mode == 1
        let limiter = mode == 2
        let atk = Float((punch ? 0.0003 : 0.001) + P(.atk) / 100 * (punch ? 0.03 : 0.1))
        let rel = Float(0.01 + P(.rel) / 100 * (limiter ? 0.3 : 0.5))
        // Preserve the old AU HeadRoom mapping: 40 dB at ratio=0 and 0.5 dB at ratio=100.
        // Convert that same headroom control to a conventional compression ratio for the owned DSP.
        let headRoom = limiter ? 0.5 : Float(40 - P(.ratio) / 100 * 39.5)
        let ratioTarget = max(1, 40 / max(0.5, headRoom))
        ramp(&thresholdDB, thresh)
        ramp(&attackSec, max(0.0001, atk))
        ramp(&releaseSec, max(0.001, rel))
        ramp(&ratio, ratioTarget)
        ramp(&makeup, powf(10, makeupDB / 20))
        initialized = true
    }

    @inline(__always) public func processStereo(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int,
                                          mode: UInt8, P: (FXParam) -> Double) {
        update(mode: mode, P: P)
        let attackK = 1 - expf(-1 / max(1, attackSec * sampleRate))
        let releaseK = 1 - expf(-1 / max(1, releaseSec * sampleRate))
        for i in 0..<frames {
            var l = left[i], r = right[i]
            if !l.isFinite { l = 0 }; if !r.isFinite { r = 0 }
            let level = max(max(abs(l), abs(r)), 1e-20)
            let levelDB = 20 * log10f(level)
            let over = levelDB - thresholdDB
            let targetDB = over > 0 ? (thresholdDB + over / ratio) - levelDB : 0
            let targetGain = powf(10, targetDB / 20)
            detectorGain += (targetGain - detectorGain) * (targetGain < detectorGain ? attackK : releaseK)
            if abs(detectorGain) < 1e-20 { detectorGain = 0 }
            l *= detectorGain * makeup; r *= detectorGain * makeup
            left[i] = l.isFinite ? l : 0; right[i] = r.isFinite ? r : 0
        }
    }

    @inline(__always) public func processMono(_ input: UnsafeMutablePointer<Float>, frames: Int, mode: UInt8, P: (FXParam) -> Double) {
        update(mode: mode, P: P)
        let attackK = 1 - expf(-1 / max(1, attackSec * sampleRate))
        let releaseK = 1 - expf(-1 / max(1, releaseSec * sampleRate))
        for i in 0..<frames {
            var x = input[i]
            if !x.isFinite { x = 0 }
            let level = max(abs(x), 1e-20)
            let levelDB = 20 * log10f(level)
            let over = levelDB - thresholdDB
            let targetDB = over > 0 ? (thresholdDB + over / ratio) - levelDB : 0
            let targetGain = powf(10, targetDB / 20)
            detectorGain += (targetGain - detectorGain) * (targetGain < detectorGain ? attackK : releaseK)
            if abs(detectorGain) < 1e-20 { detectorGain = 0 }
            let y = x * detectorGain * makeup
            input[i] = y.isFinite ? y : 0
        }
    }
}

// ---- parameter mapping helpers (UI 0…100 → custom-DSP ranges) ----

private func delayTimeSeconds(mode: String, slot: FXSlotConfig, P: (FXParam) -> Double,
                              bpm: Int, maxDelay: Double) -> TimeInterval {
    // TIME is the underlying modulatable param in both modes. Sync maps the (LFO-modulated)
    // knob value to a stepped division; free maps it to milliseconds.
    let timeKnob = P(.time)
    let t = slot.synced
        ? syncedDelaySeconds(syncDivFromKnob(timeKnob), bpm: bpm)
        : delayFreeTimeSeconds(mode: mode, knob0to100: timeKnob)
    return max(0.001, min(maxDelay, t))
}

public final class FXNativeSlot {
    public var sampleRate: Double = 48000 { didSet { dynamics.setSampleRate(sampleRate) } }
    private let dynamics = PHDynamics()

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
    }

    public func warmUp() {}

    public func processCompression(mode: UInt8, P: (FXParam) -> Double,
                            mono: UnsafeMutablePointer<Float>?, outL: UnsafeMutablePointer<Float>?, outR: UnsafeMutablePointer<Float>?,
                            frames: Int) {
        if let mono { dynamics.processMono(mono, frames: frames, mode: mode, P: P) }
        else if let outL, let outR { dynamics.processStereo(outL, outR, frames: frames, mode: mode, P: P) }
    }
}
// ============================================================
//  Per-slot state — native units + bit-crusher / tone DSP only.
// ============================================================
public final class FXSlotState {
    public var sampleRate: Double = 48000 {
        didSet {
            native.sampleRate = sampleRate
            // custom DSP holds sr-sized buffers — rebuild lazily at the new rate
            if abs(oldValue - sampleRate) > 1 { phReverb = nil; rvFamily = nil; phDelay = nil; dlFamily = nil; phShaper = nil; dsFamily = nil }
        }
    }
    public let native = FXNativeSlot(sampleRate: 48000)

    // custom reverb / delay / shaper DSP. These are prepared when the slot configuration
    // changes, never from process() on the render thread.
    public var phReverb: PHReverb?
    public var rvFamily: PHReverbFamily?          // HALL / PLATE / SPRING / SHIMMER (mode ids hall2 plate2 spring2 shimmer2)
    public var phDelay: PHDelay?
    public var dlFamily: PHDelayFamily?           // TAPE ECHO / MULTI-TAP / SLAPBACK / REVERSE / PITCH SHIFT / GRANULAR (ids tape2 … gran2)
    public var phShaper: PHShaper?
    public var dsFamily: PHDistortionFamily?       // TAPE SAT / DISTORTION / FUZZ / BIT CRUSH (mode ids tapesat2 dist2 fuzz2 crush2)
    public var justActivated = false
    public var lastUseBlock = -10                 // processor block counter at this slot's last process: a gap means it was (re)activated
    public func reverb() -> PHReverb? { phReverb }
    public func delay() -> PHDelay? { phDelay }
    public func shaper() -> PHShaper? { phShaper }

    // bit crusher
    public var crushHoldL: Float = 0
    public var crushHoldR: Float = 0
    public var crushPhase: Double = 0

    // per-slot tone filter
    public var toneZL: Float = 0
    public var toneZR: Float = 0

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        native.sampleRate = sampleRate
    }
}

// ============================================================
//  Per-track insert-FX processor.
//  Config is pushed from the main thread; all DSP state lives on the
//  audio thread.
// ============================================================
public final class TrackFXProcessor {
    public var sampleRate: Double = 48000 {
    didSet {
            for state in slotStates { state.sampleRate = sampleRate }
            for state in slotStates { state.native.warmUp() }
            if !preparedSlots.isEmpty { prepare(slots: preparedSlots) }
        }
    }
    private var timeSamples: Double = 0
    private var blockCounter = 0
    private var curBPM: Int = 120
    private var slotStates: [FXSlotState] = []
    private var preparedSlots: [FXSlotConfig] = []

    public init() {
        slotStates = (0..<6).map { _ in FXSlotState(sampleRate: sampleRate) }
    }

    /// Prepare all DSP objects required by the current configuration on the caller's
    /// (non-render) thread. The slot state is then read-only with respect to allocation.
    public func prepare(slots: [FXSlotConfig]) {
        preparedSlots = slots
        for idx in 0..<min(slots.count, slotStates.count) {
            let state = slotStates[idx]
            switch slots[idx].type {
            case "reverb":
                let mid = fxMode("reverb", slots[idx].mode)?.id ?? "hall"
                if rvFamilyCode(mid) >= 0 {
                    if state.rvFamily == nil { state.rvFamily = PHReverbFamily(sampleRate: sampleRate) }
                    state.rvFamily?.prepare(mode: mid)
                } else if state.phReverb == nil { state.phReverb = PHReverb(sampleRate: sampleRate) }
            case "delay":
                let did = fxMode("delay", slots[idx].mode)?.id ?? "pingpong"
                if dlFamilyCode(did) >= 0 {
                    if state.dlFamily == nil { state.dlFamily = PHDelayFamily(sampleRate: sampleRate) }
                    state.dlFamily?.prepare(mode: did)
                } else if state.phDelay == nil { state.phDelay = PHDelay(sampleRate: sampleRate) }
            case "distortion":
                let xid = fxMode("distortion", slots[idx].mode)?.id ?? "soft"
                if dsFamilyCode(xid) >= 0 {
                    if state.dsFamily == nil { state.dsFamily = PHDistortionFamily(sampleRate: sampleRate) }
                    state.dsFamily?.prepare(mode: xid)
                } else if state.phShaper == nil { state.phShaper = PHShaper(sampleRate: sampleRate) }
            default: break
            }
        }
    }

    /// Process one track's insert chain and place it in the stereo field.
    /// Dynamic pipeline: Starts mono. If a stereo effect (Reverb or Delay) is hit,
    /// splits the mono signal to stereo L/R via panning, then runs subsequent slots in stereo.
    public func process(_ buf: UnsafeMutablePointer<Float>, frames: Int,
                 outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>,
                 slots: [FXSlotConfig], lfos: [LFOConfig], track: Int,
                 panGainL: Float, panGainR: Float, bpm: Int, music: DLMusic = DLMusic(),
                 side: UnsafePointer<Float>? = nil) {
        curBPM = bpm
        var isStereo = false
        let sampleTime = Float64(timeSamples)
        // The stereo-SIDE component of the track (per-note SPREAD, unison width, drum pans, FM spread, granular scatter) is part of the
        // track's signal: it enters the chain with the mid, so every effect processes it and a MIX of 100 % has NO dry path.
        // (Before 2026-10 it was added after the chain — dry — which leaked the dry sound at MIX 100 for any note with width.)
        var hasSide = false
        if let side { for i in 0..<frames where side[i] != 0 { hasSide = true; break } }
        if hasSide, let side {
            for i in 0..<frames { outL[i] = buf[i] * panGainL + side[i]; outR[i] = buf[i] * panGainR - side[i] }
            isStereo = true
        }

        for (idx, slot) in slots.enumerated() where slot.type != "none" && !slot.bypass {
            let type = slot.type
            let state = slotStates[idx]
            let mode = fxMode(slot.type, slot.mode)?.id ?? ""
            let reactivated = state.lastUseBlock != blockCounter - 1
            state.lastUseBlock = blockCounter
            state.justActivated = reactivated

            if type == "delay" || type == "reverb" {
                if !isStereo {
                    for i in 0..<frames {
                        outL[i] = buf[i] * panGainL
                        outR[i] = buf[i] * panGainR
                    }
                    isStereo = true
                }
                func P(_ key: FXParam) -> Double { modParam(slot, key, slotIndex: idx, lfos: lfos, track: track) }
                if type == "delay" && dlFamilyCode(mode) >= 0 {
                    var m = music; m.sampleTime = music.sampleTime
                    if reactivated { state.dlFamily?.rearm() }
                    state.dlFamily?.process(mode: mode, P: P, synced: slot.synced, bpm: curBPM, music: m, outL: outL, outR: outR, frames: frames)
                    continue                                   // the family's parameters carry their own tone: no generic TONE stage
                } else if type == "delay" {
                    let t = delayTimeSeconds(mode: mode, slot: slot, P: P, bpm: curBPM, maxDelay: 2.0)
                    let aux = mode == "pingpong" ? P(.width)
                            : (mode == "multitap" ? P(.spread) : P(.tone))
                    if reactivated { state.delay()?.primeMix(P(.mix) / 100) } else if P(.mix) <= 0 || P(.mix) >= 100 { state.delay()?.settleMix(P(.mix) / 100) }
                    state.delay()?.process(mode: mode, timeSec: t, feedback: P(.fback) / 100,
                                           aux: aux / 100, mix: P(.mix) / 100,
                                           outL: outL, outR: outR, frames: frames)
                } else if rvFamilyCode(mode) >= 0 {
                    if reactivated { state.rvFamily?.rearm() }
                    state.rvFamily?.process(mode: mode, P: P, outL: outL, outR: outR, frames: frames)
                } else {
                    if reactivated { state.reverb()?.primeMix(P(.mix) / 100) } else if P(.mix) <= 0 || P(.mix) >= 100 { state.reverb()?.settleMix(P(.mix) / 100) }
                    state.reverb()?.process(mode: mode, P: P, outL: outL, outR: outR, frames: frames)
                }
                let tone = modTone(slot, slotIndex: idx, lfos: lfos, track: track)
                toneFilterStereo(outL, outR, frames: frames, tone: tone, state: state)
            } else {
                if !isStereo {
                    applySlotMono(buf, frames: frames, slot: slot, slotIndex: idx, lfos: lfos, track: track, sampleTime: sampleTime)
                } else {
                    applySlotStereo(outL, outR, frames: frames, slot: slot, slotIndex: idx, lfos: lfos, track: track, sampleTime: sampleTime)
                }
            }
        }

        if !isStereo {
            for i in 0..<frames {
                outL[i] = buf[i] * panGainL
                outR[i] = buf[i] * panGainR
            }
        }
        timeSamples += Double(frames)
        blockCounter += 1
    }

    private func modTone(_ slot: FXSlotConfig, slotIndex: Int, lfos: [LFOConfig], track: Int) -> Double {
        var v = slot.tone
        let tBlock = timeSamples / sampleRate
        let targetCode = ((track * 6) + slotIndex) * FXParam.allCases.count + FXParam.tone.rawValue
        for lfo in lfos where lfo.enabled && lfo.depth > 0 && lfo.runtimeTarget == targetCode {
            v += lfoShape(lfo.waveform, tBlock * lfoFrequency(lfo, bpm: curBPM)) * (lfo.depth / 100) * 0.5 * 100
        }
        return max(0, min(100, v))
    }

    private func toneFilterMono(_ buf: UnsafeMutablePointer<Float>, frames: Int, tone: Double, state: FXSlotState) {
        guard abs(tone - 50) > 2 else { return }
        let sr = Float(sampleRate)
        if tone < 50 {
            let t = Float(tone / 50)
            let fc = 600 + (18000 - 600) * t
            let a = 1 - expf(-2 * .pi * fc / sr)
            for i in 0..<frames { state.toneZL += a * (buf[i] - state.toneZL); buf[i] = state.toneZL }
        } else {
            let t = Float((tone - 50) / 50)
            let fc = 20 + (4000 - 20) * t
            let a = 1 - expf(-2 * .pi * fc / sr)
            for i in 0..<frames { state.toneZL += a * (buf[i] - state.toneZL); buf[i] = buf[i] - state.toneZL }
        }
    }

    private func toneFilterStereo(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, frames: Int, tone: Double, state: FXSlotState) {
        guard abs(tone - 50) > 2 else { return }
        let sr = Float(sampleRate)
        if tone < 50 {
            let t = Float(tone / 50)
            let fc = 600 + (18000 - 600) * t
            let a = 1 - expf(-2 * .pi * fc / sr)
            for i in 0..<frames {
                state.toneZL += a * (outL[i] - state.toneZL); outL[i] = state.toneZL
                state.toneZR += a * (outR[i] - state.toneZR); outR[i] = state.toneZR
            }
        } else {
            let t = Float((tone - 50) / 50)
            let fc = 20 + (4000 - 20) * t
            let a = 1 - expf(-2 * .pi * fc / sr)
            for i in 0..<frames {
                state.toneZL += a * (outL[i] - state.toneZL); outL[i] = outL[i] - state.toneZL
                state.toneZR += a * (outR[i] - state.toneZR); outR[i] = outR[i] - state.toneZR
            }
        }
    }

    private func modParam(_ slot: FXSlotConfig, _ key: FXParam,
                          slotIndex: Int, lfos: [LFOConfig], track: Int) -> Double {
        var v = key.rawValue < slot.runtimeParams.count ? slot.runtimeParams[key.rawValue] : 50
        let tBlock = timeSamples / sampleRate
        let targetCode = ((track * 6) + slotIndex) * FXParam.allCases.count + key.rawValue
        for lfo in lfos where lfo.enabled && lfo.depth > 0 && lfo.runtimeTarget == targetCode {
            v += lfoShape(lfo.waveform, tBlock * lfoFrequency(lfo, bpm: curBPM)) * (lfo.depth / 100) * 0.5 * 100
        }
        return max(0, min(100, v))
    }

    private func applySlotMono(_ buf: UnsafeMutablePointer<Float>, frames: Int,
                               slot: FXSlotConfig, slotIndex: Int, lfos: [LFOConfig], track: Int,
                               sampleTime: Float64) {
        func P(_ key: FXParam) -> Double { modParam(slot, key, slotIndex: slotIndex, lfos: lfos, track: track) }
        let mode = fxMode(slot.type, slot.mode)?.id ?? ""
        let state = slotStates[slotIndex]

        switch slot.type {
        case "distortion":
            if dsFamilyCode(mode) >= 0 {
                if state.justActivated { state.dsFamily?.rearm() }
                state.dsFamily?.process(mode: mode, P: P, l: buf, r: nil, frames: frames)
                return                                          // the family carries its own TONE: no generic tone stage
            }
            if state.justActivated { state.shaper()?.rearm() }
            state.shaper()?.process(mode: mode, P: P, l: buf, r: nil, frames: frames)
        case "bit-crusher":
            bitCrusherMono(buf, frames: frames, mode: mode, state: state, P: P)
        case "compression":
            state.native.processCompression(mode: slot.runtimeMode, P: P, mono: buf, outL: nil, outR: nil, frames: frames)
        default: break
        }
        if slot.type != "compression" {
            let tone = modTone(slot, slotIndex: slotIndex, lfos: lfos, track: track)
            toneFilterMono(buf, frames: frames, tone: tone, state: state)
        }
    }

    private func applySlotStereo(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, frames: Int,
                                 slot: FXSlotConfig, slotIndex: Int, lfos: [LFOConfig], track: Int,
                                 sampleTime: Float64) {
        func P(_ key: FXParam) -> Double { modParam(slot, key, slotIndex: slotIndex, lfos: lfos, track: track) }
        let mode = fxMode(slot.type, slot.mode)?.id ?? ""
        let state = slotStates[slotIndex]

        switch slot.type {
        case "distortion":
            if dsFamilyCode(mode) >= 0 {
                if state.justActivated { state.dsFamily?.rearm() }
                state.dsFamily?.process(mode: mode, P: P, l: outL, r: outR, frames: frames)
                return
            }
            if state.justActivated { state.shaper()?.rearm() }
            state.shaper()?.process(mode: mode, P: P, l: outL, r: outR, frames: frames)
        case "bit-crusher":
            bitCrusherStereo(outL, outR, frames: frames, mode: mode, state: state, P: P)
        case "compression":
            state.native.processCompression(mode: slot.runtimeMode, P: P, mono: nil, outL: outL, outR: outR, frames: frames)
        default: break
        }
        if slot.type != "compression" {
            let tone = modTone(slot, slotIndex: slotIndex, lfos: lfos, track: track)
            toneFilterStereo(outL, outR, frames: frames, tone: tone, state: state)
        }
    }

    // ========================================================
    //  BIT CRUSHER (custom DSP — unchanged)
    // ========================================================
    private func bitCrusherMono(_ buf: UnsafeMutablePointer<Float>, frames: Int,
                               mode: String, state: FXSlotState, P: (FXParam) -> Double) {
        let doRate = (mode == "sampleonly" || mode == "both" || mode == "lofisat")
        let doBits = (mode == "bitonly" || mode == "both" || mode == "lofisat")
        let doSat  = (mode == "lofisat")
        let levels = doBits ? Float(pow(2.0, P(.bits) / 100 * 15 + 1)) : 0
        let hold = doRate ? (1 + (1 - P(.rate) / 100) * 60) : 1
        let satDrive = doSat ? Float(1 + P(.sat) / 100 * 8) : 1
        let mix = Float(P(.mix) / 100)
        let preCrushDrive: Float = 1.4
        for i in 0..<frames {
            var s = softSat(buf[i], preCrushDrive)
            if doRate {
                state.crushPhase += 1
                if state.crushPhase >= hold { state.crushPhase -= hold; state.crushHoldL = s }
                s = state.crushHoldL
            }
            if doBits { s = (s * levels).rounded() / levels }
            if doSat { s = tanh(s * satDrive) }
            buf[i] = buf[i] * (1 - mix) + s * mix
        }
    }

    private func bitCrusherStereo(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, frames: Int,
                                 mode: String, state: FXSlotState, P: (FXParam) -> Double) {
        let doRate = (mode == "sampleonly" || mode == "both" || mode == "lofisat")
        let doBits = (mode == "bitonly" || mode == "both" || mode == "lofisat")
        let doSat  = (mode == "lofisat")
        let levels = doBits ? Float(pow(2.0, P(.bits) / 100 * 15 + 1)) : 0
        let hold = doRate ? (1 + (1 - P(.rate) / 100) * 60) : 1
        let satDrive = doSat ? Float(1 + P(.sat) / 100 * 8) : 1
        let mix = Float(P(.mix) / 100)
        let preCrushDrive: Float = 1.4
        for i in 0..<frames {
            var sL = softSat(outL[i], preCrushDrive)
            var sR = softSat(outR[i], preCrushDrive)
            if doRate {
                state.crushPhase += 1
                if state.crushPhase >= hold {
                    state.crushPhase -= hold
                    state.crushHoldL = sL
                    state.crushHoldR = sR
                }
                sL = state.crushHoldL
                sR = state.crushHoldR
            }
            if doBits {
                sL = (sL * levels).rounded() / levels
                sR = (sR * levels).rounded() / levels
            }
            if doSat {
                sL = tanh(sL * satDrive)
                sR = tanh(sR * satDrive)
            }
            outL[i] = outL[i] * (1 - mix) + sL * mix
            outR[i] = outR[i] * (1 - mix) + sR * mix
        }
    }
}
