import Foundation
#if canImport(PolyharmoniconCore)
import PolyharmoniconCore
#endif

// =====================================================================================================================
//  GENERATIVE SEQUENCING — the instrument side of GENERATE · TRANSFORM · EVOLVE (DRIFT).
//
//  The musical decisions live in PolyharmoniconCore (Generative.swift, GenerativeMaterial.swift): pure functions of
//  (phrase, harmonic frame, seed). This file owns the instrument state those functions need and the gestures that reach them:
//
//   • DRIFT      per-loop, play-time, never writes the authored pattern: a sparse VIEW (removed cells / added or changed cells) that
//                the step engine reads. RETURN drops it, KEEP commits it, amount 0 = the Zero Rule.
//   • TRANSFORM  one-shot writes with undo: ROTATE · REVERSE · INVERT · THIN · FILL · MUTATE · DERIVE (a voice on another track).
//   • GENERATE   role-aware new material (melody · drums · bass), a seeded series (each press is the next roll). CHAOS = the old uniform dice.
//   • DIMENSIONS pitch and accent cycles that phase against the rhythm loop: long-form variation with zero randomness.
//   • RELATE     bass from kick · leave room · percussion that answers rests — explicit tools, never an automatic arranger.
//
//  Nothing here runs on the audio thread: every decision is made on the main thread, once per loop or per gesture, and reaches the
//  engine as ordinary sample-stamped events.
// =====================================================================================================================

// MARK: - types

/// One pitch of a PITCH loop: the grid cell's row and octave (+ accidental) — the DNA's pitch sequence.
struct PitchCell { var row: Int; var oct: Int; var semi: Int }

/// What a cell holds, whether it is authored or added/changed by DRIFT.
struct CellInfo { var vel: Double; var oct: Int; var gate: Int; var semi: Int; var nudge: Int; var cond: Int }

/// DRIFT as the step engine sees it: authored cells that are silenced, and cells that sound (new, or authored with changed detail).
/// Keys are row × 64 + step. Sparse: a quiet phrase has an empty view.
struct DriftView { var removes: Set<Int> = []; var puts: [Int: CellInfo] = [:] }

struct DriftRun {
    var home: GenPhrase            // the authored phrase this run drifts around
    var homeHash: Int
    var current: GenPhrase         // the persistent drift (the tether acts on this)
    var view: DriftView            // current + this loop's turnaround, relative to home
}

/// A whole track's step data, for the legacy MUT HOME.
struct TrackGrid {
    var seqs: [[Bool]], oct: [[Int]], vel: [[Double]], gate: [[Int]], semi: [[Int]], nudge: [[Int]], cond: [[Int]]
}

/// "This track was derived from that one": kept so the voice follows its source while the source is edited, and so a re-derive
/// can cycle the relationship. Cleared the moment the derived track is edited by hand (it is yours then).
struct DeriveLink: Codable, Equatable {
    var src: Int
    var kind: Int
    var phase: Int
    var pattern: Int
    /// The derived voice's own register: whole octaves (−3 … +3) added to the derived notes. It belongs to the relationship,
    /// not to the source: the source is never rewritten, and every re-derivation keeps it. nil = 0 (saves from before it existed).
    var octave: Int? = nil
    var octaveShift: Int { max(AppState.deriveOctaveRange.lowerBound, min(AppState.deriveOctaveRange.upperBound, octave ?? 0)) }
}

extension AppState {
    static let genLockNames = ["PITCH", "RHYTHM", "VELOCITY"]
    static let pitchLoopOptions = [0, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 16]
    /// A derived voice may sit up to three octaves below or above what the relationship produces.
    static let deriveOctaveRange = -3...3
    /// Menu entries that belong to the generative system (the desktop has its own UI for them; the iPad panel walks the menu).
    static let generativeMenuNames = ["GENERATE", "CHAOS TRACK", "MUTATE", "KEEP", "RETURN", "ROTATE ▸", "ROTATE ◂", "REVERSE", "INVERT", "THIN", "FILL",
                                      "SEMITONE ▲", "SEMITONE ▼", "OCTAVE ▲", "OCTAVE ▼", "DERIVE VOICE", "DERIVE OCTAVE", "LOCK PITCH", "LOCK RHYTHM", "LOCK VELOCITY", "PITCH LOOP", "ACCENT LOOP", "DRIFT ERA",
                                      "BASS FROM KICK", "LEAVE ROOM", "ANSWER RESTS", "GENERATE ROLE"]

    // MARK: run state

    /// Fresh generative run state: drift forgets, the pitch / accent cycles restart on the downbeat, direction draws restart.
    /// `keepLoops`: a pattern change while playing (loop counters continue, '1ST' re-arms from here).
    func resetGenerativeRun(keepLoops: Bool) {
        let n = AppState.trackCount
        driftRun = Array(repeating: nil, count: n)
        pitchCursor = Array(repeating: 0, count: n); accentCursor = Array(repeating: 0, count: n)
        pitchSeqCache = Array(repeating: nil, count: n); accentSeqCache = Array(repeating: nil, count: n)
        dirCounter = Array(repeating: 0, count: n)
        // what was heard in the pattern we left must never be KEPT into the one we arrive in
        loopLogFilling = Array(repeating: [], count: n); loopLogDone = Array(repeating: [], count: n)
        if keepLoops { patternVisitBase = loopCount.map { $0 + 1 } }     // the NEXT loop of each track is the first of the new pattern
        else {
            patternVisitBase = Array(repeating: 0, count: n)
            driftSessionSeed = UInt64.random(in: UInt64.min...UInt64.max)      // FREE: a fresh drift every PLAY
            for t in 0..<n { arpWalkPos[t] = 0 }
        }
    }

    // MARK: determinism

    /// The seed every generative draw of the run derives from: the project seed under DICE (reproducible), this PLAY's fresh seed under FREE.
    var genBaseSeed: UInt64 { dicePeriod > 0 ? projectSeed : driftSessionSeed }

    func genRNG(_ t: Int, loop: Int, salt: UInt64) -> GenRNG {
        GenRNG(seed: genSeed([genBaseSeed, UInt64(activePattern), UInt64(t), UInt64(bitPattern: Int64(loop)), salt]))
    }

    /// RND / BROWN play-direction draws. FREE: fresh entropy. DICE n: seeded by (project, pattern, track, position in the loop, block of n loops),
    /// so the loops of a block replay the same walk and the next block re-rolls — the same rule every other roll follows.
    func dirRNG(_ t: Int, _ len: Int) -> SplitMix64 {
        dirCounter[t] += 1
        guard dicePeriod > 0 else { return SplitMix64(seed: UInt64.random(in: UInt64.min...UInt64.max)) }
        let bucket = max(0, loopCount[t]) / dicePeriod
        return SplitMix64(seed: genSeed([projectSeed, UInt64(activePattern), UInt64(t), UInt64(dirCounter[t] % max(1, len)), UInt64(bucket), 0xD14E]))
    }

    // MARK: track ⇄ phrase

    func trackGrid(_ t: Int) -> TrackGrid {
        TrackGrid(seqs: seqs[t], oct: seqOct[t], vel: seqVel[t], gate: seqGate[t], semi: seqSemi[t], nudge: seqNudge[t], cond: seqStepCond[t])
    }
    func restoreTrackGrid(_ t: Int, _ g: TrackGrid) {
        seqs[t] = g.seqs; seqOct[t] = g.oct; seqVel[t] = g.vel; seqGate[t] = g.gate; seqSemi[t] = g.semi; seqNudge[t] = g.nudge; seqStepCond[t] = g.cond
    }

