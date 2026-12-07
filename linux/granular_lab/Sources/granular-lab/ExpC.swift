import Foundation
import PolyharmoniconCore

// Experiments C: timing accuracy, expression, live source, robustness, determinism, cost.

/// C1. Grain timing accuracy in the free-running region (sine source, grains much shorter than the interval, CHAOS 0).
func expTiming(_ rep: Report) {
    rep.line("\n== C1. free-clock timing: requested vs measured grain interval (QUANTA; the old engine rounded the interval to whole samples) ==")
    rep.line("   engine rate  DENS   req interval  measured    error (samples)   std (samples)")
    let m = Materials.sine(1000, seconds: 4)
    for sr in [44100.0, 48000, 96000] {
        for d in [0.30, 0.45, 0.6, 0.7] {
            let rig = QRig(m, sr: sr); var c = rig.cfg(); c.qDensity = d; c.qGrain = 0.0; c.qChaos = 0; c.rate = 0
            let fg = 0.4 * pow(600, d / 0.92); let T = sr / fg
            let n = Int(sr * 3)
            let o = rig.render(c, notes: [qNote(m, hz: 440)], frames: n, sr: sr).mid
            // onsets: first sample in each burst whose smoothed |x| exceeds 5 % of the max
            var env = [Float](repeating: 0, count: n); var acc: Float = 0
            for i in 0..<n { acc = acc * 0.98 + abs(o[i]) * 0.02; env[i] = acc }
            let mx = env.max()!; var onsets: [Double] = []; var above = false
            for i in 1..<n { if !above && env[i] > 0.15 * mx { above = true; onsets.append(Double(i)) } else if above && env[i] < 0.05 * mx { above = false } }
            let iv = zip(onsets.dropFirst(), onsets).map { $0 - $1 }.filter { $0 > T * 0.5 }
            guard iv.count > 2 else { rep.line("   \(sr) \(d): too few grains"); continue }
            let mean = iv.reduce(0, +) / Double(iv.count)
            let sd = (iv.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(iv.count)).squareRoot()
            rep.line(String(format: "   %9.0f   %.2f  %12.2f  %9.2f   %+10.3f      %8.2f", sr, d, T, mean, mean - T, sd))
        }
    }
}

/// C2. Expression: what velocity does.
func expExpression(_ rep: Report) {
    rep.line("\n== C2. velocity (vowel, locked A3, TIME 1): level, brightness and where the note starts ==")
    rep.line("   VEL   TOUCH 0: rms / centroid     TOUCH 1: rms / centroid     VEL>POS 1: centroid of first 100 ms")
    let m = Materials.vowel()
    for vel in [0.2, 0.4, 0.6, 0.8, 1.0] {
        var line = String(format: "   %.1f", vel)
        for touch in [0.0, 1.0] {
            let rig = QRig(m); var c = lockCfg(m, rig); c.rate = 1; c.qTouch = touch
            let o = rig.render(c, notes: [qNote(m, hz: 220, level: vel)], frames: 60000).mid
            line += String(format: "     %.3f / %5.0f Hz  ", rms(o, 6000, 50000), centroid(o, from: 6000, to: 50000))
        }
        let rig = QRig(m); var c = lockCfg(m, rig); c.rate = 0; c.qVelPos = 1
        let o = rig.render(c, notes: [qNote(m, hz: 220, level: vel)], frames: 20000).mid
        line += String(format: "     %5.0f Hz", centroid(o, from: 0, to: 20000))
        rep.line(line)
    }
    rep.line("   (TOUCH 1: harder = shorter grains + sharper window + brighter filter; VEL>POS 1: harder starts deeper into the material)")
}

