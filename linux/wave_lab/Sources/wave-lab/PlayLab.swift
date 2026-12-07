import Foundation
import PolyharmoniconCore

// Sections 11, 12, 24: velocity, contours, robustness, CPU.

func runVelocity(_ rep: Report) {
    rep.line("VELOCITY AND SCAN CONTOUR (through VoicePool; filter ENV off so only the oscillator moves; note 130.8 Hz, 0.5 s held)")
    rep.line("centroid/energy>2k/level over the first 300 ms of the note")
    let vels = [0.15, 0.3, 0.5, 0.7, 0.85, 1.0]
    for (tid, tname) in [(13, "Sync"), (2, "Bright Saw"), (4, "Vocal")] {
        let t = libTable(tid)
        rep.line("")
        rep.line("  table \(tid) \(tname)")
        for (label, model, vs, env) in [("classic voice", 0, 0.0, 0.0), ("new, VEL>SCAN 0, SCAN ENV 0", 2, 0.0, 0.0), ("new, VEL>SCAN 100 %", 2, 1.0, 0.0),
                                        ("new, VEL>SCAN 100 % + SCAN ENV +60 %", 2, 1.0, 0.6)] {
            var line = String(format: "   %-38@", label as NSString)
            for v in vels {
                var p = WPatch(table: t, tableKey: "v\(tid)"); p.model = model
                p.scan1 = 0.25; p.scan2 = 0.25; p.velScan = vs; p.scanEnv = env; p.unison = 0
                p.o1.cut = 100; p.o2.cut = 100; p.o1.att = 0; p.o2.att = 0; p.o1.sus = 100; p.o2.sus = 100; p.velA = 0     // level independent of velocity
                p.o1.dec = 60; p.o2.dec = 60
                let x = renderPool(p, [NoteEv(at: 0.0, freq: 130.81, level: v, len: 0.5)], seconds: 0.8)
                let a = 0, b = Int(0.3 * fs)
                line += String(format: " %4.0f Hz/%5.1f dB", centroid(x, from: a, to: b), energyAbove(x, 2000, from: a, to: b))
            }
            rep.line(line)
        }
    }
    rep.line("   columns: velocity 0.15 0.30 0.50 0.70 0.85 1.00 (VEL>AMP 0 so the level is the same at every velocity; classic has no other velocity path)")
}

