import XCTest
@testable import PolyharmoniconCore
@testable import PolyharmoniconInstrument

/// What the instrument would sound: a real AppState driven headlessly (no audio device), its engine's scheduled-event queue read after every tick.
struct Fire {
    var pos: Double          // steps from the start of the run (fractional = nudge / ratchet / human / strum / arp)
    var track: Int
    var pitch: Int?          // MIDI note for pitched voices; nil for drums
    var lane: Int?           // drum lane (every pad is a sample of a distinct length), nil for pitched
    var vel: Double
    var step: Int { Int(floor(pos + 1e-6)) }
}

let rigBaseSample: Int64 = 2880          // play(): sampleTime(0) + 60 ms lookahead at 48 kHz

final class GenRig {
    static let shared: GenRig = GenRig()
    let app: AppState
    var fires: [Fire] = []
    /// Notes that went to an engine other than SUB/WAVE (FM · GRAN · the sampler · DRONE): (track, engine name). For routing tests.
    var engineEvents: [(track: Int, engine: String)] = []
    var droneLeads: [(track: Int, midi: Double)] = []          // DRONE FOLLOW lead notes, in order
    private var drumKit = Set<Int>()
    var sps: Double { app.samplesPerStep }

    init() {
        setenv("PH_OFFLINE", "1", 1)
        let d = NSTemporaryDirectory() + "ph-generative-\(getpid())"
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        setenv("XDG_DATA_HOME", d, 1)
        app = AppState()
        SynthEngine.shared.start()
    }

    /// Back to a blank, Zero-Rule instrument (new-project era).
    func reset(root: Int = 0, scale: String = "Major", bpm: Int = 120, era: Int = 1, seed: UInt64 = 1234) {
        if app.playing { app.stop() }
        SynthEngine.shared.flushScheduled(); fires.removeAll(); engineEvents.removeAll(); droneLeads.removeAll()
        app.root = root; app.scale = scale; app.setBPM(bpm)
        let blank = Array(repeating: Array(repeating: false, count: 64), count: AppState.laneRows)
        for t in 0..<AppState.trackCount {
            if app.trackTypes[t] != "melodic" { app.setTrackType(t, "melodic") }
            app.seqs[t] = blank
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
            app.muted[t] = false; app.chordTrackProgression[t] = nil; app.chordStrum[t] = 0; app.chordSustain[t] = false
            app.padOctave[t] = 0
            app.driftTether[t] = 3; app.genLock[t] = 0; app.genRoleSel[t] = 0; app.pitchLoop[t] = 0; app.accentLoop[t] = 0
            app.deriveLink[t] = nil
            app.armedDrumLane = nil
        }
        app.driftEra = era
        app.dicePeriod = 0; app.projectSeed = seed
        app.genComplexity = 50; app.genDensity = 60; app.genSync = 40; app.generateCount = 0
        app.chordSources = [:]; app.refreshActiveChord()
        app.activePattern = 0; app.patterns = Array(repeating: nil, count: 16); app.songChain = []
        app.legacyHome = [:]
        app.clearUndoHistory()
        app.resetGenerativeRun(keepLoops: false)
        app.resetFollowMemory()
        app.track = 0
    }

    func drums(_ t: Int) {
        if !drumKit.contains(t) || (app.sampleFor(app.trackSampleIds[t][0])?.trimmedLength ?? 0) < 2 {
            app.setTrackType(t, "drum")
            for p in 0..<16 {
                let s = Sample(name: "T\(p)", sampleRate: 48_000, buffer: [Float](repeating: 0.5, count: 100 + p), fileRelativePath: "t-\(p)")
                app.sampleLibrary.append(s); app.trackSampleIds[t][p] = s.id
            }
            drumKit.insert(t)
        } else { app.setTrackType(t, "drum") }
    }

    /// Put a phrase on a track (steps, rows, octaves, velocity, gate, accidental).
    func put(_ p: GenPhrase, on t: Int, chord: [(step: Int, degree: Int, hold: Int)]? = nil) {
        if p.isDrum { drums(t) }
        app.seqLength[t] = p.length
        if let chord {
            app.setTrackType(t, "chord")
            var prog = [ChordRef?](repeating: nil, count: 64)
            for e in chord { prog[e.step] = ChordRef(root: app.root, scale: app.scale, degree: e.degree, variation: nil, label: "", hold: e.hold) }
            app.chordTrackProgression[t] = prog
            return
        }
        app.writePhrase(t, p)
        app.touchAuthored(t)
    }

    func start() { app.play(); drain() }
    func stop() { app.stop() }
    @discardableResult func run(_ steps: Int) -> [Fire] {
        let from = fires.count
        for _ in 0..<steps { app.tick(); drain() }
        return Array(fires[from...])
    }

