import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

// PER-STEP DICE: trig / velocity / octave / note zone / ratchet / human timing / DICE / conditions — measured on the real fireGenerativeNow.

func playedLoops(_ r: Rig, _ t: Int, loops: Int, length: Int, role: Role = .melody) -> [Phrase] {
    (0..<loops).map { r.played(t, loop: $0, length: length, role: role) }
}

func expProb() {
    let loops = 200
    header("TRIG (drop chance): fraction of authored hits that play, bass-ostinato, \(loops) loops")
    do {
        let fx = Fixtures.bassOstinato; let (t, orig) = fixtureTrack(fx)
        for p in [10, 30, 50, 100] {
            let r = setup(fx) { $0.probTrig[t] = p }
            r.run(orig.length * loops)
            let kept = Double(r.fires.filter { $0.track == t }.count) / Double(orig.notes.count * (loops + 1))
            print("TRIG \(pad(String(p), 3))  kept \(f2(kept))  (expected \(f2(1 - Double(p) / 100)))")
        }
    }

    header("VELOCITY jitter: deviation from the authored velocity (bass-ostinato, authored 0.5…0.9)")
    do {
        let fx = Fixtures.bassOstinato; let (t, orig) = fixtureTrack(fx)
        let vel = Dictionary(uniqueKeysWithValues: orig.notes.map { ($0.step, $0.vel) })
        for p in [25, 50, 100] {
            let r = setup(fx) { $0.probVelocity[t] = p }
            r.run(orig.length * loops)
            let dev = r.fires.filter { $0.track == t }.compactMap { f -> Double? in vel[f.step % 16].map { f.vel - $0 } }
            print("VEL \(pad(String(p), 3))  mean dev \(f2(mean(dev)))  sd \(f2(sd(dev)))  min \(f2(dev.min() ?? 0))  max \(f2(dev.max() ?? 0))  (cap = ±\(f2(Double(p) / 100 * 0.45)) before clamp to 0.05…1)")
        }
    }

    header("OCTAVE dice: share of hits moved ±1 octave, and whether it is symmetric (bass-ostinato authored at octave −1)")
    do {
        let fx = Fixtures.bassOstinato; let (t, orig) = fixtureTrack(fx)
        for p in [10, 30, 100] {
            let r = setup(fx) { $0.probOctave[t] = p }
            r.run(orig.length * loops)
            let mids = zip(orig.notes.sorted { $0.step < $1.step }, orig.notes.sorted { $0.step < $1.step }).map { $0.0 }
            let base = Dictionary(uniqueKeysWithValues: mids.map { ($0.step, $0.p) })
            var up = 0, down = 0, same = 0
            for f in r.fires where f.track == t {
                let sp = Theory.scaleStep(midi: f.pitch!, root: 0, scale: "Major")
                let d = sp - base[f.step % 16]!
                if d == 7 { up += 1 } else if d == -7 { down += 1 } else if d == 0 { same += 1 }
            }
            let n = Double(up + down + same)
            print("OCT \(pad(String(p), 3))  moved \(f2(Double(up + down) / n))  up \(f2(Double(up) / n)) down \(f2(Double(down) / n))")
        }
    }

    header("NOTE zones (encoder 5): contour and shape against the authored melody, \(loops) loops")
    let zoneNames = ["OFF", "OCTAVE", "ADJACENT", "IN-SCALE", "WILD", "CHORD"]
    for fx in [Fixtures.simpleMelody, Fixtures.motif, Fixtures.syncMelody] {
        let (t, orig) = fixtureTrack(fx)
        for z in 1...5 {
            let r = setup(fx) { $0.probNote[t] = z; if z == 5 { $0.currentChordPCs = [0, 4, 7] } }
            r.run(orig.length * loops)
            var acc = DiffAcc(); var ctr = [Double]()
            for l in 1..<loops { let ph = r.played(t, loop: l, length: orig.length); acc.add(compare(orig, ph)); ctr.append(chordToneRatio(ph, frame: [0, 2, 4])) }
            print("\(pad(fx.name, 18)) \(pad(zoneNames[z], 8)) \(acc.line())  triad-degree share \(f2(mean(ctr))) (authored \(f2(chordToneRatio(orig, frame: [0, 2, 4]))))")
        }
    }

    header("NOTE zone ADJACENT: end-of-range bias. P(note stays put) by authored degree (zone clamps instead of reflecting)")
    do {
        let ph = Phrase(name: "ladder", role: .melody, length: 16, notes: mk(Array(0..<8), [0, 1, 2, 3, 4, 5, 6, 7]))
        let r = setup(Fixture(name: "ladder", tracks: [(1, ph)])) { $0.probNote[1] = 2 }
        r.run(16 * 400)
        var stay = [Int](repeating: 0, count: 8), tot = [Int](repeating: 0, count: 8)
        for f in r.fires where f.track == 1 {
            let d = f.step % 16; let sp = Theory.scaleStep(midi: f.pitch!, root: 0, scale: "Major")
            tot[d] += 1; if sp == d { stay[d] += 1 }
        }
        print("degree 0…7: " + (0..<8).map { f2(Double(stay[$0]) / Double(max(1, tot[$0]))) }.joined(separator: " "))
    }

    header("RATCHET: one knob sets BOTH the chance to ratchet and the burst size (hat lane, 16th hats, 100 loops)")
    do {
        let fx = Fixtures.syncDrums; let t = fx.tracks[0].track
        for p in [0, 10, 33, 34, 50, 67, 68, 100] {
            let r = setup(fx) { $0.drumProb[t][2].ratchet = p }
            r.run(16 * 100)
            var perStep: [Int: Int] = [:]
            for f in r.fires where f.track == t && f.lane == 2 { perStep[f.step, default: 0] += 1 }
            let counts = Array(perStep.values)
            var hist = [Int: Int](); for c in counts { hist[c, default: 0] += 1 }
            let n = Double(counts.count)
            print("RATCH \(pad(String(p), 3))  P(burst) \(f2(Double(counts.filter { $0 > 1 }.count) / n))  mean hits/step \(f2(mean(counts.map(Double.init))))  histogram \((1...4).map { "\($0)×:\(hist[$0] ?? 0)" }.joined(separator: " "))")
        }
        // shape of one burst
        let r = setup(fx) { $0.drumProb[t][2].ratchet = 100 }
        r.run(16)
        let b = r.fires.filter { $0.track == t && $0.lane == 2 && $0.step == 0 }.sorted { $0.pos < $1.pos }
        print("one burst at RATCH 100: positions \(b.map { f2($0.pos) }.joined(separator: " "))  velocities \(b.map { f2($0.vel) }.joined(separator: " "))  (authored 0.80; each sub-hit ×0.72)")
    }

    header("RATCHET × FOLLOW SNAP: a note exactly between two chord tones, ratcheted. Do the sub-hits repeat one pitch?")
    do {
        let ph = Phrase(name: "tie", role: .melody, length: 16, notes: [Note(step: 0, p: 1), Note(step: 4, p: 1), Note(step: 8, p: 1), Note(step: 12, p: 1)])  // D: between C and E
        for (label, follow) in [("FOLLOW off", false), ("FOLLOW SNAP", true)] {
            let r = setup(Fixture(name: "tie", tracks: [(1, ph)])) { a in
                a.probRatchet[1] = 100
                if follow { a.follow[1] = true; a.followMode[1] = 0
                    a.registerChord(source: 8, ref: ChordRef(root: 0, scale: "Major", degree: 0), freqs: [261.63, 329.63, 392.0]) }
            }
            r.run(16 * 3)
            var lines: [String] = []
            for s in [0, 4] {
                let pitches = r.fires.filter { $0.track == 1 && $0.step == s && $0.pos < 16 }.sorted { $0.pos < $1.pos }.map { noteName($0.pitch ?? 0) }
                lines.append("step \(s): \(pitches.joined(separator: " "))")
            }
            print("\(label): \(lines.joined(separator: "   |   "))")
        }
    }

    header("RATCHET × ARP: each ratchet sub-hit is pooled as its own note")
    do {
        let ph = Phrase(name: "heldchord", role: .melody, length: 16, notes: [Note(step: 0, p: 0, len: 16), Note(step: 0, p: 2, len: 16), Note(step: 0, p: 4, len: 16)])
        for rp in [0, 100] {
            let r = setup(Fixture(name: "heldchord", tracks: [(1, ph)])) { a in a.arpMode[1] = 1; a.probRatchet[1] = rp }
            r.run(16)
            let f = r.fires.filter { $0.track == 1 && $0.pos < 16 }
            print("ARP UP over a held triad, RATCHET \(rp): \(f.count) arp hits in one bar, distinct pitches \(Set(f.map { $0.pitch ?? 0 }).count)")
        }
    }
}

