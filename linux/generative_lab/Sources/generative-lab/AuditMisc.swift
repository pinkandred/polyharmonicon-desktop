import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

func expPlayDir() {
    header("PLAY DIRECTION: positions visited in 40 ticks of a 16-step track, coverage of one 16-tick window, and the loop-counter side effect")
    let fx = Fixtures.arpeggio; let t = 1
    let names = AppState.seqDirNames
    for d in 0...4 {
        let r = setup(fx) { $0.seqPlayDir[t] = d }
        var pos: [Int] = [r.app.playCol[t]]
        for _ in 0..<39 { r.run(1); pos.append(r.app.playCol[t]) }
        let cov = Set(pos[8..<24]).count
        // loop counter: MUT 100 toggles at most one step per "loop"; count how many ticks of 3200 change the grid
        let m = setup(fx) { $0.seqPlayDir[t] = d; $0.seqMutation[t] = 100 }
        var changes = 0; var prev = hashPhrase(m.grid(t))
        for _ in 0..<3200 { m.run(1); let h = hashPhrase(m.grid(t)); if h != prev { changes += 1; prev = h } }
        print("\(pad(names[d], 9)) \(pos.prefix(24).map(String.init).joined(separator: " "))  | distinct steps in a 16-tick window \(cov)/16 · mutation events in 3200 ticks (200 'loops' at 16 steps): \(changes)")
    }
}

func bjorklund(_ k: Int, _ n: Int) -> [Bool] {
    if k <= 0 { return [Bool](repeating: false, count: n) }
    if k >= n { return [Bool](repeating: true, count: n) }
    var a: [[Int]] = Array(repeating: [1], count: k), b: [[Int]] = Array(repeating: [0], count: n - k)
    while b.count > 1 {
        let m = min(a.count, b.count)
        var na: [[Int]] = (0..<m).map { a[$0] + b[$0] }
        let rem = a.count > b.count ? Array(a[m...]) : Array(b[m...])
        a = na; b = rem; na = []
    }
    return (a + b).flatMap { $0 }.map { $0 == 1 }
}
func rotations(_ x: [Bool]) -> [[Bool]] { (0..<max(1, x.count)).map { r in (0..<x.count).map { x[($0 + r) % x.count] } } }

func expEuclid() {
    header("EUCLID: the instrument's generator against Bjorklund, every length 1…32, every pulse count (equal up to rotation?)")
    var mismatches = 0, total = 0, offsets: [Int: Int] = [:]
    let r = sharedRig; r.reset(); r.ensureDrums(4); r.app.track = 4; r.app.armedDrumLane = 0
    for n in 1...32 {
        for k in 0...n {
            r.app.seqLength[4] = n; r.app.euclidHits[4][0] = -1; r.app.euclidRot[4][0] = 0
            r.app.applyEuclidFromEncoder(hits: k, rot: 0)
            let ph = (0..<n).map { r.app.seqs[4][0][$0] }
            let b = bjorklund(k, n)
            total += 1
            if let rot = rotations(b).firstIndex(of: ph) { offsets[rot == 0 ? 0 : 1, default: 0] += 1 } else { mismatches += 1 }
        }
    }
    print("cases \(total): same pattern as Bjorklund up to rotation: \(total - mismatches), different: \(mismatches)  (identical without rotation: \(offsets[0] ?? 0))")
    print("PH E(5,8) = \(euclidString(r, 5, 8))   Bjorklund E(5,8) = \(String(bjorklund(5, 8).map { $0 ? "x" : "." }))")
    print("PH E(3,8) = \(euclidString(r, 3, 8))   Bjorklund E(3,8) = \(String(bjorklund(3, 8).map { $0 ? "x" : "." }))")
    print("PH E(7,12)= \(euclidString(r, 7, 12))   Bjorklund E(7,12)= \(String(bjorklund(7, 12).map { $0 ? "x" : "." }))")

    header("EUCLID on a MELODIC track wipes every other row: the melody becomes one repeated pitch (lastPlayed row)")
    do {
        let fx = Fixtures.simpleMelody; let (t, orig) = fixtureTrack(fx)
        let r = setup(fx) { $0.track = t; $0.lastPlayed[t] = 7 }
        r.app.applyEuclidFromEncoder(hits: 5, rot: nil)
        let g = r.grid(t)
        print("before: \(orig.notes.count) notes, \(Set(orig.notes.map { $0.p }).count) distinct pitches; after E(5,16) on row 7: \(g.notes.count) notes, \(Set(g.notes.map { $0.p }).count) distinct pitches · \(diffRow(compare(orig, g)))")
    }
    header("EUCLID is a one-shot WRITE, not a live rule: shortening the track afterwards truncates, it does not redistribute (T-1 redistributes)")
    do {
        let r = sharedRig; r.reset(); r.ensureDrums(4); r.app.track = 4; r.app.armedDrumLane = 0
        r.app.seqLength[4] = 16; r.app.applyEuclidFromEncoder(hits: 5, rot: 0)
        let before = (0..<16).filter { r.app.seqs[4][0][$0] }
        r.app.seqLength[4] = 12
        let playing = before.filter { $0 < 12 }
        print("E(5,16) steps \(before) → length 12 plays steps \(playing): \(playing.count) pulses (E(5,12) would keep 5)")
    }
}
func euclidString(_ r: Rig, _ k: Int, _ n: Int) -> String {
    r.app.seqLength[4] = n; r.app.euclidHits[4][0] = -1; r.app.euclidRot[4][0] = 0
    r.app.applyEuclidFromEncoder(hits: k, rot: 0)
    return String((0..<n).map { r.app.seqs[4][0][$0] ? "x" : "." })
}

