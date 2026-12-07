import Foundation
import PHAtomics

// ============================================================
//  Granular engine (v11) — sound-design rewrite.
//  One Grainer per track. Main thread enqueues buffers + gate events; all mutation
//  on the audio thread. Active grains live in a compacted prefix grains[0..<nActive]
//  so mix cost tracks live grains, not pool capacity.
//  Per grain: stereo pan scatter, quantised/free pitch scatter, direction, window
//  morph (swell↔Hann↔percussive), one-pole lowpass scatter, and a feedback source —
//  grains can feed on a ring of the texture's own past output (self-cannibalising
//  "tape rot"). A crawling playhead (rate) replaces the static scrub anchor.
//  Invariants:
//    nActive == number of live grains in the compacted prefix
//    source-buffer reads are clamped 2-point interp; ring reads wrap
// ============================================================
public struct GranularConfig {
    public init() {}
    public var active = false
    public var grainSize = 0.12        // grain duration, seconds (5–500 ms)
    public var density = 200.0         // grains per second (10–1000 Hz)
    public var jitter = 0.0            // spawn-clock randomisation: 0 = metronomic, 1 = fully async
    public var mode = 0                // 0=fwd, 1=rev, 2=alt (per-grain random direction)
    public var reverse = false         // flips whatever direction mode picked
    public var feedback = 0.0          // corruption: probability a grain feeds on past output, 0…1
    public var pitchRand = 0.0         // FREE: ± detune semitones · scatter modes: transpose probability (0…12)
    public var scatterMode = 0         // 0=FREE 1=±OCT 2=OCT+5TH 3=±2OCT (quantised per-grain transpose)
    public var scrub = 0.0             // playhead anchor from the touch strip / XY pad, 0…1
    public var rate = 0.0              // playhead crawl through the buffer, −2…+2× (0 = frozen at scrub)
    public var spray = 0.0             // per-grain position randomisation, 0…1 of buffer
    public var width = 0.0             // per-grain stereo pan scatter, 0…1
    public var window = 0.5            // grain shape morph: 0 = swell … 0.5 = Hann … 1 = percussive
    public var filterScatter = 0.0     // per-grain lowpass cutoff scatter, 0…1
    public var attack = 0.05           // texture fade-in, seconds
    public var release = 0.4           // texture fade-out, seconds
    public var mix: Float = 1          // wet level, 0…1
    public var level: Float = 1
    public var pitchRatio = 1.0        // note-based pitch-shifting ratio
    // Granular synth (melodic GRAN engine): a polyphonic voice bank drives spawning and
    // amplitude instead of the texture gate. Each sequenced/played note owns a voice.
    public var synthMode = false
    public var synA = 0.01             // per-note ADSR, seconds / sustain level 0…1
    public var synD = 0.3
    public var synS = 0.7
    public var synR = 0.4
    public var keyIvals: [Double] = [] // KEY scatter: allowed semitone transposes from the project scale
    // LIVE source: grains eat a rolling ring of another track's post-FX output instead of a
    // sample. frozen latches the ring (recording stops; the last 6 s become a playable loop).
    public var liveSource = -1         // -1 = sample; 0…15 = tap that track's audible mid
    public var frozen = false
    // ---- QUANTA voice (voiceModel 1; see GranularQuanta.swift). Every default leaves CLASSIC (voiceModel 0) untouched. ----
    public var voiceModel = 0
    public var rootHz = 261.6255653005986   // pitch the material "is" (sample root, or C4 for a live ring)
    public var qDensity = 0.95              // 0…1: sparse grains … texture … (top) grain clock locked to the key
    public var qGrain = 0.3                 // 0…1: grain length (periods when locked, 4…500 ms when free)
    public var qSpray = 0.0                 // 0…1: playhead blur in source time (3 ms … 8 s)
    public var qShift = 0.0                 // semitones: what the grains contain (formants when locked, pitch when free)
    public var qChaos = 0.0                 // 0…1: clock jitter, pitch fuzz, grain-length scatter
    public var qTone = 1.0                  // 0…1: voice low-pass (1 = open)
    public var qVelPos = 0.0                // −1…1: how far velocity moves the note's start in the material
    public var qTouch = 0.0                 // 0…1: velocity → grain length / window / brightness
}

private enum GranularConst {
    static let poolCap = 256            // max concurrent grains per track
    static let minGrainSamples = 48     // floor for windowing + 2-point interp (~1 ms @ 48 kHz)
    static let ringSec = 1.5            // feedback ring length, seconds of past output
    static let liveSec = 6.0            // live-input ring length: the granulator's memory
}