func runRobust(_ rep: Report) {
    rep.line("ROBUSTNESS (new voice)")
    // parameter slam: every block, all live parameters to random extremes; 16 voices retriggered
    var seed: UInt64 = 7
    func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
    var bad = 0, worst = 0.0
    for tid in [1, 7, 12, 13] {
        var p = WPatch(table: libTable(tid), tableKey: "slam\(tid)"); p.unison = 1; p.motion = 1; p.motionRatio = 8; p.scanEnv = 1; p.velScan = 1; p.character = 1
        var notes: [NoteEv] = []
        for i in 0..<60 { notes.append(NoteEv(at: Double(i) * 0.05, freq: noteHz(24 + Double(Int(rnd() * 84))), level: rnd(), len: rnd() * 0.5 + 0.02)) }
        let x = renderPool(p, notes, seconds: 3.5) { pool, _ in
            var a = WaveLive(), b = WaveLive()
            a.scan = rnd() * 3 - 1; b.scan = rnd() * 3 - 1      // out of range on purpose
            a.unison = rnd() * 2; b.unison = rnd() * 2
            a.motion = rnd() * 4 - 2; b.motion = rnd() * 4 - 2
            a.motionHz = rnd() * 500; b.motionHz = rnd() * 500; a.motionRatio = rnd() < 0.5 ? 0 : rnd() * 8
            a.scanEnv = rnd() * 4 - 2; a.character = rnd(); b.character = rnd()
            pool.setTrackWave(track: 0, a: a, b: b)
        }
        bad += x.filter { !$0.isFinite }.count; worst = max(worst, peak(x))
    }
    rep.line(String(format: "   parameter slam every 5.3 ms (scan out of range, motion ±2, audio-rate, contour ±2) × 4 tables × 60 notes: non-finite %d, peak %.2f", bad, worst))
    // voice stealing: 40 held notes in 1 s into 16 voices
    var st = WPatch(table: libTable(13), tableKey: "steal"); st.unison = 0.6; st.motion = 0.6; st.motionHz = 3
    let held = (0..<40).map { NoteEv(at: Double($0) * 0.025, freq: noteHz(36 + Double($0 % 30)), level: 0.9, len: nil) }
    let x = renderPool(st, held, seconds: 2.0)
    var step: Float = 0
    for i in 1..<x.count { step = max(step, abs(x[i] - x[i - 1])) }
    rep.line(String(format: "   voice stealing (40 held notes / 1 s into 16 voices): non-finite %d, peak %.2f, largest sample step %.3f", x.filter { !$0.isFinite }.count, peak(x), Double(step)))
    // every table × 3 scans × extreme notes
    var nf = 0
    for t in classicLib() {
        for sc in [0.0, 0.5, 1.0] {
            var p = WPatch(table: t, tableKey: "all\(t.id)"); p.scan1 = sc; p.scan2 = 1 - sc
            for f in [16.0, 20000.0 / 4, 12500, 19000] {
                let x = renderPool(p, [NoteEv(at: 0, freq: f, len: 0.15)], seconds: 0.4)
                nf += x.filter { !$0.isFinite }.count
            }
        }
    }
    rep.line("   16 tables × 3 scans × notes 16 Hz … 19 kHz: non-finite \(nf)")
    // model switch mid-note: classic note then new note on the same track
    let t = libTable(2)
    var pc = WPatch(table: t, tableKey: "sw"); pc.model = 0
    var pn = pc; pn.model = 2
    let pool = VoicePool(maxVoices: 16); pool.sampleRate = fs
    let xs = renderPool(pc, [NoteEv(at: 0, freq: 220, len: nil)], seconds: 0.3, pool: pool) + renderPool(pn, [NoteEv(at: 0, freq: 220, len: 0.3)], seconds: 0.5, pool: pool)
    rep.line(String(format: "   classic note held while a new-voice note starts on the same track: non-finite %d, peak %.2f", xs.filter { !$0.isFinite }.count, peak(xs)))
}

