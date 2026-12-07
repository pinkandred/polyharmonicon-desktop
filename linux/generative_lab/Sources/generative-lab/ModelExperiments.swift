import Foundation
@testable import PolyharmoniconInstrument

let allPhrases: [(String, Phrase)] = Fixtures.all.flatMap { f in f.tracks.map { (f.name + (f.tracks.count > 1 ? "/" + $0.phrase.name : ""), $0.phrase) } }
func phrase(_ name: String) -> Phrase { allPhrases.first { $0.0 == name }!.1 }
let triadFrame = Frame()

/// the instrument's MUTATE key re-implemented in phrase space for fast trials (validated against the real step()/mutateNow in `modelcheck`)
func phToggle(_ p: Phrase, edits: Int, rng: inout RNG) -> Phrase {
    var q = p
    for _ in 0..<edits {
        let s = rng.int(q.length)
        if q.isDrum { let lane = rng.int(16); if let i = q.notes.firstIndex(where: { $0.step == s && $0.p == lane }) { q.notes.remove(at: i) } else { q.notes.append(Note(step: s, p: lane, vel: 0.7)) } }
        else {
            let on = q.notes.indices.filter { q.notes[$0].step == s }
            if let i = rng.pick(on) { q.notes.remove(at: i) } else { q.notes.append(Note(step: s, p: rng.int(8), vel: 0.7)) }
        }
    }
    return q
}

func expModelCheck() {
    header("MODEL CHECK: the lab's phrase-space model of the production mutation against the measured production (simple-melody, MUT 100, mean of 200 runs)")
    let orig = phrase("simple-melody")
    var acc: [Int: [Double]] = [:]
    for seed in 0..<200 {
        let run = Evolve.productionMutation(orig, m: 1.0, loops: 64, seed: UInt64(seed))
        for cp in [1, 4, 16, 64] { acc[cp, default: []].append(compare(orig, run[cp - 1]).noteKept) }
    }
    print("noteKept at loop 1/4/16/64 — model: \([1, 4, 16, 64].map { f2(mean(acc[$0]!)) }.joined(separator: " / "))   production (real step(), see mutation.txt): 0.95 / 0.86 / 0.43 / 0.09")
}

func expIdentity() {
    header("IDENTITY CURVES: n edits to a phrase, three operators, 300 trials each. Same edit count; what is left of the phrase?")
    print("op: TOGGLE = today's MUTATE (random step on→off / off→random degree)   MUTATE-A = proposed role-aware (anchors protected)   MUTATE-P = as A with PITCH locked   MUTATE-R = as A with RHYTHM locked")
    let names = ["four-on-the-floor", "syncopated-drums", "bass-ostinato", "simple-melody", "syncopated-melody", "repeating-motif",
                 "sparse-ambient", "dense-electronic", "chord-rhythm", "arpeggio"]
    for name in names {
        let src = phrase(name)
        for n in [1, 2, 4, 8] {
            var rows: [(String, DiffAcc, [Double])] = []
            for (label, locks, kind) in [("TOGGLE", Set<Dim>(), 0), ("MUTATE-A", Set<Dim>(), 1), ("MUTATE-P", Set<Dim>([.pitch]), 1), ("MUTATE-R", Set<Dim>([.rhythm]), 1)] {
                var acc = DiffAcc(); var anchorKeep: [Double] = []
                let anch = Mutator.anchors(src)
                for t in 0..<300 {
                    var rng = seeded(UInt64(t), 99)
                    let out: Phrase
                    if kind == 0 { out = phToggle(src, edits: n, rng: &rng) }
                    else { out = Mutator.mutate(src, frame: triadFrame, distance: 0.3, locks: locks, seed: UInt64(t) &* 31 &+ 5, edits: n, protect: true) }
                    acc.add(compare(src, out))
                    if !anch.isEmpty { anchorKeep.append(Double(anch.filter { a in out.notes.contains { $0.step == a.step && $0.p == a.p } }.count) / Double(anch.count)) }
                }
                rows.append((label, acc, anchorKeep))
            }
            for (label, acc, ak) in rows {
                print("\(pad(name, 18)) n=\(n) \(pad(label, 9)) anchorsKept \(f2(mean(ak))) | \(acc.line())")
            }
        }
    }
}