func expArp() {
    header("ARP and AUTO gate: does a note with gate 0 (AUTO, the default for pad/drawn notes) sound under ARP?")
    do {
        let chord = [Note(step: 0, p: 0, len: 0), Note(step: 0, p: 2, len: 0), Note(step: 0, p: 4, len: 0)]
        for gate in [0, 1, 2, 4] {
            let ph = Phrase(name: "c", role: .melody, length: 16, notes: chord.map { var n = $0; n.len = gate; return n })
            let r = setup(Fixture(name: "c", tracks: [(1, ph)])) { $0.arpMode[1] = 1 }
            r.run(16)
            let n = r.fires.filter { $0.track == 1 && $0.pos < 16 }.count
            print("triad on step 0, ARP UP, gate \(gate == 0 ? "AUTO(0)" : String(gate)): \(n) arp hits in the bar")
        }
    }
    header("ARP on a CHORD track: arp hits per chord by the chord's hold length (STAB = hold 0 with GATE off, then hold 1, 2, 4, 8)")
    for hold in [0, 1, 2, 4, 8] {
        let fx = Fixture(name: "c", tracks: [(3, Phrase(name: "c", role: .chord, length: 16, notes: []))], chordRefs: [3: [(step: 0, degree: 0, hold: hold)]])
        let r = setup(fx) { $0.arpMode[3] = 1; $0.chordSustain[3] = false }
        r.run(16)
        print("chord on step 0, hold \(hold): \(r.fires.filter { $0.track == 3 && $0.pos < 16 }.count) arp hits in the bar")
    }
    header("ARP: pitch order per mode over 24 hits (held triad C E G, 2 octaves, gate 16)")
    let modeNames = ["OFF", "UP", "DOWN", "UP-DN", "PLAYED", "PEDAL", "WALK", "CONV", "RND"]
    let ph = Phrase(name: "held", role: .melody, length: 16, notes: [Note(step: 0, p: 0, len: 16), Note(step: 0, p: 2, len: 16), Note(step: 0, p: 4, len: 16)])
    let held = Fixture(name: "held", tracks: [(1, ph)])
    for m in 1...8 {
        let r = setup(held) { $0.arpMode[1] = m; $0.arpRange[1] = 2 }
        r.run(24)
        let seq = r.fires.filter { $0.track == 1 }.sorted { $0.pos < $1.pos }.prefix(24).map { noteName($0.pitch ?? 0) }
        print("\(pad(modeNames[m], 7)) \(seq.joined(separator: " "))")
    }
    header("ARP repeatability: per-bar pitch sequences over 16 bars, DICE FREE vs 2 vs 1, same seed (distinct bars / first repeat)")
    for m in [8, 6] {
        for dice in [0, 1, 2] {
            let r = setup(held) { $0.arpMode[1] = m; $0.arpRange[1] = 2; $0.arpSpice[1] = 0; $0.dicePeriod = dice; $0.projectSeed = 31 }
            r.run(16 * 16)
            let bars = (0..<16).map { b -> Int in
                var h = Hasher(); for f in r.fires.filter({ $0.track == 1 && $0.pos >= Double(b * 16) && $0.pos < Double(b * 16 + 16) }).sorted(by: { $0.pos < $1.pos }) { h.combine(f.pitch) }; return h.finalize() }
            print("\(pad(modeNames[m], 5)) DICE \(pad(dice == 0 ? "FREE" : String(dice), 4)) distinct bars \(Set(bars).count)/16  first repeat \(firstRepeat(bars).map { "bar \($0.first) period \($0.period)" } ?? "none")")
        }
    }
    header("ARP CHANCE / PULSE / SPICE: hit counts per bar (held triad, UP, 1/16)")
    for (label, cfg) in [("base", { (a: AppState) in }),
                         ("CHANCE 50", { (a: AppState) in a.arpChance[1] = 50 }),
                         ("PULSE 50 (euclid 8/16)", { (a: AppState) in a.arpPulse[1] = 50 }),
                         ("SPICE 100", { (a: AppState) in a.arpSpice[1] = 100 })] as [(String, (AppState) -> Void)] {
        let r = setup(held) { $0.arpMode[1] = 1; cfg($0) }
        r.run(16 * 8)
        var perBar: [Int] = []
        for b in 0..<8 {
            let lo = Double(b * 16), hi = Double(b * 16 + 16)
            perBar.append(r.fires.filter { $0.track == 1 && $0.pos >= lo && $0.pos < hi }.count)
        }
        let triadSteps: Set<Int> = [0, 2, 4, 7, 9, 11, 14]
        var spiced = 0
        for f in r.fires where f.track == 1 {
            let sp = Theory.scaleStep(midi: f.pitch ?? 0, root: 0, scale: "Major")
            if !triadSteps.contains(sp) { spiced += 1 }
        }
        print("\(pad(label, 24)) hits/bar \(perBar)  off-triad pitches \(spiced)")
    }
}

