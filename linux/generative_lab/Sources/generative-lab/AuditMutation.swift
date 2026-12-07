import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

// MUTATION (encoder 8 / MUTATE key / MUT HOME): what it does to a pattern over time, measured on the real step().

func expMutation() {
    header("MUTATION drift: the authored grid vs the grid after k loops (mean of trials; 8 trials, unseeded dice)")
    print("fixture            MUT%  loop | metrics against the ORIGINAL authored phrase")
    let fixtures = [Fixtures.fourOnFloor, Fixtures.sparsePerc, Fixtures.bassOstinato, Fixtures.simpleMelody,
                    Fixtures.syncMelody, Fixtures.motif, Fixtures.arpeggio]
    let checkpoints = [1, 4, 16, 64]
    for fx in fixtures {
        let (t, orig) = fixtureTrack(fx)
        for level in [5, 20, 50, 100] {
            var acc: [Int: DiffAcc] = [:]
            for _ in 0..<8 {
                let r = setup(fx) { $0.seqMutation[t] = level }
                var done = 0
                for cp in checkpoints {
                    r.run((cp - done) * orig.length); done = cp
                    acc[cp, default: DiffAcc()].add(compare(orig, r.grid(t, role: orig.role)))
                }
            }
            for cp in checkpoints { print("\(pad(fx.name, 18)) \(pad(String(level), 4)) \(pad(String(cp), 4)) | \(acc[cp]!.line())") }
        }
    }

    header("MUTATION steady state: onset density after 512 loops at MUT 20 (one run each). Toggle-a-random-step has a fixed point at 50% density.")
    for fx in fixtures {
        let (t, orig) = fixtureTrack(fx)
        let r = setup(fx) { $0.seqMutation[t] = 20 }
        r.run(512 * orig.length)
        let g = r.grid(t, role: orig.role)
        print("\(pad(fx.name, 18)) authored density \(f2(fingerprint(orig).density))  after 512 loops \(f2(fingerprint(g).density))  (steps lit: \(g.onsets.count)/\(g.length))")
    }

    header("MUTATION on drums: a track-level MUT applies to EVERY lane every loop; a lane-level MUT applies to that lane only")
    do {
        let fx = Fixtures.fourOnFloor; let t = 4
        for (label, cfg) in [("track MUT 20", { (a: AppState) in a.seqMutation[4] = 20 }),
                             ("kick-lane MUT 20 only", { (a: AppState) in a.drumProb[4][0].mutation = 20 })] as [(String, (AppState) -> Void)] {
            var kick = [Double](), snare = [Double](), hat = [Double]()
            for _ in 0..<8 {
                let r = setup(fx, cfg); r.run(16 * 64)
                let g = r.grid(t)
                kick.append(Double(g.notes.filter { $0.p == 0 }.count)); snare.append(Double(g.notes.filter { $0.p == 1 }.count)); hat.append(Double(g.notes.filter { $0.p == 2 }.count))
            }
            print("\(pad(label, 22)) after 64 loops, mean hits per lane  kick \(f2(mean(kick))) (authored 4)  snare \(f2(mean(snare))) (2)  hat \(f2(mean(hat))) (8)")
        }
    }

    header("MUT HOME (encoder SHIFT+7): restores the boolean grid only; time series of noteKept at MUT 30, home every 4 loops")
    do {
        let fx = Fixtures.simpleMelody; let (t, orig) = fixtureTrack(fx)
        let r = setup(fx) { $0.seqMutation[t] = 30; $0.seqMutReset[t] = 4 }
        var line = ""
        for k in 1...16 {
            r.run(orig.length)
            let d = compare(orig, r.grid(t))
            line += "\(k):\(f2(d.noteKept)) "
        }
        print(line)
        // octave memory: mutation sets seqOct for notes it adds; home restores seqs but not seqOct
        var staleOct = 0
        for s in 0..<16 { for row in 0..<8 where !r.app.seqs[t][row][s] && r.app.seqOct[t][row][s] != 0 { staleOct += 1 } }
        print("cells that are OFF but carry a non-zero octave after a restore (stale seqOct left by dropped additions): \(staleOct)")
    }

    header("MUTATE key (mutateNow, 3 toggles): one call, mean over 200 calls on each fixture")
    for fx in fixtures {
        let (t, orig) = fixtureTrack(fx)
        var acc = DiffAcc()
        for _ in 0..<200 {
            let r = sharedRig; r.reset(root: fx.root, scale: fx.scale); r.load(fx)
            r.app.mutateNow(track: t)
            acc.add(compare(orig, r.grid(t, role: orig.role)))
        }
        print("\(pad(fx.name, 18)) \(acc.line())")
    }
}