/// C3. Live source: the ring of another track's output, played the same way.
func expLive(_ rep: Report) {
    rep.line("\n== C3. LIVE source (the 6 s ring): locked pitch, frozen vs rolling, finite ==")
    let src = Materials.pad().buf
    for frozen in [false, true] {
        let g = Grainer(); g.allocFeedback(sr: fs)
        var c = qCfg(Materials.pad()); c.liveSource = 0; c.frozen = frozen; c.qDensity = 1; c.qGrain = 0.3; c.rootHz = 261.6255653
        var out = [Float](), pos = 0, fed = 0
        var bus = [Float](repeating: 0, count: 256), side = bus
        let total = 48000 * 5
        var noteDone = false
        while pos < total {
            if pos == 48000 * 2 && !noteDone { g.noteOn(ratio: 440 / 261.6255653 / 1.0, level: 1, gateId: 1); noteDone = true }
            for i in 0..<256 { bus[i] = 0; side[i] = 0 }
            // the ring is written one block behind the render, as in the pool; stop feeding when frozen (the pool does the same)
            g.renderTrack(cfg: c, frames: 256, sampleRate: fs, bus: &bus, side: &side)
            if !(frozen && pos > 48000 * 1) {
                var blk = [Float](repeating: 0, count: 256); for i in 0..<256 { blk[i] = src[(fed + i) % src.count] }; fed += 256
                g.writeLive(blk, frames: 256)
            }
            out += bus; pos += 256
        }
        let pc = pitchCheck(out, expected: 440, from: 48000 * 3, to: 48000 * 4 + 20000)
        let finite = out.allSatisfy { $0.isFinite }
        rep.line(String(format: "   %@ : rms %.3f, pitch error %+.2f cents, periodicity %.2f, finite %@", (frozen ? "frozen " : "rolling") as NSString, rms(out, 48000 * 3, 48000 * 4), pc.cents, pc.strength, finite ? "yes" : "NO"))
    }
}