func expPatterns() {
    header("PATTERN CHANGES and MUTATION: drift is written into the stored pattern; leaving and returning keeps it, and forgets the home")
    let fx = Fixtures.simpleMelody; let (t, orig) = fixtureTrack(fx)
    do {
        func cells(_ g: [[Bool]]) -> Set<[Int]> { var c = Set<[Int]>(); for r in 0..<8 { for st in 0..<16 where g[r][st] { c.insert([r, st]) } }; return c }
        // find a seed-less run whose drift at loop 5 is visibly different from the authored grid (MUT HOME every 8 loops)
        func drifted(switching: Bool) -> (Rig, Phrase, Phrase) {
            while true {
                let r = setup(fx) { $0.seqMutation[t] = 100; $0.seqMutReset[t] = 8 }
                r.run(16 * 5)
                let d = r.grid(t)
                if compare(orig, d).noteKept >= 1 { continue }
                r.app.seqMutation[t] = 0
                if switching { r.app.selectPattern(1); r.app.selectPattern(0) }
                r.run(16 * 4)                                    // crosses the loop-8 MUT HOME boundary
                return (r, d, r.grid(t))
            }
        }
        let (rc, _, afterControl) = drifted(switching: false)
        let (rs, before, afterSwitch) = drifted(switching: true)
        print("control (no pattern change): at the MUT HOME boundary the grid returns to the authored one: noteKept \(f2(compare(orig, afterControl).noteKept))")
        print("after leaving the pattern and coming back before the boundary: drifted grid unchanged = \(hashPhrase(before) == hashPhrase(afterSwitch)), noteKept vs authored \(f2(compare(orig, afterSwitch).noteKept)) — the home was forgotten, so MUT HOME no longer restores")
        _ = rc
    }
    header("UNDO: per-loop drift never takes an undo snapshot; MUTATE does (one level only)")
    do {
        let r = setup(fx) { $0.seqMutation[t] = 100 }
        r.run(16 * 10)
        print("after 10 loops of MUT 100: hasUndo = \(r.app.hasUndo)  → the drift cannot be undone; only MUT HOME (if set) returns toward the authored grid")
        let r2 = sharedRig; r2.reset(); r2.load(fx)
        let before = hashPhrase(r2.grid(t))
        r2.app.mutateNow(track: t); let mutated = hashPhrase(r2.grid(t))
        r2.app.mutateNow(track: t)
        r2.app.undo()
        print("MUTATE ×2 then UNDO: back to authored = \(hashPhrase(r2.grid(t)) == before), back to after-first-MUTATE = \(hashPhrase(r2.grid(t)) == mutated)  (single level: the first MUTATE's undo point was replaced)")
    }
    header("MUTATION on a CHORD track writes to a hidden step grid; the progression is untouched")
    do {
        let fx = Fixtures.chordRhythm
        let r = setup(fx) { $0.seqMutation[3] = 100 }
        let progBefore = r.app.chordTrackProgression[3]?.compactMap { $0?.degree }
        r.run(16 * 40)
        let lit = (0..<16).reduce(0) { acc, s in acc + (0..<8).filter { r.app.seqs[3][$0][s] }.count }
        print("chord track, MUT 100, 40 loops: hidden lit cells \(lit), progression changed = \(progBefore != r.app.chordTrackProgression[3]?.compactMap { $0?.degree }), patternHasData(active) = \(r.app.patternHasData(0)) (true only because of the hidden cells)")
    }
}
func storedNotes(_ a: AppState, _ p: Int, _ t: Int) -> [Note] {
    guard let pat = a.patterns[p] else { return [] }
    var out: [Note] = []
    for s in 0..<a.seqLength[t] { for r in 0..<8 where pat[t][r][s] { out.append(Note(step: s, p: (7 - r) + 7 * a.seqOct[t][r][s], vel: a.seqVel[t][r][s], len: a.seqGate[t][r][s])) } }
    return out
}

