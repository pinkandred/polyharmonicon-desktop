import Foundation
import PHAtomics

/// Platform-independent implementation of the voice pool extras: a theremin voice on the
/// shared oscillator + Moog ladder, and a varispeed sampler for melodic / drum sample tracks.
/// Control-thread calls queue commands; the render thread drains them with try-locks only.
public final class PortableExtras: VoicePoolExtras {
    private var sampleRate = 48000.0

    // ---- theremin ----
    private let thLock = PHLock(ThState())
    private var cTh = ThState()
    private var thGain = 0.0
    private var thFreqSmooth = 440.0
    private var thSubA = SubState()
    private var thSubB = SubState()
    private var thOsc = [Float](repeating: 0, count: 8192)

    // ---- sampler (SamplerEngine owns voices; this class only queues control-thread commands to the render thread) ----
    private enum Cmd {
        case reload(track: Int, bank: SamplerBank)
        case options(track: Int, velocityFade: Int, legacy: Bool)
        case play(track: Int, note: Int, velocity: Double, level: Double, gateId: Int, drum: Bool)
        case stop(track: Int, note: Int)
        case gateOff(Int)
        case releaseTrack(Int)
    }
    private let cmds = PHLock([Cmd]())
    private let playedCells: UnsafeMutablePointer<Int32> = { let p = UnsafeMutablePointer<Int32>.allocate(capacity: phTrackCount); p.initialize(repeating: 0, count: phTrackCount); return p }()
    private let droppedCells: UnsafeMutablePointer<Int32> = { let p = UnsafeMutablePointer<Int32>.allocate(capacity: phTrackCount); p.initialize(repeating: 0, count: phTrackCount); return p }()
    private let routedCells: UnsafeMutablePointer<Int32> = { let p = UnsafeMutablePointer<Int32>.allocate(capacity: phTrackCount); p.initialize(repeating: 1, count: phTrackCount); return p }()
    private var sampler: SamplerEngine
    /// Banks the render thread may still be playing. Held here (control thread) for 20 s after replacement so the render
    /// thread can never drop the last reference — no deallocation on the audio thread. Release times are capped at 8 s.
    private var graveyard: [(at: Date, bank: SamplerBank)] = []
    private var current = [SamplerBank?](repeating: nil, count: phTrackCount)
    private var currentFade = [Int](repeating: 0, count: phTrackCount)
    private var currentLegacy = [Bool](repeating: false, count: phTrackCount)
    /// Bytes of prepared sample data currently held for playback (diagnostics / memory bound tests).
    public var preparedBytes: Int { current.reduce(0) { $0 + ($1?.byteCount ?? 0) } }
    public var samplerEngineForTesting: SamplerEngine { sampler }

    public init() { sampler = SamplerEngine(sampleRate: 48000) }

    public func prepare(sampleRate: Double, maxFrames: Int) {
        self.sampleRate = sampleRate
        sampler = SamplerEngine(sampleRate: sampleRate, maxFrames: maxFrames)
        thOsc = [Float](repeating: 0, count: maxFrames)
    }

    // MARK: control thread

    public func startTheremin(freq: Double, track: Int, p1: SubOscParams, p2: SubOscParams) {
        thLock.withLock { s in s.active = true; s.targetGain = 1; s.freq = freq; s.track = track; s.p1 = p1; s.p2 = p2 }
    }
    public func setThereminFreq(_ freq: Double) { thLock.withLock { $0.freq = freq } }
    public func stopTheremin() { thLock.withLock { $0.targetGain = 0 } }

    public func reloadSamples(track: Int, slices: [SampleSlice], isDrum: Bool) {
        guard track >= 0, track < phTrackCount else { return }
        let bank = SamplerBank(slices: slices, isDrum: isDrum, velocityFade: currentFade[track], legacyInterpolation: currentLegacy[track])
        let now = Date()
        graveyard.removeAll { now.timeIntervalSince($0.at) > 20 }
        if let old = current[track] { graveyard.append((now, old)) }
        current[track] = bank
        cmds.withLock { $0.append(.reload(track: track, bank: bank)) }
    }
    public func setSamplerOptions(track: Int, velocityFade: Int, legacyInterpolation: Bool) {
        guard track >= 0, track < phTrackCount else { return }
        currentFade[track] = velocityFade; currentLegacy[track] = legacyInterpolation
        cmds.withLock { $0.append(.options(track: track, velocityFade: velocityFade, legacy: legacyInterpolation)) }
    }
    public func samplerDrum(track: Int, note: Int, level: Double) {
        cmds.withLock { $0.append(.play(track: track, note: note, velocity: level, level: level, gateId: 0, drum: true)) }
    }
    public func samplerMelodicOn(track: Int, note: Int, level: Double, gateId: Int) {
        cmds.withLock { $0.append(.play(track: track, note: note, velocity: level, level: level, gateId: gateId, drum: false)) }
    }
    public func samplerNoteOn(track: Int, note: Int, velocity: Double, level: Double, gateId: Int, drum: Bool) {
        cmds.withLock { $0.append(.play(track: track, note: note, velocity: velocity, level: level, gateId: gateId, drum: drum)) }
    }
    public func samplerMelodicOff(track: Int, note: Int) {
        cmds.withLock { $0.append(.stop(track: track, note: note)) }
    }
    /// Engine selection is authoritative: while a track is not routed to SMPL, melodic note-ons already queued for it (sequencer lookahead) are dropped,
    /// and leaving SMPL releases whatever the track is sounding.
    public func samplerSetRouted(track: Int, routed: Bool) {
        guard track >= 0, track < phTrackCount else { return }
        let was = ph_load_i32(routedCells + track) != 0
        ph_store_i32(routedCells + track, routed ? 1 : 0)
        if was && !routed { cmds.withLock { $0.append(.releaseTrack(track)) } }
    }
    /// Melodic sampler note-ons that reached the render thread for `track` (played + dropped): routing tests assert this stays 0 off SMPL.
    public func samplerTriggerCount(track: Int) -> Int { track >= 0 && track < phTrackCount ? Int(ph_load_i32(playedCells + track) + ph_load_i32(droppedCells + track)) : 0 }
    public func gateOff(_ gateId: Int) {
        cmds.withLock { $0.append(.gateOff(gateId)) }
    }