func expHuman() {
    header("HUMAN (timing push): spread between notes that share a step. Offsets in steps (0.25 = a 16th/4)")
    for (name, fx, t) in [("four-on-the-floor (kick+hat on 0/4/8)", Fixtures.fourOnFloor, 4)] {
        for p in [25, 50, 100] {
            let r = setup(fx) { $0.probTime[t] = p }
            r.run(16 * 50)
            var off: [Int: [Double]] = [:]
            for f in r.fires where f.track == t { off[Int(f.pos.rounded(.down)), default: []].append(f.pos - f.pos.rounded(.down)) }
            let all = off.values.flatMap { $0 }
            let spread = off.values.filter { $0.count > 1 }.map { ($0.max() ?? 0) - ($0.min() ?? 0) }
            print("\(name) HUMAN \(pad(String(p), 3)) mean push \(f2(mean(all))) max \(f2(all.max() ?? 0))  mean flam between simultaneous hits \(f2(mean(spread)))  max \(f2(spread.max() ?? 0))")
        }
    }
    do {
        let ph = Phrase(name: "chord stack", role: .melody, length: 16, notes: [Note(step: 0, p: 0), Note(step: 0, p: 2), Note(step: 0, p: 4)])
        let r = setup(Fixture(name: "stack", tracks: [(1, ph)])) { $0.probTime[1] = 100 }
        r.run(16 * 50)
        var firstNote = [Double]()
        var ordered = 0, total = 0
        for l in 0..<50 {
            let f = r.fires.filter { $0.track == 1 && $0.pos >= Double(l * 16) && $0.pos < Double(l * 16 + 1) }.sorted { $0.pos < $1.pos }
            guard f.count == 3 else { continue }
            total += 1; firstNote.append(f[0].pos - Double(l * 16)); if (f.map { $0.pitch! }) == f.map({ $0.pitch! }).sorted() { ordered += 1 }
        }
        print("triad on one melodic step, HUMAN 100: \(total) strikes, the three notes are strummed low→high in \(ordered) of them (random order otherwise)")
    }
    header("HUMAN is seeded only under DICE: two runs, same seed — are the pushes identical?")
    for dice in [0, 2] {
        var runs: [[Double]] = []
        for _ in 0..<2 {
            let fx = Fixtures.fourOnFloor
            let r = setup(fx) { $0.probTime[4] = 100; $0.dicePeriod = dice; $0.projectSeed = 777 }
            r.run(16 * 8)
            runs.append(r.fires.filter { $0.track == 4 }.map { $0.pos })
        }
        print("DICE \(dice == 0 ? "FREE" : String(dice)): identical between runs: \(runs[0] == runs[1])")
    }
}

