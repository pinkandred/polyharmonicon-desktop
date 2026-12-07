import Foundation

/// One loaded sample (a ZONE of a sampler track), already trimmed. Everything past `rootMidi` is optional and defaults to the
/// old single-sample behaviour: mono, no loop, whole key range, whole velocity range, 1 ms attack, 5 ms release.
public struct SampleSlice {
    public var slot: Int           // pad / key-map slot
    public var samples: [Float]    // trimmed buffer (left, or the mono signal)
    public var sampleRate: Double
    public var rootMidi: Int
    public var samplesR: [Float]? = nil   // right channel; nil = mono
    public var lowKey = 0, highKey = 127          // inclusive key range (melodic tracks)
    public var lowVel = 1, highVel = 127          // inclusive velocity range 1…127
    public var tuneCents = 0.0                    // fine tune in cents: + raises the played pitch
    public var gain: Float = 1                    // linear zone gain
    public var reverse = false
    public var loopMode = 0                       // 0 off · 1 forward · 2 ping-pong
    public var loopStart = 0, loopEnd = 0         // frames inside `samples` (before reverse)
    public var crossfade = 0                      // loop crossfade, frames (forward loops)
    public var attackMs = 1.0, releaseMs = 5.0
    public var oneShot = false                    // ignore note-off, play to the end
    public init(slot: Int, samples: [Float], sampleRate: Double, rootMidi: Int) {
        self.slot = slot; self.samples = samples; self.sampleRate = sampleRate; self.rootMidi = rootMidi
    }
}

/// The parts of the voice engine that are tied to a platform's audio stack. iOS supplies an
/// AudioKit-backed implementation (theremin oscillators + DunneAudioKit sampler); other
/// platforms use `PortableExtras`. The pool calls the render-thread methods from the audio
/// thread only; everything else from control threads.
public protocol VoicePoolExtras: AnyObject {
    /// Non-real-time: (re)build internal state for a new sample rate / max block size.
    func prepare(sampleRate: Double, maxFrames: Int)
    /// Audio thread: add theremin + melodic-sampler audio into the per-track mono buses.
    func render(frames: Int, renderTime: Double, morph: [Float], buses: inout [[Float]])
    /// Audio thread: everything under `gateId` is released.
    func gateOff(_ gateId: Int)

    func startTheremin(freq: Double, track: Int, p1: SubOscParams, p2: SubOscParams)
    func setThereminFreq(_ freq: Double)
    func stopTheremin()

    func reloadSamples(track: Int, slices: [SampleSlice], isDrum: Bool)
    /// Zone-selection options for a track's bank (velocity cross-fade width in MIDI-velocity steps; 0 = discrete layers).
    func setSamplerOptions(track: Int, velocityFade: Int, legacyInterpolation: Bool)
    func samplerDrum(track: Int, note: Int, level: Double)
    func samplerMelodicOn(track: Int, note: Int, level: Double, gateId: Int)
    /// Same, with the velocity (0…1) that picks velocity layers kept apart from the loudness `level`.
    func samplerNoteOn(track: Int, note: Int, velocity: Double, level: Double, gateId: Int, drum: Bool)
    /// Audio thread, stereo-capable variant of `render`: sampler zones with a right channel add their side signal into `sides`.
    func render(frames: Int, renderTime: Double, morph: [Float], buses: inout [[Float]], sides: inout [[Float]])
    func samplerMelodicOff(track: Int, note: Int)
    /// Engine selection is authoritative: `routed` = the track's engine is SMPL. Leaving SMPL releases its sounding sample voices naturally and drops queued note-ons.
    /// No-op where the platform sampler cannot do it per track.
    func samplerSetRouted(track: Int, routed: Bool)
    func samplerTriggerCount(track: Int) -> Int
}

public extension VoicePoolExtras {
    func samplerSetRouted(track: Int, routed: Bool) {}
    func samplerTriggerCount(track: Int) -> Int { 0 }
    func samplerNoteOn(track: Int, note: Int, velocity: Double, level: Double, gateId: Int, drum: Bool) {
        if drum { samplerDrum(track: track, note: note, level: level) }
        else { samplerMelodicOn(track: track, note: note, level: level, gateId: gateId) }
    }
    func render(frames: Int, renderTime: Double, morph: [Float], buses: inout [[Float]], sides: inout [[Float]]) {
        render(frames: frames, renderTime: renderTime, morph: morph, buses: &buses)
    }
    func setSamplerOptions(track: Int, velocityFade: Int, legacyInterpolation: Bool) {}
}