func expInterplay() {
    header("EXACT PITCHES (accidental) × NOTE ZONE: a re-rolled note loses its accidental")
    do {
        var notes = mk([0, 2, 4, 6, 8, 10, 12, 14], [0, 1, 2, 3, 4, 5, 6, 0])
        notes = notes.map { $0 }
        let ph = Phrase(name: "acc", role: .melody, length: 16, notes: notes)
        let r = setup(Fixture(name: "acc", tracks: [(1, ph)])) { a in
            for n in notes { let d = ((n.p % 7) + 7) % 7; a.seqSemi[1][7 - d][n.step] = 1 }
            a.probNote[1] = 3
        }
        r.run(16 * 100)
        let major: Set<Int> = [0, 2, 4, 5, 7, 9, 11]
        let off = r.fires.filter { $0.track == 1 }.filter { !major.contains((($0.pitch ?? 0) - 48) % 12) }.count
        print("8 notes each authored +1 semitone (out of key), IN-SCALE zone: \(off) of \(r.fires.filter { $0.track == 1 }.count) fires keep the out-of-key pitch (authored: 100%)")
    }
    header("FOLLOW SNAP overrides the note zone: zones IN-SCALE / WILD under FOLLOW (C major chord) land on chord tones only")
    for z in [0, 3, 4] {
        let fx = Fixtures.simpleMelody; let (t, orig) = fixtureTrack(fx)
        let r = setup(fx) { a in a.probNote[t] = z; a.follow[t] = true; a.followMode[t] = 0
            a.registerChord(source: 8, ref: ChordRef(root: 0, scale: "Major", degree: 0), freqs: [261.63, 329.63, 392.0]) }
        r.run(16 * 100)
        let pcs = Set(r.fires.filter { $0.track == t }.map { (($0.pitch ?? 0) % 12) })
        print("zone \(z) with FOLLOW SNAP: pitch classes heard \(pcs.sorted().map { pcNames[$0] }) — \(orig.notes.count) authored notes")
    }
    header("TIMING STACK: swing 50 · nudge 30% · HUMAN 50 · RATCHET 100 on one note — where do the sub-hits land (in steps)?")
    do {
        let ph = Phrase(name: "one", role: .melody, length: 16, notes: [Note(step: 1, p: 0)])
        let r = setup(Fixture(name: "one", tracks: [(1, ph)])) { a in
            a.seqSwing[1] = 50; a.seqNudge[1][7][1] = 30 * AppState.nudgeUnit; a.probTime[1] = 50; a.probRatchet[1] = 100 }
        r.run(16 * 3)
        for l in 0..<2 { print("loop \(l): " + r.fires.filter { $0.track == 1 && $0.pos >= Double(l * 16) && $0.pos < Double(l * 16 + 16) }.map { f2($0.pos - Double(l * 16)) }.joined(separator: " ")) }
    }
    header("DRUM NOTE / OCTAVE dice are inert (no lanes to re-pitch) — the lane still spends the roll")
    do {
        let fx = Fixtures.fourOnFloor
        let base = setup(fx); base.run(16 * 4)
        let b = hashPhrase(base.played(4, loop: 2, length: 16, role: .drums))
        let r = setup(fx) { $0.drumProb[4][2].note = 5; $0.drumProb[4][2].octave = 100 }
        r.run(16 * 4)
        print("hat lane NOTE=CHORD, OCT=100: identical to baseline = \(hashPhrase(r.played(4, loop: 2, length: 16, role: .drums)) == b)")
    }
    header("DRUM MUTATION reaches lanes the pattern never used (track-level MUT 20, 64 loops, 8 trials)")
    do {
        var used = [Double]()
        for _ in 0..<8 { let r = setup(Fixtures.fourOnFloor) { $0.seqMutation[4] = 20 }; r.run(16 * 64); used.append(Double(r.grid(4).notes.map { $0.p }.reduce(into: Set<Int>()) { $0.insert($1) }.count)) }
        print("distinct lanes with a hit: authored 4 (kick snare hat open-hat; fixture uses 4 of 16)  after 64 loops mean \(f2(mean(used))) of 16")
    }
}