/// Small acquire/release-style index used only for lock-free publication between the audio
/// writer and the main-thread reader. The ring samples themselves never cross ownership while
/// being written; only a completed snapshot index is published.
private final class PHAtomicInt32 {
    private let cell: UnsafeMutablePointer<Int32>
    init(_ value: Int32 = 0) {
        cell = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
        cell.initialize(to: value)
    }
    deinit { cell.deallocate() }
    @inline(__always) func load() -> Int32 { ph_load_i32(cell) }
    @inline(__always) func store(_ newValue: Int32) { ph_store_i32(cell, newValue) }
    @inline(__always) func increment() -> Int32 { ph_incr_i32(cell) }
}

private final class GranularRingStorage {
    // All ring fields are render-thread owned after publication into an active slot.
    var fbRing: [Float]
    var ringW = 0
    var ringWarm = 0
    var liveRing: [Float]
    var liveW = 0
    var liveWarm = 0

    // Main-thread reads only the snapshot selected by snapshotPublished. The render thread
    // writes the other snapshot and flips the index after the copy is complete. The snapshot
    // buffers are raw, fixed allocations (not Swift Arrays): a main-thread read can then never
    // retain an array the render thread is about to write, which forced a copy-on-write
    // allocation on the audio thread and was a data race on the array property itself.
    // Only the main thread requests/reads; the render thread only writes the unpublished one.
    private let snapshotCapacity: Int
    private let snapshot0: UnsafeMutablePointer<Float>
    private let snapshot1: UnsafeMutablePointer<Float>
    let snapshotPublished = PHAtomicInt32(0)
    let snapshotRequest = PHAtomicInt32(0)
    var snapshotServed: Int32 = 0       // render-thread only
    let snapshotCount = PHAtomicInt32(0)

    init(fbCount: Int, liveCount: Int) {
        fbRing = [Float](repeating: 0, count: fbCount)
        liveRing = [Float](repeating: 0, count: liveCount)
        snapshotCapacity = liveCount
        snapshot0 = .allocate(capacity: liveCount); snapshot0.initialize(repeating: 0, count: liveCount)
        snapshot1 = .allocate(capacity: liveCount); snapshot1.initialize(repeating: 0, count: liveCount)
    }

    deinit {
        snapshot0.deallocate()
        snapshot1.deallocate()
    }

    /// Render thread: service a pending main-thread request with (at most) two memcpy runs —
    /// the ring unrolled oldest→newest. ~1 MB at 48 kHz, but only when the display or CAPTURE
    /// asked, and without the old per-sample modulo loop.
    @inline(__always) func publishSnapshotIfRequested() {
        let request = snapshotRequest.load()
        guard request != snapshotServed else { return }
        let writeIndex: Int32 = snapshotPublished.load() == 0 ? 1 : 0
        let dst = writeIndex == 0 ? snapshot0 : snapshot1
        let n = min(liveRing.count, snapshotCapacity)
        let usable = min(liveWarm, n)
        liveRing.withUnsafeBufferPointer { ring in
            guard let src = ring.baseAddress, usable > 0 else { return }
            if liveWarm < liveRing.count {
                dst.update(from: src, count: usable)                  // not yet wrapped: 0..<usable
            } else {
                let w = min(liveW, n)                                 // oldest sample lives at liveW
                dst.update(from: src + w, count: n - w)
                if w > 0 { (dst + (n - w)).update(from: src, count: w) }
            }
        }
        snapshotCount.store(Int32(usable))
        snapshotPublished.store(writeIndex)
        snapshotServed = request
    }

    /// Main thread: request a fresh snapshot (served on a later render block) and read the
    /// latest completed one in place. Returns nil until the ring holds a few samples.
    func withMainThreadSnapshot<R>(_ body: (UnsafeBufferPointer<Float>) -> R) -> R? {
        _ = snapshotRequest.increment()
        let count = min(Int(snapshotCount.load()), snapshotCapacity)
        guard count > 4 else { return nil }
        let src = snapshotPublished.load() == 0 ? snapshot0 : snapshot1
        return body(UnsafeBufferPointer(start: src, count: count))
    }

    func mainThreadSnapshot() -> [Float] {
        withMainThreadSnapshot { Array($0) } ?? []
    }
}

private final class GranularRingSlot {
    // 0 = free, 1 = prepared by the main/configuration thread, 2 = active on the render thread.
    let state = PHAtomicInt32(0)
    var storage: GranularRingStorage?
}

private struct Grain {
    var pos = 0.0               // read position (source samples; ring coords when fromRing)
    var step = 0.0
    var age = 0.0
    var dur = 0.0
    var invDur = 0.0
    var gMid: Float = 1.0       // mono-sum gain (width 0 → exactly 1, legacy level)
    var gSide: Float = 0.0      // stereo-side gain from the grain's pan
    var lp: Float = 0.0         // one-pole lowpass state
    var lpK: Float = 1.0        // lowpass coefficient (1 = open)
    var shapeMix: Float = 0.0   // 0 = pure Hann … 1 = full exponential shape
    var env: Float = 1.0        // running exponential window state
    var envMul: Float = 1.0
    var rampInv: Float = 0.0    // edge-ramp 1/samples (attack for percussive, release for swell)
    var swell = false           // rising exponential: ramp applies at the grain's end
    var fromRing = false        // reads the feedback ring instead of the source buffer
    var fromLive = false        // reads the live-input ring (another track's recent output)
    var voiceIdx: Int8 = -1     // synth mode: which GVoice's envelope this grain rides (-1 = texture)
}