    func isSeqTrack(_ t: Int) -> Bool { trackTypes[t] == "melodic" || trackTypes[t] == "drum" }

    /// The role a melodic track plays for GENERATE / DRIFT: chosen by the player (ROLE) or read from where its notes live.
    func genRole(_ t: Int, notes: [GenNote]? = nil) -> GenRole {
        if trackTypes[t] == "drum" { return .drums }
        switch genRoleSel[t] {
        case 1: return .bass
        case 2: return .melody
        default: break
        }
        let ns = notes ?? trackPhrase(t, role: .melody).notes
        if ns.isEmpty { return padOctave[t] < 0 ? .bass : .melody }
        let ps = ns.map { $0.pitch }.sorted()
        if ps[ps.count / 2] <= -3 { return .bass }
        let held = Double(ns.filter { $0.len >= 4 }.count) / Double(ns.count)
        if held > 0.5 && ns.count <= 8 { return .ambient }
        return .melody
    }

    /// The authored track as a phrase (one note per lit cell, every piece of detail kept).
    func trackPhrase(_ t: Int, role: GenRole? = nil) -> GenPhrase {
        let drum = trackTypes[t] == "drum"
        let len = max(1, min(64, seqLength[t]))
        var notes: [GenNote] = []
        for s in 0..<len {
            for r in 0..<(drum ? AppState.laneRows : 8) where seqs[t][r][s] {
                notes.append(GenNote(step: s, row: r, oct: drum ? 0 : seqOct[t][r][s], vel: seqVel[t][r][s], len: seqGate[t][r][s],
                                     semi: seqSemi[t][r][s], nudge: seqNudge[t][r][s], cond: seqStepCond[t][r][s]))
            }
        }
        return GenPhrase(length: len, isDrum: drum, role: role ?? (drum ? .drums : genRole(t, notes: notes)), notes: notes)
    }

    /// Write a phrase over the track's steps (0 ..< length). Every cell the phrase does not light is emptied together with ITS detail, so
    /// nothing stale survives to be inherited by a note placed there later. `lanes`: drums only — replace just these lanes.
    func writePhrase(_ t: Int, _ p: GenPhrase, lanes: Set<Int>? = nil) {
        let len = max(1, min(64, seqLength[t]))
        let rows = trackTypes[t] == "drum" ? AppState.laneRows : 8
        for s in 0..<len { for r in 0..<AppState.laneRows where r < rows && (lanes == nil || lanes!.contains(r)) { clearCell(t, r, s) } }
        for n in p.notes where n.step >= 0 && n.step < len && n.row >= 0 && n.row < rows && (lanes == nil || lanes!.contains(n.row)) {
            seqs[t][n.row][n.step] = true
            seqOct[t][n.row][n.step] = trackTypes[t] == "drum" ? 0 : max(-4, min(4, n.oct))
            seqVel[t][n.row][n.step] = max(0.02, min(1, n.vel))
            seqGate[t][n.row][n.step] = max(0, min(64, n.len))
            seqSemi[t][n.row][n.step] = max(-2, min(2, n.semi))
            seqNudge[t][n.row][n.step] = max(0, n.nudge)
            seqStepCond[t][n.row][n.step] = max(0, min(9, n.cond))
        }
    }

    func clearCell(_ t: Int, _ r: Int, _ s: Int) {
        seqs[t][r][s] = false; seqOct[t][r][s] = 0; seqVel[t][r][s] = 0.7; seqGate[t][r][s] = 0
        seqSemi[t][r][s] = 0; seqNudge[t][r][s] = 0; seqStepCond[t][r][s] = 0
    }

    /// The harmonic frame generative operators see: the chord sounding now (any sequenced or live chord source), else the key's tonic triad.
    func genFrameNow() -> GenFrame {
        let pcs = Set(currentChordPCs)
        guard !pcs.isEmpty else { return GenFrame() }
        let iv = Theory.scales[scale] ?? Theory.scales["Minor"]!
        var deg = Set<Int>()
        for d in 0..<7 where pcs.contains((root + iv[d]) % 12) { deg.insert(d) }
        return GenFrame(chord: deg)
    }

    func genLocks(_ t: Int) -> GenLocks { GenLocks(rawValue: genLock[t]) }

    // MARK: loop boundary

    /// Once per loop of a track: MUTATION in a project saved before the overhaul (legacy era), DRIFT in a new one.
    /// Chord and texture tracks have no step grid to change: they never mutate (a hidden grid is not music).
    func loopBoundary(_ t: Int) {
        if dicePeriod > 0 { arpWalkPos[t] = 0 }           // a seeded WALK restarts each loop so the loops of a DICE block repeat exactly
        pitchSeqCache[t] = nil; accentSeqCache[t] = nil   // any untracked edit is picked up by the next loop
        guard isSeqTrack(t) else { return }
        if driftEra == 0 { legacyLoopBoundary(t) } else { driftLoopBoundary(t) }
    }

    // MARK: DRIFT (new era)

    /// DRIFT amount 0…1 (the encoder / knob). Drums: the track value or any lane's own value.
    func driftAmount(_ t: Int) -> Double {
        let trackM = moddedParam("seq-\(t)-mutation", Double(seqMutation[t]))
        if trackTypes[t] == "drum" {
            var m = trackM
            for lane in 0..<AppState.laneRows { m = max(m, moddedParam("seq-\(t)-drum-\(lane)-mut", Double(drumProb[t][lane].mutation))) }
            return max(0, min(1, m / 100))
        }
        return max(0, min(1, trackM / 100))
    }

    /// Drums: the lanes DRIFT may touch (all the pattern's lanes when the track value is set, else only lanes with their own value).
    func driftLanes(_ t: Int) -> Set<Int>? {
        guard trackTypes[t] == "drum" else { return nil }
        if seqMutation[t] > 0 { return nil }
        return Set((0..<AppState.laneRows).filter { drumProb[t][$0].mutation > 0 })
    }

    func activeDriftView(_ t: Int) -> DriftView? {
        guard driftEra == 1, seqMutation[t] > 0 || (trackTypes[t] == "drum" && drumProb[t].contains { $0.mutation > 0 }) else { return nil }
        return driftRun[t]?.view
    }

    func cellInfo(_ t: Int, _ r: Int, _ s: Int) -> CellInfo {
        if let v = activeDriftView(t), let p = v.puts[r * 64 + s] { return p }
        return CellInfo(vel: seqVel[t][r][s], oct: seqOct[t][r][s], gate: seqGate[t][r][s], semi: seqSemi[t][r][s],
                        nudge: seqNudge[t][r][s], cond: seqStepCond[t][r][s])
    }

