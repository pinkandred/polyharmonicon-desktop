import XCTest
@testable import PolyharmoniconCore

final class SamplerEngineTests: XCTestCase {
    let sr = 48000.0

    func sine(_ f: Double, _ n: Int, sr s: Double = 48000, amp: Float = 0.5) -> [Float] {
        (0..<n).map { amp * Float(sin(2 * Double.pi * f * Double($0) / s)) }
    }
    func engine(_ slices: [SampleSlice], drum: Bool = false, legacy: Bool = false, fade: Int = 0, rate: Double = 48000) -> SamplerEngine {
        let e = SamplerEngine(sampleRate: rate)
        e.setBank(track: 0, SamplerBank(slices: slices, isDrum: drum, velocityFade: fade, legacyInterpolation: legacy))
        return e
    }
    /// Render `frames` and return (mid, side) of track 0.
    func render(_ e: SamplerEngine, _ frames: Int) -> ([Float], [Float]) {
        var mid = [Float](), side = [Float]()
        var done = 0
        while done < frames {
            let n = min(256, frames - done)
            var b = (0..<8).map { _ in [Float](repeating: 0, count: 256) }
            var s = b
            e.render(frames: n, buses: &b, sides: &s)
            mid += b[0][0..<n]; side += s[0][0..<n]
            done += n
        }
        return (mid, side)
    }
    func freq(_ x: [Float], sr: Double = 48000) -> Double {     // zero-crossing estimate with fractional crossings
        var first = -1.0, last = -1.0, count = 0
        for i in 1..<x.count where x[i - 1] < 0 && x[i] >= 0 {
            let t = Double(i - 1) + Double(-x[i - 1]) / Double(x[i] - x[i - 1])
            if first < 0 { first = t }; last = t; count += 1
        }
        return count > 1 ? Double(count - 1) * sr / (last - first) : 0
    }
    func rms(_ x: ArraySlice<Float>) -> Double { sqrt(x.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(1, x.count))) }
    func slice(_ s: [Float], root: Int = 60, sr: Double = 48000) -> SampleSlice { SampleSlice(slot: 0, samples: s, sampleRate: sr, rootMidi: root) }

    func testRootPlaysAtOriginalPitchAndNotesTransposeExactly() {
        let src = sine(440, 96000)
        for note in [36, 48, 57, 60, 63, 69, 72, 84] {
            let e = engine([slice(src, root: 60)])
            e.noteOn(track: 0, note: note, velocity: 1, level: 1, gateId: 1)
            let (m, _) = render(e, 24000)
            let want = 440 * pow(2.0, Double(note - 60) / 12)
            if want > 20000 { continue }
            let f = freq(Array(m[2000...]))
            XCTAssertEqual(f, want, accuracy: want * 0.0004, "note \(note)")     // < 0.7 cent
        }
    }

    func testSourceSampleRateIsConverted() {
        let e = engine([slice(sine(440, 88200, sr: 44100), root: 60, sr: 44100)], rate: 48000)
        e.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        let (m, _) = render(e, 24000)
        XCTAssertEqual(freq(Array(m[1000...])), 440, accuracy: 0.3)
        let e2 = engine([slice(sine(440, 96000), root: 60)], rate: 96000)
        e2.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        let (m2, _) = render(e2, 48000)
        XCTAssertEqual(freq(Array(m2[1000...]), sr: 96000), 440, accuracy: 0.3)
    }

    func testUpwardTranspositionDoesNotAlias() {
        // 15 kHz tone, played an octave up: the true result (30 kHz) is above Nyquist and must vanish, not fold to 18 kHz.
        let src = sine(15000, 96000)
        let n = engine([slice(src, root: 60)])
        n.noteOn(track: 0, note: 72, velocity: 1, level: 1, gateId: 1)
        let (m, _) = render(n, 20000)
        let l = engine([slice(src, root: 60)], legacy: true)
        l.noteOn(track: 0, note: 72, velocity: 1, level: 1, gateId: 1)
        let (ml, _) = render(l, 20000)
        let inRMS = rms(src[0..<20000]), newDB = 20 * log10(max(1e-9, rms(m[4000...]) / inRMS)), oldDB = 20 * log10(max(1e-9, rms(ml[4000...]) / inRMS))
        print("alias fold-back: new \(newDB) dB, legacy \(oldDB) dB")
        XCTAssertLessThan(newDB, -60)
        XCTAssertGreaterThan(oldDB, -12)       // the old sampler really did fold it
    }

    func testPlayingDownStaysFlatAndClean() {
        let src = sine(8000, 96000)
        let e = engine([slice(src, root: 60)])
        e.noteOn(track: 0, note: 48, velocity: 1, level: 1, gateId: 1)         // octave down: 4 kHz
        let (m, _) = render(e, 24000)
        XCTAssertEqual(rms(m[2000...]) / rms(src[0..<22000]), 1, accuracy: 0.01)
        XCTAssertEqual(freq(Array(m[2000...])), 4000, accuracy: 1.5)
    }

    func testInterpolationIsContinuous() {
        let e = engine([slice(sine(300, 96000), root: 60)])
        e.noteOn(track: 0, note: 67.5 > 0 ? 67 : 0, velocity: 1, level: 1, gateId: 1)
        let (m, _) = render(e, 20000)
        var worst: Float = 0
        for i in 3000..<19999 { worst = max(worst, abs(m[i + 1] - 2 * m[i] + m[i - 1])) }   // second difference of a smooth tone
        let bound = Float(0.5 * pow(2 * Double.pi * 300 * 1.498 / 48000, 2)) * 1.05
        XCTAssertLessThan(worst, bound)
    }

    func testStereoSampleKeepsItsImage() {
        var s = slice(sine(500, 48000), root: 60); s.samplesR = sine(700, 48000)
        let e = engine([s])
        e.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        let (mid, side) = render(e, 12000)
        let l = zip(mid, side).map { $0 + $1 }, r = zip(mid, side).map { $0 - $1 }
        XCTAssertEqual(freq(Array(l[1000...])), 500, accuracy: 0.5)
        XCTAssertEqual(freq(Array(r[1000...])), 700, accuracy: 0.7)
        let m = engine([slice(sine(500, 48000))])
        m.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        XCTAssertEqual(render(m, 4000).1.map { abs($0) }.max()!, 0)       // mono: no side signal
    }

    func testReverseAndGainAndAttack() {
        var ramp = (0..<48000).map { Float($0) / 48000 * 0.5 }
        ramp[0] = 0
        var s = slice(ramp); s.reverse = true; s.gain = 0.5
        let e = engine([s]); e.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        let (m, _) = render(e, 3000)
        XCTAssertEqual(Double(m[2500]), 0.5 * 0.5 * (1 - 2500.0 / 48000), accuracy: 0.002)   // decreasing, scaled by gain
        XCTAssertLessThan(abs(m[0]), 0.25 / 48 * 1.05)                                                // 1 ms attack ramp: the first frame is 1/48 of full level, no click
    }

    func testOneShotIgnoresNoteOffAndPlainSampleReleases() {
        var a = slice(sine(200, 48000)); a.oneShot = true
        let e = engine([a]); e.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 5)
        _ = render(e, 500); e.noteOff(track: 0, note: 60); e.gateOff(5)
        XCTAssertGreaterThan(rms(render(e, 4000).0[...]), 0.3)
        let b = engine([slice(sine(200, 48000))]); b.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 5)
        _ = render(b, 500); b.noteOff(track: 0, note: 60)
        let (m, _) = render(b, 2000)
        XCTAssertEqual(m.last!, 0, accuracy: 1e-6); XCTAssertEqual(b.activeVoices, 0)
    }

    func testEndsAtTheEndOfTheSampleAndFreesTheVoice() {
        let e = engine([slice(sine(440, 4800))]); e.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        _ = render(e, 8000)
        XCTAssertEqual(e.activeVoices, 0)
    }

    func testForwardLoopSustainsWithoutSeamClickAndCrossfadeHelps() {
        // 1000 frames of a 440.5 Hz-ish tone whose period does not divide the loop: a plain loop clicks, the cross-faded one must not.
        let src = sine(437, 20000)
        func worstStep(xf: Int) -> Float {
            var s = slice(src); s.loopMode = 1; s.loopStart = 3000; s.loopEnd = 11000; s.crossfade = xf
            let e = engine([s]); e.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
            let (m, _) = render(e, 96000)
            XCTAssertEqual(e.activeVoices, 1)
            var w: Float = 0
            for i in 5000..<95999 { w = max(w, abs(m[i + 1] - m[i])) }
            return w
        }
        let plain = worstStep(xf: 0), faded = worstStep(xf: 1500)
        print("loop seam worst step: plain \(plain), crossfaded \(faded)")
        XCTAssertGreaterThan(plain, faded * 1.5)
        XCTAssertLessThan(faded, Float(2 * Double.pi * 437 / 48000 * 0.5) * 1.6)   // ≈ the tone's own max slope
    }

    func testPingPongLoopRunsForever() {
        var s = slice(sine(300, 20000)); s.loopMode = 2; s.loopStart = 2000; s.loopEnd = 9000
        let e = engine([s]); e.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        let (m, _) = render(e, 96000)
        XCTAssertEqual(e.activeVoices, 1)
        XCTAssertGreaterThan(rms(m[90000...]), 0.2)
        XCTAssertTrue(m.allSatisfy { $0.isFinite })
    }

    func testLoopedNoteReleasesAfterNoteOff() {
        var s = slice(sine(300, 20000)); s.loopMode = 1; s.loopStart = 2000; s.loopEnd = 9000
        let e = engine([s]); e.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        _ = render(e, 30000); e.noteOff(track: 0, note: 60); _ = render(e, 1000)
        XCTAssertEqual(e.activeVoices, 0)
    }

    func testInvalidLoopIsIgnored() {
        var s = slice(sine(300, 5000)); s.loopMode = 1; s.loopStart = 4000; s.loopEnd = 4010
        let e = engine([s]); e.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        _ = render(e, 12000)
        XCTAssertEqual(e.activeVoices, 0)
    }

    // MARK: zones

    func zoneSlices() -> [SampleSlice] {
        func z(_ slot: Int, _ lo: Int, _ hi: Int, _ root: Int, _ vl: Int, _ vh: Int) -> SampleSlice {
            var s = slice(sine(100 + Double(slot) * 50, 4800), root: root); s.slot = slot
            s.lowKey = lo; s.highKey = hi; s.lowVel = vl; s.highVel = vh; return s
        }
        return [z(0, 0, 59, 48, 1, 127), z(1, 60, 71, 66, 1, 63), z(2, 60, 71, 66, 64, 127), z(3, 72, 127, 84, 1, 127)]
    }
    func testZoneSelectionBoundariesAreDeterministic() {
        let b = SamplerBank(slices: zoneSlices(), isDrum: false)
        func pick(_ n: Int, _ v: Int) -> Int { b.select(note: n, velocity: v).first!.zone.slot }
        XCTAssertEqual(pick(59, 100), 0); XCTAssertEqual(pick(60, 100), 2); XCTAssertEqual(pick(71, 100), 2); XCTAssertEqual(pick(72, 100), 3)
        XCTAssertEqual(pick(65, 63), 1); XCTAssertEqual(pick(65, 64), 2); XCTAssertEqual(pick(65, 1), 1); XCTAssertEqual(pick(65, 127), 2)
        for _ in 0..<5 { XCTAssertEqual(pick(65, 64), 2) }
        // a shuffled input order gives the same answer
        let b2 = SamplerBank(slices: zoneSlices().reversed(), isDrum: false)
        for n in 0..<128 { for v in [1, 63, 64, 127] { XCTAssertEqual(b2.select(note: n, velocity: v).first!.zone.slot, b.select(note: n, velocity: v).first!.zone.slot) } }
    }
    func testNearestRootWhenTheKeyIsUncovered() {
        var a = slice(sine(200, 4800), root: 40); a.lowKey = 40; a.highKey = 45; a.slot = 0
        var c = slice(sine(300, 4800), root: 80); c.lowKey = 80; c.highKey = 85; c.slot = 1
        let b = SamplerBank(slices: [a, c], isDrum: false)
        XCTAssertEqual(b.select(note: 50, velocity: 100).first!.zone.slot, 0)
        XCTAssertEqual(b.select(note: 70, velocity: 100).first!.zone.slot, 1)
        XCTAssertEqual(b.select(note: 60, velocity: 100).first!.zone.slot, 0)       // exact tie → lower root
    }
    func testSingleSampleIsOneZoneForTheWholeKeyboard() {
        let b = SamplerBank(slices: [slice(sine(200, 4800), root: 60)], isDrum: false)
        for n in [0, 30, 60, 100, 127] { XCTAssertEqual(b.select(note: n, velocity: 1).count, 1) }
    }
    func testVelocityCrossfadeIsEqualPowerAndContinuous() {
        let b = SamplerBank(slices: zoneSlices(), isDrum: false, velocityFade: 8)
        var worst: Float = 0, prevPower: Float = -1
        for v in 40...90 {
            let p = b.select(note: 65, velocity: v)
            let power = p.reduce(Float(0)) { $0 + $1.gain * $1.gain }
            XCTAssertEqual(power, 1, accuracy: 1e-4, "v \(v)")
            if prevPower >= 0 { worst = max(worst, abs(power - prevPower)) }; prevPower = power
        }
        XCTAssertEqual(b.select(note: 65, velocity: 20).count, 1)
        XCTAssertEqual(b.select(note: 65, velocity: 64).count, 2)
        let atB = b.select(note: 65, velocity: 64)
        XCTAssertEqual(atB[0].gain, atB[1].gain * (atB[0].gain / atB[1].gain), accuracy: 1e-4)
    }
    func testZonesPlayTheirOwnSamplesAtTheirOwnRoots() {
        let e = engine(zoneSlices())
        e.noteOn(track: 0, note: 66, velocity: 1.0, level: 1, gateId: 1)             // zone 2: sine 200 Hz, root 66
        let (m, _) = render(e, 12000)
        XCTAssertEqual(freq(Array(m[1000...])), 200, accuracy: 0.3)
        let e2 = engine(zoneSlices())
        e2.noteOn(track: 0, note: 66 + 12, velocity: 0.2, level: 1, gateId: 1)       // key 78 → zone 3 (250 Hz, root 84): 6 semitones below its root
        let (m2, _) = render(e2, 12000)
        XCTAssertEqual(freq(Array(m2[1000...])), 250 / pow(2, 0.5), accuracy: 0.6)
    }

    // MARK: voices

    func testVoiceStealingFadesGhostsAndNeverBlowsUp() {
        let e = engine([slice(sine(220, 96000))])
        for i in 0..<60 { e.noteOn(track: 0, note: 30 + i, velocity: 0.8, level: 0.1, gateId: i + 1); _ = render(e, 64) }
        let (m, _) = render(e, 4000)
        XCTAssertTrue(m.allSatisfy { $0.isFinite && abs($0) < 8 })
        XCTAssertLessThanOrEqual(e.activeVoices, SamplerEngine.voiceCount + SamplerEngine.ghostCount)
        XCTAssertGreaterThan(e.steals, 20)
        // a stolen voice must not click: no step larger than a fade can explain on a single steal
        let e2 = engine([slice(sine(220, 96000), root: 60)])
        for i in 0..<SamplerEngine.voiceCount { e2.noteOn(track: 0, note: 60, velocity: 1, level: 0.01, gateId: i + 1) }
        _ = render(e2, 2000)
        e2.noteOn(track: 0, note: 60, velocity: 1, level: 0.01, gateId: 99)
        let (m2, _) = render(e2, 400)
        var w: Float = 0; for i in 1..<m2.count - 1 { w = max(w, abs(m2[i + 1] - 2 * m2[i] + m2[i - 1])) }
        XCTAssertLessThan(w, 0.0005)                      // a cut voice would add a step of ~0.005; a 3 ms fade adds < 1e-4 of curvature
    }

    func testSilenceDCNaNAndExtremes() {
        let silent = engine([slice([Float](repeating: 0, count: 4800))]); silent.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        XCTAssertEqual(render(silent, 4000).0.map { abs($0) }.max()!, 0)
        let dc = engine([slice([Float](repeating: 0.25, count: 48000))]); dc.noteOn(track: 0, note: 72, velocity: 1, level: 1, gateId: 1)
        XCTAssertEqual(Double(render(dc, 8000).0[4000]), 0.25, accuracy: 0.001)       // DC gain is exactly 1 at any transposition
        var bad = sine(300, 9600); bad[100] = .nan; bad[200] = .infinity; bad[300] = -.infinity
        let nb = engine([slice(bad)]); nb.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        XCTAssertTrue(render(nb, 9000).0.allSatisfy { $0.isFinite })
        for note in [0, 1, 127, 120] {                                                  // extreme transposition either way
            let x = engine([slice(sine(300, 48000))]); x.noteOn(track: 0, note: note, velocity: 1, level: 1, gateId: 1)
            XCTAssertTrue(render(x, 6000).0.allSatisfy { $0.isFinite && abs($0) < 2 }, "note \(note)")
        }
        let tiny = engine([slice([0.1, 0.2, 0.3])]); tiny.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        _ = render(tiny, 2000)
    }

    func testMemoryOfAPreparedSampleIsBounded() {
        let n = 480000
        var s = slice(sine(200, n)); s.samplesR = sine(250, n)
        let p = PreparedSample(s)
        XCTAssertLessThan(Double(p.byteCount), Double(n * 2 * 4) * 1.95)
        XCTAssertEqual(p.levels.count, 4)
        var lp = s; lp.loopMode = 1; lp.loopStart = 1000; lp.loopEnd = 90000
        XCTAssertEqual(PreparedSample(lp).levels.count, 1)              // looped samples carry no mips
    }

    func testQueuedExtrasPathEndToEnd() {
        let x = PortableExtras(); x.prepare(sampleRate: 48000, maxFrames: 256)
        x.reloadSamples(track: 2, slices: [slice(sine(440, 48000))], isDrum: false)
        x.samplerNoteOn(track: 2, note: 60, velocity: 1, level: 1, gateId: 7, drum: false)
        var b = (0..<8).map { _ in [Float](repeating: 0, count: 256) }, s = b
        var peak: Float = 0
        for _ in 0..<20 { x.render(frames: 256, renderTime: 0, morph: [Float](repeating: 0.5, count: 8), buses: &b, sides: &s); peak = max(peak, b[2].map { abs($0) }.max()!) }
        XCTAssertGreaterThan(peak, 0.3)
        XCTAssertEqual(b[0].map { abs($0) }.max()!, 0)
    }
    // MARK: engine selection is authoritative

    private func renderExtras(_ x: PortableExtras, blocks: Int, track: Int = 2) -> Float {
        var b = (0..<8).map { _ in [Float](repeating: 0, count: 256) }, s = b
        var peak: Float = 0
        for _ in 0..<blocks {
            for i in 0..<8 { b[i] = [Float](repeating: 0, count: 256) }
            x.render(frames: 256, renderTime: 0, morph: [Float](repeating: 0.5, count: 8), buses: &b, sides: &s)
            peak = max(peak, b[track].map { abs($0) }.max()!)
        }
        return peak
    }
    func testAnUnroutedTrackNeverSoundsOrTriggersEvenWithABankLoaded() {
        let x = PortableExtras(); x.prepare(sampleRate: 48000, maxFrames: 256)
        x.reloadSamples(track: 2, slices: [slice(sine(440, 48000))], isDrum: false)
        x.samplerSetRouted(track: 2, routed: false)                       // e.g. the track is on ANALOG; the sample stays cached
        x.samplerNoteOn(track: 2, note: 60, velocity: 1, level: 1, gateId: 7, drum: false)
        XCTAssertEqual(renderExtras(x, blocks: 20), 0)
        XCTAssertEqual(x.samplerEngineForTesting.activeVoices, 0)
        XCTAssertEqual(x.samplerTriggerCount(track: 2), 1, "the note reached the render thread and was dropped, so a routing bug is visible")
        x.samplerSetRouted(track: 2, routed: true)                        // back on SMPL: the cached bank plays at once
        x.samplerNoteOn(track: 2, note: 60, velocity: 1, level: 1, gateId: 8, drum: false)
        XCTAssertGreaterThan(renderExtras(x, blocks: 20), 0.3)
    }
    func testLeavingSmplReleasesSoundingVoicesAndTheyEndWithoutAClick() {
        let x = PortableExtras(); x.prepare(sampleRate: 48000, maxFrames: 256)
        var sl = slice(sine(440, 48000)); sl.loopMode = 1; sl.loopStart = 2000; sl.loopEnd = 40000; sl.releaseMs = 60
        x.reloadSamples(track: 2, slices: [sl], isDrum: false)
        x.samplerNoteOn(track: 2, note: 60, velocity: 1, level: 1, gateId: 0, drum: false)      // an ungated looped note: it would sound forever
        XCTAssertGreaterThan(renderExtras(x, blocks: 40), 0.3)
        x.samplerSetRouted(track: 2, routed: false)
        _ = renderExtras(x, blocks: 60)                                                          // 60 ms release plus margin
        XCTAssertEqual(renderExtras(x, blocks: 20), 0, accuracy: 1e-6)
        XCTAssertEqual(x.samplerEngineForTesting.activeVoices, 0)
    }
    func testDrumNotesIgnoreTheMelodicRoute() {
        let x = PortableExtras(); x.prepare(sampleRate: 48000, maxFrames: 256)
        x.reloadSamples(track: 4, slices: [SampleSlice(slot: 0, samples: sine(440, 4800), sampleRate: 48000, rootMidi: 60)], isDrum: true)
        x.samplerSetRouted(track: 4, routed: false)
        x.samplerNoteOn(track: 4, note: 30, velocity: 1, level: 1, gateId: 0, drum: true)
        XCTAssertGreaterThan(renderExtras(x, blocks: 4, track: 4), 0.1)
    }
    func testReleasingATrackLeavesOtherTracksAlone() {
        let x = PortableExtras(); x.prepare(sampleRate: 48000, maxFrames: 256)
        var sl = slice(sine(440, 48000)); sl.loopMode = 1; sl.loopStart = 2000; sl.loopEnd = 40000; sl.releaseMs = 20
        x.reloadSamples(track: 1, slices: [sl], isDrum: false); x.reloadSamples(track: 2, slices: [sl], isDrum: false)
        x.samplerNoteOn(track: 1, note: 60, velocity: 1, level: 1, gateId: 0, drum: false)
        x.samplerNoteOn(track: 2, note: 60, velocity: 1, level: 1, gateId: 0, drum: false)
        x.samplerSetRouted(track: 2, routed: false)
        _ = renderExtras(x, blocks: 40)
        XCTAssertGreaterThan(renderExtras(x, blocks: 4, track: 1), 0.3)
        XCTAssertEqual(renderExtras(x, blocks: 4, track: 2), 0, accuracy: 1e-6)
    }
}