/// One polyphonic note of the granular synth. Mirrors the sub-voice gate/ADSR contract
/// (gateId 0 = one-shot rings out; releaseAt < 0 = still held; min-hold guard on release).
private struct GVoice {
    var active = false
    var gated = false
    var gateId = 0
    var ratio = 1.0             // note frequency / sample root frequency
    var level: Float = 1
    var elapsed = 0.0           // seconds since note-on
    var releaseAt = -1.0        // elapsed time the gate lifted; <0 while held
    var playhead = -1.0         // 0…1 source position; <0 → adopt the scrub anchor next block
}

public final class Grainer {
    private var buffer: [Float] = []
    private var srRatio: Double = 1.0

    public var bufferReady: Bool { buffer.count >= 4 }

    // QUANTA (voiceModel 1): a separate engine; CLASSIC state above is never touched while it runs.
    public let quanta = QuantaEngine()
    private var quantaMode = false

    /// Which voice plays notes from now on. The pool calls this with the newest config BEFORE it delivers note-ons, so a note
    /// pressed right after a VOICE flip reaches the right engine. A change silences whichever engine was running.
    public func announceModel(_ quantaOn: Bool) {
        guard quantaOn != quantaMode else { return }
        quantaMode = quantaOn
        quanta.reset(); nActive = 0; envelope = 0
        for j in 0..<Grainer.voiceCap { gv[j] = GVoice() }
    }

    /// Hand over a prepared QUANTA source (render thread). Returns the previous one so the caller can retire it off-thread.
    public func installSource(_ s: GranularSource?) -> GranularSource? {
        let old = quanta.source
        quanta.source = s
        quanta.reset()
        return old
    }

    private var grains = [Grain](repeating: Grain(), count: GranularConst.poolCap)
    private var nActive = 0
    private var spawnCounter = 0.0
    private var spawning = false
    private var burstRemaining = -1.0
    private var envelope: Float = 0.0
    private var rng: UInt64 = 0x123456789ABCDEF

    // crawling playhead (0…1 of buffer); re-anchored whenever scrub moves
    private var playhead = 0.0
    private var lastScrub = -1.0

    // granular synth voice bank (synthMode): all mutation on the audio thread
    public static let voiceCap = 6
    private var gv = [GVoice](repeating: GVoice(), count: Grainer.voiceCap)
    private var rr = 0          // round-robin spawn cursor across audible voices
    private var vEnvNow = [Float](repeating: 0, count: Grainer.voiceCap)
    private var vEnvInc = [Float](repeating: 0, count: Grainer.voiceCap)

    // Ring storage uses three ownership slots. The configuration thread prepares a new slot;
    // the render thread adopts it only at a block boundary. UI reads use immutable published
    // snapshots and never touch the render-owned sample ring.
    private let ringSlots = [GranularRingSlot(), GranularRingSlot(), GranularRingSlot()]
    private var activeRingSlot = 0
    private var activeRings: GranularRingStorage

    // shared Hann lookup (kills the per-sample cos at 256 grains)
    private static let hannTable: [Float] = (0..<1024).map {
        Float(0.5 * (1.0 - cos(2.0 * Double.pi * Double($0) / 1023.0)))
    }

    public init() {
        let initial = GranularRingStorage(fbCount: 4, liveCount: 4)
        ringSlots[0].storage = initial
        ringSlots[0].state.store(2)
        activeRings = initial
    }

    public func allocFeedback(sr: Double) {
        let n = max(4, Int(sr * GranularConst.ringSec))
        let ln = max(4, Int(sr * GranularConst.liveSec))
        for slot in ringSlots {
            if slot.state.load() == 1, let storage = slot.storage,
               storage.fbRing.count == n, storage.liveRing.count == ln { return }
        }
        let active = ringSlots.first(where: { $0.state.load() == 2 })?.storage
        if active?.fbRing.count == n, active?.liveRing.count == ln { return }
        guard let free = ringSlots.first(where: { $0.state.load() == 0 }) else { return }
        // Arrays are allocated and initialized here, never from renderTrack(). The render thread
        // will swap ownership at its next block boundary.
        free.storage = GranularRingStorage(fbCount: n, liveCount: ln)
        free.state.store(1)
    }

    @inline(__always) private func adoptPreparedRings() {
        var nextIndex = -1
        for i in 0..<ringSlots.count where ringSlots[i].state.load() == 1 {
            nextIndex = i
            break
        }
        guard nextIndex >= 0, let storage = ringSlots[nextIndex].storage else { return }
        ringSlots[nextIndex].state.store(2)
        activeRings = storage
        ringSlots[activeRingSlot].state.store(0)
        activeRingSlot = nextIndex
    }

