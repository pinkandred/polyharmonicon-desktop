import Foundation
import PHDrone

// DRONE (trackEngine 6): the Swift side of the self-contained C core in Sources/PHDrone.
// AppState never sees the C types: it speaks DroneSettings (0…1 knobs) and DroneChord (MIDI notes),
// VoicePool owns one PHDrone per track and drives it on the render thread.

/// The sixteen panel knobs of a DRONE track, 0…1, plus play mode and level. Plain values, safe to copy on the render thread.
public struct DroneSettings: Equatable {
    public var spread: Float = 0.40, detune: Float = 0, drift: Float = 0.30, glide: Float = 0.50
    public var swirl: Float = 0.30, strings: Float = 0.30, buzz: Float = 0, air: Float = 0.15
    public var cut: Float = 0.60, reso: Float = 0.20, bandpass: Bool = false, drive: Float = 0.30
    public var rise: Float = 0.50, airRate: Float = 0.30, attack: Float = 0.40, release: Float = 0.50
    public var level: Float = 0.5
    // LEAD: the track's own notes on top of the held chord (FOLLOW only)
    public var lead: Float = 0.60, leadWave: Float = 0.35, leadGlide: Float = 0.30, snarl: Float = 0
    public init() {}

    var c: PHDroneParams {
        PHDroneParams(spread: spread, detune: detune, drift: drift, glide: glide, swirl: swirl, strings: strings,
                      buzz: buzz, air: air, cut: cut, reso: reso, mode: bandpass ? 1 : 0, drive: drive,
                      rise: rise, airRate: airRate, attack: attack, release: release, level: level,
                      lead: lead, leadWave: leadWave, leadGlide: leadGlide, snarl: snarl)
    }
}

/// Up to eight MIDI notes (fractional allowed) + the chord's root pitch class (−1 = the lowest note's). POD, no heap.
public struct DroneChord: Equatable {
    public var n0: Float = 0, n1: Float = 0, n2: Float = 0, n3: Float = 0, n4: Float = 0, n5: Float = 0, n6: Float = 0, n7: Float = 0
    public var count: Int = 0
    public var root: Int = -1
    public init() {}
    public init(midi: [Double], root: Int) {
        self.root = root
        for m in midi.prefix(8) { append(Float(m)) }
    }
    public mutating func append(_ m: Float) {
        guard count < 8, m.isFinite else { return }
        switch count { case 0: n0 = m; case 1: n1 = m; case 2: n2 = m; case 3: n3 = m; case 4: n4 = m; case 5: n5 = m; case 6: n6 = m; default: n7 = m }
        count += 1
    }
    public subscript(i: Int) -> Float {
        switch i { case 0: return n0; case 1: return n1; case 2: return n2; case 3: return n3; case 4: return n4; case 5: return n5; case 6: return n6; default: return n7 }
    }
}

/// Per-track state the render thread copies once per block.
public struct DroneConfig: Equatable {
    public var active = false          // the track's engine is DRONE
    public var keys = false            // KEYS: the track's own notes; FOLLOW: the chord the instrument is sounding
    public var settings = DroneSettings()
    public var bpm: Double = 120
    public init() {}
}

/// Knob → unit maps shared with the core, for readouts.
public enum DroneMaps {
    public static func glideSeconds(_ x: Double) -> Double { Double(ph_drone_glide_seconds(Float(x))) }
    public static func attackSeconds(_ x: Double) -> Double { Double(ph_drone_attack_seconds(Float(x))) }
    public static func releaseSeconds(_ x: Double) -> Double { Double(ph_drone_release_seconds(Float(x))) }
    public static func cutHz(_ x: Double) -> Double { Double(ph_drone_cut_hz(Float(x))) }
    public static func airRateHz(_ x: Double) -> Double { Double(ph_drone_air_rate_hz(Float(x))) }
    public static func beatStep(_ x: Double) -> Int { Int(ph_drone_beat_step(Float(x))) }
    public static func leadGlideSeconds(_ x: Double) -> Double { Double(ph_drone_lead_glide_seconds(Float(x))) }
    public static let beatLabels = ["PURE", "1/BAR", "1/2 BAR", "1/BEAT", "2/BEAT", "4/BEAT"]
}