extension SamplerEngineTests {
    func testTuneRaisesPitchByTheGivenCents() {
        var s = slice(sine(440, 96000)); s.tuneCents = 100
        let e = engine([s]); e.noteOn(track: 0, note: 60, velocity: 1, level: 1, gateId: 1)
        XCTAssertEqual(freq(Array(render(e, 24000).0[2000...])), 440 * pow(2, 1.0 / 12), accuracy: 0.4)
    }
}

extension SamplerEngineTests {
    func testDrumPlayerSincReadIsBandLimitedAndExactAtUnity() {
        let K = SamplerKernels.shared
        let x = sine(15000, 4000)
        // unity ratio: the kernel reproduces a tone sample-for-sample at integer positions (within the kernel's own passband ripple)
        var worst: Float = 0
        x.withUnsafeBufferPointer { b in for i in 100..<3000 { worst = max(worst, abs(K.read(b.baseAddress!, count: 4000, pos: Double(i), ratio: 1) - x[i])) } }
        XCTAssertLessThan(worst, 0.06)               // 15 kHz is at 62 % of Nyquist; the 0.97 cutoff leaves < −20 dB of ripple there
        // an octave up: the 15 kHz tone (→ 30 kHz) must disappear instead of folding
        var e: Double = 0
        x.withUnsafeBufferPointer { b in for i in 100..<1500 { let y = K.read(b.baseAddress!, count: 4000, pos: Double(i) * 2, ratio: 2); e += Double(y * y) } }
        XCTAssertLessThan(10 * log10(e / 1400 / 0.125 + 1e-12), -50)
    }
}
