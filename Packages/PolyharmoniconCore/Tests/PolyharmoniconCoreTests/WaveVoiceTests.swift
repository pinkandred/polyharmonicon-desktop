import XCTest
@testable import PolyharmoniconCore

final class WaveVoiceTests: XCTestCase {
    private func table(_ id: Int) -> Wavetable { CuratedWavetables.build().first { $0.id == id }! }

    func testFactoryTablesAreDeterministicAndComplete() {
        let a = CuratedWavetables.build(), b = CuratedWavetables.build()
        XCTAssertEqual(a.map { $0.frames }, b.map { $0.frames }, "every launch must build the same tables (BUZZY used to be random)")
        XCTAssertEqual(a.filter { $0.id <= 16 }.count, 16)
        let set = a.filter { $0.id >= 17 && $0.id <= 28 }
        XCTAssertEqual(set.count, 12)
        for t in set {
            XCTAssertGreaterThanOrEqual(t.frames.count, 4, t.name)
            for f in t.frames {
                XCTAssertEqual(f.count, kWavetableFrameLen)
                XCTAssertEqual(Double(f.reduce(0, +)) / Double(f.count), 0, accuracy: 1e-4, "\(t.name) DC")
                XCTAssertEqual(Double(f.map { abs($0) }.max()!), 1, accuracy: 1e-5, "\(t.name) peak")
            }
        }
    }

    func testBankFramesAreLoudnessMatched() {
        for t in CuratedWavetables.build() where t.frames.count > 1 {
            var o = WaveBankOptions(); o.loudnessRefHz = 0          // plain RMS for this check
            let b = WaveBank(t, options: o)
            var rmsv: [Double] = []
            for f in 0..<b.frameCount {
                let c = b.cycle(level: 0, frame: f)
                rmsv.append((c.map { Double($0 * $0) }.reduce(0, +) / Double(c.count)).squareRoot())
            }
            for r in rmsv { XCTAssertEqual(r, o.targetRMS, accuracy: 0.004, "\(t.name)") }
        }
    }

    /// The old bank stepped in brightness at every octave boundary. The new one must not: brightness of a bright table
    /// changes smoothly while pitch moves in 1/24-octave steps.
    func testMipCrossfadeHasNoBrightnessStep() {
        let flat = Wavetable(id: -1, name: "flat", frames: [WavetableDSP.additiveFrame([Float](repeating: 1, count: 120)),
                                                             WavetableDSP.additiveFrame([Float](repeating: 1, count: 120))],
                             isCurated: true, dateDrawn: nil)
        var o = WaveBankOptions(); o.flatLoudness = false; o.alignPhase = false; o.levelsPerOctave = 4
        let b = WaveBank(flat, options: o)
        var prev = 0.0, worst = 0.0
        var f = 60.0
        while f < 2400 {
            // centroid of the harmonics present (DFT of one rendered cycle)
            let n = 2048
            let cyc = (0..<n).map { b.sample(phase: Double($0) / Double(n), scan: 0, freq: f) }
            var num = 0.0, den = 0.0
            for k in 1..<200 where Double(k) * f < 20000 {
                var re = 0.0, im = 0.0
                for i in 0..<n { let a = 2 * Double.pi * Double(k * i) / Double(n); re += Double(cyc[i]) * cos(a); im += Double(cyc[i]) * sin(a) }
                let p = re * re + im * im
                num += Double(k) * f * p; den += p
            }
            let c = 20 * log10(num / den)
            if prev != 0 { worst = max(worst, abs(c - prev)) }
            prev = c
            f *= pow(2, 1.0 / 24)
        }
        // a 1/24 octave move of an ideal truncation changes the centroid by up to ~0.6 dB when a harmonic drops out; 2.2 dB
        // would be a level step (the old bank measured 3.4 dB and more here)
        XCTAssertLessThan(worst, 2.2)
    }

    private func state(_ bank: WaveBank, freq: Double) -> SubState {
        var s = SubState()
        var p = SubOscParams(); p.oscType = 1; p.voiceModel = 2; p.wb = bank; p.scan = 0.5; p.decay = 0.5
        s.p = p; s.freq = freq; s.noteVel = 0.8
        WaveVoice.noteOn(&s, side1: 0.31, side2: 0.67)
        return s
    }
    private func run(_ s0: SubState, _ n: Int, sr: Double = 48000, update: ((Int, inout SubState) -> Void)? = nil) -> [Float] {
        var s = s0
        var out = [Float](), o = [Float](repeating: 0, count: 256), sd = o
        var i = 0
        while i < n {
            update?(i, &s)
            _ = WaveVoice.render(&s, frames: 256, sr: sr, elapsed: Double(i) / sr, out: &o, side: &sd)
            out += o; i += 256
        }
        return out
    }

