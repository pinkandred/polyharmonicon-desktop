import Foundation

private struct StealTail {
    var active = false
    var elapsed = 0.0
    var level = 1.0
    var track = 0
    var gated = false
    var releaseAt = -1.0
    var framesRemaining = 0
    var pan: Float = 0
    var subA = SubState()
    var subB = SubState()
    var card = VoiceCard()
}

public struct FXSnap {
    public init() {}
    public var chains: [[FXSlotConfig]] = Array(repeating: Array(repeating: FXSlotConfig(), count: 6), count: phTrackCount)
    public var lfos: [[LFOConfig]] = Array(repeating: Array(repeating: LFOConfig(), count: 6), count: phTrackCount)
    public var synthAudioTargetCodes: [[Int]] = Array(repeating: Array(repeating: -1, count: 6), count: phTrackCount)
    public var bpm: Int = 120          // v5: pushed for tempo-synced delay + LFO on the audio thread
}

/// Musical state the delay family uses (control thread → render thread, try-locked once per block).
struct FXMusicSnap {
    var scaleMask = 0b0101_1010_1101
    var rootPC = 0
    var anchor: Int64 = 0
    var samplesPer16th = 0.0
    var running = false
}

public final class VoicePool {
    private static let stealTailFrames = 64       // 1.33 ms at 48 kHz; transition only
    /// Platform-specific extras (AudioKit theremin + sampler on iOS, portable ones on Linux).
    public var extras: VoicePoolExtras?
    public var sampleRate: Double = 44100 {
        didSet {
            for p in processors { p.sampleRate = sampleRate }
            for gr in grainers { gr.allocFeedback(sr: sampleRate) }
            allocBuses()
            extras?.prepare(sampleRate: sampleRate, maxFrames: maxFrames)
        }
    }
    private var voices: [Voice]
    // One bounded retained tail per active voice slot. A tail is rendered only when that
    // slot is stolen; ordinary note releases never enter this pool.
    private var stealTails: [StealTail]
    public var releaseHardeningTailCapacity: Int { stealTails.count }
    public var releaseHardeningActiveTailCount: Int { stealTails.filter(\.active).count }
    public var releaseHardeningTailFrames: Int { Self.stealTailFrames }
    public func releaseHardeningRetainTail(from voice: Voice) { retainStealTail(voice) }
    public func releaseHardeningRenderTail(frames: Int = 64) {
        renderStealTails(frames: frames, sampleRate: sampleRate, morph: Array(repeating: 0.5, count: phTrackCount))
    }
    private let pending = PHLock([TriggerReq]())
    private let pendingOffs = PHLock([Int]())   // gateIds released since last block
    // Live filter sweeps: (track, cutoff1, res1, cutoff2, res2) applied to sounding voices next block.
    private let pendingFilter = PHLock([(track: Int, c1: Double, r1: Double, c2: Double, r2: Double)]())
    private let pendingWave = PHLock([(track: Int, a: WaveLive, b: WaveLive)]())

    private let pendingDrums = PHLock([DrumHit]())
    private var drumPlayers: [DrumPlayer]

    private let pendingMetro = PHLock([[Float]]())
    private var metroBuf: [Float] = []
    private var metroPos = 0

    // ---- M2DX-Core FM (trackEngine == 4) ----
    private let fmLock = PHLock([FMRuntimeConfig](repeating: FMRuntimeConfig(), count: phTrackCount))
    private let pendingFMOn = PHLock([(freq: Double, level: Double, track: Int, gateId: Int, pan: Float)]())
    private var fmBanks: [M2DXVoiceBank] = (0..<phTrackCount).map { _ in M2DXVoiceBank() }

    // ---- DRONE (trackEngine == 6): one self-contained C voice per track (Sources/PHDrone) ----
    private let droneLock = PHLock([DroneConfig](repeating: DroneConfig(), count: phTrackCount))
    private var cDrone = [DroneConfig](repeating: DroneConfig(), count: phTrackCount)
    private let droneTracks: [DroneTrack] = (0..<phTrackCount).map { _ in DroneTrack(sampleRate: 48000) }
    private var droneSR: Double = 48000
    /// Untimed DRONE events (FOLLOW chord changes, STOP): their own queue so a transport flush of the scheduled
    /// events can never swallow a release. Drained in place on the render thread (capacity reserved, nothing freed there).
    private let pendingDrone: PHLock<[SchedEvent]> = {
        var q = [SchedEvent](); q.reserveCapacity(256); return PHLock(q)
    }()

    // ---- v6 granular ----
    private let granLock = PHLock([GranularConfig](repeating: GranularConfig(), count: phTrackCount))
    private let pendingGranBuf = PHLock([(track: Int, buf: [Float], srRatio: Double)]())
    // v6.1 pad gate events: action 0 = release (stop spawning), 1 = hold (sustain), 2 = tap (2s burst).
    private let pendingGranGate = PHLock([(track: Int, action: Int)]())
    private let pendingGranSrc = PHLock([(track: Int, src: GranularSource?)]())      // QUANTA sources (prepared on the control thread)
    private let sourceGarbage = PHLock([GranularSource]())
    private var deferredSources: [GranularSource] = { var a = [GranularSource](); a.reserveCapacity(16); return a }()
    private let pendingGranOn = PHLock([(ratio: Double, level: Double, track: Int, gateId: Int)]())
    private var grainers: [Grainer]
    public let deallocQueue = PHLock([[Float]]())

    // ---- sample-accurate clock (v15) ----
    // The render callback owns musical time: `clock` counts every frame ever rendered, and
    // `scheduled` holds future events (kept sorted by the main thread) that fire at exact sample
    // positions — render() splits the buffer at event times so a note starts on its sample, not
    // at the next buffer boundary.
    public enum SchedEvent {
        case trig(TriggerReq)
        case fmOn(freq: Double, level: Double, track: Int, gateId: Int, pan: Float)
        case granOn(ratio: Double, level: Double, track: Int, gateId: Int)
        case off(Int)
        case hit(DrumHit)
        case metro([Float])
        case diagnosticImpulse(Int64)
        case samplerOn(track: Int, note: Int, velocity: Double, level: Double, gateId: Int, drum: Bool)
        /// DRONE FOLLOW: the chord the instrument is sounding (count 0 = release); climb ±1 = the climb moved a row.
        case droneChord(track: Int, chord: DroneChord, climb: Int)
        /// DRONE KEYS: a note of the track's own (released by its gateId like every engine).
        case droneOn(track: Int, midi: Float, gateId: Int)
        /// DRONE KEYS: drop every held note of the track (transport STOP / all notes off).
        case droneAllOff(track: Int)
        /// DRONE FOLLOW: one of the track's own notes, played as the LEAD over the held chord (released by its gateId).
        case droneLead(track: Int, midi: Float, vel: Float, gateId: Int)
    }
    private let clock = PHClock()
    private let scheduled = PHLock([(at: Int64, ev: SchedEvent)]())
    private var dueScratch: [(at: Int64, ev: SchedEvent)] = []      // audio-thread only

    /// Total frames rendered so far — the musical "now" for scheduling (any thread).
    public func sampleTime() -> Int64 { clock.value }
    /// (render-clock sample, CoreAudio host time) of the most recent buffer start — lets host time
    /// and the sample clock be converted continuously, instead of via "now", which is only as fine
    /// as a render buffer (the sample clock jumps ~10 ms at a time).
    private let hostAnchor = PHLock((sample: Int64(0), host: UInt64(0)))
    public func clockAnchor() -> (sample: Int64, host: UInt64) { hostAnchor.withLock { $0 } }

    /// Enqueue an event at an absolute sample time. Insert-sorted here (main thread) so the
    /// audio thread only ever peels a prefix — no sorting or allocation on the render path.
    public func schedule(_ ev: SchedEvent, at: Int64) {
        scheduled.withLock { s in
            let idx = s.firstIndex { $0.at > at } ?? s.count
            s.insert((at, ev), at: idx)
        }
    }
    /// Drop every not-yet-fired scheduled event (transport stop).
    public func flushScheduled() { scheduled.withLock { $0.removeAll(keepingCapacity: true) } }

    // ---- diagnostics (used by the app's release-hardening tests / latency tooling) ----
    // Pointer-based so they run anywhere; the app wraps them with AVFoundation buffers.
    /// Called (audio thread) when a diagnostic impulse marker is rendered:
    /// (id, sample, callbackHostTime, callbackSample, sampleRate).
    public var diagnosticMarkRendered: ((Int64, Int64, UInt64, Int64, Double) -> Void)?