func expBench() {
    header("COST of the generative path in the real step() (µs per tick incl. the rig's own tick() overhead, 8 tracks loaded; run the release build for real numbers)")
    func scene(_ cfg: (AppState) -> Void) -> Double {
        let r = sharedRig; r.reset(); 
        r.load(Fixtures.fourOnFloor); r.load(Fixtures.syncDrums.tracks.map { ($0.track, $0.phrase) }.isEmpty ? Fixtures.sparsePerc : Fixtures.sparsePerc)
        r.install(Fixtures.syncDrums.tracks[0].phrase, track: 5); r.app.setTrackType(5, "drum")
        r.install(Fixtures.bassOstinato.tracks[0].phrase, track: 0)
        r.install(Fixtures.simpleMelody.tracks[0].phrase, track: 1)
        r.install(Fixtures.arpeggio.tracks[0].phrase, track: 2)
        r.install(Fixtures.syncMelody.tracks[0].phrase, track: 6)
        cfg(r.app); r.start()
        let t0 = Date(); r.run(3200); r.fires.removeAll(keepingCapacity: true)
        return Date().timeIntervalSince(t0) / 3200 * 1e6
    }
    let configs: [(String, (AppState) -> Void)] = [
        ("baseline (nothing generative)", { _ in }),
        ("trig+vel+oct+zone+ratchet 50 all tracks", { a in for t in 0..<8 { a.probTrig[t] = 50; a.probVelocity[t] = 50; a.probOctave[t] = 50; a.probNote[t] = 3; a.probRatchet[t] = 50 } }),
        ("MUT 100 all tracks", { a in for t in 0..<8 { a.seqMutation[t] = 100 } }),
        ("HUMAN 100 all tracks", { a in for t in 0..<8 { a.probTime[t] = 100 } }),
        ("DICE 2 + trig/vel/oct/zone/ratchet", { a in a.dicePeriod = 2; for t in 0..<8 { a.probTrig[t] = 50; a.probVelocity[t] = 50; a.probOctave[t] = 50; a.probNote[t] = 3; a.probRatchet[t] = 50 } }),
        ("ARP RND on 3 tracks", { a in for t in [0, 1, 2] { a.arpMode[t] = 8; a.arpRange[t] = 2 } }),
    ]
    for (n, c) in configs { print("\(pad(n, 44)) \(f2(scene(c))) µs/tick") }
}