func expDice() {
    header("DICE / determinism: the same project seed, two runs of 64 loops with trig 30 · vel 40 · oct 20 · zone ADJACENT · ratchet 30")
    let fx = Fixtures.bassOstinato; let (t, orig) = fixtureTrack(fx)
    for dice in [0, 1, 2, 4, 8] {
        var hashes: [[Int]] = []
        for _ in 0..<2 {
            let r = setup(fx) { a in
                a.probTrig[t] = 30; a.probVelocity[t] = 40; a.probOctave[t] = 20; a.probNote[t] = 2; a.probRatchet[t] = 30
                a.dicePeriod = dice; a.projectSeed = 4242
            }
            r.run(orig.length * 64)
            hashes.append((0..<64).map { hashPhrase(r.played(t, loop: $0, length: orig.length)) })
        }
        let rep = firstRepeat(hashes[0])
        let distinct = Set(hashes[0]).count
        let cyc = exactPeriod(hashes[0])
        print("DICE \(pad(dice == 0 ? "FREE" : String(dice), 5)) run A == run B: \(hashes[0] == hashes[1])   distinct loops in 64: \(distinct)   first loop equal to an earlier one: \(rep.map { "loop \($0.first)" } ?? "none")   exact cycle of the whole run: \(cyc.map { "period \($0)" } ?? "none")")
    }
    header("DICE does not govern: MUTATION · play direction RND/BROWN · RANDOMIZE · SCRAMBLE · chord STRUM roll · live notes (checked by running twice with the same seed)")
    do {
        var grids: [Phrase] = []
        for _ in 0..<2 {
            let r = setup(fx) { $0.seqMutation[t] = 50; $0.dicePeriod = 2; $0.projectSeed = 4242 }
            r.run(orig.length * 32); grids.append(r.grid(t))
        }
        print("MUT 50 under DICE 2, same seed: grids identical after 32 loops = \(hashPhrase(grids[0]) == hashPhrase(grids[1]))")
        var pos: [[Int]] = []
        for _ in 0..<2 {
            let r = setup(fx) { $0.seqPlayDir[t] = 3; $0.dicePeriod = 2; $0.projectSeed = 4242 }
            var seq: [Int] = []
            for _ in 0..<32 { r.run(1); seq.append(r.app.playCol[t]) }
            pos.append(seq)
        }
        print("play dir RND under DICE 2, same seed: step order identical = \(pos[0] == pos[1])")
    }
}