    public func diagnosticResetFixture() {
        scheduled.withLock { $0.removeAll(keepingCapacity: true) }
        pending.withLock { $0.removeAll(keepingCapacity: true) }
        pendingOffs.withLock { $0.removeAll(keepingCapacity: true) }
        diagnosticPendingImpulseID = 0
        diagnosticRenderedEvents.removeAll(keepingCapacity: true)
        clock.value = 0
    }

    public func diagnosticScheduleNormalTrigger(id: Int64, at sample: Int64) {
        var req = TriggerReq()
        req.freq = 440
        req.level = 0.25
        req.track = 0
        req.p1.attack = 0.01
        req.p2.attack = 0.01
        req.diagnosticImpulseID = id
        schedule(.trig(req), at: sample)
    }

    public func diagnosticScheduleDirectImpulse(id: Int64, at sample: Int64) {
        schedule(.diagnosticImpulse(id), at: sample)
    }

    public func diagnosticScheduleLoadNote(at sample: Int64, track: Int) {
        var req = TriggerReq()
        req.freq = 110.0 * pow(2.0, Double(track % 12) / 12.0)
        req.level = 0.2
        req.track = max(0, min(phTrackCount - 1, track))
        schedule(.trig(req), at: sample)
    }

    /// Render `frames` (clamped to maxFrames) into `left`; returns channel 0.
    public func diagnosticRenderFixture(frames: Int) -> [Float] {
        let count = max(1, min(frames, maxFrames))
        var l = [Float](repeating: 0, count: count), r = [Float](repeating: 0, count: count)
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            render(left: lp.baseAddress!, right: rp.baseAddress!, frames: count, callbackHostTime: 0)
        } }
        return l
    }

    /// Render one plain note (optionally spread) for `blocks` × 256 frames; returns L and R energy.
    public func diagnosticRenderNoteEnergy(pan: Float, blocks: Int = 40) -> (l: Double, r: Double) {
        diagnosticResetFixture()
        // Silence anything still ringing from earlier fixture use so only this note is measured.
        for v in voices { v.active = false }
        for i in stealTails.indices { stealTails[i].active = false }
        for d in drumPlayers { d.active = false }
        var req = TriggerReq()
        req.freq = 220; req.level = 0.8; req.track = 0; req.pan = pan
        req.p1.attack = 0.005; req.p2.attack = 0.005
        queue(req)
        var lb = [Float](repeating: 0, count: 256), rb = [Float](repeating: 0, count: 256)
        var l = 0.0, r = 0.0
        for _ in 0..<blocks {
            lb.withUnsafeMutableBufferPointer { lp in rb.withUnsafeMutableBufferPointer { rp in
                render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 256, callbackHostTime: 0)
            } }
            for i in 0..<256 { l += Double(lb[i] * lb[i]); r += Double(rb[i] * rb[i]) }
        }
        return (l, r)
    }

    public func diagnosticRenderedEventSamples() -> [(id: Int64, sample: Int64)] {
        diagnosticRenderedEvents
    }

    // ---- level meters for the UI: post-fader peak per track (written on the render thread, read by the UI) ----
    public let meterTracks: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: phTrackCount); p.initialize(repeating: 0, count: phTrackCount); return p }()
    private let meterFall: Float = 0.982        // per render block (~5 ms at 256 frames) ≈ 300 ms VU ballistics

    // ---- master bus stage (glue + ceiling) ----
    private let masterBus = MasterBus()

    // ---- Selected track for RealtimeScope ----
    private let selectedTrackLock = PHLock(0)
    public func setSelectedTrack(_ track: Int) {
        selectedTrackLock.withLock { $0 = track }
    }

    private let fxLock = PHLock(FXSnap())
    private let fxMusicLock = PHLock(FXMusicSnap())
    private var cMusic = FXMusicSnap()
    // the pitch (MIDI) of the most recent note per track, for scale-aware effects: chord notes arriving within 60 ms keep the lowest
    private var lastNote = [Double](repeating: -1, count: phTrackCount)
    private var lastNoteAt = [Double](repeating: -1, count: phTrackCount)
    private var processors: [TrackFXProcessor]
    private let gainLock = PHLock([Float](repeating: 1, count: phTrackCount))
    private let panLock = PHLock([Float](repeating: 0.5, count: phTrackCount)) // 0=hard L, 1=hard R
    // v4 Osc1↔Osc2 morph (wavetable touch strip). 0…1: 0 = all osc1, 1 = all osc2. 0.5 = even (== legacy).
    private let morphLock = PHLock([Float](repeating: 0.5, count: phTrackCount))
    private let maxFrames = 8192
    private var buses: [[Float]]            // per-track mono working buffer (pre-pan)
    private var sideBuses: [[Float]]        // per-track granular stereo-side component (dry, post-FX add)
    private var liveTap: [[Float]]          // per-track audible mid captured in the sum loop for live granular
    private var liveNeed = [Bool](repeating: false, count: phTrackCount)  // which tracks any grainer is sampling this block
    private var scratchL: [Float]           // per-track stereo output scratch (reused across tracks)
    private var scratchR: [Float]
    private var voiceSideScratch: [Float]   // per-voice unison stereo-side scratch (pre-filter, reused per chain)
    private var renderTime: Double = 0      // block-clock for audio-thread LFO resolution
    // Render-thread copies of control-thread snapshots: refreshed by try-lock each block, and
    // simply reused when the control thread happens to hold the lock.
    private var cMorph = [Float](repeating: 0.5, count: phTrackCount)
    private var cGran = [GranularConfig](repeating: GranularConfig(), count: phTrackCount)
    private var cFM = [FMRuntimeConfig](repeating: FMRuntimeConfig(), count: phTrackCount)
    private var cSel = 0
    private var cFX = FXSnap()
    private var cGain = [Float](repeating: 1, count: phTrackCount)
    private var cPan = [Float](repeating: 0.5, count: phTrackCount)
    private var diagnosticPendingImpulseID: Int64 = 0
    private var diagnosticRenderSample: Int64 = 0
    private var diagnosticCallbackHostTime: UInt64 = 0
    private var diagnosticCallbackSample: Int64 = 0
    private var diagnosticRenderedEvents: [(id: Int64, sample: Int64)] = []

    /// synth_lab only: sees each track's voice sum before its insert FX (nil in the instrument).
    /// Output tap for RESAMPLE (sampling another track / the master) and deterministic AUTO SAMPLE sources.
    public let resampleTap = ResampleTap()
    public var labPreFXTap: ((_ track: Int, _ bus: UnsafeBufferPointer<Float>) -> Void)?
    /// synth_lab only: active voice count.
    public var labActiveVoices: Int { voices.filter(\.active).count }

    /// Per-voice oscillator scratch (pre-filter), reused for every chain.
    private var voiceOscScratch: [Float]

    public init(maxVoices: Int = 16) {
        voices = (0..<maxVoices).map { i in
            let v = Voice()
            // each voice slot is its own "voice card": its own calibration residue and thermal wander
            v.card = VoiceCard(seed: 0xA5A5_1234_0000_0001 &+ UInt64(i) &* 0x9E3779B97F4A7C15)
            return v
        }
        stealTails = (0..<maxVoices).map { _ in StealTail() }
        drumPlayers = (0..<24).map { _ in DrumPlayer() }
        grainers = (0..<phTrackCount).map { _ in Grainer() }
        for gr in grainers { gr.allocFeedback(sr: sampleRate) }
        processors = (0..<phTrackCount).map { _ in TrackFXProcessor() }
        buses = (0..<phTrackCount).map { _ in [Float](repeating: 0, count: 8192) }
        sideBuses = (0..<phTrackCount).map { _ in [Float](repeating: 0, count: 8192) }
        liveTap = (0..<phTrackCount).map { _ in [Float](repeating: 0, count: 8192) }
        scratchL = [Float](repeating: 0, count: 8192)
        scratchR = [Float](repeating: 0, count: 8192)
        voiceSideScratch = [Float](repeating: 0, count: 8192)
        voiceOscScratch = [Float](repeating: 0, count: 8192)
        // Headroom so the render thread's append never reallocates between collections
        // (a stopped transport still takes live drum rolls at up to ~64 hits/s).
        deallocQueue.withLock { $0.reserveCapacity(256) }

        _ = analogTables.count       // same for the band-limited subtractive shapes
        dueScratch.reserveCapacity(64)   // scheduled-event drain never allocates on the audio thread
    }

    private func allocBuses() {
        buses = (0..<phTrackCount).map { _ in [Float](repeating: 0, count: maxFrames) }
        sideBuses = (0..<phTrackCount).map { _ in [Float](repeating: 0, count: maxFrames) }
        liveTap = (0..<phTrackCount).map { _ in [Float](repeating: 0, count: maxFrames) }
        scratchL = [Float](repeating: 0, count: maxFrames)
        scratchR = [Float](repeating: 0, count: maxFrames)
        voiceSideScratch = [Float](repeating: 0, count: maxFrames)
        voiceOscScratch = [Float](repeating: 0, count: maxFrames)
    }

    public func queue(_ r: TriggerReq) { pending.withLock { $0.append(r) } }
    /// Live filter update — applied to every sounding voice of the track on the next render block.
    public func setTrackFilter(track: Int, c1: Double, r1: Double, c2: Double, r2: Double) {
        pendingFilter.withLock { $0.append((track, c1, r1, c2, r2)) }
    }
    /// Live WAVE parameters (scan, unison, motion, contour, character) — applied to sounding WAVE-voice notes of the track
    /// on the next render block; the voice smooths them, so a 60 Hz stream of pushes is a glide, not a staircase.
    public func setTrackWave(track: Int, a: WaveLive, b: WaveLive) {
        pendingWave.withLock { if $0.count < 256 { $0.append((track, a, b)) } }
    }
    public func noteOff(_ gateId: Int) { pendingOffs.withLock { $0.append(gateId) } }
    public func queueDrum(_ buffer: [Float], _ level: Float, _ track: Int) {
        pendingDrums.withLock { $0.append(DrumHit(buffer: buffer, level: level, track: track)) }
    }
    public func queueHit(_ hit: DrumHit) { pendingDrums.withLock { $0.append(hit) } }
    public func queueMetro(_ buffer: [Float]) { pendingMetro.withLock { $0.append(buffer) } }
    /// Per-track control arrays always reach the render thread at full width: a caller holding fewer tracks (an eight-track
    /// project, a test) leaves the remaining tracks at their defaults instead of letting the render thread index past the end.
    static func fitTracks<T>(_ a: [T], _ pad: @autoclosure () -> T) -> [T] {
        a.count >= phTrackCount ? Array(a.prefix(phTrackCount)) : a + (a.count..<phTrackCount).map { _ in pad() }
    }
    public func setFX(chains: [[FXSlotConfig]], lfos: [[LFOConfig]], bpm: Int) {
        var preparedChains = VoicePool.fitTracks(chains, Array(repeating: FXSlotConfig(), count: 6))
        preparedChains = preparedChains.map { chain in Array(chain.prefix(6)) + (min(chain.count, 6)..<6).map { _ in FXSlotConfig() } }
        var preparedLFOs = VoicePool.fitTracks(lfos, Array(repeating: LFOConfig(), count: 6))
        preparedLFOs = preparedLFOs.map { bank in Array(bank.prefix(6)) + (min(bank.count, 6)..<6).map { _ in LFOConfig() } }
        var audioCodes = Array(repeating: Array(repeating: -1, count: 6), count: phTrackCount)
        for t in 0..<min(preparedChains.count, phTrackCount) {
            for s in 0..<min(preparedChains[t].count, 6) {
                for key in FXParam.allCases {
                    preparedChains[t][s].runtimeParams[key.rawValue] = preparedChains[t][s].params[fxParamName(key)] ?? 50
                }
                if preparedChains[t][s].type == "compression" {
                    switch preparedChains[t][s].mode {
                    case "punch": preparedChains[t][s].runtimeMode = 1
                    case "limiter": preparedChains[t][s].runtimeMode = 2
                    default: preparedChains[t][s].runtimeMode = 0
                    }
                }
            }
            for i in 0..<min(preparedLFOs[t].count, 6) {
                let id = preparedLFOs[t][i].targetId
                if id == "sound-\(t)-pan" { audioCodes[t][i] = 1 }
                else if id == "sound-\(t)-volume" { audioCodes[t][i] = 2 }
                for slot in 0..<6 {
                    for key in FXParam.allCases where id == "fx-\(t)-\(slot)-\(fxParamName(key))" {
                        preparedLFOs[t][i].runtimeTarget = ((t * 6) + slot) * FXParam.allCases.count + key.rawValue
                    }
                }
            }
        }
        let finalChains = preparedChains
        let finalLFOs = preparedLFOs
        let finalAudioCodes = audioCodes
        fxLock.withLock {
            $0.chains = finalChains; $0.lfos = finalLFOs
            $0.synthAudioTargetCodes = finalAudioCodes; $0.bpm = bpm
        }
        for t in 0..<min(preparedChains.count, processors.count) {
            processors[t].prepare(slots: preparedChains[t])
        }
    }
    /// Project scale (bit i = semitone i above the root is in the scale) and root pitch class, for scale-aware effects (GRANULAR DELAY).
    public func setFXMusic(scaleMask: Int, rootPC: Int) { fxMusicLock.withLock { $0.scaleMask = scaleMask; $0.rootPC = ((rootPC % 12) + 12) % 12 } }
    /// Sequencer grid for tempo-aligned effects (REVERSE, GRANULAR): the render-clock sample of a 16th-note boundary and the 16th's length.
    public func setFXClock(anchor: Int64, samplesPer16th: Double, running: Bool) {
        fxMusicLock.withLock { $0.anchor = anchor; $0.samplesPer16th = samplesPer16th; $0.running = running }
    }
    @inline(__always) private func noteSeen(_ track: Int, freq: Double) {
        guard track >= 0 && track < phTrackCount && freq > 20 else { return }
        let midi = 69 + 12 * log2(freq / 440)
        if lastNoteAt[track] >= 0 && renderTime - lastNoteAt[track] < 0.06 * sampleRate { lastNote[track] = min(lastNote[track], midi) } else { lastNote[track] = midi }
        lastNoteAt[track] = renderTime
    }
    public func setFM(_ c: [FMRuntimeConfig]) { let f = VoicePool.fitTracks(c, FMRuntimeConfig()); fmLock.withLock { $0 = f } }
    public func setDrone(_ c: [DroneConfig]) { let f = VoicePool.fitTracks(c, DroneConfig()); droneLock.withLock { $0 = f } }
    /// DRONE event now (next block) — or at an exact sample through the scheduler when `at` > 0.
    public func droneEvent(_ ev: SchedEvent, at: Int64 = 0) {
        if at > 0 { schedule(ev, at: at); return }
        pendingDrone.withLock { q in if q.count < 256 { q.append(ev) } }
    }
    public func fmNoteOn(freq: Double, level: Double, track: Int, gateId: Int, pan: Float = 0) {
        pendingFMOn.withLock { $0.append((freq, level, track, gateId, pan)) }
    }
    public func granNoteOn(ratio: Double, level: Double, track: Int, gateId: Int) {
        pendingGranOn.withLock { $0.append((ratio, level, track, gateId)) }
    }
    public func setGranular(_ c: [GranularConfig]) { let f = VoicePool.fitTracks(c, GranularConfig()); granLock.withLock { $0 = f } }
    /// Main-thread copy of a render-published track snapshot for CAPTURE.
    public func captureLive(_ track: Int) -> [Float] {
        guard track >= 0, track < phTrackCount else { return [] }
        return grainers[track].captureLiveSnapshot()
    }
    public func liveWave(_ track: Int, bins: Int) -> [Float] {
        guard track >= 0, track < phTrackCount else { return [] }
        return grainers[track].liveWaveBins(bins)
    }
    /// Hand a fresh source buffer to a track's grainer (drained on the audio thread next block).
    /// QUANTA: hand a track its prepared source (nil clears). Drained on the audio thread; the old source is retired off-thread.
    public func setGranularSource(_ track: Int, _ src: GranularSource?) {
        pendingGranSrc.withLock { $0.append((track, src)) }
    }
    public func setGranularBuffer(_ track: Int, _ buf: [Float], _ srRatio: Double) {
        pendingGranBuf.withLock { $0.append((track, buf, srRatio)) }
    }
    /// v6.1 pad-gated playback. action: 0 = release, 1 = hold-press (sustain), 2 = tap (2s burst).
    public func grainGate(_ track: Int, _ action: Int) { pendingGranGate.withLock { $0.append((track, action)) } }
    
    public func collectGarbage() {
        _ = deallocQueue.withLock { s -> [[Float]] in
            let t = s; s.removeAll(keepingCapacity: true); return t
        }
        _ = sourceGarbage.withLock { s -> [GranularSource] in
            let t = s; s.removeAll(keepingCapacity: true); return t
        }
        // Safely deallocated when trash falls out of scope (on the caller's thread)
    }
    public func setGains(_ g: [Float]) { let f = VoicePool.fitTracks(g, 1); gainLock.withLock { $0 = f } }
    public func setPan(_ p: [Float]) { let f = VoicePool.fitTracks(p, 0.5); panLock.withLock { $0 = f } }
    public func setMorph(_ m: [Float]) { let f = VoicePool.fitTracks(m, 0.5); morphLock.withLock { $0 = f } }

    /// Audio-thread LFO resolve for pan (mirrors the FX `P()` math, FX LFO bank).
    private func moddedAudio(_ targetCode: Int, base: Double, lfos: [LFOConfig], targetCodes: [Int], tBlock: Double, bpm: Int) -> Double {
        var v = base
        for (idx, lfo) in lfos.enumerated() where lfo.enabled && lfo.depth > 0 && idx < targetCodes.count && targetCodes[idx] == targetCode {
            v += lfoShape(lfo.waveform, tBlock * lfoFrequency(lfo, bpm: bpm)) * (lfo.depth / 100) * 0.5 * 100
        }
        return max(0, min(100, v))
    }

    public func startTheremin(freq: Double, track: Int, p1: SubOscParams, p2: SubOscParams) {
        extras?.startTheremin(freq: freq, track: track, p1: p1, p2: p2)
    }
    public func setThereminFreq(_ freq: Double) { extras?.setThereminFreq(freq) }
    public func stopTheremin() { extras?.stopTheremin() }

    private func freeVoice() -> Voice {
        if let f = voices.first(where: { !$0.active }) { return f }
        return voices.max(by: { $0.elapsed < $1.elapsed })!
    }

    /// Preserve the currently rendered state before assign() resets the stolen slot. The fixed
    /// pool is intentionally bounded: if every tail is still fading, replace the tail with the
    /// shortest remaining fade. That limits the discarded signal to the smallest retained level
    /// instead of allowing tail storage or render work to grow without bound.
    private func retainStealTail(_ voice: Voice) {
        var selected = -1
        var shortest = Int.max
        for i in stealTails.indices {
            if !stealTails[i].active {
                selected = i
                break
            }
            if stealTails[i].framesRemaining < shortest {
                shortest = stealTails[i].framesRemaining
                selected = i
            }
        }
        guard selected >= 0 else { return }
        stealTails[selected].active = true
        stealTails[selected].elapsed = voice.elapsed
        stealTails[selected].level = voice.level
        stealTails[selected].track = voice.track
        stealTails[selected].gated = voice.gated
        stealTails[selected].releaseAt = voice.releaseAt
        stealTails[selected].framesRemaining = Self.stealTailFrames
        stealTails[selected].pan = voice.pan
        stealTails[selected].subA = voice.subA
        stealTails[selected].subB = voice.subB
        stealTails[selected].card = voice.card
    }

    private func assign(_ r: TriggerReq) {
        noteSeen(r.track, freq: r.freq)
        let v = freeVoice()
        if v.active { retainStealTail(v) }
        // Velocity routing (FILT page): VEL>AMP dials how much velocity drives the VCA
        // (1 = legacy full scaling, 0 = every note lands at full level), and VEL>FLT scales
        // the filter-env sweep so soft notes stay darker. Both resolve here, where the
        // note's velocity is known, so the render loop stays branch-free.
        let vel = min(1.0, max(0.0, r.level))
        v.active = true; v.elapsed = 0; v.track = r.track
        v.level = (1.0 - r.p1.velToAmp) + r.p1.velToAmp * vel
        v.gateId = r.gateId; v.gated = r.gateId != 0; v.releaseAt = -1
        v.pan = r.pan.isFinite ? max(-1, min(1, r.pan)) : 0
        
        // Pick a free slot on this track without allocating (was voices.filter{}.map{} — two heap
        // arrays per note-on on the audio thread). Bitmask over the ≤16 slots instead.
        var occupiedMask: UInt32 = 0
        for other in voices where other !== v && other.active && other.track == r.track {
            let s = other.slotIndex
            if s >= 0 && s < 16 { occupiedMask |= (UInt32(1) << UInt32(s)) }
        }
        var freeSlot = 0
        for s in 0..<16 where (occupiedMask & (UInt32(1) << UInt32(s))) == 0 { freeSlot = s; break }
        v.slotIndex = freeSlot
        
        v.subA = SubState(); v.subB = SubState()
        v.subA.curSR = sampleRate; v.subB.curSR = sampleRate
        v.subA.p = r.p1; v.subB.p = r.p2
        // VEL>FLT: soft notes shrink the filter-env sweep toward static.
        v.subA.fenvEff = r.p1.fenvOct * (1.0 - r.p1.velToFilt * (1.0 - vel))
        v.subB.fenvEff = r.p2.fenvOct * (1.0 - r.p2.velToFilt * (1.0 - vel))
        v.subA.freq = r.freq * r.p1.octMult * r.p1.detune
        v.subB.freq = r.freq * r.p2.octMult * r.p2.detune
        v.subA.total = r.p1.attack + r.p1.decay + r.p1.release
        v.subB.total = r.p2.attack + r.p2.decay + r.p2.release

        // Analog slop: every note starts at a fresh oscillator phase (real VCOs free-run),
        // each chain gets its own drift walk, and A/B sit ±0.8 cents apart like two VCOs
        // that were tuned this morning.
        v.subA.phase = noteRand(); v.subB.phase = noteRand()
        v.subA.uPh1 = noteRand(); v.subA.uPh2 = noteRand()
        v.subB.uPh1 = noteRand(); v.subB.uPh2 = noteRand()
        noteSeed ^= noteSeed << 13; noteSeed ^= noteSeed >> 7
        v.subA.driftSeed = noteSeed | 1
        v.subB.driftSeed = (noteSeed &* 0x9E3779B97F4A7C15) | 1
        v.subA.driftCenter = 0.8
        v.subB.driftCenter = -0.8
        if r.p1.voiceModel == 1 {
            // ANALOG voice: free-running VCO pairs, contours and ladder state start here (AnalogVoice.swift).
            // Chain B plays at its octave only — the classic voice's fixed ×1.01 is replaced by each chain's
            // own VCO-pair DETUNE and the card's calibration residue.
            v.subB.freq = r.freq * r.p2.octMult
            AnalogVoice.noteOn(&v.subA, &v.subB, card: &v.card, noteFreq: r.freq,
                               now: renderTime / sampleRate, sr: sampleRate,
                               phases: SIMD4(noteRand(), noteRand(), noteRand(), noteRand()))
            v.subA.total = r.p1.attack + r.p1.decay + r.p1.release * AnalogVoice.releaseTail
            v.subB.total = r.p2.attack + r.p2.decay + r.p2.release * AnalogVoice.releaseTail
        }
        v.subA.noteVel = vel; v.subB.noteVel = vel
        if r.p1.voiceModel == 2 && r.p1.oscType == 1 {
            // WAVE voice: the centre oscillator starts at phase 0, exactly in tune (no drift walk) — see WaveVoice.swift
            v.subA.phase = 0; v.subB.phase = 0
            v.subA.driftCenter = 0; v.subB.driftCenter = 0
            WaveVoice.noteOn(&v.subA, side1: noteRand(), side2: noteRand())
            WaveVoice.noteOn(&v.subB, side1: noteRand(), side2: noteRand())
        }
        if r.diagnosticImpulseID != 0 {
            diagnosticPendingImpulseID = r.diagnosticImpulseID
        }
    }

    private var noteSeed: UInt64 = 0x243F6A8885A308D3
    @inline(__always) private func noteRand() -> Double {
        noteSeed ^= noteSeed << 13; noteSeed ^= noteSeed >> 7; noteSeed ^= noteSeed << 17
        return Double(noteSeed & 0xFFFFFF) / Double(0xFFFFFF)
    }

    private func renderVoiceChainStandalone(
        sub: inout SubState,
        elapsed: Double,
        weight: Double,
        gated: Bool,
        releaseAt: Double,
        level: Double,
        fadeStart: Float = 1,
        fadeEnd: Float = 1,
        pan: Float = 0,
        track: Int,
        sr: Double,
        frames: Int
    ) {
        // All valid ordinary voice modes (subtractive, wavetable, and sample) are rendered by
        // the owned DSP path. The legacy AudioKit branch is retained only for theremin below.
        // Cutoff sweeps during attack/decay, then holds constant; resonance is fixed for the note.
        // Fed straight into the inline ladder below — no AudioUnitSetParameter, no RT-thread stall.
        let coeffs = sub.getCoeffs(elapsed: elapsed)

        // v12 unison goes stereo: the side-voice difference (s1−s2) is collected here and
        // added into the track's side-bus (mixed +L/−R around the FX'd mid downstream —
        // the same plumbing the granular per-grain scatter rides).
        let wave2 = sub.p.voiceModel == 2 && sub.p.oscType == 1 && sub.p.wb != nil && sub.p.sampleBuffer == nil
        var unisonStereo = sub.p.sampleBuffer == nil && sub.p.oscType == 1 && sub.uGain > 0 && !wave2

        if !sub.sampleActive { sub.updateDrift(frames: frames, sr: sr) }

        // Filter input drive (synth voices only — the sampler keeps its clean path):
        // a real ladder's input stage saturates when pushed, so louder notes and
        // resonance peaks thicken instead of staying sterile.
        let warm = !sub.sampleActive

        voiceOscScratch.withUnsafeMutableBufferPointer { osc in
            if wave2 {
                // WAVE voice: clean digital oscillator straight into the filter (no input saturation)
                voiceSideScratch.withUnsafeMutableBufferPointer { sp in
                    unisonStereo = WaveVoice.render(&sub, frames: frames, sr: sr, elapsed: elapsed,
                                                    out: osc.baseAddress!, side: sp.baseAddress!)
                }
            } else if unisonStereo {
                for i in 0..<frames {
                    var side = 0.0
                    var val = Float(sub.renderCustomOscSample(curSR: sr, side: &side))
                    if warm { val = softSat(val, 1.25) }
                    osc[i] = val
                    voiceSideScratch[i] = Float(side)
                }
            } else {
                for i in 0..<frames {
                    var val = Float(sub.renderCustomOscSample(curSR: sr))
                    if warm { val = softSat(val, 1.25) }
                    osc[i] = val
                }
            }
        }

        // Inline Moog ladder — replaces the AudioKit MoogLadder AU (renderBlock + pull-input memcpy +
        // per-block AudioUnitSetParameter cutoff writes, all on the RT thread). Coeffs update per block
        // from the swept cutoff; the ladder then runs per sample straight on the osc buffer.
        sub.ladderCoeffs(cutoff: coeffs.fc, res: coeffs.resonance, sr: sr, frames: frames)

        // Ramp the VCA gain sample-by-sample across the block instead of applying one static value —
        // a flat per-block gain steps at every block boundary during attack/decay/release (audible zipper).
        let envStart = sub.getEnv(elapsed: elapsed, gated: gated, releaseAt: releaseAt)
        let envEnd = sub.getEnv(elapsed: elapsed + Double(frames) / sr, gated: gated, releaseAt: releaseAt)
        // Resonance compensation: the ladder trades passband level for resonance, so
        // cranking RESO used to thin the sound out — give the level back on the way out.
        let resComp = warm ? 1.0 + coeffs.resonance * 0.4 : 1.0
        let gainStart = Float(envStart * weight * level * 1.5 * resComp) * fadeStart
        let gainEnd = Float(envEnd * weight * level * 1.5 * resComp) * fadeEnd

        voiceOscScratch.withUnsafeBufferPointer { osc in
            if frames > 1 {
                let step = (gainEnd - gainStart) / Float(frames - 1)
                var g = gainStart
                // SPREAD: a share of the note also goes to the side bus (L +, R −), placing it
                // in the stereo field; pan 0 = the exact legacy centred path.
                let spreadOn = pan != 0
                if warm {
                    // VCA saturation: a whisper of tanh after the filter — transistor
                    // warmth on the way out, only audible when a voice runs hot.
                    for i in 0..<frames {
                        let y = softSat(sub.ladderTick(osc[i]) * g, 1.1)
                        buses[track][i] += y
                        if spreadOn { sideBuses[track][i] += y * pan }
                        g += step
                    }
                } else {
                    for i in 0..<frames {
                        let y = sub.ladderTick(osc[i]) * g
                        buses[track][i] += y
                        if spreadOn { sideBuses[track][i] += y * pan }
                        g += step
                    }
                }
            } else if frames == 1 {
                let filt = sub.ladderTick(osc[0])
                let y = warm ? softSat(filt * gainStart, 1.1) : filt * gainStart
                buses[track][0] += y
                if pan != 0 { sideBuses[track][0] += y * pan }
            }
        }

        // Side path: same VCA ramp as the mid, plus a one-pole LP tracking the ladder
        // cutoff — the sides must never outshine the filtered centre.
        if unisonStereo {
            let k = Float(1 - exp(-2 * Double.pi * min(coeffs.fc, sr * 0.45) / sr))
            var lp = sub.uSideLP
            var g = gainStart
            let step = frames > 1 ? (gainEnd - gainStart) / Float(frames - 1) : 0
            for i in 0..<frames {
                lp += k * (voiceSideScratch[i] - lp)
                sideBuses[track][i] += lp * g
                g += step
            }
            if abs(lp) < 1e-15 { lp = 0 }                   // denormal flush
            sub.uSideLP = lp
        }
    }

    /// Analog voice into the track's mid/side buses.
    private func renderAnalog(_ a: inout SubState, _ b: inout SubState, card: VoiceCard, weightA: Double, weightB: Double,
                              elapsed: Double, gated: Bool, releaseAt: Double, level: Double, pan: Float,
                              fadeStart: Float = 1, fadeEnd: Float = 1, track: Int, sr: Double, frames: Int) {
        buses[track].withUnsafeMutableBufferPointer { mid in
            sideBuses[track].withUnsafeMutableBufferPointer { side in
                AnalogVoice.render(&a, &b, card: card, weightA: weightA, weightB: weightB, elapsed: elapsed,
                                   gated: gated, releaseAt: releaseAt, level: level, pan: pan,
                                   fadeStart: fadeStart, fadeEnd: fadeEnd, sr: sr, frames: frames,
                                   mid: mid.baseAddress!, side: pan != 0 ? side.baseAddress! : nil)
            }
        }
    }

    private func renderStealTails(frames: Int, sampleRate sr: Double, morph: [Float]) {
        for index in stealTails.indices where stealTails[index].active {
            let count = min(frames, stealTails[index].framesRemaining)
            guard count > 0 else {
                stealTails[index].active = false
                continue
            }
            let fadeStart = Float(stealTails[index].framesRemaining) / Float(Self.stealTailFrames)
            let fadeEnd = Float(max(0, stealTails[index].framesRemaining - count)) / Float(Self.stealTailFrames)
            let track = stealTails[index].track
            let m = Double(track < morph.count ? morph[track] : 0.5)
            if stealTails[index].subA.p.voiceModel == 1 {
                let tail = stealTails[index]
                var a = tail.subA, b = tail.subB
                renderAnalog(&a, &b, card: tail.card, weightA: 1.0 - m, weightB: m, elapsed: tail.elapsed,
                             gated: tail.gated, releaseAt: tail.releaseAt, level: tail.level, pan: tail.pan,
                             fadeStart: fadeStart, fadeEnd: fadeEnd, track: track, sr: sr, frames: count)
                stealTails[index].subA = a; stealTails[index].subB = b
                stealTails[index].elapsed += Double(count) / sr
                stealTails[index].framesRemaining -= count
                if stealTails[index].framesRemaining <= 0 { stealTails[index].active = false }
                continue
            }
            renderVoiceChainStandalone(
                sub: &stealTails[index].subA,
                elapsed: stealTails[index].elapsed,
                weight: 1.0 - m,
                gated: stealTails[index].gated,
                releaseAt: stealTails[index].releaseAt,
                level: stealTails[index].level,
                fadeStart: fadeStart,
                fadeEnd: fadeEnd,
                pan: stealTails[index].pan,
                track: track,
                sr: sr,
                frames: count
            )
            renderVoiceChainStandalone(
                sub: &stealTails[index].subB,
                elapsed: stealTails[index].elapsed,
                weight: m,
                gated: stealTails[index].gated,
                releaseAt: stealTails[index].releaseAt,
                level: stealTails[index].level,
                fadeStart: fadeStart,
                fadeEnd: fadeEnd,
                pan: stealTails[index].pan,
                track: track,
                sr: sr,
                frames: count
            )
            stealTails[index].elapsed += Double(count) / sr
            stealTails[index].framesRemaining -= count
            if stealTails[index].framesRemaining <= 0 { stealTails[index].active = false }
        }
    }

    /// Sample-accurate entry point: advance the frame clock, fire any scheduled events at their
    /// exact positions by splitting the buffer there, and run the normal block render on each
    /// segment. DSP state (envelopes, filters, FX tails) is continuous across segments, so two
    /// half-blocks sound identical to one whole block — events just land mid-buffer.
    /// `left`/`right` may be the same pointer (mono device): R then folds into L.
    /// Real-time safe: no locks are waited on — contended control-thread queues are simply
    /// picked up one block later.
    public func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>,
                       frames: Int, callbackHostTime: UInt64 = 0) {
        // GRAN: tell each grainer which voice is current before any scheduled note-on can fire (a note right after a VOICE flip)
        if let g = granLock.tryWithLock({ $0 }) { cGran = g }
        for t in 0..<phTrackCount { grainers[t].announceModel(cGran[t].active && cGran[t].voiceModel == 1 && cGran[t].synthMode) }
        let start = clock.value
        let end = start + Int64(frames)
        if callbackHostTime != 0 { _ = hostAnchor.tryWithLock { $0 = (start, callbackHostTime) } }
        diagnosticCallbackHostTime = callbackHostTime
        diagnosticCallbackSample = start
        // Peel the prefix of events due before this buffer ends (sorted; removeFirst is a memmove).
        dueScratch.removeAll(keepingCapacity: true)
        _ = scheduled.tryWithLock { s in
            var i = 0
            while i < s.count && s[i].at < end && dueScratch.count < 64 {
                dueScratch.append(s[i]); i += 1
            }
            if i > 0 { s.removeFirst(i) }
        }
        if dueScratch.isEmpty {
            diagnosticRenderSample = start
            renderBlock(left, right, frames)
        } else {
            var cursor = 0
            var di = 0
            while cursor < frames {
                // Everything due at (or before — late events fire ASAP) the cursor fires now.
                while di < dueScratch.count && dueScratch[di].at <= start + Int64(cursor) {
                    fire(dueScratch[di].ev); di += 1
                }
                var segEnd = frames
                if di < dueScratch.count { segEnd = min(frames, max(cursor + 1, Int(dueScratch[di].at - start))) }
                diagnosticRenderSample = start + Int64(cursor)
                // Block-render the segment [cursor, segEnd) of the caller's buffers.
                renderBlock(left.advanced(by: cursor), right == left ? left.advanced(by: cursor) : right.advanced(by: cursor),
                            segEnd - cursor)
                cursor = segEnd
            }
            while di < dueScratch.count { fire(dueScratch[di].ev); di += 1 }   // safety: nothing is dropped
        }
        clock.value = end
    }

    /// Fire one scheduled event on the audio thread (between segments).
    private func fire(_ ev: SchedEvent) {
        switch ev {
        case .trig(let r): assign(r)
        case .fmOn(let f, let l, let t, let g, let p):
            if t >= 0 && t < phTrackCount { noteSeen(t, freq: f); fmBanks[t].noteOn(freq: f, level: l, track: t, gateId: g, spread: p) }
        case .granOn(let ratio, let l, let t, let g):
            if t >= 0 && t < phTrackCount { grainers[t].noteOn(ratio: ratio, level: l, gateId: g) }
        case .off(let gid): applyGateOff(gid)
        case .samplerOn(let t, let n, let vel, let l, let g, let d): extras?.samplerNoteOn(track: t, note: n, velocity: vel, level: l, gateId: g, drum: d)
        case .droneChord(let t, let c, let climb):
            if t >= 0 && t < phTrackCount { droneTracks[t].followChord(c, climb: climb) }
        case .droneOn(let t, let m, let g):
            if t >= 0 && t < phTrackCount {
                noteSeen(t, freq: 440 * pow(2, (Double(m) - 69) / 12))
                droneTracks[t].noteOn(midi: m, gateId: g)
            }
        case .droneAllOff(let t):
            if t >= 0 && t < phTrackCount { droneTracks[t].allOff() }
        case .droneLead(let t, let m, let v, let g):
            if t >= 0 && t < phTrackCount {
                noteSeen(t, freq: 440 * pow(2, (Double(m) - 69) / 12))
                droneTracks[t].leadOn(midi: m, vel: v, gateId: g)
            }
        case .hit(let h): startDrumHit(h)
        case .metro(let b): startMetro(b)
        case .diagnosticImpulse(let id): diagnosticPendingImpulseID = id
        }
    }

    /// Release everything sounding under a gateId (voices, FM, sampler notes).
    private func applyGateOff(_ gid: Int) {
        extras?.gateOff(gid)
        for t in 0..<phTrackCount { fmBanks[t].noteOff(gateId: gid) }
        for t in 0..<phTrackCount { grainers[t].noteOff(gateId: gid) }
        for t in 0..<phTrackCount { droneTracks[t].gateOff(gid) }

        for v in voices where v.active && v.gated && v.gateId == gid && v.releaseAt < 0 {
            // Guarantee a short audible hold when noteOn + noteOff land in the same block
            // (quick pad taps were releasing at elapsed≈0 while attack was still ramping).
            let minHold = max(v.subA.p.attack, v.subB.p.attack) * 0.35
            v.releaseAt = max(v.elapsed, minHold)
        }
    }

    private func startDrumHit(_ h: DrumHit) {
        guard let dp = drumPlayers.first(where: { !$0.active }) else { return }
        // Drum buffers are reference-counted Arrays. Move the displaced buffer to the
        // existing off-render-thread garbage queue before installing the new hit.
        if !dp.buf.isEmpty {
            retire(dp.buf)
            dp.buf = []
        }
        dp.active = true; dp.buf = h.buffer
        dp.posF = Double(max(0, h.startFrame))
        dp.endFrame = h.endFrame < 0 ? h.buffer.count : min(h.endFrame, h.buffer.count)
        dp.rate = h.rate; dp.level = h.level; dp.track = h.track
        dp.pan = h.pan.isFinite ? max(-1, min(1, h.pan)) : 0
    }

    /// Hand a retired buffer to the garbage queue without waiting. If the control thread holds
    /// the queue, keep it locally (pre-reserved list) and flush on a later block.
    private func retire(_ buf: [Float]) {
        if deferredGarbage.count < deferredGarbage.capacity { deferredGarbage.append(buf) }
        flushDeferredGarbage()
    }
    private func flushDeferredGarbage() {
        guard !deferredGarbage.isEmpty else { return }
        let moved = deallocQueue.tryWithLock { q -> Bool in
            for b in deferredGarbage { q.append(b) }
            return true
        }
        if moved != nil { deferredGarbage.removeAll(keepingCapacity: true) }
    }
    private var deferredGarbage: [[Float]] = { var a = [[Float]](); a.reserveCapacity(256); return a }()

    private func startMetro(_ b: [Float]) { metroBuf = b; metroPos = 0 }

    private func renderBlock(_ ch0: UnsafeMutablePointer<Float>, _ ch1: UnsafeMutablePointer<Float>, _ frames: Int) {
        let f = min(frames, maxFrames)
        for i in 0..<frames { ch0[i] = 0 }
        if ch1 != ch0 { for i in 0..<frames { ch1[i] = 0 } }
        if diagnosticPendingImpulseID != 0, frames > 0 {
            let id = diagnosticPendingImpulseID
            // -12 dBFS marker: safely below full scale and intentionally one sample wide.
            ch0[0] = 0.25
            if ch1 != ch0 { ch1[0] = 0.25 }
            diagnosticRenderedEvents.append((id: id, sample: diagnosticRenderSample))
            diagnosticMarkRendered?(id, diagnosticRenderSample, diagnosticCallbackHostTime,
                                    diagnosticCallbackSample, sampleRate)
            diagnosticPendingImpulseID = 0
        }
        for t in 0..<phTrackCount { for i in 0..<f { buses[t][i] = 0; sideBuses[t][i] = 0 } }

        // Swap the buffer out (s = []) instead of removeAll(keepingCapacity:), which would copy-on-write
        // a fresh buffer on the audio thread whenever notes are present. The next main-thread enqueue
        // reallocates — off the audio thread — which is where any allocation belongs.
        // Every drain below is a try-lock: if a control thread is mid-append, that queue is left
        // for the next block. Gate releases are only drained when every note-on queue was, so a
        // release can never overtake its own note-on.
        let reqsTry: [TriggerReq]? = pending.tryTake()
        for r in reqsTry ?? [] { assign(r) }
        // M2DX-Core FM: drain note-ons BEFORE the gate releases below — otherwise a
        // press+release in the same block leaves a gated FM voice whose noteOff was
        // already consumed (stuck note until stolen).
        // latest FM configs first, so a note-on in the same block as a voice-model switch reaches the right voice
        if let c = fmLock.tryWithLock({ $0 }) { cFM = c }
        for t in 0..<phTrackCount where cFM[t].active { fmBanks[t].announceModel(cFM[t].voiceModel) }
        let fmOnsTry: [(freq: Double, level: Double, track: Int, gateId: Int, pan: Float)]? = pendingFMOn.tryTake()
        for ev in fmOnsTry ?? [] where ev.track >= 0 && ev.track < phTrackCount {
            noteSeen(ev.track, freq: ev.freq)
            fmBanks[ev.track].noteOn(freq: ev.freq, level: ev.level, track: ev.track, gateId: ev.gateId, spread: ev.pan)
        }
        // Granular synth note-ons: same press+release-in-one-block ordering contract as FM.
        if let g = granLock.tryWithLock({ $0 }) { cGran = g }
        for t in 0..<phTrackCount { grainers[t].announceModel(cGran[t].active && cGran[t].voiceModel == 1 && cGran[t].synthMode) }
        let granOnsTry: [(ratio: Double, level: Double, track: Int, gateId: Int)]? = pendingGranOn.tryTake()
        for ev in granOnsTry ?? [] where ev.track >= 0 && ev.track < phTrackCount {
            grainers[ev.track].noteOn(ratio: ev.ratio, level: ev.level, gateId: ev.gateId)
        }
        // DRONE untimed events (live KEYS notes, FOLLOW chord changes, STOP): same ordering contract.
        let droneDrained = pendingDrone.tryWithLock { q -> Bool in
            if q.isEmpty { return true }
            for e in q { fire(e) }
            q.removeAll(keepingCapacity: true)
            return true
        } ?? false
        // Gate releases — processed AFTER assigns so a press+release in the same block still lands.
        if reqsTry != nil && fmOnsTry != nil && granOnsTry != nil && droneDrained {
            for gid in pendingOffs.tryTake() ?? [] { applyGateOff(gid) }
        }
        for h in pendingDrums.tryTake() ?? [] { startDrumHit(h) }

        // ---- v8 granular: buffer handoff (audio thread only) ----
        // Main thread enqueues onto pendingGranBuf; drain + installBuffer is the sole mutation site.
        let newGran: [(track: Int, buf: [Float], srRatio: Double)] = pendingGranBuf.tryTake() ?? []
        let sr = sampleRate
        var discarded: [[Float]] = []
        for ng in newGran {
            if ng.track >= 0 && ng.track < phTrackCount {
                if let old = grainers[ng.track].installBuffer(ng.buf, srRatio: ng.srRatio, sampleRate: sr) {
                    discarded.append(old)
                }
            } else {
                discarded.append(ng.buf)
            }
        }
        for d in discarded { retire(d) }
        for ns in pendingGranSrc.tryTake() ?? [] where ns.track >= 0 && ns.track < phTrackCount {
            if let old = grainers[ns.track].installSource(ns.src), deferredSources.count < deferredSources.capacity { deferredSources.append(old) }
        }
        if !deferredSources.isEmpty {
            let moved = sourceGarbage.tryWithLock { q -> Bool in for b in deferredSources { q.append(b) }; return true }
            if moved != nil { deferredSources.removeAll(keepingCapacity: true) }
        }

        // ---- v8 granular: pad gate (0 = release, 1 = sustain, 2 = 2 s tap burst) ----
        let gateEvts: [(track: Int, action: Int)] = pendingGranGate.tryTake() ?? []
        for ge in gateEvts where ge.track >= 0 && ge.track < phTrackCount {
            grainers[ge.track].handleGate(action: ge.action, sampleRate: sr)
        }

        if let m = morphLock.tryWithLock({ $0 }) { cMorph = m }
        let morph = cMorph   // per-track osc1↔osc2 crossfade weights

        // Live filter sweeps: re-aim the cutoff/resonance of voices already sounding so a SOUND-page
        // (or touch-strip MOD) filter move is heard on held notes, not just the next trigger.
        let filtUps: [(track: Int, c1: Double, r1: Double, c2: Double, r2: Double)] = pendingFilter.tryTake() ?? []
        for u in filtUps {
            for v in voices where v.active && v.track == u.track {
                v.subA.liveCutoff = u.c1; v.subA.liveRes = u.r1
                v.subB.liveCutoff = u.c2; v.subB.liveRes = u.r2
            }
        }

        let waveUps: [(track: Int, a: WaveLive, b: WaveLive)] = pendingWave.tryTake() ?? []
        for u in waveUps {
            for v in voices where v.active && v.track == u.track && v.subA.p.voiceModel == 2 {
                v.subA.wvLive = u.a; v.subB.wvLive = u.b
            }
            for i in stealTails.indices where stealTails[i].active && stealTails[i].track == u.track && stealTails[i].subA.p.voiceModel == 2 {
                stealTails[i].subA.wvLive = u.a; stealTails[i].subB.wvLive = u.b
            }
        }

        // Render retained stolen states before the newly assigned voices. The tail is a short
        // linear fade, so the old filter/oscillator state reaches zero without a hard reset;
        // normal non-stolen voices remain on the existing path.
        renderStealTails(frames: f, sampleRate: sr, morph: morph)

        for v in voices where v.active {
            let t0 = v.elapsed
            // Safety net: if a held note never got its noteOff (e.g. a cancelled gesture), force the
            // release after 30 s so it can't drone forever.
            if v.gated && v.releaseAt < 0 && t0 > 30 { v.releaseAt = t0 }
            v.subA.curSR = sr; v.subB.curSR = sr
            
            let tr = v.track
            let slot = v.slotIndex
            guard slot >= 0 && slot < 16 else { continue }
            
            let m = Double(tr < morph.count ? morph[tr] : 0.5)
            let wA = 1.0 - m
            let wB = m

            if v.subA.p.voiceModel == 1 {
                // ANALOG voice: both chains in one interleaved 2x pass (AnalogVoice.render).
                v.card.advance(to: renderTime / sr)
                AnalogVoice.updatePitch(&v.subA, &v.subB, card: v.card, sr: sr)
                renderAnalog(&v.subA, &v.subB, card: v.card, weightA: wA, weightB: wB, elapsed: t0,
                             gated: v.gated, releaseAt: v.releaseAt, level: v.level, pan: v.pan,
                             track: tr, sr: sr, frames: f)
                v.elapsed = t0 + Double(f) / sr
                let tail = AnalogVoice.releaseTail
                let silent = v.subA.an.envStage == 3 && v.subB.an.envStage == 3
                if v.gated {
                    if silent || (v.releaseAt >= 0 && v.elapsed >= v.releaseAt + max(v.subA.p.release, v.subB.p.release) * tail) {
                        v.active = false
                    }
                } else if silent || v.elapsed >= max(v.subA.total, v.subB.total) {
                    v.active = false
                }
                continue
            }

            // Render Chain A
            renderVoiceChainStandalone(
                sub: &v.subA,
                elapsed: t0,
                weight: wA,
                gated: v.gated,
                releaseAt: v.releaseAt,
                level: v.level,
                pan: v.pan,
                track: tr,
                sr: sr,
                frames: f
            )

            // Render Chain B
            renderVoiceChainStandalone(
                sub: &v.subB,
                elapsed: t0,
                weight: wB,
                gated: v.gated,
                releaseAt: v.releaseAt,
                level: v.level,
                pan: v.pan,
                track: tr,
                sr: sr,
                frames: f
            )
            
            v.elapsed = t0 + Double(f) / sr
            if v.gated {
                // Held voices stay alive until released, then live out the longer of the two releases.
                if v.releaseAt >= 0 && v.elapsed >= v.releaseAt + max(v.subA.p.release, v.subB.p.release) {
                    v.active = false
                }
            } else if v.elapsed >= max(v.subA.total, v.subB.total) {
                v.active = false
            }
        }
        for d in drumPlayers where d.active {
            let cnt = d.buf.count; let tr = d.track; let pan = d.pan
            let resample = abs(d.rate - 1) > 1e-9           // rate 1: the old exact path (a drum at native rate is bit-identical); else band-limited sinc
            for i in 0..<f {
                let ip = Int(d.posF)
                if ip >= d.endFrame || ip + 1 >= cnt { d.active = false; break }
                let frac = Float(d.posF - Double(ip))
                let raw: Float = resample ? d.buf.withUnsafeBufferPointer { SamplerKernels.shared.read($0.baseAddress!, count: min(cnt, d.endFrame), pos: d.posF, ratio: d.rate) }
                                          : d.buf[ip] * (1 - frac) + d.buf[ip + 1] * frac
                let y = raw * d.level
                buses[tr][i] += y
                if pan != 0 { sideBuses[tr][i] += y * pan }
                d.posF += d.rate
            }
        }

        // Platform extras: theremin + melodic sampler tracks (add into the per-track buses).
        extras?.render(frames: f, renderTime: renderTime, morph: morph, buses: &buses, sides: &sideBuses)

        // ---- v8 granular textures: per-track render into bus ----
        if let g = granLock.tryWithLock({ $0 }) { cGran = g }
        let gcfgs = cGran
        // Which tracks feed a live granulator this block (grains read last block's material,
        // so rendering before the tap is correct — one block of latency by design).
        for t in 0..<phTrackCount { liveNeed[t] = false }
        for t in 0..<phTrackCount {
            let ls = gcfgs[t].liveSource
            if gcfgs[t].active && ls >= 0 && ls < phTrackCount && !gcfgs[t].frozen { liveNeed[ls] = true }
        }
        for t in 0..<phTrackCount {
            grainers[t].renderTrack(cfg: gcfgs[t], frames: f, sampleRate: sr,
                                    bus: &buses[t], side: &sideBuses[t])
        }

        // ---- M2DX-Core FM: per-track render into bus (+ stereo-side spread, like granular) ----
        if let c = fmLock.tryWithLock({ $0 }) { cFM = c }
        let fmCfgs = cFM
        for t in 0..<phTrackCount {
            fmBanks[t].renderTrack(cfg: fmCfgs[t], frames: f, sampleRate: sr,
                                   bus: &buses[t], side: &sideBuses[t])
        }

        // ---- DRONE: per-track render into bus + side (element copies: no array is retained or freed here) ----
        _ = droneLock.tryWithLock { s in for t in 0..<phTrackCount { cDrone[t] = s[t] } }

        if sr != droneSR { droneSR = sr; for d in droneTracks { d.setSampleRate(sr) } }
        for t in 0..<phTrackCount {
            buses[t].withUnsafeMutableBufferPointer { b in
                sideBuses[t].withUnsafeMutableBufferPointer { sd in
                    droneTracks[t].render(cfg: cDrone[t], frames: f, bus: b.baseAddress!, side: sd.baseAddress!)
                }
            }
        }

        if let st = selectedTrackLock.tryWithLock({ $0 }) { cSel = st }
        let selTrack = cSel
        if selTrack >= 0 && selTrack < phTrackCount {
            RealtimeScope.shared.write(samples: buses[selTrack], count: f)
        }

        // per-track insert FX (mono) -> equal-power pan -> stereo delays -> gain -> sum to master L/R
        if let x = fxLock.tryWithLock({ $0 }) { cFX = x }
        if let x = gainLock.tryWithLock({ $0 }) { cGain = x }
        if let x = panLock.tryWithLock({ $0 }) { cPan = x }
        let snap = cFX, g = cGain, pans = cPan
        if let m = fxMusicLock.tryWithLock({ $0 }) { cMusic = m }
        let tBlock = renderTime / sr
        let bpm = snap.bpm
        for t in 0..<phTrackCount {
            let audioCodes = snap.synthAudioTargetCodes[t]
            // resolve pan for this block (block-rate LFO, same granularity as FX params)
            let panBase = (t < pans.count ? Double(pans[t]) : 0.5) * 100
            let pan01 = moddedAudio(1, base: panBase, lfos: snap.lfos[t], targetCodes: audioCodes, tBlock: tBlock, bpm: bpm) / 100
            let theta = pan01 * Double.pi / 2
            let gl = Float(cos(theta)), gr = Float(sin(theta))     // equal-power: center -> 0.707/0.707
            // Sanitize before the FX stage: a NaN/Inf entering a delay/reverb feedback ring
            // recirculates forever (its `abs < 1e-15` flush can't catch NaN), permanently killing
            // the track. Zero any non-finite sample so no engine can poison the FX tanks.
            if let tap = labPreFXTap { buses[t].withUnsafeBufferPointer { tap(t, UnsafeBufferPointer(rebasing: $0[0..<f])) } }
            for i in 0..<f where !buses[t][i].isFinite { buses[t][i] = 0 }
            buses[t].withUnsafeMutableBufferPointer { mp in
                scratchL.withUnsafeMutableBufferPointer { lp in
                    scratchR.withUnsafeMutableBufferPointer { rp in
                        var mus = DLMusic()
                        mus.sampleTime = diagnosticRenderSample; mus.running = cMusic.running; mus.gridAnchor = cMusic.anchor
                        mus.samplesPer16th = cMusic.samplesPer16th; mus.scaleMask = cMusic.scaleMask; mus.rootPC = cMusic.rootPC
                        mus.refNote = lastNote[t]
                        sideBuses[t].withUnsafeBufferPointer { sp in
                            processors[t].process(mp.baseAddress!, frames: f,
                                                   outL: lp.baseAddress!, outR: rp.baseAddress!,
                                                   slots: snap.chains[t], lfos: snap.lfos[t], track: t,
                                                   panGainL: gl, panGainR: gr, bpm: bpm, music: mus,
                                                   side: sp.baseAddress)
                        }
                    }
                }
            }
            var gt = t < g.count ? g[t] : 1.0
            if gt > 0 {
                let gainBase = Double(gt) * 100
                let moddedGainVal = moddedAudio(2, base: gainBase, lfos: snap.lfos[t], targetCodes: audioCodes, tBlock: tBlock, bpm: bpm) / 100
                gt = Float(max(0.0, min(1.0, moddedGainVal)))
            }
            // granular stereo-side component: dry per-grain pan scatter added around the FX'd mid
            var blockPeak: Float = 0
            for i in 0..<f {
                let l = scratchL[i] * gt, r = scratchR[i] * gt          // (the stereo side was folded into the chain's input)
                ch0[i] += l
                ch1[i] += r
                blockPeak = max(blockPeak, abs(l), abs(r))
            }
            if resampleTap.tapSource == t {
                scratchL.withUnsafeBufferPointer { lp in scratchR.withUnsafeBufferPointer { rp in
                    resampleTap.write(l: lp.baseAddress!, r: rp.baseAddress!, gain: gt, n: f, at: diagnosticRenderSample) } }
            }
            // Meter (UI only): peak with a ~300 ms fall. Plain float stores; a torn read only draws a needle a hair off.
            meterTracks[t] = max(blockPeak, meterTracks[t] * meterFall)
            // live-granular tap: what this track audibly contributes (post-FX, post-gain mid)
            if liveNeed[t] {
                for i in 0..<f { liveTap[t][i] = (scratchL[i] + scratchR[i]) * 0.5 * gt }
            }
        }
        // feed the live rings after every source track has rendered (next block's grains eat this)
        for t in 0..<phTrackCount {
            let ls = gcfgs[t].liveSource
            if gcfgs[t].active && ls >= 0 && ls < phTrackCount && !gcfgs[t].frozen {
                grainers[t].writeLive(liveTap[ls], frames: f)
            }
        }
        renderTime += Double(f)

        // ---- master glue: before the metronome so the click can't pump the mix ----
        masterBus.processGlue(ch0, ch1, frames: f, sr: sr)
        if resampleTap.tapSource == ResampleTap.masterSource {
            ch0.withMemoryRebound(to: Float.self, capacity: f) { l in ch1.withMemoryRebound(to: Float.self, capacity: f) { r in resampleTap.write(l, r, n: f, at: diagnosticRenderSample) } }
        }

        // metronome — mixed straight to the mix (independent of track gains/mutes), centered
        let metros: [[Float]] = pendingMetro.tryTake() ?? []
        if let last = metros.last { startMetro(last) }
        if !metroBuf.isEmpty {
            for i in 0..<f {
                if metroPos >= metroBuf.count { metroBuf = []; break }
                ch0[i] += metroBuf[metroPos]
                if ch1 != ch0 { ch1[i] += metroBuf[metroPos] }
                metroPos += 1
            }
        }

        // ---- master ceiling: after the metronome so nothing leaves the box hard-clipped ----
        masterBus.softClip(ch0, ch1, frames: f)

    }
}
