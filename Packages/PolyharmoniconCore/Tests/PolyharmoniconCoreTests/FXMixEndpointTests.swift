import XCTest
@testable import PolyharmoniconCore

/// GLOBAL RULE: for every effect with a MIX control, MIX 0 = dry only and MIX 100 = wet only — zero dry bleed.
/// Found 2026-10: the stereo SIDE component of a track (SPREAD, unison width, drum pans, FM spread, granular scatter) was added AFTER the
/// effect chain, i.e. dry, so any note with width leaked its dry sound at MIX 100. It now enters the chain with the mid.
final class FXMixEndpointTests: XCTestCase {
    static let reverbs = ["hall2", "plate2", "spring2", "shimmer2", "hall", "plate", "spring", "shimmer"]
    static let delays = ["tape2", "multitap2", "slap2", "reverse2", "pitch2", "gran2", "pingpong", "slapback", "multitap"]
    static let distortions = ["soft", "tapesat", "waveshaper", "fuzz"]
    /// The DISTORTION family (TAPE SAT / DISTORTION / FUZZ; BIT CRUSH is the fourth mode, tested with the crushers): linear crossfade (dry·(1−m) + wet·m), the dry delayed by the oversampler's latency.
    static let distortionFamily = ["tapesat2", "dist2", "fuzz2"]
    static let crushers = ["sampleonly", "bitonly", "both", "lofisat"]