/// One track's drone on the render thread: the C voice + the KEYS held-note set + the LEAD note stack. Never allocates after init.
final class DroneTrack {
    let d: OpaquePointer
    private var held: [(midi: Float, gateId: Int)]   // capacity reserved in init; at most 8 entries
    /// LEAD (FOLLOW): held lead notes, newest last (last-note priority). `left` = frames until a gate-less one-shot lets go (−1 = gated).
    private var leads: [(midi: Float, vel: Float, gateId: Int, left: Int)]
    private var leadSent: Float = .nan                 // the note the C voice is playing (nan = none)
    private var sampleRate: Double = 48000
    private var follow = DroneChord()
    private var lastKeys = false
    private var lastActive = false
    private var dirty = false
    private var pendingClimb = 0

    init(sampleRate: Double) {
        d = ph_drone_create(sampleRate)
        held = []; held.reserveCapacity(16)
        leads = []; leads.reserveCapacity(16)
        self.sampleRate = sampleRate
    }
    deinit { ph_drone_destroy(d) }

    func setSampleRate(_ sr: Double) { sampleRate = sr; leadSent = .nan; ph_drone_set_sample_rate(d, sr) }

    // ---- events (render thread, between segments) ----
    func noteOn(midi: Float, gateId: Int) {
        guard midi.isFinite else { return }
        if held.count >= 8 { held.removeFirst() }        // oldest makes room (stays within the reserved capacity)
        held.append((midi, gateId)); dirty = true
    }
    func gateOff(_ gid: Int) {
        let before = held.count
        held.removeAll { $0.gateId == gid }
        if held.count != before { dirty = true }
        if gid != 0 { leads.removeAll { $0.gateId == gid } }
    }
    func allOff() {
        if !held.isEmpty { held.removeAll(keepingCapacity: true); dirty = true }
        leads.removeAll(keepingCapacity: true)
    }
    /// LEAD: one of the track's own notes over the held chord. A note without a gate (strum, one-shot) lets go after 300 ms.
    func leadOn(midi: Float, vel: Float, gateId: Int) {
        guard midi.isFinite else { return }
        if leads.count >= 8 { leads.removeFirst() }
        leads.append((midi, vel.isFinite ? min(1, max(0, vel)) : 1, gateId, gateId == 0 ? Int(sampleRate * 0.3) : -1))
    }
    func followChord(_ c: DroneChord, climb: Int) {
        follow = c; dirty = true
        if climb != 0 { pendingClimb = climb }
    }

    // ---- block render ----
    func render(cfg: DroneConfig, frames: Int, bus: UnsafeMutablePointer<Float>, side: UnsafeMutablePointer<Float>) {
        if cfg.active != lastActive || cfg.keys != lastKeys {
            dirty = true; lastActive = cfg.active; lastKeys = cfg.keys
            if !cfg.active { held.removeAll(keepingCapacity: true); leads.removeAll(keepingCapacity: true) }   // leaving DRONE forgets KEYS and LEAD notes
        }
        var p = cfg.settings.c
        ph_drone_set_params(d, &p)
        ph_drone_set_tempo(d, cfg.bpm)
        if dirty {
            dirty = false
            var c = DroneChord()
            if cfg.active {
                if cfg.keys { for h in held { c.append(h.midi) } }
                else { c = follow }
            }
            var a: (Float, Float, Float, Float, Float, Float, Float, Float) = (c.n0, c.n1, c.n2, c.n3, c.n4, c.n5, c.n6, c.n7)
            let n = Int32(c.count), root = Int32(cfg.keys ? -1 : c.root)
            withUnsafePointer(to: &a) { tp in
                tp.withMemoryRebound(to: Float.self, capacity: 8) { ph_drone_set_chord(d, $0, n, root) }
            }
        }
        if pendingClimb != 0 {
            if cfg.active && !cfg.keys { ph_drone_climb(d, Int32(pendingClimb)) }
            pendingClimb = 0
        }
        // LEAD: the newest held note plays (FOLLOW only; KEYS makes the track's notes the chord instead)
        if !leads.isEmpty {
            for i in leads.indices where leads[i].left >= 0 { leads[i].left -= frames }
            leads.removeAll { $0.left < 0 && $0.gateId == 0 }
        }
        let want: Float = (cfg.active && !cfg.keys) ? (leads.last?.midi ?? .nan) : .nan
        if want.isNaN {
            if !leadSent.isNaN { ph_drone_lead_off(d); leadSent = .nan }
        } else if want != leadSent {
            ph_drone_lead_on(d, want, leads.last!.vel); leadSent = want
        }
        if ph_drone_is_active(d) != 0 { ph_drone_render(d, bus, side, Int32(frames)) }
    }
}
