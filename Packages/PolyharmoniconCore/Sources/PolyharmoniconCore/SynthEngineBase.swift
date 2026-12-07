import Foundation

/// Platform-independent face of the audio engine: everything the sequencer/instrument layer
/// calls, forwarding to `VoicePool` with the same sample-accurate scheduling rules on every
/// platform. The iOS `SynthEngine` (AVAudioEngine) and the Linux one (PipeWire) subclass this
/// and add only device/session handling.
open class SynthEngineBase {
    public let pool = VoicePool()
    public var currentSampleRate: Double = 44100

    public init() {}

    // ---- sample-accurate clock bridge (v15) ----
    /// The audio thread's "now" in total frames rendered. The sequencer schedules against this.
    public func sampleTime() -> Int64 { pool.sampleTime() }
    /// Drop every scheduled-but-unfired event (transport stop).
    public func flushScheduled() { pool.flushScheduled() }

    /// Hook for subclasses to annotate a trigger (latency diagnostics) before it is queued.
    open func prepareTrigger(_ req: inout TriggerReq, atSample: Int64) {}

    public func noteOn(freq: Double, track: Int, level: Double, p1: SubOscParams, p2: SubOscParams,
                       gateId: Int = 0, atSample: Int64 = 0, pan: Float = 0) {
        var req = TriggerReq(freq: freq, level: level, track: track, p1: p1, p2: p2, gateId: gateId)
        req.pan = pan
        prepareTrigger(&req, atSample: atSample)
        if atSample > 0 { pool.schedule(.trig(req), at: atSample) } else { pool.queue(req) }
    }
    /// Live filter: push resolved cutoff/resonance to voices already sounding on this track.
    public func setTrackFilter(track: Int, c1: Double, r1: Double, c2: Double, r2: Double) {
        pool.setTrackFilter(track: track, c1: c1, r1: r1, c2: c2, r2: r2)
    }
    /// Live WAVE-voice parameters for sounding notes (see VoicePool.setTrackWave).
    public func setTrackWave(track: Int, a: WaveLive, b: WaveLive) { pool.setTrackWave(track: track, a: a, b: b) }
    /// Release every held voice started under this gateId (a single note or a whole held chord).
    public func noteOff(gateId: Int, atSample: Int64 = 0) {
        guard gateId != 0 else { return }
        if atSample > 0 { pool.schedule(.off(gateId), at: atSample) } else { pool.noteOff(gateId) }
    }
    public func startTheremin(freq: Double, track: Int, p1: SubOscParams, p2: SubOscParams) {
        pool.startTheremin(freq: freq, track: track, p1: p1, p2: p2)
    }
    public func setTheremin(freq: Double) { pool.setThereminFreq(freq) }
    public func stopTheremin() { pool.stopTheremin() }
    public func playDrum(buffer: [Float], level: Double, track: Int, atSample: Int64 = 0, pan: Float = 0) {
        var hit = DrumHit(buffer: buffer, level: Float(level), track: track)
        hit.pan = pan
        if atSample > 0 { pool.schedule(.hit(hit), at: atSample) } else { pool.queueHit(hit) }
    }
    /// One-shot sampler playback: non-destructive trim (start/end) + varispeed rate (B1).
    public func playSample(buffer: [Float], startFrame: Int, endFrame: Int, rate: Double, level: Double,
                           track: Int, atSample: Int64 = 0, pan: Float = 0) {
        let hit = DrumHit(buffer: buffer, level: Float(level), track: track,
                          startFrame: startFrame, endFrame: endFrame, rate: rate, pan: pan)
        if atSample > 0 { pool.schedule(.hit(hit), at: atSample) } else { pool.queueHit(hit) }
    }
    public func playMetronomeTick(_ accent: Bool, atSample: Int64 = 0) {
        let sr = currentSampleRate
        let n = max(1, Int(sr * 0.04))
        let freq = accent ? 1600.0 : 1000.0
        var buf = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / sr
            buf[i] = Float(sin(2 * .pi * freq * t) * exp(-t * 60) * (accent ? 0.5 : 0.32))
        }
        if atSample > 0 { pool.schedule(.metro(buf), at: atSample) } else { pool.queueMetro(buf) }
    }
    public func setFX(chains: [[FXSlotConfig]], lfos: [[LFOConfig]], bpm: Int) { pool.setFX(chains: chains, lfos: lfos, bpm: bpm) }
    /// Project scale + root and the sequencer grid, for the delay family's scale-aware / tempo-aligned modes.
    public func setFXMusic(scaleMask: Int, rootPC: Int) { pool.setFXMusic(scaleMask: scaleMask, rootPC: rootPC) }
    public func setFXClock(anchor: Int64, samplesPer16th: Double, running: Bool) { pool.setFXClock(anchor: anchor, samplesPer16th: samplesPer16th, running: running) }
    /// M2DX-Core: push per-track FM configs to the audio thread.
    public func setFM(_ c: [FMRuntimeConfig]) { pool.setFM(c) }
    /// DRONE (engine 6): per-track knobs / mode / tempo.
    public func setDrone(_ c: [DroneConfig]) { pool.setDrone(c) }
    /// DRONE FOLLOW: the sounding chord (an empty chord releases); climb ±1 plays the rise / fall.
    public func droneChord(track: Int, chord: DroneChord, climb: Int = 0, atSample: Int64 = 0) {
        pool.droneEvent(.droneChord(track: track, chord: chord, climb: climb), at: atSample)
    }
    /// DRONE KEYS: one of the track's own notes (released by noteOff(gateId:) like every engine).
    public func droneNoteOn(track: Int, midi: Double, gateId: Int, atSample: Int64 = 0) {
        pool.droneEvent(.droneOn(track: track, midi: Float(midi), gateId: gateId), at: atSample)
    }
    /// DRONE KEYS: forget every held note of the track (transport STOP).
    public func droneAllOff(track: Int) { pool.droneEvent(.droneAllOff(track: track)) }
    /// DRONE FOLLOW: one of the track's own notes as the LEAD over the held chord (released by noteOff(gateId:)).
    public func droneLeadOn(track: Int, midi: Double, level: Double, gateId: Int, atSample: Int64 = 0) {
        pool.droneEvent(.droneLead(track: track, midi: Float(midi), vel: Float(level), gateId: gateId), at: atSample)
    }
    /// CAPTURE: copy a track's frozen live ring (oldest→newest) for the sample library.
    public func captureLive(track: Int) -> [Float] { pool.captureLive(track) }
    /// UI: decimated live-ring peaks for the scrolling waveform (oldest→newest).
    public func liveWave(track: Int, bins: Int) -> [Float] { pool.liveWave(track, bins: bins) }
    /// Granular synth note-on. `ratio` = note frequency / sample root frequency (computed on the
    /// main thread, where the sample's rootMidi lives). Sample-accurate when atSample > 0.
    public func granNoteOn(track: Int, ratio: Double, level: Double, gateId: Int = 0, atSample: Int64 = 0) {
        if atSample > 0 { pool.schedule(.granOn(ratio: ratio, level: level, track: track, gateId: gateId), at: atSample) }
        else { pool.granNoteOn(ratio: ratio, level: level, track: track, gateId: gateId) }
    }
    public func fmNoteOn(freq: Double, level: Double, track: Int, gateId: Int = 0, atSample: Int64 = 0, pan: Float = 0) {
        if atSample > 0 { pool.schedule(.fmOn(freq: freq, level: level, track: track, gateId: gateId, pan: pan), at: atSample) }
        else { pool.fmNoteOn(freq: freq, level: level, track: track, gateId: gateId, pan: pan) }
    }
    /// v6 granular: push the per-track grain configs (live params + scrub) to the audio thread.
    public func setGranular(_ c: [GranularConfig]) { pool.setGranular(c) }
    /// v6 granular: hand a track's grainer its source buffer (srRatio = sourceSR / engineSR).
    public func setGranularBuffer(track: Int, buffer: [Float], srRatio: Double) { pool.setGranularBuffer(track, buffer, srRatio) }
    /// QUANTA voice: hand a track its prepared source object (see GranularSource).
    public func setGranularSource(track: Int, source: GranularSource?) { pool.setGranularSource(track, source) }
    /// v6.1 granular pad gate. action: 0 = release, 1 = hold-press (sustain), 2 = tap (2s burst).
    public func grainGate(track: Int, action: Int) { pool.grainGate(track, action) }
    public func collectGarbage() { pool.collectGarbage() }
    public func setTrackGains(_ g: [Float]) { pool.setGains(g) }
    public func setTrackPans(_ p: [Float]) { pool.setPan(p) }
    /// v4: per-track Osc1↔Osc2 morph (wavetable touch-strip crossfade). 0.5 = legacy even mix.
    public func setTrackMorph(_ m: [Float]) { pool.setMorph(m) }
    public func setSelectedTrack(_ track: Int) { pool.setSelectedTrack(track) }

    public func reloadSamplesForTrack(track: Int, slices: [SampleSlice], isDrum: Bool) {
        pool.extras?.reloadSamples(track: track, slices: slices, isDrum: isDrum)
    }
    public func triggerSamplerDrum(track: Int, note: Int, level: Double) {
        pool.extras?.samplerDrum(track: track, note: note, level: level)
    }
    public func triggerSamplerMelodicOn(track: Int, note: Int, level: Double, gateId: Int) {
        pool.extras?.samplerMelodicOn(track: track, note: note, level: level, gateId: gateId)
    }
    /// Sample-accurate sampler note (fires at `atSample` on the render clock; 0 = next block).
    public func samplerNoteOn(track: Int, note: Int, velocity: Double, level: Double, gateId: Int, drum: Bool, atSample: Int64 = 0) {
        if atSample > 0 { pool.schedule(.samplerOn(track: track, note: note, velocity: velocity, level: level, gateId: gateId, drum: drum), at: atSample) }
        else { pool.extras?.samplerNoteOn(track: track, note: note, velocity: velocity, level: level, gateId: gateId, drum: drum) }
    }
    /// True when the portable SMPL engine is behind the pool: it takes sample-accurate note times and applies zone gain itself.
    public var samplerIsNative: Bool { pool.extras is PortableExtras }
    public func setSamplerOptions(track: Int, velocityFade: Int, legacyInterpolation: Bool) {
        pool.extras?.setSamplerOptions(track: track, velocityFade: velocityFade, legacyInterpolation: legacyInterpolation)
    }
    /// Tell the sampler whether `track`'s engine is SMPL. Leaving SMPL releases its sounding sample voices (natural tails, no click) and drops queued note-ons.
    public func setSamplerRouted(track: Int, routed: Bool) { pool.extras?.samplerSetRouted(track: track, routed: routed) }
    /// Note-ons the portable sampler has received for `track` (0 on platforms without it).
    public func samplerTriggerCount(track: Int) -> Int { pool.extras?.samplerTriggerCount(track: track) ?? 0 }
    public func triggerSamplerMelodicOff(track: Int, note: Int) {
        pool.extras?.samplerMelodicOff(track: track, note: note)
    }
}