    private func mainThreadRingStorage() -> GranularRingStorage? {
        for slot in ringSlots where slot.state.load() == 2 { return slot.storage }
        return nil
    }

    // Small, non-shipping seams for deterministic release-hardening tests. These expose only
    // ownership counts and the adoption operation; the render-owned arrays remain private.
    public var releaseHardeningRingCapacity: Int { ringSlots.count }
    public var releaseHardeningActiveRingCount: Int { ringSlots.filter { $0.state.load() == 2 }.count }
    public var releaseHardeningPreparedRingCount: Int { ringSlots.filter { $0.state.load() == 1 }.count }
    public func releaseHardeningAdoptPreparedRings() { adoptPreparedRings() }

    /// Append one block of the source track's audible mid to the live ring (audio thread).
    public func writeLive(_ src: [Float], frames: Int) {
        let ring = activeRings
        let n = ring.liveRing.count
        guard n > 0 else { return }
        let f = min(frames, src.count)
        for i in 0..<f {
            ring.liveRing[ring.liveW] = src[i]
            ring.liveW += 1
            if ring.liveW >= n { ring.liveW = 0 }
            if ring.liveWarm < n { ring.liveWarm += 1 }
        }
        ring.publishSnapshotIfRequested()
    }

    /// UI: decimated peaks of a render-published live-ring snapshot, oldest→newest, for the
    /// scrolling waveform display. The UI never reads the render-owned ring directly.
    public func liveWaveBins(_ bins: Int) -> [Float] {
        guard bins > 0, let storage = mainThreadRingStorage() else { return [] }
        // Peaks are read straight from the published snapshot — no 6 s array copy per redraw.
        return storage.withMainThreadSnapshot { snapshot -> [Float] in
            let usable = snapshot.count
            guard usable > 64 else { return [] }
            var out = [Float](repeating: 0, count: bins)
            let perBin = max(1, usable / bins)
            let step = max(1, perBin / 4)
            for b in 0..<bins {
                var peak: Float = 0
                var i = b * perBin
                let end = min(usable, i + perBin)
                while i < end {
                    let v = abs(snapshot[i])
                    if v > peak { peak = v }
                    i += step
                }
                out[b] = peak
            }
            return out
        } ?? []
    }

    /// Main-thread copy of a completed render-published snapshot, oldest→newest, for CAPTURE.
    /// A request is serviced on a later render block; if capture occurs between blocks, the
    /// previous completed snapshot is returned rather than racing the live writer.
    public func captureLiveSnapshot() -> [Float] {
        mainThreadRingStorage()?.mainThreadSnapshot() ?? []
    }

    public func installBuffer(_ buf: [Float], srRatio: Double, sampleRate: Double) -> [Float]? {
        let old = buffer
        buffer = buf
        self.srRatio = (srRatio.isFinite && srRatio > 0) ? srRatio : 1.0
        nActive = 0
        spawnCounter = 0
        envelope = 0
        burstRemaining = -1.0
        lastScrub = -1.0            // re-anchor the playhead on next render
        // the feedback ring is deliberately kept — old texture bleeds into the new one
        return old
    }

    public func clearBuffer() -> [Float]? {
        let old = buffer
        buffer = []
        spawning = false
        envelope = 0
        burstRemaining = -1.0
        nActive = 0
        lastScrub = -1.0
        for j in 0..<Grainer.voiceCap { gv[j] = GVoice() }
        return old
    }

    public func handleGate(action: Int, sampleRate: Double) {
        if action == 0 {
            spawning = false
            burstRemaining = -1.0
        } else if action == 1 {
            spawning = true
            burstRemaining = -1.0
        } else if action == 2 {
            spawning = true
            burstRemaining = 2.0 * sampleRate // 2 seconds tap burst
        }
    }

    // MARK: - Synth voices (audio thread only)

    /// Start a granular note. Steals the deepest-released (else oldest) voice when full;
    /// the stolen voice's live grains are culled so they can't jump onto the new envelope.
    public func noteOn(ratio: Double, level: Double, gateId: Int) {
        if quantaMode { quanta.noteOn(ratio: ratio, level: level, gateId: gateId); return }
        var slot = -1
        for j in 0..<Grainer.voiceCap where !gv[j].active { slot = j; break }
        if slot < 0 {
            var best = 0
            var bestScore = -Double.infinity
            for j in 0..<Grainer.voiceCap {
                let score = (gv[j].releaseAt >= 0 ? 1e6 : 0) + gv[j].elapsed
                if score > bestScore { bestScore = score; best = j }
            }
            slot = best
            killGrains(voice: slot)
        }
        var v = GVoice()
        v.active = true
        v.gated = gateId != 0
        v.gateId = gateId
        v.ratio = (ratio.isFinite && ratio > 0) ? ratio : 1.0
        v.level = Float(min(1.5, max(0, level)))
        gv[slot] = v
        vEnvNow[slot] = 0
        vEnvInc[slot] = 0
    }