    func slot(_ type: String, _ mode: String, _ over: [String: Double] = [:]) -> FXSlotConfig {
        var s = FXSlotConfig(type: type, mode: mode, params: [:])
        for n in fxParams(type, mode) { s.params[n] = fxParamDefault(mode: mode, key: n) }
        for (k, v) in over { s.params[k] = v }
        for k in FXParam.allCases { s.runtimeParams[k.rawValue] = s.params[fxParamName(k)] ?? 50 }
        return s
    }
    func noise(_ n: Int, seed: UInt32 = 1, amp: Float = 0.3) -> [Float] {
        var s = seed
        return (0..<n).map { _ in s = s &* 1664525 &+ 1013904223; return Float(Int32(bitPattern: s)) / 2147483648 * amp }
    }
    /// One slot through the real per-track processor (mono bus → pan → chain), 256-frame blocks.
    func run(_ s: FXSlotConfig, _ bus: [Float], side: [Float]? = nil, g: Float = 0.7071068) -> ([Float], [Float]) {
        let slots = [s, FXSlotConfig(), FXSlotConfig(), FXSlotConfig()]
        let proc = TrackFXProcessor(); proc.prepare(slots: slots)
        var b = bus
        var sd = side ?? [Float](repeating: 0, count: bus.count)
        var l = [Float](repeating: 0, count: bus.count), r = l
        let lfos = [LFOConfig](repeating: LFOConfig(), count: 3)
        b.withUnsafeMutableBufferPointer { bp in sd.withUnsafeMutableBufferPointer { sp in l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            var pos = 0
            while pos < bus.count {
                let f = min(256, bus.count - pos)
                proc.process(bp.baseAddress! + pos, frames: f, outL: lp.baseAddress! + pos, outR: rp.baseAddress! + pos, slots: slots, lfos: lfos, track: 0,
                             panGainL: g, panGainR: g, bpm: 120, music: DLMusic(), side: UnsafePointer(sp.baseAddress! + pos))
                pos += f
            } } } } }
        return (l, r)
    }
    func peak(_ x: [Float], _ a: Int = 0, _ b: Int? = nil) -> Float { var m: Float = 0; for i in a..<(b ?? x.count) { m = max(m, abs(x[i])) }; return m }

    // MARK: MIX 0 = dry only
    func testMixZeroIsTheDrySignalForEveryEffectWithAMix() {
        let bus = noise(24000, seed: 5)
        var cases: [(String, String)] = []
        for m in Self.reverbs { cases.append(("reverb", m)) }
        for m in Self.delays { cases.append(("delay", m)) }
        for m in Self.crushers + ["crush2"] { cases.append(("bit-crusher", m)) }
        for (t, m) in cases {
            let (l, r) = run(slot(t, m, ["MIX": 0]), bus)
            for i in 4000..<24000 {
                XCTAssertEqual(l[i], bus[i] * 0.7071068, accuracy: 1e-6, "\(t)/\(m) MIX 0 left @\(i)"); XCTAssertEqual(r[i], bus[i] * 0.7071068, accuracy: 1e-6, "\(t)/\(m) right")
                if abs(l[i] - bus[i] * 0.7071068) > 1e-6 { break }
            }
        }
        // distortion modes delay their dry by the oversampling filter's latency so MIX never combs: MIX 0 is the dry signal, 39 samples late
        for m in Self.distortions + Self.distortionFamily {
            let (l, _) = run(slot("distortion", m, ["MIX": 0]), bus)
            var best = 0, bv = Float.infinity
            for lag in 0...80 { var e: Float = 0; for i in 6000..<12000 { let d = l[i] - bus[i - lag] * 0.7071068; e += d * d }; if e < bv { bv = e; best = lag } }
            XCTAssertLessThan(bv, 1e-6, "\(m) MIX 0 = dry at lag \(best)")
        }
    }

    // MARK: MIX 100 = wet only
    /// Effects whose wet path cannot answer an impulse at the same instant: any sample at the impulse time is DRY. (Predelay / time / window make the
    /// first wet sound at least 20 ms later.)
    func testMixHundredHasNoDryBleedWhereTheWetPathIsLate() {
        var cases: [(String, String, [String: Double])] = []
        for m in ["hall2", "plate2", "spring2", "shimmer2"] { cases.append(("reverb", m, ["PREDLY": 100, "MIX": 100])) }
        cases.append(("reverb", "shimmer2", ["PREDLY": 100, "MIX": 100, "AMOUNT": 100]))
        for m in Self.delays { cases.append(("delay", m, ["MIX": 100])) }
        for (t, m, over) in cases {
            var bus = [Float](repeating: 0, count: 6000); bus[2000] = 0.8
            for side in [false, true] {
                var sd = [Float](repeating: 0, count: 6000); if side { sd[2000] = 0.5 }
                let (l, r) = run(slot(t, m, over), bus, side: sd)
                // every sample from the impulse to 15 ms later must be silent: the wet path's first sound is later than that
                XCTAssertLessThan(max(peak(l, 2000, 2700), peak(r, 2000, 2700)), 1e-3, "\(t)/\(m) side=\(side): dry bleed at MIX 100")
            }
        }
    }

    /// The old v1 reverbs/delays answer within milliseconds, so use linearity instead: out(m) = (1−m)·dry + m·wet with wet ≡ out(100).
    func testLinearLawEffectsCrossfadeBetweenTheTwoEndpoints() {
        let bus = noise(24000, seed: 9)
        var cases: [(String, String)] = []
        for m in ["hall", "plate", "spring", "shimmer"] { cases.append(("reverb", m)) }
        for m in ["pingpong", "slapback", "multitap"] { cases.append(("delay", m)) }
        for m in Self.crushers { cases.append(("bit-crusher", m)) }
        for m in Self.distortions { cases.append(("distortion", m)) }
        for (t, m) in cases {
            let d = run(slot(t, m, ["MIX": 0]), bus).0, w = run(slot(t, m, ["MIX": 100]), bus).0, h = run(slot(t, m, ["MIX": 50]), bus).0
            var worst: Float = 0, wetDiffersFromDry = false
            for i in 8000..<24000 { worst = max(worst, abs(h[i] - (0.5 * d[i] + 0.5 * w[i]))); if abs(w[i] - d[i]) > 0.0015 { wetDiffersFromDry = true } }
            XCTAssertLessThan(worst, 2e-3, "\(t)/\(m): MIX 50 is the average of the endpoints")
            XCTAssertTrue(wetDiffersFromDry, "\(t)/\(m): MIX 100 is not the dry signal")
        }
    }

    /// The family's own law: wet = min(1, 2m), dry = min(1, 2(1−m)). Endpoints exact; at 25 % the dry is still unity.
    func testFamilyLawEndpointsAndTheMiddle() {
        let bus = noise(24000, seed: 11)
        for m in Self.delays.prefix(6) {
            let d = run(slot("delay", m, ["MIX": 0]), bus).0, w = run(slot("delay", m, ["MIX": 100]), bus).0
            let q = run(slot("delay", m, ["MIX": 25]), bus).0, h = run(slot("delay", m, ["MIX": 50]), bus).0
            for i in 12000..<24000 {
                XCTAssertEqual(q[i], d[i] + 0.5 * w[i], accuracy: 2e-3, "\(m) MIX 25: dry at unity + half the wet")
                XCTAssertEqual(h[i], d[i] + w[i], accuracy: 2e-3, "\(m) MIX 50: dry at unity + full wet")
            }
        }
    }

    // MARK: automation: no zipper or click when MIX moves
    func testMixAutomationDoesNotClick() {
        let bus = noise(48000, seed: 13, amp: 0.2)
        for (t, m) in [("reverb", "hall2"), ("delay", "tape2"), ("delay", "gran2"), ("reverb", "plate"), ("delay", "pingpong")] {
            let s = slot(t, m, ["MIX": 0])
            let slots = [s, FXSlotConfig(), FXSlotConfig(), FXSlotConfig()]
            let proc = TrackFXProcessor(); proc.prepare(slots: slots)
            var b = bus; var sd = [Float](repeating: 0, count: bus.count)
            var l = [Float](repeating: 0, count: bus.count), r = l
            let lfos = [LFOConfig](repeating: LFOConfig(), count: 3)
            b.withUnsafeMutableBufferPointer { bp in sd.withUnsafeMutableBufferPointer { sp in l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
                var pos = 0, k = 0
                while pos < bus.count {
                    var cur = slots; for kk in FXParam.allCases { cur[0].runtimeParams[kk.rawValue] = s.runtimeParams[kk.rawValue] }
                    cur[0].runtimeParams[FXParam.mix.rawValue] = k % 2 == 0 ? 0 : 100          // hard flips every block
                    let f = min(256, bus.count - pos)
                    proc.process(bp.baseAddress! + pos, frames: f, outL: lp.baseAddress! + pos, outR: rp.baseAddress! + pos, slots: cur, lfos: lfos, track: 0,
                                 panGainL: 0.7, panGainR: 0.7, bpm: 120, side: UnsafePointer(sp.baseAddress! + pos))
                    pos += f; k += 1
                } } } } }
            var maxStep: Float = 0
            for i in 1..<l.count { maxStep = max(maxStep, abs(l[i] - l[i - 1])) }
            XCTAssertTrue(l.allSatisfy { $0.isFinite }, "\(t)/\(m)")
            XCTAssertLessThan(maxStep, 0.6, "\(t)/\(m): MIX flips every block stay click-free (step \(maxStep))")
        }
    }

    // MARK: the real thing — the whole instrument, notes with width
    func renderPool(_ prep: (VoicePool) -> Void, _ trigger: (VoicePool) -> Void, frames: Int = 4800) -> ([Float], [Float]) {
        let pool = VoicePool(); pool.extras = PortableExtras(); pool.sampleRate = 48000
        prep(pool); trigger(pool)
        var l = [Float](repeating: 0, count: frames), r = l
        var pos = 0
        while pos < frames { let m = min(256, frames - pos)
            l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in pool.render(left: lp.baseAddress! + pos, right: rp.baseAddress! + pos, frames: m) } }
            pos += m }
        return (l, r)
    }
    func setFX(_ pool: VoicePool, _ s: FXSlotConfig) {
        var chains = Array(repeating: Array(repeating: FXSlotConfig(), count: 4), count: 8)
        chains[0][0] = s
        pool.setFX(chains: chains, lfos: Array(repeating: Array(repeating: LFOConfig(), count: 3), count: 8), bpm: 120)
    }

    func testWholeInstrumentNoDryBleedForNotesWithWidth() {
        let fx: [(String, String, [String: Double])] = [("reverb", "hall2", ["PREDLY": 100, "MIX": 100]), ("reverb", "plate2", ["PREDLY": 100, "MIX": 100]),
            ("reverb", "spring2", ["PREDLY": 100, "MIX": 100]), ("reverb", "shimmer2", ["PREDLY": 100, "MIX": 100]),
            ("delay", "tape2", ["MIX": 100, "TIME": 100]), ("delay", "multitap2", ["MIX": 100]), ("delay", "slap2", ["MIX": 100]), ("delay", "reverse2", ["MIX": 100]),
            ("delay", "pitch2", ["MIX": 100]), ("delay", "gran2", ["MIX": 100, "TIME": 25]), ("delay", "pingpong", ["MIX": 100, "TIME": 100])]
        for (t, m, over) in fx {
            // 1. a SUB note with SPREAD, 2. a drum hit with a pan, 3. an FM note with SPREAD
            let s = slot(t, m, over)
            let (a, b) = renderPool({ self.setFX($0, s) }, { var q = TriggerReq(freq: 220, level: 0.8, track: 0); q.p1.attack = 0.002; q.p2.attack = 0.002; q.pan = 0.8; $0.queue(q) })
            XCTAssertLessThan(max(self.peak(a, 0, 700), self.peak(b, 0, 700)), 1e-3, "\(t)/\(m): SUB note with SPREAD leaks dry at MIX 100")
            let hit = (0..<3000).map { i in 0.8 * Float(sin(Double(i) * 0.3) * exp(-Double(i) / 500)) }
            let (c, d) = renderPool({ self.setFX($0, s) }, { $0.queueHit(DrumHit(buffer: hit, level: 1, track: 0, pan: -0.7)) })
            XCTAssertLessThan(max(self.peak(c, 0, 700), self.peak(d, 0, 700)), 1e-3, "\(t)/\(m): panned drum leaks dry at MIX 100")
            let (e, f) = renderPool({ pool in self.setFX(pool, s); var cfg = [FMRuntimeConfig](repeating: FMRuntimeConfig(), count: 8); cfg[0].active = true; cfg[0].width = 1.0; pool.setFM(cfg) },
                                    { $0.fmNoteOn(freq: 220, level: 0.8, track: 0, gateId: 5, pan: 0.9) })
            XCTAssertLessThan(max(self.peak(e, 0, 700), self.peak(f, 0, 700)), 1e-3, "\(t)/\(m): FM note with SPREAD leaks dry at MIX 100")
        }
    }

    func testNoteWithWidthStillSoundsWithNoEffect() {
        // the fix must not change tracks without stereo FX: a spread note still has its width
        let (l, r) = renderPool({ _ in }, { var q = TriggerReq(freq: 220, level: 0.8, track: 0); q.pan = 0.9; $0.queue(q) })
        var diff: Float = 0
        for i in 1000..<4800 { diff = max(diff, abs(l[i] - r[i])) }
        XCTAssertGreaterThan(diff, 0.01)
    }
}