func expEvolution() {
    header("EVOLUTION over 256 loops: today's drift vs a tethered drift (role-aware edits + a pull toward the authored phrase). simple-melody, rate 1 edit/loop, mean of 40 runs")
    let src = phrase("simple-melody")
    print("model                         | noteKept at loop 4 / 16 / 64 / 256 | contour at 64 / 256 | density× at 256 | loops 16…255 equal to the authored phrase (mean count of 240)")
    for (label, gravity, tether) in [("today (toggle, no pull)", 0.0, false), ("tethered gravity 0.00", 0.0, true), ("tethered gravity 0.05", 0.05, true),
                                     ("tethered gravity 0.15", 0.15, true), ("tethered gravity 0.40", 0.40, true), ("tethered gravity 1.00", 1.0, true)] {
        var kept: [Int: [Double]] = [:]; var contour: [Int: [Double]] = [:]; var dens: [Double] = []; var home: [Double] = []
        for seed in 0..<40 {
            let run = tether ? Evolve.tethered(src, rate: 1.0, gravity: gravity, loops: 256, seed: UInt64(seed))
                             : Evolve.productionMutation(src, m: 1.0, loops: 256, seed: UInt64(seed))
            for cp in [4, 16, 64, 256] { let d = compare(src, run[cp - 1]); kept[cp, default: []].append(d.noteKept); contour[cp, default: []].append(d.contour) }
            dens.append(compare(src, run[255]).densityRatio)
            home.append(Double(run[16...].filter { hashPhrase($0) == hashPhrase(src) }.count))
        }
        print("\(pad(label, 30))| \([4, 16, 64, 256].map { f2(mean(kept[$0]!)) }.joined(separator: " / ")) | \(f2(mean(contour[64]!))) / \(f2(mean(contour[256]!))) | \(f2(mean(dens))) | \(f2(mean(home)))")
    }

    header("EVOLUTION by determinism (no randomness at play time): accumulator · unmask · conditional ladder. 64 loops of the 4-note motif cell and the bass ostinato")
    for name in ["repeating-motif", "bass-ostinato", "simple-melody"] {
        let src = phrase(name)
        func report(_ label: String, _ seq: [Phrase]) {
            let hs = seq.map(hashPhrase)
            let rep = exactPeriod(hs)
            let kept = seq.map { compare(src, $0).noteKept }
            let ctr = seq.map { compare(src, $0).contour }
            var run = 1, maxRun = 1; for i in 1..<hs.count { run = hs[i] == hs[i - 1] ? run + 1 : 1; maxRun = max(maxRun, run) }
            let step = zip(seq, seq.dropFirst()).map { Evolve.distance($0, $1) }
            print("\(pad(name, 16)) \(pad(label, 34)) distinct \(pad(String(Set(hs).count), 3))/64 · exact cycle \(rep.map { "period \($0)" } ?? "none in 64") · longest identical run \(maxRun) · noteKept min \(f2(kept.min() ?? 0)) mean \(f2(mean(kept))) · contour min \(f2(ctr.min() ?? 0)) · loop-to-loop change mean \(f2(mean(step)))")
        }
        report("accumulate +1 step/loop, ±3 pendulum", (0..<64).map { Accumulator.apply(src, loop: $0, amount: 1, limit: 3, mode: .pendulum) })
        report("accumulate +2/loop wrap ±3", (0..<64).map { Accumulator.apply(src, loop: $0, amount: 2, limit: 3, mode: .wrap) })
        report("accumulate only the beats (anchors)", (0..<64).map { Accumulator.apply(src, loop: $0, amount: 1, limit: 2, mode: .pendulum, only: { level($0.step) >= 3 }) })
        let B = Unmask.layerB(src, frame: triadFrame, size: 6, seed: 5)
        report("unmask 6 authored extras, 16-loop wave", (0..<64).map { l in var q = src; q.notes += B.prefix(Unmask.count(loop: l, size: 6, period: 16)); return q })
        // conditional ladder: every 4th loop a fill (seeded variation k), every 8th a rotation, every 16th a transposition
        report("ladder: 4th fill · 8th rotate · 16th +2", (0..<64).map { l in
            var q = src
            if l % 4 == 3 { q = Mutator.mutate(q, frame: triadFrame, distance: 0.35, seed: UInt64(l / 4) &* 17 &+ 3) }
            if l % 8 == 7 { q = Transform.rotate(q, by: 2) }
            if (l / 16) % 2 == 1 { q = Transform.transpose(q, by: 2) }
            return q })
        report("flat repeat (control)", (0..<64).map { _ in src })
    }
}