    public func noteOff(gateId: Int) {
        guard gateId != 0 else { return }
        quanta.noteOff(gateId: gateId)
        for j in 0..<Grainer.voiceCap
        where gv[j].active && gv[j].gated && gv[j].gateId == gateId && gv[j].releaseAt < 0 {
            gv[j].releaseAt = gv[j].elapsed   // min-hold applied at env time (attack still ramping)
        }
    }

    /// Cull the pool's grains belonging to one voice (compacted-prefix removal).
    private func killGrains(voice: Int) {
        var k = 0
        while k < nActive {
            if grains[k].voiceIdx == Int8(voice) {
                nActive -= 1
                grains[k] = grains[nActive]
            } else {
                k += 1
            }
        }
    }

    /// Sub-voice-identical ADSR (attack ramp → exp decay to sustain → hold; release from the
    /// held value with the same t<release guard that keeps rapid taps from exploding the gain).
    private func vEnv(_ v: GVoice, at t: Double, cfg: GranularConfig) -> Float {
        let a = cfg.synA, d = cfg.synD, s = cfg.synS, r = cfg.synR
        func held(_ tt: Double) -> Double {
            if tt < a { return a > 0 ? tt / a : 1 }
            if tt < a + d { return s + (1 - s) * exp(-4 * (tt - a) / max(d, 1e-9)) }
            return s
        }
        if v.gated {
            if v.releaseAt < 0 { return Float(held(t)) }
            let rel = max(v.releaseAt, a * 0.35)
            if t < rel { return Float(held(t)) }
            let x = r > 0 ? (t - rel) / r : 1
            if x >= 1 { return 0 }
            return Float(held(rel) * exp(-5 * x))
        }
        if t >= a + d + r { return 0 }
        if t < a { return Float(a > 0 ? t / a : 1) }
        if t < a + d { return Float(s + (1 - s) * exp(-4 * (t - a) / max(d, 1e-9))) }
        let x = r > 0 ? (t - a - d) / r : 1
        return Float(s * exp(-5 * x))
    }

    /// Next voice the spawn clock should feed: round-robin over voices that are (or are about
    /// to be) audible, so a chord's notes share the grain stream evenly.
    private func pickVoice() -> Int {
        for k in 0..<Grainer.voiceCap {
            let j = (rr + 1 + k) % Grainer.voiceCap
            if gv[j].active && (gv[j].releaseAt < 0 || vEnvNow[j] > 1e-4) { rr = j; return j }
        }
        return -1
    }

    // MARK: - Random Number Generator
    private func randomDouble() -> Double {
        rng ^= rng << 13
        rng ^= rng >> 7
        rng ^= rng << 17
        return Double(rng & 0xFFFFFFFFFFFFFF) / Double(0x100000000000000)
    }