func expRandomizeCapture() {
    header("RANDOMIZE TRACK (menu): what survives of the authored track? (200 runs per fixture)")
    for fx in [Fixtures.bassOstinato, Fixtures.simpleMelody, Fixtures.fourOnFloor, Fixtures.motif] {
        let (t, orig) = fixtureTrack(fx)
        var acc = DiffAcc(); var dens = [Double](); var gates = [Double]()
        for _ in 0..<200 {
            let r = sharedRig; r.reset(root: fx.root, scale: fx.scale); r.load(fx)
            for s in 0..<16 { for row in 0..<AppState.laneRows { r.app.seqGate[t][row][s] = 3 } }
            r.app.track = t
            r.app.menuOpen = true; r.app.menuCursor = r.app.menuItems.firstIndex(of: "RANDOMIZE TRACK")!
            r.app.menuEnter()
            let g = r.grid(t, role: orig.role); acc.add(compare(orig, g)); dens.append(fingerprint(g).density)
            gates.append(Double(g.notes.filter { $0.len > 0 }.count) / Double(max(1, g.notes.count)))
        }
        print("\(pad(fx.name, 18)) authored density \(f2(fingerprint(orig).density)) → \(f2(mean(dens)))  gate lengths kept on new notes \(f2(mean(gates))) (authored all 3) | \(acc.line())")
    }
    header("CAPTURE TRACK LOOP: commits the last played loop; what it does NOT commit (gate, accidental, nudge stay on the old cells)")
    do {
        let ph = Phrase(name: "gated", role: .bass, length: 16, notes: [Note(step: 0, p: 0, vel: 0.8, len: 6), Note(step: 4, p: 2, vel: 0.8, len: 6), Note(step: 8, p: 4, vel: 0.8, len: 6), Note(step: 12, p: 2, vel: 0.8, len: 6)])
        let fx = Fixture(name: "gated", tracks: [(1, ph)])
        let r = setup(fx) { a in a.probNote[1] = 3; a.probVelocity[1] = 50 }
        r.run(16 * 3 + 2)                       // three loops of dice, then CAPTURE the last completed one
        r.app.track = 1
        r.app.captureTrackLoop()
        var litNoGate = 0, offWithGate = 0
        for s in 0..<16 { for row in 0..<8 {
            if r.app.seqs[1][row][s] && r.app.seqGate[1][row][s] == 0 { litNoGate += 1 }
            if !r.app.seqs[1][row][s] && r.app.seqGate[1][row][s] > 0 { offWithGate += 1 } } }
        print("after CAPTURE with IN-SCALE zone: lit cells with no gate length \(litNoGate) of 4; OFF cells still carrying a gate length (stale, will re-apply if the cell is lit later) \(offWithGate)")
    }
}

func expBenchMutation() {
    header("COST of ONE mutation event (the per-loop toggle on a single melodic track): write path through @Published nested arrays")
    func perTick(_ m: Int) -> Double {
        let r = sharedRig; r.reset(); r.install(Fixtures.simpleMelody.tracks[0].phrase, track: 1); r.app.seqMutation[1] = m; r.start()
        let t0 = Date(); r.run(16 * 400); r.fires.removeAll(keepingCapacity: true)
        return Date().timeIntervalSince(t0) / Double(16 * 400) * 1e6
    }
    let a = perTick(0), b = perTick(100)
    print("one track, 6400 ticks: baseline \(f2(a)) µs/tick · MUT 100 \(f2(b)) µs/tick · extra per mutation event (one per 16 ticks) ≈ \(f2((b - a) * 16 / 1000)) ms on the main thread")
}