func expCanon() {
    header("DERIVED VOICES (Fugue-Machine style): one authored phrase, several playheads. How much of the source is still recognisable, and do the voices agree?")
    func grams(_ p: Phrase) -> Set<[Int]> { let ps = p.line.map { $0.p }; guard ps.count >= 4 else { return [] }
        let iv = zip(ps, ps.dropFirst()).map { $1 - $0 }; return Set((0..<(iv.count - 2)).map { Array(iv[$0..<$0 + 3]) }) }
    func invGrams(_ g: Set<[Int]>) -> Set<[Int]> { Set(g.map { $0.map { -$0 } }) }
    func consonance(_ a: Phrase, _ b: Phrase) -> (Double, Int) {
        var cons = 0, tot = 0
        for n in a.notes { for m in b.notes where m.step % b.length == n.step % a.length { tot += 1; if [0, 2, 4, 5].contains((((n.p - m.p) % 7) + 7) % 7) { cons += 1 } } }
        return (tot == 0 ? 1 : Double(cons) / Double(tot), tot)
    }
    let sets: [(String, [Playhead])] = [
        ("1× & ½×", [Playhead(), Playhead(num: 1, den: 2)]),
        ("1× & ⅔×", [Playhead(), Playhead(num: 2, den: 3)]),
        ("1× & 2×", [Playhead(), Playhead(num: 2, den: 1)]),
        ("1× & 1× offset 4, +2 steps (third)", [Playhead(), Playhead(offset: 4, transpose: 2)]),
        ("1× & 1× offset 8, +4 steps (fifth)", [Playhead(), Playhead(offset: 8, transpose: 4)]),
        ("1× & 1× offset 3, same pitch (canon at 3)", [Playhead(), Playhead(offset: 3)]),
        ("1× & reversed", [Playhead(), Playhead(reverse: true)]),
        ("1× & inverted about tonic", [Playhead(), Playhead(invertAxis: 0)]),
        ("1× & 3/2× +2", [Playhead(), Playhead(num: 3, den: 2, transpose: 2)]),
    ]
    for name in ["repeating-motif", "simple-melody", "arpeggio"] {
        let src = phrase(name); let sg = grams(src)
        for (label, hs) in sets {
            let per = Canon.period(src, hs)
            let res = hs.contains { $0.num > $0.den } ? 2 : 1
            let voices = hs.map { Canon.render(src, $0, period: per, res: res) }
            let v1 = voices[1]; let g1 = grams(v1)
            let direct = g1.isEmpty ? 1 : Double(g1.intersection(sg).count) / Double(g1.count)
            let inv = g1.isEmpty ? 1 : Double(g1.intersection(invGrams(sg)).count) / Double(g1.count)
            let (cons, pairs) = consonance(voices[0], v1)
            print("\(pad(name, 16)) \(pad(label, 38)) period \(pad(String(per), 3)) v2 notes \(pad(String(v1.notes.count), 3)) v2 trigrams in source \(f2(direct)) (inverted \(f2(inv))) · simultaneous pairs \(pad(String(pairs), 3)) consonant \(f2(cons)) · onset collision v1/v2 \(f2(collision(voices[0], v1))) · pitches v2 \(f2(fingerprint(v1).density)) dens")
        }
    }
}