    // MARK: render thread

    public func render(frames f: Int, renderTime: Double, morph: [Float], buses: inout [[Float]]) {
        render(frames: f, renderTime: renderTime, morph: morph, buses: &buses, sides: &dummySides)   // legacy mono entry: side discarded
    }
    private var dummySides = (0..<phTrackCount).map { _ in [Float](repeating: 0, count: 8192) }

    public func render(frames f: Int, renderTime: Double, morph: [Float], buses: inout [[Float]], sides: inout [[Float]]) {
        renderTheremin(frames: f, morph: morph, buses: &buses)
        for c in cmds.tryTake() ?? [] { apply(c) }
        sampler.render(frames: f, buses: &buses, sides: &sides)
    }

    private func renderTheremin(frames f: Int, morph: [Float], buses: inout [[Float]]) {
        if let s = thLock.tryWithLock({ $0 }) { cTh = s }
        let th = cTh
        guard th.active || thGain > 0.0001, th.track >= 0, th.track < phTrackCount, f <= thOsc.count else { return }
        let sr = sampleRate
        thSubA.p = th.p1; thSubB.p = th.p2
        let tr = th.track
        let tm = Double(tr < morph.count ? morph[tr] : 0.5)
        thGain += (th.targetGain - thGain) * 0.15
        thFreqSmooth += (th.freq - thFreqSmooth) * 0.3
        thSubA.freq = thFreqSmooth * th.p1.octMult * th.p1.detune
        thSubB.freq = thFreqSmooth * th.p2.octMult * th.p2.detune
        renderThereminChain(&thSubA, weight: 1 - tm, track: tr, frames: f, sr: sr, buses: &buses)
        renderThereminChain(&thSubB, weight: tm, track: tr, frames: f, sr: sr, buses: &buses)
        if th.targetGain == 0 && thGain < 0.001 {
            thGain = 0
            _ = thLock.tryWithLock { $0.active = false }
            cTh.active = false
        }
    }

    private func renderThereminChain(_ sub: inout SubState, weight: Double, track: Int, frames: Int, sr: Double,
                                     buses: inout [[Float]]) {
        sub.curSR = sr
        let fc = min(16000.0, 180.0 + sub.p.cutoff * 10000.0)
        let res = min(1.0, sub.p.resonance)
        for i in 0..<frames { thOsc[i] = Float(sub.renderCustomOscSample(curSR: sr)) }
        sub.ladderCoeffs(cutoff: fc, res: res, sr: sr, frames: frames)
        let outGain = Float(weight * thGain * 1.5)
        for i in 0..<frames { buses[track][i] += sub.ladderTick(thOsc[i]) * outGain }
    }

    private func apply(_ c: Cmd) {
        switch c {
        case .reload(let t, let bank): sampler.setBank(track: t, bank)
        case .options(let t, let fade, let legacy):
            if let b = sampler.banks[t] { b.velocityFade = fade; b.legacyInterpolation = legacy }
        case .play(let t, let note, let vel, let level, let gid, let drum):
            if drum { sampler.noteOn(track: t, note: note, velocity: vel, level: level, gateId: 0) }
            else if t >= 0, t < phTrackCount, ph_load_i32(routedCells + t) == 0 { _ = ph_incr_i32(droppedCells + t) }   // not routed to SMPL: queued before the engine switch, plays nothing
            else { if t >= 0, t < phTrackCount { _ = ph_incr_i32(playedCells + t) }; sampler.noteOn(track: t, note: note, velocity: vel, level: level, gateId: gid) }
        case .stop(let t, let note): sampler.noteOff(track: t, note: note)
        case .gateOff(let gid): sampler.gateOff(gid)
        case .releaseTrack(let t): sampler.releaseTrack(t)
        }
    }
}