func expBenchDrumMutation() {
    func perTick(_ m: Int, drum: Bool) -> Double {
        let r = sharedRig; r.reset()
        if drum { r.ensureDrums(4); r.install(Fixtures.fourOnFloor.tracks[0].phrase, track: 4); r.app.seqMutation[4] = m }
        else { r.install(Fixtures.simpleMelody.tracks[0].phrase, track: 1); r.app.seqMutation[1] = m }
        r.start()
        let t0 = Date(); r.run(16 * 400); r.fires.removeAll(keepingCapacity: true)
        return Date().timeIntervalSince(t0) / Double(16 * 400) * 1e6
    }
    let a = perTick(0, drum: true), b = perTick(100, drum: true)
    print("DRUM track: baseline \(f2(a)) µs/tick · MUT 100 \(f2(b)) µs/tick · extra per mutation event ≈ \(f2((b - a) * 16 / 1000)) ms (16 lane rolls + anchor copy)")
}

/// COST of the overhaul on the main thread (run the RELEASE build): DRIFT per tick, and each gesture per call.
func expBenchGenerative() {
    header("COST of the generative system on the main thread (µs). DRIFT = per tick of an 8-track song; gestures = per call")
    func perTick(_ cfg: (AppState) -> Void) -> Double {
        let r = sharedRig; r.reset(); r.ensureDrums(4); r.ensureDrums(5)
        r.install(Fixtures.fourOnFloor.tracks[0].phrase, track: 4); r.install(Fixtures.syncDrums.tracks[0].phrase, track: 5)
        r.install(Fixtures.bassOstinato.tracks[0].phrase, track: 0); r.install(Fixtures.simpleMelody.tracks[0].phrase, track: 1)
        r.install(Fixtures.arpeggio.tracks[0].phrase, track: 2); r.install(Fixtures.syncMelody.tracks[0].phrase, track: 6)
        cfg(r.app); r.start()
        let t0 = Date(); r.run(16 * 400); r.fires.removeAll(keepingCapacity: true)
        return Date().timeIntervalSince(t0) / Double(16 * 400) * 1e6
    }
    let base = perTick { _ in }
    let drift = perTick { a in for t in [0, 1, 2, 4, 5, 6] { a.seqMutation[t] = 100 } }
    let drift16 = perTick { a in for t in [0, 1, 2, 4, 5, 6] { a.seqMutation[t] = 100 }; a.dicePeriod = 1 }
    print("8-track song, 6 tracks at DRIFT 100: baseline \(f2(base)) µs/tick · drifting \(f2(drift)) µs/tick (Δ \(f2(drift - base))) · seeded (DICE 1) \(f2(drift16)) µs/tick")
    func time(_ label: String, _ n: Int, _ body: () -> Void) {
        let t0 = Date(); for _ in 0..<n { body() }
        print("\(pad(label, 44)) \(f2(Date().timeIntervalSince(t0) / Double(n) * 1e6)) µs")
    }
    let r = sharedRig; r.reset(); r.install(Fixtures.simpleMelody.tracks[0].phrase, track: 1); r.app.track = 1
    time("generate (melody)", 2000) { r.app.generateTrack() }
    time("mutate", 2000) { r.app.mutateNow(track: 1) }
    time("transform: rotate", 2000) { r.app.transformTrack(.rotate(1)) }
    time("keep-less: trackPhrase + writePhrase", 5000) { r.app.writePhrase(1, r.app.trackPhrase(1)) }
    r.reset(); r.install(Fixtures.simpleMelody.tracks[0].phrase, track: 1); r.app.track = 1
    time("derive (cycles relationships)", 2000) { r.app.deriveVoice() }
    r.reset(); r.install(Fixtures.simpleMelody.tracks[0].phrase, track: 1); r.app.track = 1
    time("source edit with a derived voice following", 2000) { r.app.touchAuthored(1) }
}