func expGeneration() {
    header("GENERATION: Proteus-style melody vs a uniform random pitch per note (today's WILD), same rest-order rhythm, 300 seeds")
    print("shares are of consecutive intervals; run = mean length of same-direction runs; strong-beat chord share on steps %4==0")
    func stats(_ gen: (Int) -> Phrase) -> String {
        var step = [Double](), rep = [Double](), leap = [Double](), run = [Double](), ct = [Double](), gram = [Double](), pcs = [Double]()
        for s in 0..<300 {
            let p = gen(s); let ps = p.line.map { $0.p }
            guard ps.count >= 3 else { continue }
            let iv = zip(ps, ps.dropFirst()).map { $1 - $0 }
            step.append(Double(iv.filter { abs($0) == 1 }.count) / Double(iv.count)); rep.append(Double(iv.filter { $0 == 0 }.count) / Double(iv.count))
            leap.append(Double(iv.filter { abs($0) >= 3 }.count) / Double(iv.count))
            var runs: [Int] = []; var cur = 1
            for (a, b) in zip(iv, iv.dropFirst()) { if a != 0, b != 0, a.signum() == b.signum() { cur += 1 } else { runs.append(cur); cur = 1 } }
            runs.append(cur); run.append(mean(runs.map(Double.init)))
            ct.append(chordToneRatio(p, frame: triadFrame.chord, strongOnly: true)); gram.append(fingerprint(p).distinctGrams); pcs.append(Double(Set(ps).count))
        }
        return "stepwise \(f2(mean(step))) repeat \(f2(mean(rep))) leap≥3 \(f2(mean(leap))) run \(f2(mean(run))) strong-beat chord share \(f2(mean(ct))) distinct trigrams \(f2(mean(gram))) distinct pitches \(f2(mean(pcs)))"
    }
    print("uniform random (today)         \(stats { Generate.uniformMelody(MelodyParams(), seed: UInt64($0)) })")
    for c in [0.0, 0.25, 0.5, 0.75, 1.0] {
        print("proposed complexity \(f2(c))      \(stats { var m = MelodyParams(); m.complexity = c; return Generate.melody(m, seed: UInt64($0)) })")
    }
    header("DENSITY rest-order: are the notes at density d a subset of the notes at d' > d (so turning density down and up returns the same phrase)?")
    do {
        var nested = true
        for seed in 0..<50 {
            var prev: Set<Int> = []
            for d in stride(from: 0.1, through: 1.0, by: 0.1) { var m = MelodyParams(); m.density = d; let s = Generate.melody(m, seed: UInt64(seed)).onsets; if !prev.isSubset(of: s) { nested = false }; prev = s }
        }
        print("proposed rest-order nested across density 0.1…1.0 for 50 seeds: \(nested)")
        // same for the rhythm the production RATCH/TRIG dice produce: not nested by construction (fresh roll per hit)
        print("today's TRIG drop: the set that survives is a fresh roll per hit — never nested (only repeatable under DICE)")
    }
    header("RHYTHM generation: drums with a syncopation dial vs rotations of one Euclid pattern")
    for sync in [0.0, 0.25, 0.5, 0.75, 1.0] {
        var s = [Double](), e = [Double](), back = [Double](), dens = [Double]()
        for seed in 0..<100 { let d = Generate.drums(density: 0.5, sync: sync, seed: UInt64(seed)); let k = Phrase(name: "k", role: .drums, length: 16, notes: d.notes.filter { $0.p == 0 })
            s.append(fingerprint(k).syncopation); e.append(fingerprint(d).onsetEntropy); dens.append(fingerprint(d).density)
            back.append(Double(d.notes.filter { $0.p == 1 && ($0.step == 4 || $0.step == 12) }.count) / 2) }
        print("sync dial \(f2(sync)): kick syncopation \(f2(mean(s)))  kit onset entropy \(f2(mean(e))) bits  density \(f2(mean(dens)))  backbeat snare kept \(f2(mean(back)))")
    }
    for k in [5, 7] {
        print("Euclid E(\(k),16) rotations → syncopation (kick lane): " + (0..<16).map { r in f2(fingerprint(Phrase(name: "e", role: .drums, length: 16, notes: Generate.euclid(k, 16, rotate: r).map { Note(step: $0, p: 0) })).syncopation) }.joined(separator: " "))
    }
}