    private func scheduled() -> [(at: Int64, ev: VoicePool.SchedEvent)] {
        for c in Mirror(reflecting: SynthEngine.shared.pool).children where c.label == "scheduled" {
            for s in Mirror(reflecting: c.value).children where s.label == "state" {
                return (s.value as? [(at: Int64, ev: VoicePool.SchedEvent)]) ?? []
            }
        }
        return []
    }
    private func drain() {
        let evs = scheduled()
        SynthEngine.shared.flushScheduled()
        for (at, ev) in evs {
            let pos = Double(at - rigBaseSample) / sps
            switch ev {
            case .trig(let r):
                fires.append(Fire(pos: pos, track: r.track, pitch: Int((69 + 12 * log2(r.freq / 440)).rounded()), lane: nil, vel: r.level))
            case .hit(let h):
                fires.append(Fire(pos: pos, track: h.track, pitch: nil, lane: h.buffer.count - 100, vel: Double(h.level)))
            case .fmOn(_, _, let t, _, _): engineEvents.append((t, "fm"))
            case .granOn(_, _, let t, _): engineEvents.append((t, "gran"))
            case .samplerOn(let t, _, _, _, _, _): engineEvents.append((t, "sampler"))
            case .droneOn(let t, _, _): engineEvents.append((t, "drone"))
            case .droneLead(let t, let m, _, _): engineEvents.append((t, "droneLead")); droneLeads.append((t, Double(m)))
            case .droneChord(let t, let c, let climb): engineEvents.append((t, c.count == 0 ? "droneRelease" : climb > 0 ? "droneClimbUp" : climb < 0 ? "droneClimbDown" : "droneChord"))
            default: break
            }
        }
    }

    // ---- views over what played ----
    func fires(_ t: Int, from: Double = 0, to: Double = .infinity) -> [Fire] { fires.filter { $0.track == t && $0.pos >= from - 1e-6 && $0.pos < to - 1e-6 } }
    /// loop `l` of track t as a set of steps (pitched: step) / (drum: lane, step)
    func steps(_ t: Int, loop l: Int, length: Int) -> [Int] { fires(t, from: Double(l * length), to: Double((l + 1) * length)).map { $0.step - l * length } }
    func pitches(_ t: Int, loop l: Int, length: Int) -> [Int] {
        fires(t, from: Double(l * length), to: Double((l + 1) * length)).sorted { $0.pos < $1.pos }.compactMap { $0.pitch }
    }
    /// Phrase of what loop l played (scale-step pitches for melodic)
    func played(_ t: Int, loop l: Int, length: Int, drum: Bool = false) -> GenPhrase {
        var p = GenPhrase(length: length, isDrum: drum, role: .melody)
        for f in fires(t, from: Double(l * length), to: Double((l + 1) * length)) {
            let s = Int(floor(f.pos - Double(l * length) + 0.5)) % length
            if drum { p.notes.append(GenNote(step: s, row: f.lane ?? 0, vel: f.vel)) }
            else {
                let rel = (f.pitch ?? 0) - (48 + app.root)
                let oct = Int(floor(Double(rel) / 12)); let pc = rel - 12 * oct
                let iv = Theory.scales[app.scale]!
                var idx = 0; for (i, v) in iv.enumerated() where v <= pc { idx = i }
                p.notes.append(GenNote.melodic(step: s, pitch: oct * 7 + idx, vel: f.vel))
            }
        }
        return p
    }
}

func tune() -> GenPhrase {
    GenPhrase(length: 16, isDrum: false, role: .melody,
              notes: zip([0, 2, 4, 6, 8, 10, 12], [0, 1, 2, 4, 2, 1, 0]).map { GenNote.melodic(step: $0, pitch: $1, vel: 0.7) })
}
func bassLine() -> GenPhrase {
    GenPhrase(length: 16, isDrum: false, role: .bass,
              notes: zip([0, 3, 6, 8, 10, 12, 14], [-7, -7, -3, -7, -7, -4, -3]).map { GenNote.melodic(step: $0, pitch: $1, vel: 0.8) })
}
func groove() -> GenPhrase {
    var n = [0, 3, 6, 10, 13].map { GenNote(step: $0, row: 0, vel: 0.9) }
    n += [4, 12].map { GenNote(step: $0, row: 1, vel: 0.9) }
    n += (0..<16).map { GenNote(step: $0, row: 2, vel: [0.8, 0.35, 0.55, 0.35][$0 % 4]) }
    return GenPhrase(length: 16, isDrum: true, role: .drums, notes: n)
}
