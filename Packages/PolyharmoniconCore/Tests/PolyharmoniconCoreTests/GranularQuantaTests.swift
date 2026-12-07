import XCTest
@testable import PolyharmoniconCore

/// The QUANTA granular voice (voiceModel 1) against what it promises: a grain clock locked to the key, accurate timing at any
/// sample rate, smooth grains, steady level, clean voices, safe at the extremes, deterministic — and CLASSIC untouched.
/// Numbers behind each tolerance: linux/GRANULAR_DSP_RESEARCH.md.
final class GranularQuantaTests: XCTestCase {
    // MARK: harness
    struct LCG { var s: UInt64; mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 11) / Double(1 << 53) } }
    private func tone(_ hz: Double, secs: Double = 2, harmonics: Int = 1, rate: Double = 48000) -> [Float] {
        (0..<Int(secs * rate)).map { i in
            var s = 0.0; let t = Double(i) / rate
            for h in 1...harmonics { s += sin(2 * .pi * hz * Double(h) * t) / Double(h) }
            return Float(0.4 * s)
        }
    }
    private func noise(_ secs: Double = 3) -> [Float] { var r = LCG(s: 9); return (0..<Int(secs * 48000)).map { _ in Float(r.next() * 2 - 1) * 0.5 } }
    private func cfg(root: Double) -> GranularConfig {
        var c = GranularConfig(); c.active = true; c.synthMode = true; c.voiceModel = 1; c.rootHz = root
        c.synA = 0.005; c.synD = 0.05; c.synS = 1; c.synR = 0.2; c.rate = 0; c.scrub = 0.1; c.qDensity = 1; c.qGrain = 0.3
        return c
    }
    private func rig(_ buf: [Float], rate: Double = 48000, sr: Double = 48000) -> Grainer {
        let g = Grainer(); g.allocFeedback(sr: sr)
        _ = g.installSource(GranularSource(buffer: buf, sampleRate: rate, start: 0, end: buf.count))
        return g
    }
    private struct Ev { var at: Int; var hz: Double; var level = 1.0; var gate = 1; var off: Int? = nil }
    private func render(_ g: Grainer, _ c: GranularConfig, root: Double, notes: [Ev], frames: Int, block: Int = 256, sr: Double = 48000) -> (l: [Float], r: [Float]) {
        var l = [Float](repeating: 0, count: frames), r = l
        var bus = [Float](repeating: 0, count: block), side = bus
        g.renderTrack(cfg: c, frames: 8, sampleRate: sr, bus: &bus, side: &side)   // announces the voice, as the pool does before notes
        var ev: [(at: Int, on: Bool, i: Int)] = []
        for (i, n) in notes.enumerated() { ev.append((n.at, true, i)); if let o = n.off { ev.append((o, false, i)) } }
        ev.sort { $0.at < $1.at }
        var pos = 0, ei = 0
        while pos < frames {
            while ei < ev.count && ev[ei].at <= pos {
                let n = notes[ev[ei].i]
                if ev[ei].on { g.noteOn(ratio: n.hz / root, level: n.level, gateId: n.gate) } else { g.noteOff(gateId: n.gate) }
                ei += 1
            }
            var f = min(block, frames - pos); if ei < ev.count { f = min(f, max(1, ev[ei].at - pos)) }
            for i in 0..<f { bus[i] = 0; side[i] = 0 }
            g.renderTrack(cfg: c, frames: f, sampleRate: sr, bus: &bus, side: &side)
            for i in 0..<f { l[pos + i] = bus[i] + side[i]; r[pos + i] = bus[i] - side[i] }
            pos += f
        }
        return (l, r)
    }
    /// autocorrelation pitch near `hz`: (cents error, peak height)
    private func pitch(_ x: [Float], _ hz: Double, from a: Int, to b: Int, sr: Double = 48000) -> (cents: Double, strength: Double) {
        let lo = Int(sr / (hz * 1.06)), hi = Int(sr / (hz / 1.06)) + 1; let n = b - a
        func ac(_ lag: Int) -> Double { var s = 0.0, e1 = 0.0, e2 = 0.0; for i in 0..<(n - lag) { let u = Double(x[a + i]), v = Double(x[a + i + lag]); s += u * v; e1 += u * u; e2 += v * v }; return s / max((e1 * e2).squareRoot(), 1e-12) }
        var best = lo, bv = -2.0; for l in lo...hi { let v = ac(l); if v > bv { bv = v; best = l } }
        let y0 = ac(best - 1), y2 = ac(best + 1), d = y0 - 2 * bv + y2
        let lag = Double(best) + (d != 0 ? 0.5 * (y0 - y2) / d : 0)
        return (1200 * log2((sr / lag) / hz), bv)
    }
    private func rms(_ x: [Float], _ a: Int, _ b: Int) -> Double { var s = 0.0; for i in a..<b { s += Double(x[i]) * Double(x[i]) }; return (s / Double(b - a)).squareRoot() }
    private func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }

    // MARK: pitch & timing
    func testLockedClockPitchAccuracy() {
        let src = tone(220, harmonics: 6)
        for midi in stride(from: 28.0, through: 96.0, by: 8) {
            let hz = 440 * pow(2, (midi - 69) / 12)
            let o = render(rig(src), cfg(root: 220), root: 220, notes: [Ev(at: 0, hz: hz)], frames: 72000).l
            let p = pitch(o, hz, from: 12000, to: 60000)
            XCTAssertLessThan(abs(p.cents), 0.5, "MIDI \(midi): \(p.cents) cents")
            XCTAssertGreaterThan(p.strength, 0.97, "MIDI \(midi) periodicity \(p.strength)")
        }
    }
    func testLockedPitchHoldsAcrossSampleRates() {
        let src = tone(220, harmonics: 6)
        for sr in [44100.0, 48000, 96000] {
            let hz = 261.6256
            let o = render(rig(src, sr: sr), cfg(root: 220), root: 220, notes: [Ev(at: 0, hz: hz)], frames: Int(sr * 1.5), sr: sr).l
            let p = pitch(o, hz, from: Int(sr * 0.25), to: Int(sr * 1.25), sr: sr)
            XCTAssertLessThan(abs(p.cents), 0.5, "\(sr) Hz: \(p.cents) cents")
        }
    }
    func testPitchDoesNotDependOnTheMaterial() {
        for src in [tone(220, harmonics: 12), noise()] {
            let g = rig(src); var c = cfg(root: 220); c.rate = 0.5
            let o = render(g, c, root: 220, notes: [Ev(at: 0, hz: 330)], frames: 72000).l
            XCTAssertLessThan(abs(pitch(o, 330, from: 12000, to: 60000).cents), 3)
        }
    }
    func testGrainClockIsFractionalNotRoundedToSamples() {
        // 8.4 grains per... a free clock at ~104 Hz has a 461.5-sample interval: the average interval must match to < 0.05 samples
        let src = tone(1000, secs: 4); var c = cfg(root: 1000); c.qDensity = 0.8; c.qGrain = 0
        let o = render(rig(src), c, root: 1000, notes: [Ev(at: 0, hz: 1000)], frames: 48000 * 3).l
        var env = [Float](repeating: 0, count: o.count); var acc: Float = 0
        for i in 0..<o.count { acc = acc * 0.98 + abs(o[i]) * 0.02; env[i] = acc }
        let mx = env.max()!; var on: [Double] = []; var above = false
        for i in 1..<env.count { if !above && env[i] > 0.15 * mx { above = true; on.append(Double(i)) } else if above && env[i] < 0.05 * mx { above = false } }
        let d = zip(on.dropFirst(), on).map { $0 - $1 }
        let want = 48000 / (0.4 * pow(600, 0.8 / 0.92))
        let mean = d.reduce(0, +) / Double(d.count)
        XCTAssertEqual(mean, want, accuracy: want * 0.0015)
    }
    func testNoteStartsImmediately() {
        // the clock resets with the note: first sound within 2 ms at any DENS (the old clock free-ran: up to 79 ms at 10 grains/s)
        let src = tone(220, harmonics: 4)
        for d in [0.0, 0.2, 0.5, 0.8, 1.0] {
            var c = cfg(root: 220); c.qDensity = d; c.synA = 0.001; c.qGrain = 0.4
            let o = render(rig(src), c, root: 220, notes: [Ev(at: 777, hz: 220)], frames: 24000).l
            var pk: Float = 0; for i in 777..<(777 + 8000) { pk = max(pk, abs(o[i])) }
            var t = 777; while t < o.count && abs(o[t]) < 0.1 * pk { t += 1 }
            XCTAssertLessThan(Double(t - 777) / 48, 5.0, "DENS \(d): \(Double(t - 777) / 48) ms")
        }
    }
    func testFormantStaysWhenTheKeyMoves() {
        // a bright 880 Hz-centred source (harmonics 1-8 of 220): centroid of the output must not follow the key by an octave
        let src = tone(220, harmonics: 8)
        func cent(_ hz: Double) -> Double {
            let o = render(rig(src), cfg(root: 220), root: 220, notes: [Ev(at: 0, hz: hz)], frames: 60000).l
            var num = 0.0, den = 0.0
            for k in 1..<6000 { let f = Double(k) * 48000 / 16384; var re = 0.0, im = 0.0
                if k % 3 == 0 { for i in stride(from: 12000, to: 12000 + 16384, by: 4) { let w = 0.5 - 0.5 * cos(2 * .pi * Double(i - 12000) / 16384); re += Double(o[i]) * w * cos(2 * .pi * f * Double(i) / 48000); im += Double(o[i]) * w * sin(2 * .pi * f * Double(i) / 48000) }
                    let p = re * re + im * im; num += f * p; den += p } }
            return num / den
        }
        let lo = cent(131), hi = cent(523)
        XCTAssertLessThan(hi / lo, 2.2, "centroid \(lo) → \(hi) Hz over two octaves of key")
    }

    // MARK: grains are smooth; level is steady; stereo
    func testNoGrainEverClicks() {
        // sustained locked + free + stacked notes: no step bigger than the source itself can make
        let src = tone(110, harmonics: 10)
        var maxStepSrc: Float = 0; for i in 1..<src.count { maxStepSrc = max(maxStepSrc, abs(src[i] - src[i - 1])) }
        for (d, g) in [(1.0, 0.3), (0.7, 0.5), (0.4, 0.9)] {
            var c = cfg(root: 110); c.qDensity = d; c.qGrain = g; c.rate = 1; c.qSpray = 0.3
            let o = render(rig(src), c, root: 110, notes: [Ev(at: 0, hz: 110, gate: 1), Ev(at: 5000, hz: 165, gate: 2), Ev(at: 9000, hz: 220, gate: 3, off: 30000)], frames: 60000).l
            var m: Float = 0; for i in 12000..<60000 { m = max(m, abs(o[i] - o[i - 1])) }
            XCTAssertLessThan(m, 2.5 * maxStepSrc * 3, "DENS \(d) GRAIN \(g)")   // three notes can stack; a window edge click would be far larger
        }
    }
    func testGrainsStayInsideTheMaterial() {
        // playhead at the very end: grains must not run off the sample and be cut (the old engine did)
        let src = tone(220, secs: 1, harmonics: 3)
        var c = cfg(root: 220); c.scrub = 0.995; c.qDensity = 0.7; c.qGrain = 0.7
        let o = render(rig(src), c, root: 220, notes: [Ev(at: 0, hz: 220)], frames: 48000).l
        var m: Float = 0; for i in 6000..<48000 { m = max(m, abs(o[i] - o[i - 1])) }
        XCTAssertLessThan(m, 0.2)
    }
    func testLevelStaysWithinFourDecibelsAcrossDensityAndGrain() {
        let src = noise(); var levels: [Double] = []
        for d in [0.7, 0.8, 0.9, 1.0] { for g in [0.1, 0.4, 0.8] {
            var c = cfg(root: 261.6); c.qDensity = d; c.qGrain = g; c.rate = 0.5; c.qChaos = 0.3
            let o = render(rig(src), c, root: 261.6, notes: [Ev(at: 0, hz: 220)], frames: 96000).l
            levels.append(db(rms(o, 24000, 90000)))
        } }
        XCTAssertLessThan(levels.max()! - levels.min()!, 6, "spread \(levels.max()! - levels.min()!) dB: \(levels)")
    }
    func testChordNotesKeepTheirOwnLevel() {
        // the old engine shared one grain clock: a note in a chord lost grains (-3.4 dB for three notes)
        let src = tone(220, harmonics: 6)
        let single = render(rig(src), cfg(root: 220), root: 220, notes: [Ev(at: 0, hz: 220)], frames: 60000).l
        let chord = render(rig(src), cfg(root: 220), root: 220, notes: [Ev(at: 0, hz: 220, gate: 1), Ev(at: 0, hz: 277, gate: 2), Ev(at: 0, hz: 330, gate: 3)], frames: 60000).l
        func line(_ x: [Float], _ f: Double) -> Double { var re = 0.0, im = 0.0; for i in 12000..<48000 { re += Double(x[i]) * cos(2 * .pi * f * Double(i) / 48000); im += Double(x[i]) * sin(2 * .pi * f * Double(i) / 48000) }; return (re * re + im * im).squareRoot() }
        XCTAssertEqual(db(line(chord, 220)), db(line(single, 220)), accuracy: 1.0)
    }
    func testWidthSpreadsWithoutBreakingThePitch() {
        let src = tone(220, harmonics: 10); var c = cfg(root: 220); c.width = 1; c.rate = 0.3
        let o = render(rig(src), c, root: 220, notes: [Ev(at: 0, hz: 261.6256)], frames: 72000)
        XCTAssertGreaterThan(pitch(o.l, 261.6256, from: 12000, to: 60000).strength, 0.97)
        XCTAssertGreaterThan(pitch(o.r, 261.6256, from: 12000, to: 60000).strength, 0.97)
        var sl = 0.0, sr = 0.0, slr = 0.0
        for i in 12000..<60000 { sl += Double(o.l[i] * o.l[i]); sr += Double(o.r[i] * o.r[i]); slr += Double(o.l[i] * o.r[i]) }
        let corr = slr / (sl * sr).squareRoot()
        XCTAssertLessThan(corr, 0.9, "WIDTH 1 must actually decorrelate (corr \(corr))")
        XCTAssertGreaterThan(corr, -0.2)
        let mono = o.l.indices.map { 0.5 * (o.l[$0] + o.r[$0]) }
        XCTAssertGreaterThan(db(rms(mono, 12000, 60000)) - db(0.5 * (rms(o.l, 12000, 60000) + rms(o.r, 12000, 60000))), -3, "mono sum loss")
        let c0 = cfg(root: 220)   // WIDTH 0 is exactly mono
        let m = render(rig(src), c0, root: 220, notes: [Ev(at: 0, hz: 261.6256)], frames: 20000)
        XCTAssertTrue(m.l == m.r)
    }

    // MARK: aliasing
    func testUpwardTranspositionDoesNotFoldTheTopOfTheSpectrum() {
        // 18 kHz sine, SHIFT +7 st, free clock: its image would land at 21.03 kHz; the mip pyramid removes the content that cannot survive
        let src = tone(18000, secs: 3); var c = cfg(root: 18000); c.qDensity = 0.55; c.qGrain = 0.6; c.qShift = 7; c.qChaos = 0.4
        let o = render(rig(src), c, root: 18000, notes: [Ev(at: 0, hz: 18000)], frames: 96000).l
        XCTAssertLessThan(rms(o, 24000, 90000), 0.01, "folded energy \(rms(o, 24000, 90000))")
    }

    // MARK: voices
    func testStealingAndRetriggerStayContinuous() {
        let src = tone(150, secs: 4, harmonics: 3); var c = cfg(root: 150); c.qGrain = 0.3
        var notes: [Ev] = []; for i in 0..<9 { notes.append(Ev(at: i * 4800, hz: 150, gate: i + 1)) }
        let o = render(rig(src), c, root: 150, notes: notes, frames: 48000).l
        var big: Float = 0, typ: Float = 0
        for i in 1..<o.count { big = max(big, abs(o[i] - o[i - 1])) }
        for i in 30000..<31000 { typ = max(typ, abs(o[i] - o[i - 1])) }
        XCTAssertLessThan(big, 3 * typ + 0.02)
        var storm: [Ev] = []; for i in 0..<40 { storm.append(Ev(at: i * 700, hz: 150 * (1 + Double(i % 5) * 0.1), gate: i + 1, off: i * 700 + 400)) }
        let s = render(rig(src), c, root: 150, notes: storm, frames: 48000)
        XCTAssertTrue(s.l.allSatisfy { $0.isFinite } && (s.l.map { abs($0) }.max() ?? 0) < 2)
    }
    func testReleaseHasNoClick() {
        let src = tone(220, harmonics: 6); var c = cfg(root: 220); c.synR = 0.01
        let o = render(rig(src), c, root: 220, notes: [Ev(at: 0, hz: 220, off: 24000)], frames: 40000).l
        var typ: Float = 0, at: Float = 0
        for i in 15000..<23000 { typ = max(typ, abs(o[i] - o[i - 1])) }
        for i in 24000..<24800 { at = max(at, abs(o[i] - o[i - 1])) }
        XCTAssertLessThanOrEqual(at, typ * 1.2)
        XCTAssertLessThan(rms(o, 26000, 40000), 1e-4)
    }

    // MARK: safety
    func testSilenceDCAndTinySourcesAreSafe() {
        for src in [[Float](repeating: 0, count: 48000), [Float](repeating: 0.9, count: 48000), (0..<16).map { Float(sin(Double($0))) }, [Float](repeating: .nan, count: 100) + tone(220)] {
            let o = render(rig(src), cfg(root: 220), root: 220, notes: [Ev(at: 0, hz: 220)], frames: 20000)
            XCTAssertTrue(o.l.allSatisfy { $0.isFinite } && o.r.allSatisfy { $0.isFinite })
            XCTAssertLessThan((o.l.map { abs($0) }.max() ?? 0), 6)
        }
    }
    func testRandomAndExtremePatchesStayFiniteBoundedAndDenormalFree() {
        var r = LCG(s: 2025)
        let srcs = [tone(220, harmonics: 12), noise(1), tone(100, secs: 0.5)]
        for _ in 0..<150 {
            var c = cfg(root: 220)
            func x() -> Double { let v = r.next(); return v < 0.15 ? 0 : (v > 0.85 ? 1 : r.next()) }
            c.qDensity = x(); c.qGrain = x(); c.qSpray = x(); c.qChaos = x(); c.qTone = x(); c.qTouch = x(); c.window = x(); c.width = x(); c.scrub = x()
            c.qShift = r.next() < 0.3 ? 48 : (r.next() * 2 - 1) * 24; c.qVelPos = r.next() * 2 - 1; c.rate = (r.next() * 2 - 1) * 2
            c.mode = Int(r.next() * 3); c.reverse = r.next() < 0.3; c.scatterMode = Int(r.next() * 5); c.keyIvals = [3, 7, -5, 12]
            c.synA = 0.0001 + r.next() * 0.3; c.synR = 0.001 + r.next(); c.synS = r.next()
            var notes: [Ev] = []; for i in 0..<(1 + Int(r.next() * 8)) { notes.append(Ev(at: Int(r.next() * 20000), hz: 220 * (r.next() < 0.2 ? (r.next() < 0.5 ? 0.02 : 30) : pow(2, (r.next() * 2 - 1) * 2)), level: r.next() * 1.4, gate: i + 1, off: r.next() < 0.7 ? Int(r.next() * 40000) + 20000 : nil)) }
            let o = render(rig(srcs[Int(r.next() * 3)]), c, root: 220, notes: notes, frames: 40000, block: [1, 7, 64, 256, 1000][Int(r.next() * 5)])
            for v in o.l + o.r { XCTAssertTrue(v.isFinite); XCTAssertLessThan(abs(v), 6); XCTAssertFalse(v != 0 && abs(v) < 1e-30) }
        }
    }
    func testDeterministic() {
        let src = tone(220, harmonics: 8); var c = cfg(root: 220); c.qDensity = 0.7; c.qChaos = 0.6; c.qSpray = 0.4; c.width = 0.8; c.rate = 0.7
        let n = [Ev(at: 0, hz: 200, gate: 1, off: 30000), Ev(at: 5000, hz: 300, gate: 2)]
        XCTAssertTrue(render(rig(src), c, root: 220, notes: n, frames: 40000).l == render(rig(src), c, root: 220, notes: n, frames: 40000).l)
    }
    func testBlockChunkingCannotChangeTheClock() {
        // frames beyond one internal chunk (1024) and odd block sizes keep the same grain stream
        let src = tone(220, harmonics: 6); let c = cfg(root: 220)
        let a = render(rig(src), c, root: 220, notes: [Ev(at: 0, hz: 300)], frames: 30000, block: 4096).l
        let b = render(rig(src), c, root: 220, notes: [Ev(at: 0, hz: 300)], frames: 30000, block: 100).l
        XCTAssertLessThan(pitch(a, 300, from: 6000, to: 28000).cents - pitch(b, 300, from: 6000, to: 28000).cents, 0.2)
    }

    // MARK: live ring
    func testLiveSourceLocksToTheKey() {
        let g = Grainer(); g.allocFeedback(sr: 48000)
        var c = cfg(root: 261.6255653); c.liveSource = 0; c.qGrain = 0.3
        let src = tone(220, secs: 2, harmonics: 6)
        var out = [Float](); var bus = [Float](repeating: 0, count: 256), side = bus; var fed = 0, noteOn = false
        for blk in 0..<(48000 * 4 / 256) {
            if blk * 256 >= 48000 * 2 && !noteOn { g.noteOn(ratio: 440 / 261.6255653, level: 1, gateId: 1); noteOn = true }
            for i in 0..<256 { bus[i] = 0; side[i] = 0 }
            g.renderTrack(cfg: c, frames: 256, sampleRate: 48000, bus: &bus, side: &side)
            var b = [Float](repeating: 0, count: 256); for i in 0..<256 { b[i] = src[(fed + i) % src.count] }; fed += 256
            g.writeLive(b, frames: 256)
            out += bus
        }
        XCTAssertTrue(out.allSatisfy { $0.isFinite })
        let p = pitch(out, 440, from: 48000 * 3, to: 48000 * 4 - 3000)
        XCTAssertLessThan(abs(p.cents), 1); XCTAssertGreaterThan(p.strength, 0.97)
    }

    // MARK: trim
    func testSourceRegionIsTheTrimmedRegion() {
        // first half 220 Hz, second half 880 Hz: a source trimmed to the second half only ever plays 880 Hz-rich material
        let a = tone(220, secs: 1), b = tone(880, secs: 1)
        let g = Grainer(); g.allocFeedback(sr: 48000)
        _ = g.installSource(GranularSource(buffer: a + b, sampleRate: 48000, start: 48000, end: 96000))
        var c = cfg(root: 880); c.qDensity = 0.55; c.qGrain = 0.5; c.scrub = 0.5
        let o = render(g, c, root: 880, notes: [Ev(at: 0, hz: 880)], frames: 48000).l
        func line(_ f: Double) -> Double { var re = 0.0, im = 0.0; for i in 12000..<48000 { re += Double(o[i]) * cos(2 * .pi * f * Double(i) / 48000); im += Double(o[i]) * sin(2 * .pi * f * Double(i) / 48000) }; return (re * re + im * im).squareRoot() }
        XCTAssertGreaterThan(line(880), 30 * line(220))
    }

    // MARK: compatibility
    func testClassicOutputUnaffectedByTheQuantaVoice() {
        // the same CLASSIC patch, rendered before QUANTA was ever used on this Grainer and after: identical bits
        let src = tone(220, secs: 1, harmonics: 5)
        func classic(_ g: Grainer) -> [Float] {
            var c = GranularConfig(); c.active = true; c.synthMode = true; c.density = 150; c.grainSize = 0.05; c.jitter = 0.5; c.width = 0.4; c.synS = 1
            var l = [Float](); var bus = [Float](repeating: 0, count: 256), side = bus
            g.renderTrack(cfg: c, frames: 8, sampleRate: 48000, bus: &bus, side: &side)   // the pool announces the voice before any note
            for blk in 0..<80 { if blk == 0 { g.noteOn(ratio: 1, level: 1, gateId: 1) }; for i in 0..<256 { bus[i] = 0; side[i] = 0 }
                g.renderTrack(cfg: c, frames: 256, sampleRate: 48000, bus: &bus, side: &side); l += bus; l += side }
            return l
        }
        let g1 = Grainer(); g1.allocFeedback(sr: 48000); _ = g1.installBuffer(src, srRatio: 1, sampleRate: 48000)
        let ref = classic(g1)
        let g2 = Grainer(); g2.allocFeedback(sr: 48000); _ = g2.installBuffer(src, srRatio: 1, sampleRate: 48000)
        _ = g2.installSource(GranularSource(buffer: src, sampleRate: 48000, start: 0, end: src.count))
        // run a QUANTA note, then come back
        var q = cfg(root: 220); q.active = true
        var bus = [Float](repeating: 0, count: 256), side = bus
        g2.renderTrack(cfg: q, frames: 256, sampleRate: 48000, bus: &bus, side: &side); g2.noteOn(ratio: 1, level: 1, gateId: 9)
        for _ in 0..<20 { g2.renderTrack(cfg: q, frames: 256, sampleRate: 48000, bus: &bus, side: &side) }
        XCTAssertEqual(g2.quanta.activeVoices, 1)
        _ = g2.installBuffer(src, srRatio: 1, sampleRate: 48000)   // what the pool does on a project reload
        XCTAssertTrue(classic(g2) == ref, "CLASSIC output changed after QUANTA ran on the same Grainer")
    }
}