func expRoles() {
    header("ROLE-AWARE MUTATION at distance 0.3: what each role keeps (200 trials per phrase)")
    for name in ["four-on-the-floor", "syncopated-drums", "bass-ostinato", "bass-pedal", "simple-melody", "chord-rhythm", "sparse-ambient", "dense-electronic"] {
        let src = phrase(name); var acc = DiffAcc(); var dens: [Double] = []; var anch: [Double] = []
        let a = Mutator.anchors(src)
        for t in 0..<200 {
            let m = Mutator.mutate(src, frame: triadFrame, distance: 0.3, seed: UInt64(t) &* 13 &+ 1)
            acc.add(compare(src, m)); dens.append(Double(m.notes.count) / Double(max(1, src.notes.count)))
            if !a.isEmpty { anch.append(Double(a.filter { x in m.notes.contains { $0.step == x.step && $0.p == x.p } }.count) / Double(a.count)) }
        }
        print("\(pad(name, 18)) anchors \(a.count)/\(src.notes.count) kept \(f2(mean(anch))) · note-count ratio \(f2(mean(dens))) ± \(f2(sd(dens))) | \(acc.line())")
    }
    header("DIMENSION LOCKS: 'mutate it but don't touch the rhythm' / 'keep the notes' (distance 0.4, 200 trials)")
    for name in ["simple-melody", "syncopated-drums", "bass-ostinato"] {
        let src = phrase(name)
        for (label, locks) in [("free", Set<Dim>()), ("rhythm locked", Set<Dim>([.rhythm, .density])), ("pitch locked", Set<Dim>([.pitch])), ("velocity locked", Set<Dim>([.velocity])), ("density locked", Set<Dim>([.density]))] {
            var acc = DiffAcc()
            for t in 0..<200 { acc.add(compare(src, Mutator.mutate(src, frame: triadFrame, distance: 0.4, locks: locks, seed: UInt64(t) &* 3 &+ 2))) }
            print("\(pad(name, 18)) \(pad(label, 16)) \(acc.line())")
        }
    }
}

func expHarmony() {
    header("HARMONIC CONTEXT: tone classes against a C-major triad frame (share of notes). Chord tone / tension / passing / neighbor / appoggiatura / free")
    func shares(_ ps: [Phrase]) -> String {
        var c: [ToneKind: Int] = [:]; var tot = 0; var nct = 0, resolved = 0
        for p in ps { let cl = classify(p, frame: triadFrame); for (_, k) in cl { c[k, default: 0] += 1; tot += 1 }
            let line = p.line
            for (i, n) in line.enumerated() where !triadFrame.isChordTone(n.p) && level(n.step) >= 3 && i + 1 < line.count { nct += 1; if triadFrame.isChordTone(line[i + 1].p) && abs(line[i + 1].p - n.p) == 1 { resolved += 1 } } }
        let k: [ToneKind] = [.chord, .tension, .passing, .neighbor, .appoggiatura, .free]
        return k.map { "\($0.rawValue) \(f2(Double(c[$0] ?? 0) / Double(max(1, tot))))" }.joined(separator: "  ") + "  | strong-beat non-chord tones resolved by step: \(nct == 0 ? "n/a" : f2(Double(resolved) / Double(nct))) (of \(nct))"
    }
    for name in ["simple-melody", "syncopated-melody", "repeating-motif"] { print("authored \(pad(name, 18)) \(shares([phrase(name)]))") }
    var wild: [Phrase] = [], chordz: [Phrase] = [], mut: [Phrase] = [], mutTension: [Phrase] = [], gen: [Phrase] = []
    for s in 0..<200 {
        var rng = seeded(UInt64(s), 5)
        for name in ["simple-melody", "syncopated-melody", "repeating-motif"] {
            let p = phrase(name)
            var w = p; w.notes = p.notes.map { var x = $0; x.p = rng.int(8); return x }; wild.append(w)           // zone WILD / IN-SCALE
            var cz = p; cz.notes = p.notes.map { var x = $0; x.p = rng.pick([0, 2, 4]) ?? 0; return x }; chordz.append(cz)   // zone CHORD
            mut.append(Mutator.mutate(p, frame: triadFrame, distance: 0.5, locks: [.rhythm, .density], seed: UInt64(s) &* 7 &+ 1))
        }
        gen.append(Generate.melody(MelodyParams(), seed: UInt64(s)))
    }
    print("today ZONE WILD (re-rolled each pass)   \(shares(wild))")
    print("today ZONE CHORD                        \(shares(chordz))")
    print("proposed MUTATE-P at 0.5 (rhythm locked) \(shares(mut))")
    print("proposed generator (complexity 0.5)      \(shares(gen))")
}