    func testTuningIsExactAtEverySampleRate() {
        let b = WaveBank(table(1))
        for sr in [44100.0, 48000.0, 96000.0] {
            for hz in [55.0, 440.0, 3520.0] {
                var s = state(b, freq: hz)
                s.wvLive.scan = 0; s.wv.scanSm = 0; s.wv.prevScan = -1
                let n = Int(sr) / 2 / 256 * 256
                let x = run(s, n, sr: sr)
                var first = -1.0, last = 0.0, count = 0
                for i in 1..<x.count where x[i - 1] < 0 && x[i] >= 0 {
                    let t = Double(i - 1) + Double(-x[i - 1]) / Double(x[i] - x[i - 1])
                    if first < 0 { first = t } else { count += 1 }; last = t
                }
                let measured = Double(count) / ((last - first) / sr)
                XCTAssertEqual(1200 * log2(measured / hz), 0, accuracy: 0.05, "\(hz) Hz at \(sr)")
            }
        }
    }

    func testStartsAtPhaseZeroEveryNote() {
        let b = WaveBank(table(2))
        let a = run(state(b, freq: 220), 512), c = run(state(b, freq: 220), 512)
        XCTAssertEqual(a, c)
        XCTAssertEqual(Double(a[0]), 0, accuracy: 0.02, "note starts at a zero crossing (sine-series table)")
    }

    func testSilenceWithoutTable() {
        var s = SubState(); s.freq = 220
        let x = run(s, 512)
        XCTAssertEqual(x.map { abs($0) }.max(), 0)
    }

    func testLiveScanMovesAHeldNoteWithoutClicking() {
        let probe = WaveBank(Wavetable(id: -9, name: "probe", frames: [WavetableDSP.additiveFrame([1]), WavetableDSP.additiveFrame([0, 0, 1])],
                                       isCurated: true, dateDrawn: nil), options: { var o = WaveBankOptions(); o.flatLoudness = false; o.alignPhase = false; return o }())
        var s = state(probe, freq: 1000)
        s.wvLive.scan = 0; s.wv.scanSm = 0; s.wv.prevScan = -1
        let x = run(s, 24000) { i, st in st.wvLive.scan = i > 12000 ? 1 : 0 }        // a hard jump of the panel position
        // before: H1 only, after: H3 only — and the change is a glide, not a step
        let early = x[8000..<9000].map { abs($0) }.max()!, late = x[20000..<21000].map { abs($0) }.max()!
        XCTAssertEqual(Double(early), WaveVoice.outGain, accuracy: 0.05); XCTAssertEqual(Double(late), WaveVoice.outGain, accuracy: 0.05)
        var worstStep: Float = 0
        for i in 1..<x.count { worstStep = max(worstStep, abs(x[i] - x[i - 1])) }
        XCTAssertLessThan(Double(worstStep), 0.55, "a hard jump of the position must not click (steepest step of the H3 frame is 0.39 × outGain)")
    }

    func testSlamStaysFinite() {
        let b = WaveBank(table(13))
        var seed: UInt64 = 5
        func r() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
        var s = state(b, freq: 123)
        let x = run(s, 48000) { _, st in
            st.wvLive.scan = r() * 5 - 2; st.wvLive.unison = r() * 3; st.wvLive.motion = r() * 6 - 3
            st.wvLive.motionHz = r() * 2000; st.wvLive.motionRatio = r() < 0.3 ? 8 : 0
            st.wvLive.scanEnv = r() * 4 - 2; st.wvLive.character = r() * 2
        }
        _ = s; s = SubState()
        XCTAssertEqual(x.filter { !$0.isFinite }.count, 0)
        XCTAssertLessThan(Double(x.map { abs($0) }.max()!), 8)
    }

    func testClassicVoiceIsUntouchedByTheNewVoice() {
        // a classic WAVE note must render the same bits whether or not WaveBank/WaveVoice exist: hash of a fixed render
        let pool = VoicePool(maxVoices: 16); pool.sampleRate = 48000
        pool.setMorph([Float](repeating: 0.4, count: 8))
        var out = [Float]()
        pool.labPreFXTap = { t, bus in if t == 0 { out.append(contentsOf: bus) } }
        var p = SubOscParams(); p.oscType = 1; p.wt = WavetableData(table(2)); p.scan = 0.4; p.unison = 0.5; p.wtMotion = 0.6; p.wtMotionHz = 2.5
        pool.queue(TriggerReq(freq: 130.8, level: 0.8, track: 0, p1: p, p2: p, gateId: 1))
        var l = [Float](repeating: 0, count: 256), rr = l
        for _ in 0..<60 { pool.render(left: &l, right: &rr, frames: 256) }
        var h: UInt64 = 0xcbf29ce484222325
        for v in out { h = (h ^ UInt64(v.bitPattern)) &* 0x100000001b3 }
        XCTAssertEqual(String(h, radix: 16), WaveVoiceTests.classicReference)
    }
    static let classicReference = "25365ada946a892b"   // same bits from a core with every FLOW hook removed (wave_lab/classic_hash_check.sh)
}