/// C4. Robustness: thousands of random and extreme patches.
func expRobust(_ rep: Report) {
    rep.line("\n== C4. robustness: random + extreme patches (random material, rate, block size, notes, every control) ==")
    var rnd = LCG(2024)
    let mats = Materials.all + [Materials.noise(seconds: 1), Materials.sine(100, seconds: 0.5)]
    var tiny = Material(name: "tiny", buf: (0..<16).map { Float(sin(Double($0))) }, rootMidi: 60, about: "")
    tiny = Material(name: "tiny", buf: tiny.buf, rootMidi: 60, about: "")
    let silence = Material(name: "silence", buf: [Float](repeating: 0, count: 48000), rootMidi: 60, about: "")
    let dcm = Materials.dc(0.9, seconds: 1)
    let square = Material(name: "square", buf: (0..<48000).map { ($0 / 50) % 2 == 0 ? Float(1) : -1 }, rootMidi: 60, about: "")
    let all = mats + [tiny, silence, dcm, square]
    let rates: [Double] = [22050, 44100, 48000, 88200, 96000, 192000]
    let blocks = [1, 7, 64, 100, 256, 512, 1024, 4096]
    var worstPeak = 0.0, nonFinite = 0, patches = 0, denormals = 0, silent = 0
    var silentBy: [String: Int] = [:]
    for k in 0..<1500 {
        let m = all[Int(rnd.next() * Double(all.count))]
        let sr = rates[Int(rnd.next() * Double(rates.count))]
        let rig = QRig(m, sr: sr)
        var c = rig.cfg()
        func r01() -> Double { let v = rnd.next(); return v < 0.12 ? 0 : (v > 0.88 ? 1 : rnd.next()) }
        c.qDensity = r01(); c.qGrain = r01(); c.qSpray = r01(); c.qChaos = r01(); c.qTone = r01(); c.qTouch = r01()
        c.qShift = (rnd.next() < 0.3 ? (rnd.next() < 0.5 ? -48 : 48) : (rnd.next() * 2 - 1) * 24)
        c.qVelPos = rnd.next() * 2 - 1; c.window = r01(); c.width = r01(); c.rate = (rnd.next() < 0.2 ? 0 : (rnd.next() * 2 - 1) * 2)
        c.scrub = r01(); c.mode = Int(rnd.next() * 3); c.reverse = rnd.next() < 0.3; c.scatterMode = Int(rnd.next() * 5); c.keyIvals = [3, 7, -5, 12]
        c.synA = 0.0001 + rnd.next() * 0.5; c.synD = 0.001 + rnd.next(); c.synS = rnd.next(); c.synR = 0.001 + rnd.next() * 2
        c.mix = Float(rnd.next()); c.level = Float(0.2 + rnd.next())
        var notes: [NoteEv] = []
        let nn = 1 + Int(rnd.next() * 10); let frames = Int(sr * (0.3 + rnd.next() * 0.7))
        for i in 0..<nn {
            let at = Int(rnd.next() * Double(frames) * 0.6)
            let ratio = rnd.next() < 0.15 ? (rnd.next() < 0.5 ? 0.01 : 40) : pow(2, (rnd.next() * 2 - 1) * 2)
            notes.append(NoteEv(at: at, ratio: ratio, level: rnd.next() * 1.4, gate: i + 1, offAt: rnd.next() < 0.7 ? at + Int(rnd.next() * 20000) : nil))
        }
        let block = blocks[Int(rnd.next() * Double(blocks.count))]
        let o = rig.render(c, notes: notes, frames: frames, block: block, sr: sr)
        patches += 1
        var pk = 0.0
        for v in o.l + o.r { if !v.isFinite { nonFinite += 1 } else { pk = max(pk, Double(abs(v))); if v != 0 && abs(v) < 1e-30 { denormals += 1 } } }
        worstPeak = max(worstPeak, pk); if pk < 1e-6 { silent += 1; silentBy[m.name, default: 0] += 1 }
        _ = k
    }
    rep.line(String(format: "   %d patches: non-finite samples %d, denormal samples %d, worst peak %.2f (limit 6), silent renders %d (silent source / dead settings)", patches, nonFinite, denormals, worstPeak, silent))
    rep.line("   silent renders by material: " + silentBy.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
}

/// C5. Determinism and block-size independence.
func expDeterminism(_ rep: Report) {
    rep.line("\n== C5. determinism ==")
    let m = Materials.vowel()
    func go(_ block: Int) -> [Float] {
        let rig = QRig(m); var c = rig.cfg(); c.qDensity = 0.7; c.qChaos = 0.6; c.qSpray = 0.4; c.width = 0.8; c.rate = 0.7
        return rig.render(c, notes: [qNote(m, hz: 200, off: 30000), qNote(m, hz: 300, at: 5000, gate: 2)], frames: 48000, block: block).l
    }
    let a = go(256), b = go(256), c64 = go(64), c1k = go(1000)
    rep.line("   same patch twice, same block size: " + (a == b ? "bit-identical" : "DIFFERENT"))
    func maxDiff(_ x: [Float], _ y: [Float]) -> Double { zip(x, y).map { Double(abs($0 - $1)) }.max()! }
    rep.line(String(format: "   block 256 vs 64: max difference %.5f (peak %.3f); vs 1000: %.5f  (envelope ramps are per block; grains and clocks are identical)", maxDiff(a, c64), peak(a), maxDiff(a, c1k)))
}

/// C6. Cost.
func expBench(_ rep: Report) {
    rep.line("\n== C6. QUANTA render cost, Grainer alone, 256 frames @ 48 kHz (budget 5333 us) ==")
    func bench(_ name: String, _ m: Material, notes: Int, _ tweak: (inout GranularConfig) -> Void) {
        let rig = QRig(m); var c = rig.cfg(); c.synS = 1; c.synA = 0.001; tweak(&c)
        var ns: [NoteEv] = []
        for i in 0..<notes { ns.append(NoteEv(at: 0, ratio: pow(2, Double(i) * 3 / 12), gate: i + 1)) }
        _ = rig.render(c, notes: ns, frames: 48000)
        var bus = [Float](repeating: 0, count: 256), side = bus
        var times: [Double] = []
        for _ in 0..<1500 {
            for i in 0..<256 { bus[i] = 0; side[i] = 0 }
            let t0 = DispatchTime.now().uptimeNanoseconds
            rig.g.renderTrack(cfg: c, frames: 256, sampleRate: fs, bus: &bus, side: &side)
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1000)
        }
        times.sort()
        let mean = times.reduce(0, +) / Double(times.count), p99 = times[Int(Double(times.count) * 0.99)]
        rep.line(String(format: "   %-44s mean %6.0f us  p99 %6.0f us  max %6.0f us  (%.1f %% of budget at p99)  grains %d", (name as NSString).utf8String!, mean, p99, times.last!, p99 / 53.33, rig.g.quanta.activeGrains))
    }
    let pad = Materials.pad()
    bench("1 voice, locked, default", pad, notes: 1) { _ in }
    bench("4-note chord, locked", pad, notes: 4) { _ in }
    bench("6 voices, locked, GRAIN long (12 per)", pad, notes: 6) { $0.qGrain = 1 }
    bench("6 voices, locked, stereo WIDTH 1", pad, notes: 6) { $0.width = 1 }
    bench("6 voices, free, 36 overlap (pool full)", pad, notes: 6) { $0.qDensity = 0.8; $0.qGrain = 1 }
    bench("6 voices, worst: width+spray+chaos+shift+tone", pad, notes: 6) { $0.qDensity = 0.8; $0.qGrain = 1; $0.width = 1; $0.qSpray = 1; $0.qChaos = 1; $0.qShift = 12; $0.qTone = 0.5 }
    bench("6 voices, short grains, high keys", pad, notes: 6) { $0.qGrain = 0 }
    bench("1 voice, extreme transposition (+36 st, mip)", pad, notes: 1) { $0.qShift = 24; $0.qDensity = 0.5 }
    bench("1 voice, sparse (1 Hz)", pad, notes: 1) { $0.qDensity = 0.1 }
}