func expInter() {
    header("INTER-TRACK RELATIONS: which derivations give music that fits? (300 seeds; kick = syncopated-drums kick lane)")
    let kitPhrase = phrase("syncopated-drums")
    let kick = Phrase(name: "kick", role: .drums, length: 16, notes: kitPhrase.notes.filter { $0.p == 0 })
    for amount in [0.0, 0.5, 1.0] {
        var coll = [Double](), dens = [Double](), sync = [Double]()
        for s in 0..<300 { let b = Relate.bassFromKick(kick, amount: amount, seed: UInt64(s)); coll.append(collision(b, kick)); dens.append(Double(b.notes.count) / Double(max(1, kick.notes.count))); sync.append(fingerprint(b).syncopation) }
        print("bass from kick, follow \(f2(amount)): bass onsets on kick \(f2(mean(coll)))  bass/kick count \(f2(mean(dens)))  bass syncopation \(f2(mean(sync))) (kick \(f2(fingerprint(kick).syncopation)))")
    }
    // kick density sweep → bass density
    var xs = [Double](), ys = [Double]()
    for k in 2...8 { for s in 0..<30 { let kk = Phrase(name: "k", role: .drums, length: 16, notes: Array(Generate.euclid(k, 16, rotate: s % 5)).map { Note(step: $0, p: 0) })
        let b = Relate.bassFromKick(kk, amount: 0.8, seed: UInt64(s)); xs.append(Double(kk.notes.count)); ys.append(Double(b.notes.count)) } }
    print("kick count 2…8 → bass count: correlation \(f2(corr(xs, ys)))  (bass follows the kick's density, as intended)")
    let mel = phrase("syncopated-melody"), bass = phrase("bass-ostinato")
    let room = Relate.leaveRoom(mel, bass: bass)
    print("melody vs bass collisions: before \(f2(collision(mel, bass))) after leave-room \(f2(collision(room, bass))) · melody notes kept \(f2(Double(room.notes.count) / Double(mel.notes.count))) · contour kept \(f2(compare(mel, room).contour))")
    let ans = Relate.complement(mel, density: 0.2, lane: 5, seed: 1)
    print("perc answers the melody's rests: onsets on melody \(f2(collision(ans, mel))) (0 = pure answer) · perc density \(f2(fingerprint(ans).density)) · syncopation \(f2(fingerprint(ans).syncopation))")
    // random baseline for collision
    var base = [Double](); for s in 0..<300 { var rng = seeded(UInt64(s)); let r = Phrase(name: "r", role: .melody, length: 16, notes: (0..<6).map { _ in Note(step: rng.int(16), p: 0) }); base.append(collision(r, bass)) }
    print("random 6-note line vs the bass: collision \(f2(mean(base))) (chance level)")
}
func corr(_ x: [Double], _ y: [Double]) -> Double {
    let mx = mean(x), my = mean(y); var sxy = 0.0, sxx = 0.0, syy = 0.0
    for (a, b) in zip(x, y) { sxy += (a - mx) * (b - my); sxx += (a - mx) * (a - mx); syy += (b - my) * (b - my) }
    return sxx * syy == 0 ? 0 : sxy / (sxx * syy).squareRoot()
}

func expGroove() {
    header("RHYTHM THAT EVOLVES AND KEEPS ITS GROOVE: syncopated-drums, 64 loops, hat+snare+kick edited. mean of 40 runs; backbone = kick on beats + snare backbeat")
    let src = phrase("syncopated-drums"); let anch = Mutator.anchors(src)
    for (label, gen) in [("today: track MUT 6% (≈1 toggle/loop)", { (s: UInt64) in Evolve.productionDrumMutation(src, m: 0.0625, loops: 64, seed: s) }),
                         ("today: track MUT 20% (≈3 toggles/loop)", { (s: UInt64) in Evolve.productionDrumMutation(src, m: 0.20, loops: 64, seed: s) }),
                         ("tethered 0.15 role-aware", { (s: UInt64) in Evolve.tethered(src, rate: 1.0, gravity: 0.15, loops: 64, seed: s) }),
                         ("tethered 0.15, kick+snare locked by anchors only", { (s: UInt64) in Evolve.tethered(src, rate: 1.0, gravity: 0.15, locks: [.density], loops: 64, seed: s) })] {
        var keep = [Double](), sync = [Double](), dens = [Double](), back = [Double](), ent = [Double]()
        for s in 0..<40 { let run = gen(UInt64(s)); let last = run[63]
            keep.append(mean(run.map { compare(src, $0).noteKept })); sync.append(fingerprint(last).syncopation - fingerprint(src).syncopation)
            dens.append(fingerprint(last).density / fingerprint(src).density); ent.append(fingerprint(last).onsetEntropy - fingerprint(src).onsetEntropy)
            back.append(mean(run.map { r in Double(anch.filter { a in r.notes.contains { $0.step == a.step && $0.p == a.p } }.count) / Double(anch.count) })) }
        print("\(pad(label, 50)) mean noteKept over the run \(f2(mean(keep))) · backbone kept (mean over run) \(f2(mean(back))) · syncopation Δ at loop 64 \(f2(mean(sync))) · density× \(f2(mean(dens))) · entropy Δ \(f2(mean(ent)))")
    }
}