func expConditions() {
    header("CONDITIONS: which loops a step fires on (1 = fires), 32 loops, track-level condition on a one-note pattern")
    let ph = Phrase(name: "one", role: .melody, length: 16, notes: [Note(step: 0, p: 0)])
    let names = AppState.stepCondNames
    for c in 0...8 {
        let r = setup(Fixture(name: "one", tracks: [(1, ph)])) { $0.seqCondition[1] = c }
        r.run(16 * 32)
        let on = (0..<32).map { l in r.fires.contains { $0.track == 1 && $0.step == l * 16 } ? "1" : "." }.joined()
        print("\(pad(names[c], 5)) \(on)")
    }
    header("CONDITION '1ST': fires on the first loop of the TRANSPORT only. Switching patterns does not re-arm it")
    do {
        let fx = Fixture(name: "one", tracks: [(1, ph)])
        let r = setup(fx) { $0.seqCondition[1] = 7 }
        r.app.patterns[1] = r.app.seqs                      // pattern 2 = the same material
        r.run(16 * 3 - 1)                                   // 3 loops of pattern 1 …
        r.app.selectPattern(1)                              // … then a pattern change
        r.run(16 * 3 + 1)
        let on = (0..<7).map { l in r.fires.contains { $0.track == 1 && $0.step == l * 16 } ? "1" : "." }.joined()
        print("loops 0-2 pattern 1, loops 3-6 pattern 2:  \(on)   (a '1ST' step of the new pattern never plays)")
    }
    header("CONDITIONS and polymeter: loop counters are per track, so a 4TH condition lands on different absolute bars for different lengths")
    do {
        let a = Phrase(name: "a16", role: .melody, length: 16, notes: [Note(step: 0, p: 0)])
        let b = Phrase(name: "b12", role: .melody, length: 12, notes: [Note(step: 0, p: 2)])
        let r = setup(Fixture(name: "pm", tracks: [(1, a), (2, b)])) { $0.seqCondition[1] = 3; $0.seqCondition[2] = 3 }
        r.run(16 * 12)
        for t in [1, 2] { print("track \(t) (len \(t == 1 ? 16 : 12)) fires at absolute steps: \(r.fires.filter { $0.track == t }.map { Int($0.pos) })") }
    }
    header("Random conditions (1:2, 1:3, 1:4): rate, and repeatability between two runs with the same seed under DICE FREE / 2")
    for c in 4...6 {
        var rates: [Double] = []; var same: [Bool] = []
        for dice in [0, 2] {
            var runs: [[Int]] = []
            for _ in 0..<2 {
                let r = setup(Fixture(name: "one", tracks: [(1, ph)])) { $0.seqCondition[1] = c; $0.dicePeriod = dice; $0.projectSeed = 99 }
                r.run(16 * 300)
                runs.append(r.fires.filter { $0.track == 1 }.map { $0.step })
                if dice == 0 { rates.append(Double(runs.last!.count) / 301) }
            }
            same.append(runs[0] == runs[1])
        }
        print("\(names[c]): fires on \(f2(mean(rates))) of loops · identical runs FREE=\(same[0]) DICE2=\(same[1])")
    }
}