func expGrainTimbre(_ rep: Report) {
    rep.line("\n== C7. what GRAIN length and window skew do to brightness (spectral centroid, Hz), locked A3, TIME 0.5 ==")
    rep.line("   material   periods: 1.0   1.5   2.4   4.0   7.0   12 | window skew  -1   -.5   0(Hann) +.5  +1")
    for m in [Materials.pad(), Materials.vowel(), Materials.noisy(), Materials.drums(), Materials.bass()] {
        var line = String(format: "   %-8s         ", (m.name as NSString).utf8String!)
        for g in [0.0, 0.16, 0.35, 0.56, 0.78, 1.0] {
            let rig = QRig(m); var c = lockCfg(m, rig, grain: g); c.rate = 0.5; c.scrub = 0.1
            line += String(format: "%6.0f", centroid(rig.render(c, notes: [qNote(m, hz: 220)], frames: 72000).mid, from: 8000, to: 60000))
        }
        line += "  |            "
        for w in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let rig = QRig(m); var c = lockCfg(m, rig, grain: 0.35); c.rate = 0.5; c.scrub = 0.1; c.window = w
            line += String(format: "%6.0f", centroid(rig.render(c, notes: [qNote(m, hz: 220)], frames: 72000).mid, from: 8000, to: 60000))
        }
        rep.line(line)
    }
}

func expWidthStatic(_ rep: Report) {
    rep.line("\n== C8. WIDTH on stationary material (locked, harmonic tone 220 Hz, pad, vowel): corr L,R and mono-sum loss ==")
    for m in [Materials.sine(220), Materials.pad(), Materials.vowel()] {
        for w in [0.0, 0.5, 1.0] {
            let rig = QRig(m); var c = lockCfg(m, rig); c.width = w; c.rate = 0.3
            let s = rig.render(c, notes: [qNote(m, hz: 261.6256)], frames: 96000)
            var sl = 0.0, sr = 0.0, slr = 0.0
            for i in 24000..<90000 { sl += Double(s.l[i] * s.l[i]); sr += Double(s.r[i] * s.r[i]); slr += Double(s.l[i] * s.r[i]) }
            let monoRMS = rms(s.mid, 24000, 90000), chan = 0.5 * (rms(s.l, 24000, 90000) + rms(s.r, 24000, 90000))
            rep.line(String(format: "   %-6s W %.1f : corr %+.2f  mono vs channels %+.1f dB  periodicity L %.2f R %.2f", (m.name as NSString).utf8String!, w, slr / max((sl * sr).squareRoot(), 1e-12), db(monoRMS / chan),
                            pitchCheck(s.l, expected: 261.6256, from: 24000, to: 90000).strength, pitchCheck(s.r, expected: 261.6256, from: 24000, to: 90000).strength))
        }
    }
}

