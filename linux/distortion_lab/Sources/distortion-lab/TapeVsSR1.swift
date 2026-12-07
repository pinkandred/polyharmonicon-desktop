import Foundation
import PolyharmoniconCore

/// TAPE SAT (the shipping insert) side by side with SR-1 (the whole-machine tape on the master). The two answer different questions; this prints the evidence.
func runTapeVsSR1(_ rep: Report) {
    rep.line("TAPE SAT vs SR-1 — measured on the shipping code (TAPE SAT through TrackFXProcessor, MIX 100; SR-1 as the master tape, 15 ips)")
    rep.line("SR-1 is a MACHINE (transport wander, hiss, head bump, gap loss, record/replay EQ, speed-dependent compression) fixed on the master; TAPE SAT is the saturation only,")
    rep.line("as a per-track insert with a drive you set and no machine around it. Different jobs, so the numbers should differ in exactly the machine's fingerprints.")
    rep.line("")
    let drives: [(String, Double, Double)] = [("low", 25, 0.2), ("mid", 50, 0.5), ("high", 75, 0.8), ("max", 100, 1.0)]
    func tape(_ d: Double) -> Proc { famProc("tapesat2", ["DRIVE": d, "MIX": 100]) }
    func sr1(_ k: Double, noise: Bool = true) -> Proc {
        { xf in
            let t = SR1Tape(); t.prepare(sampleRate: 48000); if !noise { t.setLabOptions(noise: false, transport: false) }
            var l = xf, r = xf
            l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
                var pos = 0
                while pos < xf.count { let f = min(256, xf.count - pos); t.process(lp.baseAddress! + pos, rp.baseAddress! + pos, frames: f, sampleRate: 48000, on: true, drive: k, speed: .ips15); pos += f }
            } }
            return l
        }
    }
    rep.line("1. SILENCE: output rms (dBFS) on 2 s of digital silence — SR-1 has tape hiss, TAPE SAT must be exactly nothing")
    let z = [Float](repeating: 0, count: 96000)
    rep.line("   TAPE SAT \(fmt(db(rms(tape(75)(z), 24000, nil)), 8, 1))   SR-1 \(fmt(db(rms(sr1(0.5)(z), 24000, nil)), 8, 1))")
    rep.line("")
    rep.line("2. SMALL-SIGNAL RESPONSE (−45 dBFS), dB re the 1 kHz value: 40 / 60 / 100 / 1k / 8k / 12k / 16k Hz — SR-1 has a head bump and gap loss, TAPE SAT is flat")
    for (n, p) in [("TAPE SAT 50", tape(50)), ("SR-1 0.5 (noise off)", sr1(0.5, noise: false))] {
        let ref = sineMetrics(p, f: 1000, ampDB: -45).gainDB
        rep.line("   \(n.padding(toLength: 22, withPad: " ", startingAt: 0)) " + [40.0, 60, 100, 1000, 8000, 12000, 16000].map { fmt(sineMetrics(p, f: $0, ampDB: -45).gainDB - ref, 6, 2) }.joined(separator: " "))
    }
    rep.line("")
    rep.line("3. WOW / FLUTTER: sidebands of a 1 kHz sine (dB re carrier, 4–30 Hz away, noise excluded as far as possible)")
    for (n, p) in [("TAPE SAT 75", tape(75)), ("SR-1 0.5", sr1(0.5))] {
        let x = sine(1000, 96000, amp: 0.05), y = p(x)
        var worst = -200.0
        for off in stride(from: 4, through: 30, by: 0.5) { for sgn in [-1.0, 1.0] { worst = max(worst, db(amplitude(y, 1000 + sgn * off, from: 16000, to: 96000) / amplitude(y, 1000, from: 16000, to: 96000))) } }
        rep.line("   \(n.padding(toLength: 12, withPad: " ", startingAt: 0)) strongest sideband \(fmt(worst, 7, 1)) dB")
    }
    rep.line("")
    rep.line("4. THD % and second/third harmonic (dB) of 1 kHz at −12 dBFS and −6 dBFS, per drive step (TAPE SAT DRIVE 25/50/75/100; SR-1 knob 0.2/0.5/0.8/1.0, noise off)")
    for (lvl, label) in [(-12.0, "−12 dBFS"), (-6.0, "−6 dBFS")] {
        rep.line("   \(label)")
        for (name, mk) in [("TAPE SAT", { (i: Int) in tape(drives[i].1) }), ("SR-1", { (i: Int) in sr1(drives[i].2, noise: false) })] {
            rep.line("     \(name.padding(toLength: 9, withPad: " ", startingAt: 0)) " + (0..<4).map { i -> String in let r = sineMetrics(mk(i), f: 1000, ampDB: lvl); return "THD \(fmt(r.thdPct, 5, 2)) H2 \(fmt(r.harmDB.first ?? -200, 6, 1)) H3 \(fmt(r.harmDB.count > 1 ? r.harmDB[1] : -200, 6, 1)) |" }.joined(separator: " "))
        }
    }
    rep.line("")
    rep.line("5. TREBLE COMPRESSION: gain change between −50 and −8 dBFS at 1 kHz and at 10 kHz (dB; negative = compresses) — both tapes squash treble first; SR-1's speed sets how early")
    for (n, p) in [("TAPE SAT 50", tape(50)), ("TAPE SAT 75", tape(75)), ("SR-1 0.5", sr1(0.5, noise: false)), ("SR-1 0.8", sr1(0.8, noise: false))] {
        func comp(_ f: Double) -> Double { sineMetrics(p, f: f, ampDB: -8).gainDB - sineMetrics(p, f: f, ampDB: -50).gainDB }
        rep.line("   \(n.padding(toLength: 12, withPad: " ", startingAt: 0)) 1 kHz \(fmt(comp(1000), 6, 2))   10 kHz \(fmt(comp(10000), 6, 2))")
    }
    rep.line("")
    rep.line("6. CONTROLS: TAPE SAT has BIAS (dead-zone ↔ clean), FOCUS (where it compresses first) and KNEE; SR-1 has DRIVE and SPEED only. Per-track insert vs one master machine.")
    rep.line("7. LEVEL BEHAVIOUR on a drum loop (crest dB, input 17.2): TAPE SAT 50 \(fmt(crest(tape(50)(drumSig(96000)), 8000, nil), 5, 1))  75 \(fmt(crest(tape(75)(drumSig(96000)), 8000, nil), 5, 1))   SR-1 0.5 \(fmt(crest(sr1(0.5)(drumSig(96000)), 8000, nil), 5, 1))  0.8 \(fmt(crest(sr1(0.8)(drumSig(96000)), 8000, nil), 5, 1))")
}