    private func driftLoopBoundary(_ t: Int) {
        let amount = driftAmount(t)
        guard amount > 0 else { driftRun[t] = nil; return }
        let home = trackPhrase(t)
        guard !home.notes.isEmpty else { driftRun[t] = nil; return }
        let hash = home.fingerprint
        var run: DriftRun
        if let r = driftRun[t], r.homeHash == hash { run = r }
        else { run = DriftRun(home: home, homeHash: hash, current: home, view: DriftView()) }
        let rel = loopCount[t] - patternVisitBase[t]
        let period = max(1, dicePeriod)                                  // DICE n: the drift moves once per n loops; FREE: every loop
        var locks = genLocks(t)
        if pitchLoop[t] > 0 { locks.insert(.pitch) }                     // a PITCH loop owns the pitches: DRIFT only moves the rhythm
        let frame = genFrameNow()
        let lanes = driftLanes(t)
        let pinned = pinKeys(t)
        if rel > 0 && rel % period == 0 {
            var r1 = genRNG(t, loop: rel, salt: 0xD21F7)
            run.current = GenDrift.step(home: home, current: run.current, frame: frame, amount: amount,
                                        gravity: GenDrift.gravities[max(0, min(5, driftTether[t]))], locks: locks, lanes: lanes, pins: pinned,
                                        seed: r1.next())
        }
        let kind = GenDrift.turnaround(forLoop: rel)
        var r2 = genRNG(t, loop: rel, salt: 0x7A2B)
        let shown = GenDrift.applyTurnaround(kind, to: run.current, home: home, frame: frame, amount: amount, locks: locks, lanes: lanes, pins: pinned,
                                             seed: r2.next())
        run.view = makeDriftView(home: home, shown: shown)
        driftRun[t] = run
    }