/// C9. Controls moving: every knob changes on every block (worst case for zipper noise), versus the same patch held still.
func expKnobMotion(_ rep: Report) {
    rep.line("\n== C9. controls moving every block (256 frames) vs held still: largest sample step and click count (vowel, 2 notes) ==")
    let m = Materials.vowel()
    for (name, moving) in [("held still", false), ("every knob re-randomised each block", true)] {
        let g = Grainer(); g.allocFeedback(sr: fs)
        _ = g.installSource(GranularSource(buffer: m.buf, sampleRate: fs, start: 0, end: m.buf.count))
        var rnd = LCG(5); var c = qCfg(m); c.rate = 0.6; c.qDensity = 0.95; c.qGrain = 0.4
        var out = [Float](); var bus = [Float](repeating: 0, count: 256), side = bus
        g.renderTrack(cfg: c, frames: 8, sampleRate: fs, bus: &bus, side: &side)
        g.noteOn(ratio: 1, level: 1, gateId: 1); g.noteOn(ratio: 1.5, level: 0.9, gateId: 2)
        for _ in 0..<(48000 * 3 / 256) {
            if moving {
                c.qDensity = rnd.next(); c.qGrain = rnd.next(); c.qSpray = rnd.next(); c.qChaos = rnd.next(); c.qShift = (rnd.next() * 2 - 1) * 24
                c.qTone = rnd.next(); c.width = rnd.next(); c.window = rnd.next(); c.rate = (rnd.next() * 2 - 1) * 2; c.scrub = rnd.next()
            }
            for i in 0..<256 { bus[i] = 0; side[i] = 0 }
            g.renderTrack(cfg: c, frames: 256, sampleRate: fs, bus: &bus, side: &side)
            for i in 0..<256 { out.append(bus[i] + side[i]) }
        }
        var maxStep: Float = 0; for i in 12000..<out.count { maxStep = max(maxStep, abs(out[i] - out[i - 1])) }
        rep.line(String(format: "   %-38@ max step %.3f  peak %.2f  finite %@", name as NSString, maxStep, peak(out), out.allSatisfy { $0.isFinite } ? "yes" : "NO"))
    }
}

/// C10. The pitch grid: with and without pitch-synchronous placement, TIME moving.
func expSnap(_ rep: Report) {
    rep.line("\n== C10. pitch-synchronous placement (snap) on/off, locked A3, periodicity at the key ==")
    rep.line("   material   TIME  snap OFF   snap ON")
    for m in [Materials.pad(), Materials.vowel(), Materials.bass()] {
        for time in [0.0, 0.5, 1.0, 2.0] {
            var line = String(format: "   %-8@ %4.1f", m.name as NSString, time)
            for snap in [false, true] {
                var tun = QuantaTuning(); tun.snap = snap
                let rig = QRig(m); var c = lockCfg(m, rig); c.rate = time; c.scrub = 0.1
                let o = rig.render(c, notes: [qNote(m, hz: 220)], frames: 96000, tuning: tun).mid
                line += String(format: "   %6.2f", pitchCheck(o, expected: 220, from: 24000, to: 90000).strength)
            }
            rep.line(line)
        }
    }
}

func expPeaks(_ rep: Report) {
    rep.line("\n== C11. output peaks at the default patch (locked, GRAIN 0.3, TIME +1x): one note / three-note chord ==")
    for m in Materials.all {
        let rig = QRig(m); var c = rig.cfg(); c.rate = 1
        let one = rig.render(c, notes: [qNote(m, hz: 220)], frames: 96000).mid
        let chord = rig.render(c, notes: [qNote(m, hz: 220, gate: 1), qNote(m, hz: 277.2, gate: 2), qNote(m, hz: 329.6, gate: 3)], frames: 96000).mid
        rep.line(String(format: "   %-6@ one note: peak %.2f rms %.3f   chord: peak %.2f rms %.3f   crest(one) %.1f dB", m.name as NSString, peak(one), rms(one, 12000, 90000), peak(chord), rms(chord, 12000, 90000), db(peak(one) / rms(one, 12000, 90000))))
    }
}