    // MARK: - Spawn
    private func spawnGrain(cfg: GranularConfig, grainDur: Double, bufN: Int, ringN: Int,
                            canRing: Bool, useLive: Bool, sampleRate: Double) {
        // synth mode: every grain belongs to a note voice; no audible voice → no grain
        var vi = -1
        if cfg.synthMode {
            vi = pickVoice()
            if vi < 0 { return }
        }
        var g = Grain()
        g.dur = grainDur
        g.invDur = 1.0 / grainDur
        g.voiceIdx = Int8(vi)

        // direction: FWD / REV / per-grain random (ALT), then the REV toggle flips it
        var dir = 1.0
        if cfg.mode == 1 { dir = -1 } else if cfg.mode == 2 && randomDouble() < 0.5 { dir = -1 }
        if cfg.reverse { dir = -dir }

        // pitch: FREE = continuous detune; scatter modes = quantised intervals with
        // probability from the PITCH knob (musical shimmer instead of detuned mush).
        // KEY quantises to the project scale so shimmer always lands inside the song.
        var detune = 1.0
        if cfg.scatterMode == 0 {
            if cfg.pitchRand > 0 {
                detune = pow(2.0, (randomDouble() * 2 - 1) * cfg.pitchRand / 12.0)
            }
        } else if randomDouble() < cfg.pitchRand / 12.0 {
            let table: [Double]
            switch cfg.scatterMode {
            case 1:  table = [12, -12]
            case 2:  table = [12, 7, -12]
            case 4:  table = cfg.keyIvals.isEmpty ? [12, -12] : cfg.keyIvals
            default: table = [12, -12, 24, -24]
            }
            detune = pow(2.0, table[Int(randomDouble() * Double(table.count)) % table.count] / 12.0)
        }
        let noteRatio = vi >= 0 ? gv[vi].ratio : cfg.pitchRatio
        g.step = srRatio * noteRatio * detune * dir

        g.fromRing = canRing && randomDouble() < cfg.feedback * 0.85
        if g.fromRing {
            // read a window behind the write head — past output re-granulated
            let back = (0.05 + randomDouble() * 0.9) * Double(min(activeRings.ringWarm, ringN))
            var p = Double(activeRings.ringW) - back
            if p < 0 { p += Double(ringN) }
            g.pos = p
        } else if useLive {
            // LIVE: the ring is engine-rate material (srRatio does not apply). Unfrozen, the
            // anchor means "how far into the past" (1 = now, 0 = 6 s ago) so a still finger
            // hears an ever-changing echo of what was just played; frozen, it is an absolute
            // position in the captured loop — same gesture, now a precise instrument.
            g.fromLive = true
            g.step = noteRatio * detune * dir
            let liveN = activeRings.liveRing.count
            let sprayJit = (randomDouble() * 2 - 1) * cfg.spray
            var pos01 = (vi >= 0 ? gv[vi].playhead : playhead) + sprayJit
            pos01 -= floor(pos01)
            let usable = Double(min(activeRings.liveWarm, liveN))
            var start: Double
            if cfg.frozen {
                start = (activeRings.liveWarm < liveN ? 0.0 : Double(activeRings.liveW)) + pos01 * max(0, usable - 1)
            } else {
                start = Double(activeRings.liveW) - (1.0 - pos01) * usable
            }
            let n = Double(liveN)
            start -= floor(start / n) * n            // wrap into [0, liveN)
            if g.step < 0 {
                start += abs(g.step) * grainDur      // backward grains begin ahead of their travel
                if start >= n { start -= n }
            }
            g.pos = start
        } else {
            let sprayJit = (randomDouble() * 2 - 1) * cfg.spray
            var pos01 = (vi >= 0 ? gv[vi].playhead : playhead) + sprayJit
            pos01 -= floor(pos01)
            var startPos = pos01 * Double(bufN)
            // backward grains start near the end of their expected travel path
            if g.step < 0 {
                startPos = max(0.0, min(Double(bufN - 1), startPos + abs(g.step) * grainDur))
            }
            g.pos = startPos
        }

        // stereo scatter: equal-power pan per grain; mid stays at legacy level at width 0
        if cfg.width > 0 {
            let th = ((randomDouble() * 2 - 1) * cfg.width + 1) * Double.pi / 4
            let pl = Float(cos(th)), pr = Float(sin(th))
            g.gMid = (pl + pr) * 0.70710678
            g.gSide = (pl - pr) * 0.60
        }

        // window morph: 0 = swell (rising exp) · 0.5 = Hann · 1 = percussive (falling exp).
        // Exponential part runs as a multiplicative state — no per-sample transcendentals.
        let w = cfg.window
        if w > 0.55 {
            g.shapeMix = Float((w - 0.55) / 0.45)
            g.env = 1
            g.envMul = Float(exp(-7.0 / grainDur))
            g.rampInv = Float(1.0 / max(24.0, grainDur * 0.015))
            g.swell = false
        } else if w < 0.45 {
            g.shapeMix = Float((0.45 - w) / 0.45)
            g.env = Float(exp(-7.0))
            g.envMul = Float(exp(7.0 / grainDur))
            g.rampInv = Float(1.0 / max(24.0, grainDur * 0.03))
            g.swell = true
        }

        // per-grain lowpass: the FILTER knob sweeps a centre cutoff DOWN (open → ~150 Hz,
        // exponential) so the knob is unmistakably audible; each grain then lands within
        // ±1 octave of that centre, keeping the granular sparkle-variance. (The old mapping
        // only widened a random range below an always-open ceiling — most grains stayed
        // bright and the knob sounded like it did nothing.)
        if cfg.filterScatter > 0.01 {
            let fcTop = min(18000.0, sampleRate * 0.45)
            let centre = fcTop * pow(150.0 / fcTop, cfg.filterScatter)
            let fc = min(fcTop, centre * pow(2.0, randomDouble() * 2 - 1))
            g.lpK = Float(1.0 - exp(-2.0 * Double.pi * fc / sampleRate))
        }

        grains[nActive] = g
        nActive += 1
    }