    func makeDriftView(home: GenPhrase, shown: GenPhrase) -> DriftView {
        var v = DriftView()
        let homeByKey = Dictionary(home.notes.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let shownKeys = shown.keys
        for h in home.notes where !shownKeys.contains(h.key) { v.removes.insert(h.row * 64 + h.step) }
        for n in shown.notes {
            if let h = homeByKey[n.key], h == n { continue }
            v.puts[n.row * 64 + n.step] = CellInfo(vel: n.vel, oct: n.oct, gate: n.len, semi: n.semi, nudge: n.nudge, cond: n.cond)
        }
        return v
    }

    /// What DRIFT is making of a track right now (for the grid's ghost notes): added cells and silenced cells.
    func driftGhosts(_ t: Int) -> (added: [(row: Int, step: Int)], removed: [(row: Int, step: Int)]) {
        guard let v = activeDriftView(t) else { return ([], []) }
        let added = v.puts.keys.filter { !seqs[t][$0 / 64][$0 % 64] }.map { (row: $0 / 64, step: $0 % 64) }
        let removed = v.removes.map { (row: $0 / 64, step: $0 % 64) }
        return (added.sorted { ($0.step, $0.row) < ($1.step, $1.row) }, removed.sorted { ($0.step, $0.row) < ($1.step, $1.row) })
    }

    // MARK: legacy MUTATION (projects saved before the overhaul)

    /// The old per-loop toggle, with its demonstrated bugs removed and its character kept: drums touch only lanes the pattern uses and add / remove
    /// in balance with that lane's home density (no more drift to 50 % in every lane); a note it adds carries clean detail (no stale accidental or
    /// gate), a note it drops takes its detail with it; the home is the COMPLETE pre-drift track, is kept per pattern, and the first drift takes an
    /// undo point; under DICE it is seeded.
    private func legacyLoopBoundary(_ t: Int) {
        let key = activePattern * AppState.trackCount + t
        if seqMutReset[t] > 0, loopCount[t] % seqMutReset[t] == 0, let home = legacyHome[key] { restoreTrackGrid(t, home) }
        var rng = genRNG(t, loop: loopCount[t], salt: 0x1E6AC7)
        let len = max(1, seqLength[t])
        func firstDrift() { if legacyHome[key] == nil { captureUndoSnapshot(); legacyHome[key] = trackGrid(t) } }
        if trackTypes[t] == "drum" {
            let trackM = Int(moddedParam("seq-\(t)-mutation", Double(seqMutation[t])).rounded())
            let used = (0..<AppState.laneRows).filter { r in (0..<len).contains { seqs[t][r][$0] } }
            for lane in used {
                let mVal = Int(moddedParam("seq-\(t)-drum-\(lane)-mut", Double(drumProb[t][lane].mutation)).rounded())
                let m = max(mVal, trackM)
                guard m > 0, Double.random(in: 0..<100, using: &rng) < Double(m) else { continue }
                firstDrift()
                let homeCount = (legacyHome[key]?.seqs[lane] ?? seqs[t][lane])[0..<len].filter { $0 }.count
                let on = (0..<len).filter { seqs[t][lane][$0] }, off = (0..<len).filter { !seqs[t][lane][$0] }
                let add = on.count < homeCount ? true : (on.count > homeCount ? false : rng.chance(0.5))
                if add, let s = rng.pick(off) { clearCell(t, lane, s); seqs[t][lane][s] = true }
                else if !add, let s = rng.pick(on) { clearCell(t, lane, s) }
            }
        } else {
            let m = Int(moddedParam("seq-\(t)-mutation", Double(seqMutation[t])).rounded())
            guard m > 0, Double.random(in: 0..<100, using: &rng) < Double(m) else { return }
            firstDrift()
            let s = rng.int(len)
            let onRows = (0..<8).filter { seqs[t][$0][s] }
            if let r = rng.pick(onRows) { clearCell(t, r, s) }                  // drop one (and its detail)
            else {                                                              // or add one (in-scale, in the phrase's register)
                let r = rng.int(8)
                clearCell(t, r, s)
                seqs[t][r][s] = true
                seqOct[t][r][s] = typicalOctave(t)
            }
        }
    }

    // MARK: dimension loops (PITCH · ACCENT)

    /// The pitches of the track's monophonic onsets in time order — the DNA the PITCH loop deals from.
    private func pitchSequence(_ t: Int) -> [PitchCell] {
        if let c = pitchSeqCache[t] { return c }
        var out: [PitchCell] = []
        for s in 0..<max(1, min(64, seqLength[t])) {
            let rows = (0..<8).filter { seqs[t][$0][s] }
            if rows.count == 1 { let r = rows[0]; out.append(PitchCell(row: r, oct: seqOct[t][r][s], semi: seqSemi[t][r][s])) }
        }
        pitchSeqCache[t] = out
        return out
    }
    private func accentSequence(_ t: Int) -> [Double] {
        if let c = accentSeqCache[t] { return c }
        var out: [Double] = []
        for s in 0..<max(1, min(64, seqLength[t])) {
            let rows = (0..<8).filter { seqs[t][$0][s] }
            if rows.count == 1 { out.append(seqVel[t][rows[0]][s]) }
        }
        accentSeqCache[t] = out
        return out
    }

    /// Pitch and velocity for the next monophonic onset of the track. The cursors count onsets, not loops: a pitch loop of 5 notes on an
    /// 8-note rhythm comes back round after 40 onsets — five bars of the rhythm — with nothing random in it anywhere.
    func nextCycle(_ t: Int) -> (pitch: PitchCell?, accent: Double?) {
        var pc: PitchCell? = nil, ac: Double? = nil
        if pitchLoop[t] > 0 {
            let seq = pitchSequence(t)
            if !seq.isEmpty { pc = seq[pitchCursor[t] % min(pitchLoop[t], seq.count)] }
            pitchCursor[t] += 1
        }
        if accentLoop[t] > 0 {
            let seq = accentSequence(t)
            if !seq.isEmpty { ac = seq[accentCursor[t] % min(accentLoop[t], seq.count)] }
            accentCursor[t] += 1
        }
        return (pc, ac)
    }

    func setPitchLoop(_ n: Int) {
        let t = track
        guard trackTypes[t] == "melodic" else { showOverlay("PITCH LOOP", "MELODIC TRACKS ONLY"); return }
        pitchLoop[t] = max(0, min(16, n)); pitchCursor[t] = 0; pitchSeqCache[t] = nil
        showOverlay("PITCH LOOP", pitchLoop[t] == 0 ? "OFF" : "\(pitchLoop[t]) NOTES")
    }
    func setAccentLoop(_ n: Int) {
        let t = track
        guard trackTypes[t] == "melodic" else { showOverlay("ACCENT LOOP", "MELODIC TRACKS ONLY"); return }
        accentLoop[t] = max(0, min(16, n)); accentCursor[t] = 0; accentSeqCache[t] = nil
        showOverlay("ACCENT LOOP", accentLoop[t] == 0 ? "OFF" : "\(accentLoop[t]) NOTES")
    }
    func cyclePitchLoop() {
        let o = AppState.pitchLoopOptions; setPitchLoop(o[((o.firstIndex(of: pitchLoop[track]) ?? 0) + 1) % o.count])
    }
    func cycleAccentLoop() {
        let o = AppState.pitchLoopOptions; setAccentLoop(o[((o.firstIndex(of: accentLoop[track]) ?? 0) + 1) % o.count])
    }

    // MARK: curation: KEEP · RETURN · LOCK · PIN

    func isPinned(_ t: Int, _ row: Int, _ step: Int) -> Bool { pins[activePattern * AppState.trackCount + t]?.contains(row * 64 + step) ?? false }
    /// The pinned cells as GenNote keys (step × 16 + row), only those that hold a note right now.
    func pinKeys(_ t: Int) -> Set<Int> {
        guard let ps = pins[activePattern * AppState.trackCount + t], !ps.isEmpty else { return [] }
        return Set(ps.compactMap { k in seqs[t][k / 64][k % 64] ? (k % 64) * 16 + k / 64 : nil })
    }
    /// PIN / UNPIN the note at a cell: the machine (DRIFT, MUTATE, THIN) will never touch it.
    func togglePin(track t: Int? = nil, row: Int, step: Int) {
        let tr = t ?? track
        guard isSeqTrack(tr), row >= 0, row < AppState.laneRows, step >= 0, step < 64, seqs[tr][row][step] else { return }
        let key = activePattern * AppState.trackCount + tr
        var set = pins[key] ?? []
        if set.contains(row * 64 + step) { set.remove(row * 64 + step); showOverlay("PIN", "OFF") }
        else { set.insert(row * 64 + step); showOverlay("PIN", "THE MACHINE WILL NOT TOUCH THIS") }
        pins[key] = set
        driftRun[tr] = nil
    }

    func toggleLock(_ bit: Int, track t: Int? = nil) {
        let tr = t ?? track
        genLock[tr] ^= bit
        let names = AppState.genLockNames
        let on = (0..<3).filter { genLock[tr] & (1 << $0) != 0 }.map { names[$0] }
        showOverlay("LOCK", on.isEmpty ? "NONE" : on.joined(separator: " · "))
        driftRun[tr] = nil                              // the new locks apply from a clean tether
    }

    /// RETURN: take the track back to its authored idea, now. Drift starts again from home; the pitch / accent cycles realign to the downbeat.
    func returnHome(track t: Int? = nil) {
        let tr = t ?? track
        guard isSeqTrack(tr) else { return }
        var did = false
        if driftEra == 0 {
            if let h = legacyHome[activePattern * AppState.trackCount + tr] { restoreTrackGrid(tr, h); legacyHome[activePattern * AppState.trackCount + tr] = nil; did = true }
        } else if driftRun[tr] != nil { driftRun[tr] = nil; did = true }
        if pitchCursor[tr] != 0 || accentCursor[tr] != 0 { pitchCursor[tr] = 0; accentCursor[tr] = 0; did = true }
        showOverlay("RETURN", did ? "BACK TO YOUR PHRASE" : "ALREADY HOME")
    }

    /// KEEP: whatever the machine is doing to this track right now — drift, dice, cycles — becomes the authored pattern. The last COMPLETED loop is
    /// committed exactly as heard (cells, velocity, octave, gate, accidental, nudge); a muted track, which logged nothing, keeps its drifted view.
    func keepTrack(track t: Int? = nil) {
        let tr = t ?? track
        guard isSeqTrack(tr) else { showOverlay("KEEP", "SEQ TRACKS ONLY"); return }
        let log = loopLogDone[tr]
        let view = activeDriftView(tr)
        guard !log.isEmpty || view != nil else { showOverlay("KEEP", "NOTHING TO KEEP YET"); return }
        captureUndoSnapshot()
        let len = max(1, seqLength[tr])
        if !log.isEmpty {
            var p = GenPhrase(length: len, isDrum: trackTypes[tr] == "drum", role: .melody)
            for h in log where h.step < len {
                p.notes.append(GenNote(step: h.step, row: h.row, oct: h.oct, vel: h.vel, len: h.gate, semi: h.semi, nudge: h.nudge, cond: h.cond))
            }
            writePhrase(tr, p)
            if pitchLoop[tr] > 0 { pitchLoop[tr] = 0 }                  // the cycle has been dealt onto the notes: they are explicit now
            if accentLoop[tr] > 0 { accentLoop[tr] = 0 }
        } else if let run = driftRun[tr] {
            var p = run.home
            for r in p.notes.indices.reversed() where view!.removes.contains(p.notes[r].row * 64 + p.notes[r].step) { p.notes.remove(at: r) }
            for (k, c) in view!.puts {
                let (row, step) = (k / 64, k % 64)
                let n = GenNote(step: step, row: row, oct: c.oct, vel: c.vel, len: c.gate, semi: c.semi, nudge: c.nudge, cond: c.cond)
                if let i = p.notes.firstIndex(where: { $0.step == step && $0.row == row }) { p.notes[i] = n } else { p.notes.append(n) }
            }
            writePhrase(tr, p)
        }
        touchAuthored(tr)
        pitchCursor[tr] = 0; accentCursor[tr] = 0
        showOverlay("KEEP", "TRK \(tr + 1) · IT'S YOURS NOW")
    }

    /// CAPTURE (the original name) is KEEP.
    func captureTrackLoop() { keepTrack() }

    // MARK: MUTATE

    /// MUTATE key: a small musical edit (default two) — role-aware, anchors protected, locks respected, one undo point. Tap again for more.
    func mutateNow(track t: Int, changes: Int = 2) {
        guard isSeqTrack(t) else { return }
        let home = trackPhrase(t)
        guard !home.notes.isEmpty else { showOverlay("MUTATE", "NOTHING TO MUTATE"); return }
        var locks = genLocks(t); if pitchLoop[t] > 0 { locks.insert(.pitch) }
        captureUndoSnapshot()
        mutateCount += 1
        var protect = GenMutator.anchors(home)
        if protect.count >= home.notes.count { protect = [] }          // a phrase made only of anchors still has to answer MUTATE
        let out = GenMutator.mutate(home, edits: changes, frame: genFrameNow(), locks: locks, protect: protect.union(pinKeys(t)), lanes: nil,
                                    seed: genSeed([projectSeed, UInt64(activePattern), UInt64(t), UInt64(mutateCount), 0x3A7E]))
        writePhrase(t, out)
        touchAuthored(t)
        showOverlay("MUTATE", "TRK \(t + 1)")
    }

    // MARK: TRANSFORM

    enum Transformation { case rotate(Int), reverse, invert, thin, fill, transpose(Int) }

    func transformTrack(_ kind: Transformation, track tr: Int? = nil) {
        let t = tr ?? track
        if trackTypes[t] == "chord" { transformChord(kind, t); return }
        guard isSeqTrack(t) else { return }
        let src = trackPhrase(t)
        guard !src.notes.isEmpty else { showOverlay("TRANSFORM", "NOTHING THERE YET"); return }
        let locks = genLocks(t)
        var out: GenPhrase
        var label: String
        switch kind {
        case .rotate(let n): out = GenTransform.rotate(src, by: n); label = n >= 0 ? "ROTATE ▸" : "ROTATE ◂"
        case .reverse: out = GenTransform.reverse(src); label = "REVERSE"
        case .invert:
            guard !src.isDrum else { showOverlay("INVERT", "MELODIC TRACKS ONLY"); return }
            out = GenTransform.invert(src); label = "INVERT"
        case .transpose(let st):
            guard !src.isDrum else { showOverlay("TRANSPOSE", "MELODIC TRACKS ONLY"); return }
            guard !locks.contains(.pitch) else { showOverlay("TRANSPOSE", "PITCH IS LOCKED"); return }
            let iv = Theory.scales[scale] ?? Theory.scales["Minor"]!
            guard iv.count == 7 else { showOverlay("TRANSPOSE", "NEEDS A 7-NOTE SCALE"); return }
            out = GenTransform.transpose(src, semitones: st, intervals: iv)
            label = abs(st) == 12 ? (st > 0 ? "OCTAVE ▲" : "OCTAVE ▼") : (st > 0 ? "SEMITONE ▲" : "SEMITONE ▼")
        case .thin:
            guard !locks.contains(.rhythm) else { showOverlay("THIN", "RHYTHM IS LOCKED"); return }
            transformCount += 1
            guard let o = GenTransform.thinOnce(src, protect: pinKeys(t), seed: genSeed([projectSeed, UInt64(t), UInt64(transformCount), 0x7417])) else { showOverlay("THIN", "NOTHING LEFT TO THIN"); return }
            out = o; label = "THIN"
        case .fill:
            guard !locks.contains(.rhythm) else { showOverlay("FILL", "RHYTHM IS LOCKED"); return }
            transformCount += 1
            guard let o = GenTransform.fillOnce(src, frame: genFrameNow(), seed: genSeed([projectSeed, UInt64(t), UInt64(transformCount), 0xF111])) else { showOverlay("FILL", "NO ROOM"); return }
            out = o; label = "FILL"
        }
        if case .thin = kind {} else if case .fill = kind {} else if case .transpose = kind {} else { out = GenTransform.project(original: src, transformed: out, locks: locks) }
        captureUndoSnapshot()
        writePhrase(t, out)
        touchAuthored(t)
        showOverlay(label, "TRK \(t + 1)" + (locks.isEmpty ? "" : " · LOCKED " + AppState.genLockNames.enumerated().filter { locks.rawValue & (1 << $0.offset) != 0 }.map { $0.element }.joined(separator: "+")))
    }

    /// Chord tracks: ROTATE and REVERSE move the progression (the actual chord system), nothing else makes sense there.
    private func transformChord(_ kind: Transformation, _ t: Int) {
        guard var prog = chordTrackProgression[t] else { showOverlay("TRANSFORM", "NO CHORDS YET"); return }
        let len = max(1, min(64, seqLength[t]))
        let slice = Array(prog[0..<min(prog.count, len)])
        var out = slice
        switch kind {
        case .rotate(let n): out = (0..<slice.count).map { slice[((($0 - n) % slice.count) + slice.count) % slice.count] }
        case .reverse: out = Array(slice.reversed())
        default: showOverlay("TRANSFORM", "ROTATE / REVERSE ON CHORDS"); return
        }
        captureUndoSnapshot()
        for i in 0..<out.count { prog[i] = out[i] }
        chordTrackProgression[t] = prog
        syncChordTrackProgressionStep(track: t, step: 0)
        touchAuthored(t)
        showOverlay("CHORDS", "TRK \(t + 1) TRANSFORMED")
    }

    // MARK: GENERATE

    /// The first sounding kick of the project (a drum track's KICK lane): the steps bass can lock to, folded onto `length` steps.
    func kickSteps(forLength length: Int, excluding t: Int) -> [Int]? {
        for d in 0..<AppState.trackCount where d != t && trackTypes[d] == "drum" && !muted[d] {
            let dl = max(1, seqLength[d])
            var steps = Set<Int>()
            for lane in [0, 8] { for s in 0..<min(64, dl) where seqs[d][lane][s] && s < length { steps.insert(s) } }
            if !steps.isEmpty { return steps.sorted() }
        }
        return nil
    }

    /// GENERATE: role-aware new material for the selected track. A seeded series — each press is the next roll — and undoable.
    /// Locks apply: RHYTHM locked keeps the onsets and generates pitches onto them; PITCH locked keeps the pitches (in order) and generates a new rhythm.
    func generateTrack(track tr: Int? = nil) {
        let t = tr ?? track
        guard isSeqTrack(t) else { showOverlay("GENERATE", trackTypes[t] == "chord" ? "USE THE CHORD PADS" : "SEQ TRACKS ONLY"); return }
        let locks = genLocks(t)
        let len = max(4, min(64, seqLength[t]))
        generateCount += 1
        let seed = genSeed([projectSeed, UInt64(activePattern), UInt64(t), UInt64(generateCount), 0x6E4])
        let frame = genFrameNow()
        let density = Double(genDensity) / 100, complexity = Double(genComplexity) / 100, sync = Double(genSync) / 100
        if trackTypes[t] == "drum" {
            if locks.contains(.rhythm) { showOverlay("GENERATE", "RHYTHM IS LOCKED"); generateCount -= 1; return }
            captureUndoSnapshot()
            let p = GenGenerate.drums(length: len, density: density, sync: sync, seed: seed)
            writePhrase(t, p, lanes: [0, 1, 2, 3])                      // the kit's backbone; any other percussion you wrote stays
            touchAuthored(t)
            showOverlay("GENERATE", "DRUMS · ROLL \(generateCount)")
            return
        }
        let existing = trackPhrase(t)
        let role = genRole(t, notes: existing.notes)
        if locks.contains(.pitch) && locks.contains(.rhythm) { showOverlay("GENERATE", "PITCH + RHYTHM LOCKED"); generateCount -= 1; return }
        var out: GenPhrase
        var what: String
        if locks.contains(.rhythm) && !existing.notes.isEmpty {
            out = GenGenerate.repitch(existing, complexity: complexity, frame: frame, seed: seed); what = "NEW NOTES · YOUR RHYTHM"
        } else if locks.contains(.pitch) && !existing.notes.isEmpty {
            out = GenGenerate.rerhythm(existing, density: density, seed: seed); what = "NEW RHYTHM · YOUR NOTES"
        } else if role == .bass {
            let kick = kickSteps(forLength: len, excluding: t)
            out = GenGenerate.bass(length: len, kickSteps: kick, frame: frame, density: density, seed: seed)
            what = kick != nil ? "BASS · LOCKED TO THE KICK" : "BASS"
        } else {
            var m = GenMelodyParams()
            m.length = len; m.density = density; m.complexity = complexity; m.frame = frame; m.role = role
            let ps = existing.notes.map { $0.pitch }
            if let lo = ps.min(), let hi = ps.max(), hi - lo >= 3 { m.lo = lo - 1; m.hi = hi + 1 } else { m.lo = 0; m.hi = 9 }
            out = GenGenerate.melody(m, seed: seed); what = role == .ambient ? "MELODY" : "MELODY"
        }
        captureUndoSnapshot()
        writePhrase(t, out)
        touchAuthored(t)
        showOverlay("GENERATE", "\(what) · ROLL \(generateCount)")
    }

    /// CHAOS: the original uniform dice (a coin per step, a random row), now seeded like everything else. Wipes the track's step detail.
    func chaosTrack() {
        let t = track
        guard isSeqTrack(t) else { return }
        captureUndoSnapshot()
        generateCount += 1
        var rng = GenRNG(seed: genSeed([projectSeed, UInt64(activePattern), UInt64(t), UInt64(generateCount), 0xC4A05]))
        let len = max(1, seqLength[t])
        var p = GenPhrase(length: len, isDrum: trackTypes[t] == "drum", role: .melody)
        if trackTypes[t] == "drum" {
            for r in 0..<AppState.laneRows { for c in 0..<len where rng.chance(0.2) { p.notes.append(GenNote(step: c, row: r)) } }
        } else {
            for c in 0..<len where rng.chance(0.5) { p.notes.append(GenNote(step: c, row: rng.int(8))) }
        }
        writePhrase(t, p)
        touchAuthored(t)
        showOverlay("CHAOS", "TRK \(t + 1)")
    }

    // MARK: EUCLID (one-shot write; canonical: the first pulse is on the downbeat)

    /// Drums write the armed lane. A melodic track keeps what it plays: its notes (pitch, velocity, length) are re-timed onto the Euclidean pulses,
    /// cycling through them if there are fewer notes than pulses. An empty melodic track lays the rhythm on the last-played row.
    /// One undo point per twiddling gesture; within a gesture the re-timed notes always come from the notes you started with.
    func applyEuclidFromEncoder(hits: Int?, rot: Int?) {
        let t = track
        let isDrum = trackTypes[t] == "drum"
        guard isDrum || trackTypes[t] == "melodic" else { showOverlay("EUCLID", "SEQ TRACKS ONLY"); return }
        guard !isDrum || armedDrumLane != nil else { showOverlay("EUCLID", "ARM A LANE FIRST"); return }
        let lane = isDrum ? armedDrumLane! + drumSeqBank[t] * 8 : max(0, min(7, lastPlayed[t]))
        let key = t * 100 + lane
        let newGesture = Date().timeIntervalSince(lastEuclidTouch) > 1.0 || key != lastEuclidKey
        lastEuclidKey = key
        if newGesture {
            captureUndoSnapshot()
            euclidSource[t] = nil
            if !isDrum { let n = trackPhrase(t).notes; if !n.isEmpty { euclidSource[t] = n } }
        }
        lastEuclidTouch = Date()
        if let h = hits { euclidHits[t][lane] = h }
        if let r = rot { euclidRot[t][lane] = r }
        let len = max(1, seqLength[t])
        let k = max(0, min(len, max(0, euclidHits[t][lane])))
        let rotation = ((euclidRot[t][lane] % len) + len) % len
        if isDrum {
            let pulses = GenEuclid.pulses(k, len, rotate: rotation)
            for s in 0..<len {
                let was = seqs[t][lane][s]
                if pulses.contains(s) { if !was { clearCell(t, lane, s); seqs[t][lane][s] = true } } else { clearCell(t, lane, s) }
            }
        } else if let src = euclidSource[t], !src.isEmpty {
            var p = GenPhrase(length: len, isDrum: false, role: .melody)
            p.notes = GenEuclid.retime(src, hits: k, length: len, rotate: rotation)
            writePhrase(t, p)
        } else {
            for s in 0..<len { for r in 0..<8 { clearCell(t, r, s) } }
            for s in GenEuclid.pulses(k, len, rotate: rotation) { seqs[t][lane][s] = true; seqOct[t][lane][s] = lastPlayedOct[t] }
        }
        touchAuthored(t)
        showOverlay(isDrum ? "\(drumNames[lane]) EUCLID" : "EUCLID", "\(k) HITS · ROT \(rotation)")
    }

    // MARK: DERIVE

    private func derivedSource(_ t: Int) -> GenPhrase? {
        if trackTypes[t] == "melodic" {
            var p = trackPhrase(t, role: .melody)
            if p.notes.isEmpty { return nil }
            p.role = genRole(t, notes: p.notes) == .bass ? .bass : .melody
            return p
        }
        return nil
    }

    /// The phrase a link produces from its source right now.
    func deriveResult(src: Int, kind: Int, phase: Int, dst: Int, octave: Int = 0) -> (GenPhrase, String)? {
        /// The derived voice's own register: the same notes, `octave` whole octaves up / down (a pure shift of the derived copy; the source is untouched).
        func registered(_ p: GenPhrase) -> GenPhrase {
            guard octave != 0 else { return p }
            var q = p
            q.notes = p.notes.map { var n = $0; n.oct += octave; return n }
            return q
        }
        let oct = octave == 0 ? "" : " · OCT \(octave > 0 ? "+" : "−")\(abs(octave))"
        if trackTypes[src] == "chord" {
            guard let prog = chordTrackProgression[src] else { return nil }
            let len = max(1, min(64, seqLength[src]))
            let chords: [(step: Int, degree: Int, hold: Int)] = (0..<min(len, prog.count)).compactMap { s in prog[s].map { (step: s, degree: $0.degree, hold: max(1, $0.hold)) } }
            guard !chords.isEmpty else { return nil }
            return (registered(GenDerive.accompany(chords: chords, length: len, register: 0)), "ACCOMPANY" + oct)
        }
        guard let source = derivedSource(src) else { return nil }
        let k = GenDerive.Kind(rawValue: kind % GenDerive.Kind.allCases.count) ?? .echo
        guard let r = GenDerive.derive(source, kind: k, phase: phase, frame: genFrameNow(), seed: genSeed([projectSeed, UInt64(src), UInt64(dst), UInt64(kind)])) else { return nil }
        let iv = ["", "+2ND", "+3RD", "+4TH", "+5TH", "+6TH", "+7TH", "+8VE"]
        let s = r.shift
        let rel = s == 0 ? "UNISON" : (s % 7 == 0 ? "\(abs(s / 7)) OCT \(s > 0 ? "UP" : "DOWN")" : (s > 0 ? iv[min(7, s)] : "−" + iv[min(7, -s)].dropFirst()))
        return (registered(r.phrase), "\(r.kind.name) \(rel)" + oct)
    }

    /// DERIVE VOICE: read the selected track's phrase through another playhead (time ratio, delay, direction, scale-step transposition, inversion)
    /// and write the result — checked against the source for consonance and the chord — onto another track. Pressing again moves to the next relationship.
    func deriveVoice(kind chosen: Int? = nil) {
        let src: Int, dst: Int
        var kind = 0
        if let l = deriveLink[track], l.pattern == activePattern {          // on a derived voice: next relationship from ITS source
            src = l.src; dst = track; kind = chosen ?? (l.kind + 1)
        } else {
            src = track
            guard trackTypes[src] == "melodic" || trackTypes[src] == "chord" else { showOverlay("DERIVE", "MELODIC OR CHORD TRACK"); return }
            if trackTypes[src] == "melodic" && derivedSource(src) == nil { showOverlay("DERIVE", "NOTHING TO DERIVE FROM"); return }
            let linked = (0..<AppState.trackCount).first { deriveLink[$0]?.src == src && deriveLink[$0]?.pattern == activePattern }
            if let d = linked { dst = d; kind = chosen ?? ((deriveLink[d]?.kind ?? -1) + 1) }
            else if let d = (0..<AppState.trackCount).first(where: { $0 != src && trackTypes[$0] == "melodic" && !trackHasNotes($0) && deriveLink[$0] == nil }) { dst = d; kind = chosen ?? 0 }
            else { showOverlay("DERIVE", "NO FREE MELODIC TRACK"); return }
        }
        let keepOctave = deriveLink[dst]?.octave          // pressing again changes the relationship, never the voice's register
        guard let (phrase, name) = deriveResult(src: src, kind: kind, phase: deriveLink[dst]?.phase ?? 0, dst: dst, octave: deriveLink[dst]?.octaveShift ?? 0) else { showOverlay("DERIVE", "NOTHING TO DERIVE FROM"); return }
        captureUndoSnapshot(includeLengths: true)
        seqLength[dst] = max(1, min(64, phrase.length))
        writePhrase(dst, phrase)
        deriveLink[dst] = DeriveLink(src: src, kind: kind, phase: deriveLink[dst]?.phase ?? 0, pattern: activePattern, octave: keepOctave)
        driftRun[dst] = nil; pitchSeqCache[dst] = nil; accentSeqCache[dst] = nil
        track = dst
        showOverlay("DERIVE", "T\(src + 1) ▸ T\(dst + 1) · \(name)")
    }

    /// Slide the derived voice earlier / later against its source (one step per press).
    func deriveNudge(_ d: Int) {
        guard let l = deriveLink[track], l.pattern == activePattern else { showOverlay("DERIVE", "SELECT A DERIVED VOICE"); return }
        var link = l; link.phase = max(-8, min(8, l.phase + d))
        guard let (phrase, name) = deriveResult(src: l.src, kind: l.kind, phase: link.phase, dst: track, octave: l.octaveShift) else { return }
        captureUndoSnapshot(includeLengths: true)
        seqLength[track] = max(1, min(64, phrase.length))
        writePhrase(track, phrase)
        deriveLink[track] = link
        showOverlay("DERIVE", "\(name) · PHASE \(link.phase >= 0 ? "+" : "")\(link.phase)")
    }

    /// The derived voice's OCTAVE (−3 … +3): the register of the voice the relationship produces. The voice keeps following its source
    /// (a source edit re-derives it at this register); the source itself is never touched. A voice you have edited by hand is authored
    /// material, no longer derived, and has no relationship to shift (move its notes with the roll instead).
    func setDeriveOctave(_ o: Int, track t: Int? = nil) {
        let dst = t ?? track
        guard let l = deriveLink[dst], l.pattern == activePattern else { showOverlay("DERIVE OCTAVE", "SELECT A DERIVED VOICE"); return }
        let oct = max(AppState.deriveOctaveRange.lowerBound, min(AppState.deriveOctaveRange.upperBound, o))
        guard oct != l.octaveShift else { return }
        var link = l; link.octave = oct
        guard let (phrase, _) = deriveResult(src: l.src, kind: l.kind, phase: l.phase, dst: dst, octave: oct) else { showOverlay("DERIVE OCTAVE", "NOTHING TO DERIVE FROM"); return }
        captureUndoSnapshot(includeLengths: true)
        seqLength[dst] = max(1, min(64, phrase.length))
        writePhrase(dst, phrase)
        deriveLink[dst] = link
        driftRun[dst] = nil; pitchSeqCache[dst] = nil; accentSeqCache[dst] = nil
        refreshDerivedVoices(from: dst, depth: 1)           // a voice derived from this one follows it into the new register
        showOverlay("DERIVE OCTAVE", oct == 0 ? "0" : (oct > 0 ? "+\(oct)" : "−\(-oct)"))
    }
    func cycleDeriveOctave() {
        guard let l = deriveLink[track], l.pattern == activePattern else { showOverlay("DERIVE OCTAVE", "SELECT A DERIVED VOICE"); return }
        let r = AppState.deriveOctaveRange
        setDeriveOctave(l.octaveShift >= r.upperBound ? r.lowerBound : l.octaveShift + 1)
    }

    /// The source changed: every voice derived from it in this pattern follows (no undo point of its own — the source edit has one).
    func refreshDerivedVoices(from src: Int, depth: Int = 0) {
        guard depth < 3 else { return }
        for d in 0..<AppState.trackCount where d != src {
            guard let l = deriveLink[d], l.src == src, l.pattern == activePattern else { continue }
            guard let (phrase, _) = deriveResult(src: src, kind: l.kind, phase: l.phase, dst: d, octave: l.octaveShift) else { continue }
            seqLength[d] = max(1, min(64, phrase.length))
            writePhrase(d, phrase)
            driftRun[d] = nil; pitchSeqCache[d] = nil; accentSeqCache[d] = nil
            refreshDerivedVoices(from: d, depth: depth + 1)
        }
    }

    // MARK: RELATE

    /// BASS FROM KICK: the bass on the selected track locks to the kick of the drum track (roots on the beats it plays, pickups into it).
    func bassFromKick() {
        let t = track
        guard trackTypes[t] == "melodic" else { showOverlay("BASS FROM KICK", "MELODIC TRACKS ONLY"); return }
        let len = max(4, min(64, seqLength[t]))
        guard let kick = kickSteps(forLength: len, excluding: t) else { showOverlay("BASS FROM KICK", "NO KICK PLAYING"); return }
        captureUndoSnapshot()
        generateCount += 1
        let out = GenGenerate.bass(length: len, kickSteps: kick, frame: genFrameNow(), density: Double(genDensity) / 100,
                                   seed: genSeed([projectSeed, UInt64(activePattern), UInt64(t), UInt64(generateCount), 0xBA55]))
        writePhrase(t, out)
        touchAuthored(t)
        showOverlay("BASS FROM KICK", "TRK \(t + 1) · \(kick.count) KICKS")
    }

    /// LEAVE ROOM: the selected melody gives way to the other tracks' bass — notes that land on a bass onset move one step (or are dropped).
    func leaveRoom() {
        let t = track
        guard trackTypes[t] == "melodic" else { showOverlay("LEAVE ROOM", "MELODIC TRACKS ONLY"); return }
        let me = trackPhrase(t)
        guard !me.notes.isEmpty else { showOverlay("LEAVE ROOM", "NOTHING THERE YET"); return }
        var others = Set<Int>()
        for d in 0..<AppState.trackCount where d != t && trackTypes[d] == "melodic" && !muted[d] {
            let p = trackPhrase(d)
            guard genRole(d, notes: p.notes) == .bass else { continue }
            for s in 0..<me.length { if p.onsets.contains(s % max(1, p.length)) { others.insert(s) } }
        }
        guard !others.isEmpty else { showOverlay("LEAVE ROOM", "NO BASS TO LEAVE ROOM FOR"); return }
        var out = GenRelate.leaveRoom(me, others: others)
        out = GenTransform.project(original: me, transformed: out, locks: genLocks(t).intersection([.pitch]))
        captureUndoSnapshot()
        writePhrase(t, out)
        touchAuthored(t)
        showOverlay("LEAVE ROOM", "TRK \(t + 1) · \(me.notes.count - out.notes.count) DROPPED")
    }

    /// ANSWER RESTS: the armed drum lane (RIM when none) plays where the first melodic voice rests.
    func answerRests() {
        let t = track
        guard trackTypes[t] == "drum" else { showOverlay("ANSWER RESTS", "DRUM TRACKS ONLY"); return }
        let voices = (0..<AppState.trackCount).filter { trackTypes[$0] == "melodic" && !muted[$0] && trackHasNotes($0) }
        // the lead voice: the first melody (not a bass) — percussion answers what the tune does, not what the bass does
        guard let m = voices.first(where: { genRole($0) != .bass }) ?? voices.first else { showOverlay("ANSWER RESTS", "NO VOICE TO ANSWER"); return }
        let lane = armedDrumLane.map { $0 + drumSeqBank[t] * 8 } ?? 12
        let me = trackPhrase(m)
        let len = max(4, min(64, seqLength[t]))
        var partner = Set<Int>(); for s in 0..<len { if me.onsets.contains(s % max(1, me.length)) { partner.insert(s) } }
        captureUndoSnapshot()
        generateCount += 1
        let out = GenRelate.answer(partnerOnsets: partner, length: len, lane: lane, density: min(0.4, Double(genDensity) / 100 * 0.45),
                                   seed: genSeed([projectSeed, UInt64(activePattern), UInt64(t), UInt64(generateCount), 0xA25]))
        writePhrase(t, out, lanes: [lane])
        touchAuthored(t)
        showOverlay("ANSWER RESTS", "\(drumNames[lane]) ANSWERS TRK \(m + 1)")
    }
    func trackHasNotes(_ t: Int) -> Bool {
        for r in 0..<AppState.laneRows { for s in 0..<64 where seqs[t][r][s] { return true } }
        return false
    }

    // MARK: menu glue (the iPad panel walks these; the desktop calls the same functions from its own controls)

    func genMenuLabel(_ name: String) -> String? {
        let t = track
        func on(_ b: Bool) -> String { b ? "ON" : "OFF" }
        switch name {
        case "GENERATE": return "GENERATE  (roll \(generateCount + 1))"
        case "GENERATE ROLE": return "GENERATE ROLE: \(["AUTO", "BASS", "MELODY"][genRoleSel[t]])"
        case "LOCK PITCH": return "LOCK PITCH: \(on(genLock[t] & 1 != 0))"
        case "LOCK RHYTHM": return "LOCK RHYTHM: \(on(genLock[t] & 2 != 0))"
        case "LOCK VELOCITY": return "LOCK VELOCITY: \(on(genLock[t] & 4 != 0))"
        case "PITCH LOOP": return "PITCH LOOP: \(pitchLoop[t] == 0 ? "OFF" : "\(pitchLoop[t]) NOTES")"
        case "ACCENT LOOP": return "ACCENT LOOP: \(accentLoop[t] == 0 ? "OFF" : "\(accentLoop[t]) NOTES")"
        case "DRIFT ERA": return "DRIFT: \(driftEra == 0 ? "LEGACY MUTATION" : "TETHERED")"
        case "DERIVE VOICE": return "DERIVE VOICE" + (deriveLink[t].map { " (now \(GenDerive.Kind(rawValue: $0.kind % 6)?.name ?? ""))" } ?? "")
        case "DERIVE OCTAVE":
            guard let l = deriveLink[t], l.pattern == activePattern else { return "DERIVE OCTAVE: (NOT DERIVED)" }
            return "DERIVE OCTAVE: \(l.octaveShift > 0 ? "+" : "")\(l.octaveShift)"
        default: return AppState.generativeMenuNames.contains(name) ? name : nil
        }
    }

    /// Returns true when `name` was a generative menu item and has been handled. `closes`: whether the menu should close afterwards.
    func genMenuEnter(_ name: String) -> (handled: Bool, closes: Bool) {
        switch name {
        case "GENERATE": generateTrack(); return (true, true)
        case "CHAOS TRACK": chaosTrack(); return (true, true)
        case "MUTATE": mutateNow(track: track); return (true, true)
        case "KEEP": keepTrack(); return (true, true)
        case "RETURN": returnHome(); return (true, true)
        case "ROTATE ▸": transformTrack(.rotate(1)); return (true, true)
        case "ROTATE ◂": transformTrack(.rotate(-1)); return (true, true)
        case "SEMITONE ▲": transformTrack(.transpose(1)); return (true, true)
        case "SEMITONE ▼": transformTrack(.transpose(-1)); return (true, true)
        case "OCTAVE ▲": transformTrack(.transpose(12)); return (true, true)
        case "OCTAVE ▼": transformTrack(.transpose(-12)); return (true, true)
        case "REVERSE": transformTrack(.reverse); return (true, true)
        case "INVERT": transformTrack(.invert); return (true, true)
        case "THIN": transformTrack(.thin); return (true, true)
        case "FILL": transformTrack(.fill); return (true, true)
        case "DERIVE VOICE": deriveVoice(); return (true, true)
        case "DERIVE OCTAVE": cycleDeriveOctave(); return (true, false)
        case "LOCK PITCH": toggleLock(1); return (true, false)
        case "LOCK RHYTHM": toggleLock(2); return (true, false)
        case "LOCK VELOCITY": toggleLock(4); return (true, false)
        case "PITCH LOOP": cyclePitchLoop(); return (true, false)
        case "ACCENT LOOP": cycleAccentLoop(); return (true, false)
        case "GENERATE ROLE": genRoleSel[track] = (genRoleSel[track] + 1) % 3; return (true, false)
        case "DRIFT ERA":
            driftEra = driftEra == 0 ? 1 : 0; resetGenerativeRun(keepLoops: true); legacyHome = [:]
            showOverlay("DRIFT", driftEra == 0 ? "LEGACY MUTATION" : "TETHERED DRIFT"); return (true, false)
        case "BASS FROM KICK": bassFromKick(); return (true, true)
        case "LEAVE ROOM": leaveRoom(); return (true, true)
        case "ANSWER RESTS": answerRests(); return (true, true)
        default: return (false, false)
        }
    }

    /// The menu entries relevant to the selected track, in the order the panel lists them.
    var generativeMenuItems: [String] {
        switch trackTypes[track] {
        case "drum": return ["GENERATE", "MUTATE", "KEEP", "RETURN", "ROTATE ▸", "ROTATE ◂", "REVERSE", "THIN", "FILL", "ANSWER RESTS",
                             "LOCK RHYTHM", "LOCK VELOCITY", "CHAOS TRACK", "DRIFT ERA"]
        case "melodic": return ["GENERATE", "GENERATE ROLE", "MUTATE", "KEEP", "RETURN", "ROTATE ▸", "ROTATE ◂", "REVERSE", "INVERT", "THIN", "FILL",
                                "SEMITONE ▲", "SEMITONE ▼", "OCTAVE ▲", "OCTAVE ▼", "DERIVE VOICE", "DERIVE OCTAVE", "PITCH LOOP", "ACCENT LOOP", "BASS FROM KICK", "LEAVE ROOM", "LOCK PITCH", "LOCK RHYTHM", "LOCK VELOCITY",
                                "CHAOS TRACK", "DRIFT ERA"]
        case "chord": return ["ROTATE ▸", "ROTATE ◂", "REVERSE", "DERIVE VOICE"]
        default: return []
        }
    }
}