func runBenchWave(_ rep: Report) {
    rep.line("CPU — VoicePool.render, 256-frame blocks at 48 kHz (budget 5.333 ms), this machine, one core, all 16 voices held, both chains")
    func bench(_ label: String, _ p: WPatch, voices: Int = 16, freq: (Int) -> Double = { noteHz(36 + Double($0 * 2)) }, tweak: ((VoicePool, Int) -> Void)? = nil) {
        let pool = VoicePool(maxVoices: 16); pool.sampleRate = fs
        pool.setMorph([Float](repeating: p.morph, count: 8))
        let (p1, p2) = p.params()
        for i in 0..<voices { pool.queue(TriggerReq(freq: freq(i), level: 0.8, track: 0, p1: p1, p2: p2, gateId: 100 + i)) }
        var l = [Float](repeating: 0, count: 256), r = l
        for _ in 0..<200 { pool.render(left: &l, right: &r, frames: 256) }
        var times: [Double] = []
        for b in 0..<1500 {
            tweak?(pool, b)
            let t0 = DispatchTime.now().uptimeNanoseconds
            pool.render(left: &l, right: &r, frames: 256)
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t0))
        }
        let avg = times.reduce(0, +) / Double(times.count), worst = times.max()!
        rep.line(String(format: "  %-52@ avg %7.1f µs/block (%4.1f %%)  worst %.3f ms (%4.1f %%)", label as NSString, avg / 1000, avg / 5_333_333 * 100, worst / 1e6, worst / 5_333_333 * 100))
    }
    let sync = libTable(13), saw = libTable(2)
    let idle = WPatch(table: saw, tableKey: "b0")
    do { let pool = VoicePool(maxVoices: 16); pool.sampleRate = fs
        var l = [Float](repeating: 0, count: 256), r = l
        for _ in 0..<100 { pool.render(left: &l, right: &r, frames: 256) }
        var tt = 0.0
        for _ in 0..<1000 { let t0 = DispatchTime.now().uptimeNanoseconds; pool.render(left: &l, right: &r, frames: 256); tt += Double(DispatchTime.now().uptimeNanoseconds - t0) }
        rep.line(String(format: "  empty pool: %.1f µs/block", tt / 1000 / 1000)); _ = idle }
    for model in [0, 2] {
        let tag = model == 0 ? "CLASSIC" : "NEW    "
        var p = WPatch(table: saw, tableKey: "bs"); p.model = model; p.unison = 0
        bench("\(tag) static table, no unison", p)
        p.unison = 0.25; bench("\(tag) static table, UNISON 25 %", p)
        p.unison = 1; bench("\(tag) static table, UNISON 100 %", p)
        p = WPatch(table: sync, tableKey: "bsy"); p.model = model; p.unison = 0.25
        p.motion = 0.8; p.motionHz = 0.5
        bench("\(tag) Sync table, slow scan (MOTION 80 % @0.5 Hz), UNISON 25 %", p)
        p.motionHz = 6; bench("\(tag) Sync table, fast scan (6 Hz), UNISON 25 %", p)
        p.unison = 1; bench("\(tag) Sync table, fast scan, UNISON 100 % (heaviest)", p)
        p = WPatch(table: sync, tableKey: "bsy"); p.model = model; p.unison = 0.25
        bench("\(tag) high notes (MIDI 96…126), brightest table", p, freq: { noteHz(96 + Double($0 * 2)) })
        if model == 2 {
            p.motion = 1; p.motionRatio = 3; p.unison = 1
            bench("NEW     audio-rate MOTION ×3 + UNISON 100 %", p)
            p.motion = 0.5; p.motionRatio = 0; p.motionHz = 1; p.scanEnv = 0.6; p.velScan = 1; p.character = 1; p.unison = 0.5
            bench("NEW     STEPPED + contour + velocity + UNISON 50 %", p)
            p.motion = 0.8; p.motionHz = 0.5; p.unison = 0.25; p.character = 0
            var a = WaveLive(), b = WaveLive()
            bench("NEW     live scan pushes at 60 Hz (LFO on SCAN)", p, tweak: { pool, blk in
                if blk % 10 == 0 { a.scan = 0.5 + 0.4 * sin(Double(blk) * 0.05); b.scan = a.scan; a.motion = 0.8; b.motion = 0.8; a.unison = 0.25; b.unison = 0.25; a.motionHz = 0.5; b.motionHz = 0.5; pool.setTrackWave(track: 0, a: a, b: b) }
            })
        }
    }
    // table build cost (main thread, off the render thread)
    var o = WaveBankOptions()
    let t0 = DispatchTime.now().uptimeNanoseconds
    var bytes = 0
    for t in classicLib() { bytes += WaveBank(t, options: o).memoryBytes }
    let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
    rep.line(String(format: "  WaveBank build, all 16 factory tables: %.0f ms total (%.1f ms each), %.1f MB resident", ms, ms / 16, Double(bytes) / 1e6))
    var bytes2 = 0
    let tw0 = DispatchTime.now().uptimeNanoseconds
    for t in waveSet() { bytes2 += WaveBank(t, options: o).memoryBytes }
    rep.line(String(format: "  WaveBank build, the 12 new tables: %.0f ms total, %.1f MB resident", Double(DispatchTime.now().uptimeNanoseconds - tw0) / 1e6, Double(bytes2) / 1e6))
    o.morph = 1
    let t1 = DispatchTime.now().uptimeNanoseconds
    let big = WaveBank(libTable(13), options: o)
    rep.line(String(format: "  (power-morph dense variant of one 4-frame table: %.0f ms, %.1f MB)", Double(DispatchTime.now().uptimeNanoseconds - t1) / 1e6, Double(big.memoryBytes) / 1e6))
}