    // MARK: - Render Loop
    public func renderTrack(cfg: GranularConfig, frames: Int, sampleRate: Double,
                     bus: inout [Float], side: inout [Float]) {
        adoptPreparedRings()
        activeRings.publishSnapshotIfRequested()
        let wantQuanta = cfg.voiceModel == 1 && cfg.synthMode
        announceModel(wantQuanta)
        if wantQuanta {
            let ring = activeRings
            let liveN = ring.liveRing.count
            let ready = cfg.liveSource >= 0 && liveN >= 4
            bus.withUnsafeMutableBufferPointer { bp in side.withUnsafeMutableBufferPointer { sp in
                ring.liveRing.withUnsafeBufferPointer { lp in
                    let lv: QuantaLive? = ready ? QuantaLive(base: lp.baseAddress!, n: liveN, writeIdx: ring.liveW, warm: ring.liveWarm) : nil
                    quanta.render(cfg: cfg, frames: min(frames, bp.count), sr: sampleRate, live: lv, bus: bp.baseAddress!, side: sp.baseAddress!)
                }
            } }
            return
        }
        let bufN = buffer.count
        let liveN = activeRings.liveRing.count
        let useLive = cfg.liveSource >= 0 && liveN >= 4
        // Live rings need a little history before grains can eat them; sample mode needs a buffer.
        let srcReady = useLive ? activeRings.liveWarm > GranularConst.minGrainSamples * 4 : bufN >= 4
        guard cfg.active, srcReady else {
            nActive = 0
            envelope = 0
            for j in 0..<Grainer.voiceCap where gv[j].active { gv[j].active = false }
            return
        }

        // clamp density so the *expected* overlap fits the pool (keeps the knob honest)
        let gsSec = max(0.001, cfg.grainSize)
        var density = max(1.0, cfg.density)
        let overlapCap = Double(GranularConst.poolCap) * 0.9
        if density * gsSec > overlapCap { density = overlapCap / gsSec }
        let spawnInterval = sampleRate / density
        let grainDur = max(Double(GranularConst.minGrainSamples), cfg.grainSize * sampleRate)

        let atkInc = cfg.attack > 0 ? Float(1.0 / (cfg.attack * sampleRate)) : 1.0
        let relDec = cfg.release > 0 ? Float(1.0 / (cfg.release * sampleRate)) : 1.0

        // steady loudness from expected overlap — no per-sample pumping as grains die
        let expOverlap = density * grainDur / sampleRate
        let norm = Float(1.0 / sqrt(max(1.0, expOverlap)))

        // playhead: re-anchor when scrub moved (XY pad / strip / automation), then crawl
        if abs(cfg.scrub - lastScrub) > 1e-4 { playhead = cfg.scrub; lastScrub = cfg.scrub }
        let srcSpan = useLive ? liveN : bufN
        let playheadInc = cfg.rate * (useLive ? 1.0 : srRatio) / Double(max(4, srcSpan))

        let ringN = activeRings.fbRing.count
        let canRing = cfg.feedback > 0.005 && ringN > 0 && Double(activeRings.ringWarm) > grainDur

        // synth mode: per-voice envelopes ramp linearly across the block (exp math at the
        // edges only, matching the sub-voice envStart/envEnd scheme); adopt scrub anchors.
        var synthAudible = false
        if cfg.synthMode {
            let dt = Double(frames) / sampleRate
            for j in 0..<Grainer.voiceCap {
                guard gv[j].active else { vEnvNow[j] = 0; vEnvInc[j] = 0; continue }
                if gv[j].playhead < 0 { gv[j].playhead = cfg.scrub }
                if gv[j].gated && gv[j].releaseAt < 0 && gv[j].elapsed > 30 { gv[j].releaseAt = gv[j].elapsed }
                let e0 = vEnv(gv[j], at: gv[j].elapsed, cfg: cfg)
                let e1 = vEnv(gv[j], at: gv[j].elapsed + dt, cfg: cfg)
                vEnvNow[j] = e0
                vEnvInc[j] = (e1 - e0) / Float(frames)
                if e0 > 1e-4 || e1 > 1e-4 || gv[j].releaseAt < 0 { synthAudible = true }
            }
            if !synthAudible && nActive == 0 { return }   // idle synth: nothing to mix or record
        }

        for i in 0..<frames {
            if spawning {
                envelope = min(1.0, envelope + atkInc)
            } else {
                envelope = max(0.0, envelope - relDec)
            }

            if burstRemaining >= 0 {
                burstRemaining -= 1.0
                if burstRemaining <= 0 {
                    spawning = false
                    burstRemaining = -1.0
                }
            }

            if playheadInc != 0 {
                playhead += playheadInc
                playhead -= floor(playhead)
                if cfg.synthMode {
                    for j in 0..<Grainer.voiceCap where gv[j].active && gv[j].playhead >= 0 {
                        gv[j].playhead += playheadInc
                        gv[j].playhead -= floor(gv[j].playhead)
                    }
                }
            }

            spawnCounter -= 1.0
            if spawnCounter <= 0 {
                // jitter morphs the spawn clock from metronomic to fully asynchronous
                spawnCounter = max(1.0, spawnInterval * (1.0 + cfg.jitter * (randomDouble() * 2 - 1)))
                if (cfg.synthMode ? synthAudible : spawning) && nActive < GranularConst.poolCap {
                    spawnGrain(cfg: cfg, grainDur: grainDur, bufN: bufN, ringN: ringN,
                               canRing: canRing, useLive: useLive, sampleRate: sampleRate)
                }
            }

            var mid: Float = 0
            var sid: Float = 0
            var k = 0
            while k < nActive {
                var g = grains[k]
                let n = g.fromRing ? ringN : (g.fromLive ? liveN : bufN)
                if g.age >= g.dur || n < 4
                    || (!g.fromRing && !g.fromLive && (g.pos < 0 || g.pos >= Double(n))) {
                    nActive -= 1
                    grains[k] = grains[nActive]
                    continue
                }

                // 4-point Hermite read (ring wraps, source clamps): audibly cleaner
                // pitch-shifted grains than the old 2-point lerp — detune/scatter lose
                // their zipper hash, octave-down grains stop sounding gritty.
                let p = g.pos
                let i1 = Int(p)
                let frac = Float(p - Double(i1))
                let s0: Float, s1: Float, s2: Float, s3: Float
                if g.fromRing {
                    s0 = activeRings.fbRing[i1 - 1 < 0 ? n - 1 : i1 - 1]
                    s1 = activeRings.fbRing[i1]
                    let w2 = i1 + 1 >= n ? 0 : i1 + 1
                    s2 = activeRings.fbRing[w2]
                    s3 = activeRings.fbRing[w2 + 1 >= n ? 0 : w2 + 1]
                } else if g.fromLive {
                    s0 = activeRings.liveRing[i1 - 1 < 0 ? n - 1 : i1 - 1]
                    s1 = activeRings.liveRing[i1]
                    let w2 = i1 + 1 >= n ? 0 : i1 + 1
                    s2 = activeRings.liveRing[w2]
                    s3 = activeRings.liveRing[w2 + 1 >= n ? 0 : w2 + 1]
                } else {
                    s0 = buffer[max(0, i1 - 1)]
                    s1 = buffer[i1]
                    s2 = buffer[min(i1 + 1, n - 1)]
                    s3 = buffer[min(i1 + 2, n - 1)]
                }
                let c1 = 0.5 * (s2 - s0)
                let c2 = s0 - 2.5 * s1 + 2.0 * s2 - 0.5 * s3
                let c3 = 0.5 * (s3 - s0) + 1.5 * (s1 - s2)
                let smp = ((c3 * frac + c2) * frac + c1) * frac + s1

                // window: Hann table, morphed toward an exponential swell/percussive shape
                let ph = g.age * g.invDur
                var win = Grainer.hannTable[min(1023, max(0, Int(ph * 1023.0)))]
                if g.shapeMix > 0 {
                    var expo = min(1.0, g.env)
                    if g.swell {
                        expo *= min(1.0, Float(g.dur - g.age) * g.rampInv)
                    } else {
                        expo *= min(1.0, Float(g.age) * g.rampInv)
                    }
                    win += (expo - win) * g.shapeMix
                    g.env *= g.envMul
                }

                var v = smp * win
                if g.lpK < 1 {
                    g.lp += (v - g.lp) * g.lpK
                    v = g.lp
                }

                // synth mode: the grain rides its note's ADSR (and velocity) through life
                if g.voiceIdx >= 0 {
                    let j = Int(g.voiceIdx)
                    v *= vEnvNow[j] * gv[j].level
                }

                mid += v * g.gMid
                sid += v * g.gSide

                g.pos += g.step
                if g.fromRing || g.fromLive {
                    if g.pos >= Double(n) { g.pos -= Double(n) } else if g.pos < 0 { g.pos += Double(n) }
                }
                g.age += 1.0
                grains[k] = g
                k += 1
            }

            // synth mode: per-voice ADSRs replace the texture's global attack/release gate
            let wet = (cfg.synthMode ? 1.0 : envelope) * norm
            let outMid = mid * wet

            // record the wet mid signal so future feedback grains can re-eat it
            // (write is gated on audibility: a stopped texture leaves its ghost in the ring)
            if ringN > 0 && (cfg.synthMode ? synthAudible : envelope > 0.0005) {
                activeRings.fbRing[activeRings.ringW] = abs(outMid) < 1e-12 ? 0 : softSat(outMid, 1.35)
                activeRings.ringW += 1
                if activeRings.ringW >= ringN { activeRings.ringW = 0 }
                if activeRings.ringWarm < ringN { activeRings.ringWarm += 1 }
            }

            let amp = cfg.mix * cfg.level
            bus[i] += outMid * amp
            side[i] += sid * wet * amp

            if cfg.synthMode {
                for j in 0..<Grainer.voiceCap { vEnvNow[j] += vEnvInc[j] }
            }
        }

        // synth voices age by the block; retire the fully-released (their grains are silent)
        if cfg.synthMode {
            let dt = Double(frames) / sampleRate
            for j in 0..<Grainer.voiceCap where gv[j].active {
                gv[j].elapsed += dt
                let a = cfg.synA, total = a + cfg.synD + cfg.synR
                let dead: Bool
                if gv[j].gated {
                    let rel = gv[j].releaseAt
                    dead = rel >= 0 && gv[j].elapsed >= max(rel, a * 0.35) + cfg.synR + 0.05
                } else {
                    dead = gv[j].elapsed >= total + 0.05
                }
                if dead { gv[j].active = false; killGrains(voice: j) }
            }
        }
    }
}
