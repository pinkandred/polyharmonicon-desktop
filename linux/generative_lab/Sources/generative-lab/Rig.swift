import Foundation
@testable import PolyharmoniconCore
@testable import PolyharmoniconInstrument

// The rig: a real AppState with no audio device (PH_OFFLINE). The transport is driven by calling tick() by hand; every
// event the sequencer schedules lands in the engine's sorted `scheduled` queue, which the rig reads (by reflection —
// the queue is private to the core) and flushes after each tick. Nothing is rendered.

/// One thing the instrument would play.
struct Fire {
    var pos: Double          // in steps from the start of the run (fractional = nudge / ratchet / human / strum / arp)
    var track: Int
    var pitch: Int?          // MIDI note for pitched voices; nil for drums
    var lane: Int?           // drum lane (identified by the sample length the rig gives every pad), nil for pitched
    var vel: Double
    var gated: Bool          // carries a gate id (held note)
    var gateLen: Double?     // steps until the matching note-off, when scheduled
    var step: Int { Int(floor(pos + 1e-6)) }
}

let LAB_BASE_SAMPLE: Int64 = 2880          // play(): sampleTime(0) + 60 ms lookahead at 48 kHz

final class Rig {
    let app: AppState
    var sps: Double { app.samplesPerStep }
    private(set) var tickCount = 0
    var fires: [Fire] = []

    static func setupEnvironment() {
        setenv("PH_OFFLINE", "1", 1)
        let dir = FileManager.default.currentDirectoryPath + "/.build/xdg"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        setenv("XDG_DATA_HOME", dir, 1)
    }

    init(root: Int = 0, scale: String = "Major", bpm: Int = 120) {
        Rig.setupEnvironment()
        app = AppState()
        app.root = root; app.scale = scale
        app.setBPM(bpm)
        // blank slate: every track melodic, empty, 16 steps, nothing generative
        for t in 0..<8 {
            app.seqs[t] = Array(repeating: Array(repeating: false, count: 64), count: AppState.laneRows)
            app.seqLength[t] = 16
        }
        SynthEngine.shared.start()
    }

    /// Give drum track `t` a kit of tiny identifiable samples: pad p is `100 + p` frames long, so a scheduled hit's buffer
    /// length says which lane fired — and no synthesis cost is paid per hit.
    func makeDrumTrack(_ t: Int) {
        app.setTrackType(t, "drum")
        for p in 0..<16 {
            let s = Sample(name: "LAB\(p)", sampleRate: 48_000, buffer: [Float](repeating: 0.5, count: 100 + p), fileRelativePath: "lab-\(p)")
            app.sampleLibrary.append(s)
            app.trackSampleIds[t][p] = s.id
        }
    }

    // ---- transport ----
    func start() {
        app.play()                                // schedules step 0 (tick #0)
        tickCount = 1
        drain()
    }
    func stop() { app.stop(); _ = SynthEngine.shared.pool; flush() }

    /// Advance `n` steps, collecting what fires.
    @discardableResult
    func run(_ n: Int) -> [Fire] {
        let start = fires.count
        for _ in 0..<n {
            app.tick()
            tickCount += 1
            drain()
        }
        return Array(fires[start...])
    }

    // ---- the tap ----
    private func scheduledEvents() -> [(at: Int64, ev: VoicePool.SchedEvent)] {
        let pool = SynthEngine.shared.pool
        for c in Mirror(reflecting: pool).children where c.label == "scheduled" {
            for s in Mirror(reflecting: c.value).children where s.label == "state" {
                return (s.value as? [(at: Int64, ev: VoicePool.SchedEvent)]) ?? []
            }
        }
        return []
    }
    func flush() { SynthEngine.shared.flushScheduled() }

    private func drain() {
        let evs = scheduledEvents()
        flush()
        var openGates: [Int: Int] = [:]          // gateId -> index into fires
        for (at, ev) in evs {
            let pos = Double(at - LAB_BASE_SAMPLE) / sps
            switch ev {
            case .trig(let r):
                let m = Int((69 + 12 * log2(r.freq / 440)).rounded())
                fires.append(Fire(pos: pos, track: r.track, pitch: m, lane: nil, vel: r.level, gated: r.gateId != 0, gateLen: nil))
                if r.gateId != 0 { openGates[r.gateId] = fires.count - 1 }
            case .hit(let h):
                fires.append(Fire(pos: pos, track: h.track, pitch: nil, lane: h.buffer.count - 100, vel: Double(h.level), gated: false, gateLen: nil))
            case .off(let g):
                if let i = openGates[g] { fires[i].gateLen = pos - fires[i].pos }
            default: break
            }
        }
    }
}

// ---- one rig per process (an AppState costs ~1.2 s to build); reset() restores the blank slate between experiments ----
let sharedRig: Rig = Rig()

extension Rig {
    var drumKitMade: Set<Int> {
        get { _drumKit }
        set { _drumKit = newValue }
    }

    func reset(root: Int = 0, scale: String = "Major", bpm: Int = 120) {
        if app.playing { app.stop() }
        flush(); fires.removeAll(); tickCount = 0
        app.root = root; app.scale = scale; app.setBPM(bpm)
        let blankLane = Array(repeating: Array(repeating: false, count: 64), count: AppState.laneRows)
        for t in 0..<8 {
            if app.trackTypes[t] != "melodic" { app.setTrackType(t, "melodic") }
            app.seqs[t] = blankLane
            app.seqOct[t] = Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows)
            app.seqVel[t] = Array(repeating: Array(repeating: 0.7, count: 64), count: AppState.laneRows)
            app.seqGate[t] = Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows)
            app.seqSemi[t] = Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows)
            app.seqNudge[t] = Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows)
            app.seqStepCond[t] = Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows)
            app.seqLength[t] = 16; app.seqPlayDir[t] = 0; app.seqSwing[t] = 0; app.seqSpread[t] = 0
            app.seqMutation[t] = 0; app.seqMutReset[t] = 0; app.probTime[t] = 0
            app.probTrig[t] = 0; app.probVelocity[t] = 0; app.probOctave[t] = 0; app.probNote[t] = 0; app.probRatchet[t] = 0
            app.seqCondition[t] = 0
            app.drumProb[t] = (0..<AppState.laneRows).map { _ in DrumLaneProb() }
            app.euclidHits[t] = Array(repeating: -1, count: AppState.laneRows)
            app.euclidRot[t] = Array(repeating: 0, count: AppState.laneRows)
            app.follow[t] = false; app.followMode[t] = 0
            app.arpMode[t] = 0; app.arpPulse[t] = 100; app.arpChance[t] = 100; app.arpSpice[t] = 0; app.arpAccent[t] = 0
            app.arpRate[t] = 3; app.arpRange[t] = 1; app.arpGate[t] = 55
            app.muted[t] = false
            app.chordTrackProgression[t] = nil
            app.armedDrumLane = nil
        }
        app.dicePeriod = 0
        app.chordSources = [:]; app.refreshActiveChord(); app.currentChordPCs = []
        app.activePattern = 0
        app.patterns = Array(repeating: nil, count: 16)
        app.songChain = []
        app.touchAuthoredAll()
        app.resetFollowMemory()
    }

    /// Install a drum kit on a track only once per process.
    func ensureDrums(_ t: Int) {
        if _drumKit.contains(t) { app.setTrackType(t, "drum"); return }
        makeDrumTrack(t); _drumKit.insert(t)
    }
}
nonisolated(unsafe) var _drumKit: Set<Int> = []