func expLongForm() {
    header("LONG-FORM without a timeline: 1 / 4 / 8 / 16 / 64 loops. Deterministic recipe vs flat vs today's drift (bass-ostinato)")
    let src = phrase("bass-ostinato")
    func ladder(_ l: Int) -> Phrase {
        var q = src
        if l % 4 == 3 { q = Mutator.mutate(q, frame: triadFrame, distance: 0.30, seed: UInt64(l / 4) &* 17 &+ 3) }       // turnaround every 4th
        if l % 8 == 7 { q = Mutator.mutate(q, frame: triadFrame, distance: 0.55, seed: UInt64(l / 8) &* 101 &+ 9) }        // bigger answer every 8th
        if (l / 16) % 4 == 3 { q = Transform.thin(q, keep: 0.5) }                                                           // breakdown on every 4th block of 16
        return q
    }
    let seqs: [(String, [Phrase])] = [("flat repeat", (0..<64).map { _ in src }), ("ladder (4th/8th/16th rules)", (0..<64).map(ladder)),
        ("today MUT 20 drift", Evolve.productionMutation(src, m: 0.2, loops: 64, seed: 1))]
    for (label, seq) in seqs {
        print("\(pad(label, 30)) distinct loops at horizons 4/8/16/64: \([4, 8, 16, 64].map { h in String(Set(seq.prefix(h).map(hashPhrase)).count) }.joined(separator: "/")) · mean distance from authored per 8-loop block: \(stride(from: 0, to: 64, by: 8).map { b in f2(mean(seq[b..<b + 8].map { 1 - compare(src, $0).noteKept })) }.joined(separator: " "))")
    }
}

func expBenchModels() {
    header("COST of the proposed models (pure Swift; run the RELEASE build for meaningful numbers). µs per call")
    func time(_ label: String, _ n: Int, _ body: (Int) -> Void) {
        let t0 = Date(); for i in 0..<n { body(i) }
        print("\(pad(label, 46)) \(f2(Date().timeIntervalSince(t0) / Double(n) * 1e6)) µs")
    }
    var sink = 0
    let mel = phrase("simple-melody"), kit = phrase("syncopated-drums"), dense = phrase("dense-electronic")
    time("Mutator.mutate, 7-note melody, 1 edit", 20000) { sink &+= Mutator.mutate(mel, distance: 0.2, seed: UInt64($0), edits: 1).notes.count }
    time("Mutator.mutate, 25-note drum kit, 4 edits", 20000) { sink &+= Mutator.mutate(kit, distance: 0.3, seed: UInt64($0), edits: 4).notes.count }
    time("Mutator.mutate, 16-note bass, 8 edits", 20000) { sink &+= Mutator.mutate(dense, distance: 0.5, seed: UInt64($0), edits: 8).notes.count }
    time("Evolve.tethered, a whole 256-loop run", 200) { sink &+= Evolve.tethered(mel, rate: 1, gravity: 0.3, loops: 256, seed: UInt64($0)).count }
    time("Transform.thin (rest-order) 25 notes", 50000) { sink &+= Transform.thin(kit, keep: 0.6, seed: UInt64($0)).notes.count }
    time("Canon.render one playhead, 128-step period", 20000) { sink &+= Canon.render(mel, Playhead(num: 3, den: 2), period: 48, res: 2).notes.count + $0 & 1 }
    time("Generate.melody 16 steps", 20000) { sink &+= Generate.melody(MelodyParams(), seed: UInt64($0)).notes.count }
    time("Generate.drums 16 steps", 20000) { sink &+= Generate.drums(density: 0.5, sync: 0.5, seed: UInt64($0)).notes.count }
    time("compare() two 25-note phrases (metrics)", 20000) { sink &+= Int(compare(kit, kit).onsetKept) + $0 & 1 }
    print("(sink \(sink))")
}
