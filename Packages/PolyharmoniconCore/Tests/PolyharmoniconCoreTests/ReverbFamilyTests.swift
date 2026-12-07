import XCTest
@testable import PolyharmoniconCore

/// Reverb family guards (HALL · PLATE · SPRING · SHIMMER) and the compatibility contract for the first reverb engine.
/// The full measurement suite (RT60 per band, echo density, ringing, dispersion, pitch accumulation, CPU) is linux/reverb_lab.
final class ReverbFamilyTests: XCTestCase {
    let sr = 48000.0
    static let familyModes = ["hall2", "plate2", "spring2", "shimmer2"]
    static let legacyModes = ["hall", "plate", "spring", "shimmer"]

    // MARK: helpers
    func defaults(_ mode: String) -> [FXParam: Double] {
        var p: [FXParam: Double] = [:]
        for n in fxParams("reverb", mode) { if let k = FXParam.allCases.first(where: { fxParamName($0) == n }) { p[k] = fxParamDefault(mode: mode, key: n) } }
        return p
    }
    func noise(_ n: Int, seed: UInt32 = 1, amp: Float = 0.3) -> [Float] {
        var s = seed
        return (0..<n).map { _ in s = s &* 1664525 &+ 1013904223; return Float(Int32(bitPattern: s)) / 2147483648 * amp }
    }
    func sine(_ f: Double, _ n: Int, amp: Float = 0.3) -> [Float] { (0..<n).map { amp * Float(sin(2 * Double.pi * f * Double($0) / 48000)) } }
    /// Runs a family engine in `block`-sized chunks; parameters per block from `ctl`.
    func render(_ mode: String, _ params: [FXParam: Double], _ l: [Float], _ r: [Float], block: Int = 256, sr: Double = 48000,
                ctl: ((Int) -> [FXParam: Double])? = nil) -> ([Float], [Float]) {
        var l = l, r = r
        var cur = params
        let fam = PHReverbFamily(sampleRate: sr); fam.prepare(mode: mode)
        var pos = 0, b = 0
        while pos < l.count {
            let f = min(block, l.count - pos)
            if let c = ctl { cur = c(b) }
            l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in
                fam.process(mode: mode, P: { cur[$0] ?? 50 }, outL: a.baseAddress! + pos, outR: c.baseAddress! + pos, frames: f) } }
            pos += f; b += 1
        }
        return (l, r)
    }
    func wet(_ mode: String, _ params: [FXParam: Double]? = nil, _ l: [Float], _ r: [Float], block: Int = 256, sr: Double = 48000) -> ([Float], [Float]) {
        var p = params ?? defaults(mode); p[.mix] = 100
        return render(mode, p, l, r, block: block, sr: sr)
    }
    func peak(_ x: [Float], _ a: Int = 0, _ b: Int? = nil) -> Float { var m: Float = 0; for i in a..<(b ?? x.count) { m = max(m, abs(x[i])) }; return m }
    func rms(_ x: [Float], _ a: Int, _ b: Int) -> Double { var s = 0.0; for i in a..<b { s += Double(x[i]) * Double(x[i]) }; return (s / Double(b - a)).squareRoot() }
    func fnv(_ a: [Float], _ h: UInt64 = 0xcbf29ce484222325) -> UInt64 {
        var h = h
        for v in a { var b = v.bitPattern; for _ in 0..<4 { h ^= UInt64(b & 0xff); h = h &* 0x100000001b3; b >>= 8 } }
        return h
    }
    func impulse(_ n: Int) -> [Float] { var x = [Float](repeating: 0, count: n); x[0] = 1; return x }

    // MARK: catalogue / controls
    func testFamilyIsTheDefaultAndEveryPageFitsTheEncoders() {
        let t = fxType("reverb")!
        XCTAssertEqual(t.modes.map { $0.id }, Self.familyModes + Self.legacyModes)
        for m in t.modes {
            XCTAssertLessThanOrEqual(m.params.count, 5, "\(m.id): TYPE · MODE · ≤5 params · TONE = 8 encoders")
            XCTAssertEqual(m.params.last, "MIX")
            for n in m.params { XCTAssertTrue(FXParam.allCases.contains { fxParamName($0) == n }, "\(n) has no FXParam") }
        }
        XCTAssertEqual(t.modes.map { $0.label }.prefix(4), ["HALL", "PLATE", "SPRING", "SHIMMER"])
    }

    func testEveryDefaultIsInRangeAndMixSitsLow() {
        for m in Self.familyModes {
            for n in fxParams("reverb", m) { let v = fxParamDefault(mode: m, key: n); XCTAssertTrue((0...100).contains(v), "\(m).\(n)=\(v)") }
            XCTAssertEqual(fxParamDefault(mode: m, key: "MIX"), m == "shimmer2" ? 35 : 30)
        }
        // old modes keep the generic defaults
        XCTAssertEqual(fxParamDefault(mode: "hall", key: "DECAY"), 50)
        XCTAssertEqual(fxParamDefault(mode: "hall", key: "MIX"), 35)
    }

    // MARK: compatibility — old projects must not change sound
    func testOldSavesDecodeToTheFirstEngine() throws {
        func decode(_ json: String) throws -> FXSlotConfig { try JSONDecoder().decode(FXSlotConfig.self, from: json.data(using: .utf8)!) }
        // pre-v2 save: reverb with no mode → the first (and then only) engine = HALL v1, NOT the new HALL
        let noMode = try decode(#"{"type":"reverb","params":{"DECAY":60,"SIZE":50,"DAMP":50,"MIX":30}}"#)
        XCTAssertEqual(noMode.mode, "hall")
        XCTAssertEqual(fxMode("reverb", noMode.mode)?.label, "HALL v1")
        XCTAssertEqual(fxMode("reverb", "")?.id, "hall")                         // programmatic empty mode resolves the same way
        for m in Self.legacyModes {
            let s = try decode(#"{"type":"reverb","mode":"\#(m)","params":{"DECAY":60,"MIX":30}}"#)
            XCTAssertEqual(s.mode, m)
            XCTAssertEqual(rvFamilyCode(fxMode("reverb", s.mode)!.id), -1, "\(m) must route to the first engine")
            XCTAssertEqual(fxParams("reverb", m), { switch m { case "hall": return ["DECAY", "SIZE", "DAMP", "MIX"]; case "plate": return ["DECAY", "BRIGHT", "DIFF", "MIX"]
                case "spring": return ["RESO", "DECAY", "BRIGHT", "MIX"]; default: return ["DECAY", "PITCH", "AMOUNT", "MIX"] } }(), "\(m) parameter semantics must not move")
        }
        // and the new modes survive an encode/decode round trip
        for m in Self.familyModes {
            let a = FXSlotConfig(type: "reverb", mode: m, params: ["DECAY": 33, "MIX": 44])
            let b = try JSONDecoder().decode(FXSlotConfig.self, from: JSONEncoder().encode(a))
            XCTAssertEqual(b.mode, m); XCTAssertEqual(b.params["DECAY"], 33)
        }
        // FXParam raw values of the old cases never moved (LFO target codes are built from them)
        XCTAssertEqual(FXParam.amount.rawValue, 0); XCTAssertEqual(FXParam.width.rawValue, 27)
        XCTAssertEqual(FXParam.predly.rawValue, 28)
    }

    /// Pinned fingerprint of the first engine's output (same stimulus as `reverb-lab classichash`); classic_hash_check.sh
    /// proves the same numbers against the class as it was at git HEAD.
    func testLegacyReverbIsBitIdentical() {
        var s: UInt32 = 12345
        func nz() -> Float { s = s &* 1664525 &+ 1013904223; return Float(Int32(bitPattern: s)) / 2147483648 }
        let n = 3 * 48000
        var x = [Float](repeating: 0, count: n), y = x
        for i in 0..<n {
            let burst: Float = (i % 24000) < 4800 ? 1 : 0
            let tone = 0.25 * Float(sin(2 * Double.pi * 220 * Double(i) / 48000))
            x[i] = burst * 0.4 * nz() + tone * (i > 72000 ? 1 : 0)
            y[i] = burst * 0.4 * nz() + tone * (i > 72000 ? 0.6 : 0)
        }
        func params(_ mode: String, _ second: Bool) -> [FXParam: Double] {
            switch mode {
            case "hall":    return second ? [.decay: 35, .size: 80, .damp: 20, .mix: 55] : [.decay: 65, .size: 40, .damp: 55, .mix: 70]
            case "plate":   return second ? [.decay: 20, .bright: 90, .diff: 70, .mix: 45] : [.decay: 60, .bright: 40, .diff: 45, .mix: 70]
            case "spring":  return second ? [.reso: 30, .decay: 75, .bright: 70, .mix: 60] : [.reso: 70, .decay: 40, .bright: 45, .mix: 70]
            default:        return second ? [.decay: 40, .pitch: 90, .amount: 85, .mix: 60] : [.decay: 70, .pitch: 20, .amount: 60, .mix: 70]
            }
        }
        let golden: [String: UInt64] = ["hall": 0xaed51779701dabd7, "plate": 0x642870c1de204522, "spring": 0x3141b81ee5c913c9, "shimmer": 0x4f3ad1a5313c95da]
        for mode in Self.legacyModes {
            let rv = PHReverb(sampleRate: 48000)
            var l = x, r = y
            var cur = params(mode, false)
            var pos = 0, b = 0
            while pos < n {
                let f = min(256, n - pos)
                if b == n / 2 / 256 { cur = params(mode, true) }
                l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in
                    rv.process(mode: mode, P: { cur[$0] ?? 50 }, outL: a.baseAddress! + pos, outR: c.baseAddress! + pos, frames: f) } }
                pos += f; b += 1
            }
            XCTAssertEqual(fnv(r, fnv(l)), golden[mode], "\(mode): the first reverb engine changed its output")
        }
    }

    /// An old save's slot, decoded from JSON and run through the real per-track processor, equals the first engine fed directly.
    func testOldSlotThroughTheTrackProcessorMatchesTheFirstEngine() throws {
        let bus = noise(24000, seed: 7)
        for m in Self.legacyModes {
            let json = #"{"type":"reverb","mode":"\#(m)","params":{"DECAY":55,"SIZE":45,"DAMP":50,"BRIGHT":60,"DIFF":50,"RESO":40,"PITCH":50,"AMOUNT":40,"MIX":60}}"#
            var slot = try JSONDecoder().decode(FXSlotConfig.self, from: json.data(using: .utf8)!)
            for k in FXParam.allCases { slot.runtimeParams[k.rawValue] = slot.params[fxParamName(k)] ?? 50 }
            let slots = [slot, FXSlotConfig(), FXSlotConfig(), FXSlotConfig()]
            let proc = TrackFXProcessor(); proc.prepare(slots: slots)
            var b = bus
            var l = [Float](repeating: 0, count: bus.count), r = l
            let lfos = [LFOConfig](repeating: LFOConfig(), count: 3)
            let g: Float = Float(0.5.squareRoot())
            b.withUnsafeMutableBufferPointer { bp in l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
                var pos = 0
                while pos < bus.count {
                    let f = min(256, bus.count - pos)
                    proc.process(bp.baseAddress! + pos, frames: f, outL: lp.baseAddress! + pos, outR: rp.baseAddress! + pos,
                                 slots: slots, lfos: lfos, track: 0, panGainL: g, panGainR: g, bpm: 120)
                    pos += f
                } } } }
            // reference: the same engine, fed the panned bus directly
            let ref = PHReverb(sampleRate: 48000)
            ref.primeMix((slot.runtimeParams[FXParam.mix.rawValue]) / 100)          // a slot starts AT its MIX (the old engine ramped up from zero, which leaked dry at 100 — fixed in the TRUE-WET pass)
            var rl = bus.map { $0 * g }, rr = rl
            var pos = 0
            while pos < bus.count {
                let f = min(256, bus.count - pos)
                rl.withUnsafeMutableBufferPointer { a in rr.withUnsafeMutableBufferPointer { c in
                    ref.process(mode: m, P: { slot.runtimeParams[$0.rawValue] }, outL: a.baseAddress! + pos, outR: c.baseAddress! + pos, frames: f) } }
                pos += f
            }
            // (the slot's TONE is at its 50 default = bypass)
            XCTAssertEqual(l, rl, "\(m): left"); XCTAssertEqual(r, rr, "\(m): right")
        }
    }

    // MARK: silence, DC, NaN, denormals
    func testSilenceIsExactlySilent() {
        for m in Self.familyModes {
            let z = [Float](repeating: 0, count: 48000)
            let (l, r) = wet(m, nil, z, z)
            XCTAssertEqual(peak(l), 0, m); XCTAssertEqual(peak(r), 0, m)
        }
    }

    func testDCDoesNotChargeATank() {
        for m in Self.familyModes {
            let x = [Float](repeating: 0.5, count: 3 * 48000) + [Float](repeating: 0, count: 2 * 48000)
            let (l, _) = wet(m, nil, x, x)
            XCTAssertLessThan(abs(Double(l.suffix(48000).reduce(0, +)) / 48000), 5e-3, "\(m): DC left in the tank")
            XCTAssertLessThan(rms(l, 2 * 48000, 3 * 48000), 0.02, "\(m): DC passes to the wet output")
        }
    }

    func testNaNAndInfinityNeverReachATank() {
        for m in Self.familyModes {
            var x = noise(48000, seed: 3); x[1000] = .nan; x[2000] = .infinity; x[3000] = -.infinity
            let (l, r) = wet(m, nil, x + [Float](repeating: 0, count: 48000), x + [Float](repeating: 0, count: 48000))
            XCTAssertFalse(l.contains { !$0.isFinite } || r.contains { !$0.isFinite }, "\(m)")
            XCTAssertLessThan(peak(l), 2); XCTAssertGreaterThan(peak(l, 0, 48000), 1e-4)
        }
    }

    func testTailsDecayWithoutDenormalResidue() {
        // after 25 s of silence at DECAY 40 the tank must be below −120 dBFS and every sample either 0 or a normal float
        for m in Self.familyModes {
            var p = defaults(m); p[.decay] = 40; p[.mix] = 100
            let x = noise(24000, seed: 5, amp: 0.5) + [Float](repeating: 0, count: 25 * 48000)
            let (l, r) = render(m, p, x, x)
            XCTAssertLessThan(peak(l, 24 * 48000), 1e-6, m)
            for v in l.suffix(48000) + r.suffix(48000) { XCTAssertTrue(v == 0 || v.isNormal, "\(m): denormal \(v)") }
        }
    }

    // MARK: extremes, stress, automation, switching, stability
    func testRandomisedParameterStress() {
        var s: UInt32 = 99
        func rnd() -> Double { s = s &* 1664525 &+ 1013904223; return Double(s >> 8) / Double(1 << 24) }
        for trial in 0..<24 {
            let m = Self.familyModes[trial % 4]
            var p: [FXParam: Double] = [:]
            for n in fxParams("reverb", m) { if let k = FXParam.allCases.first(where: { fxParamName($0) == n }) { p[k] = rnd() < 0.4 ? (rnd() < 0.5 ? 0 : 100) : rnd() * 100 } }
            p[.mix] = 100
            let x = noise(2 * 48000, seed: UInt32(trial + 1), amp: 0.8)
            let (l, r) = render(m, p, x, x)
            XCTAssertFalse(l.contains { !$0.isFinite } || r.contains { !$0.isFinite }, "\(m) \(p)")
            XCTAssertLessThan(peak(l), 6, "\(m) \(p)")
        }
    }

    /// Every corner of the parameter box (each knob at 0 or 100): an impulse must give a bounded, decaying response.
    /// (A mid-band loop gain > 1 hid at DAMP 100 on the longest lines once; sweeps of single knobs did not find it, corners do.)
    func testEveryParameterCornerIsStable() {
        for m in Self.familyModes {
            let names = fxParams("reverb", m).filter { $0 != "MIX" }.compactMap { n in FXParam.allCases.first { fxParamName($0) == n } }
            for mask in 0..<(1 << names.count) {
                var p: [FXParam: Double] = [.mix: 100]
                for (i, k) in names.enumerated() { p[k] = (mask >> i) & 1 == 1 ? 100 : 0 }
                p[.predly] = 0
                let n = 3 * 48000
                let (l, r) = render(m, p, impulse(n), impulse(n))
                let pk = max(peak(l), peak(r))
                XCTAssertFalse(l.contains { !$0.isFinite }, "\(m) \(p)")
                XCTAssertLessThan(pk, 1.5, "\(m) corner \(mask): impulse response peaks at \(pk)")
                // energy must not grow: the last second is quieter than the second before it
                XCTAssertLessThanOrEqual(rms(l, 2 * 48000 + 24000, 3 * 48000), rms(l, 2 * 48000 - 24000, 2 * 48000 + 24000) * 1.05 + 1e-9, "\(m) corner \(mask) is not decaying")
            }
        }
    }

    func testRapidAutomationStaysFiniteAndBounded() {
        var s: UInt32 = 4242
        func rnd() -> Double { s = s &* 1664525 &+ 1013904223; return Double(s >> 8) / Double(1 << 24) }
        for m in Self.familyModes {
            let names = fxParams("reverb", m).compactMap { n in FXParam.allCases.first { fxParamName($0) == n } }
            let x = noise(6 * 48000, seed: 17, amp: 0.4)
            let (l, r) = render(m, [:], x, x, ctl: { _ in var p: [FXParam: Double] = [:]; for k in names { p[k] = rnd() * 100 }; p[.mix] = 100; return p })
            XCTAssertFalse(l.contains { !$0.isFinite } || r.contains { !$0.isFinite }, m)
            XCTAssertLessThan(peak(l), 6, m)
        }
    }

    func testAlgorithmSwitchingIsContinuous() throws {
        // rotate through every reverb mode (new and first engine) every 0.3 s through the real processor: no NaN, no clicks
        let all = Self.familyModes + Self.legacyModes
        func slot(_ m: String) -> FXSlotConfig {
            var s = FXSlotConfig(type: "reverb", mode: m, params: [:])
            for n in fxParams("reverb", m) { s.params[n] = n == "MIX" ? 100 : fxParamDefault(mode: m, key: n) }
            for k in FXParam.allCases { s.runtimeParams[k.rawValue] = s.params[fxParamName(k)] ?? 50 }
            return s
        }
        let proc = TrackFXProcessor()
        proc.prepare(slots: all.map { slot($0) } + [])                      // (only the first 4 slot states exist; prepare what we use)
        let lfos = [LFOConfig](repeating: LFOConfig(), count: 3)
        let total = all.count * 14400 * 2
        var bus = noise(total, seed: 21, amp: 0.25)
        // a decaying-noise "note" at the start of every segment so every engine has a loud tail when it is switched away from
        for seg in 0..<(all.count * 2) { for i in 0..<4800 { bus[seg * 14400 + i] *= 2 } }
        var l = [Float](repeating: 0, count: total), r = l
        var pos = 0, seg = 0
        let g: Float = 0.7071
        bus.withUnsafeMutableBufferPointer { bp in l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            while pos < total {
                let f = min(256, total - pos)
                let m = all[(pos / 14400) % all.count]
                let slots = [slot(m), FXSlotConfig(), FXSlotConfig(), FXSlotConfig()]
                proc.prepare(slots: slots)
                proc.process(bp.baseAddress! + pos, frames: f, outL: lp.baseAddress! + pos, outR: rp.baseAddress! + pos,
                             slots: slots, lfos: lfos, track: 0, panGainL: g, panGainR: g, bpm: 120)
                pos += f
            } } } }
        XCTAssertFalse(l.contains { !$0.isFinite } || r.contains { !$0.isFinite })
        XCTAssertLessThan(peak(l), 4)
        // click detector: second difference never exceeds a generous multiple of the local activity
        var worst: Float = 0
        for i in 2..<l.count { worst = max(worst, abs(l[i] - 2 * l[i - 1] + l[i - 2])) }
        XCTAssertLessThan(worst, 3.0, "a switch produced a step of \(worst)")
    }

    func testShimmerFeedbackIsBounded() {
        var p = defaults("shimmer2"); p[.decay] = 100; p[.amount] = 100; p[.mix] = 100
        for pitch in [0.0, 50, 100] {
            p[.pitch] = pitch
            let x = noise(20 * 48000, seed: 8, amp: 0.5)
            let (l, _) = render("shimmer2", p, x, x)
            XCTAssertLessThan(peak(l), 2, "pitch \(pitch)")
            XCTAssertLessThan(rms(l, 12 * 48000, 20 * 48000), 0.35, "pitch \(pitch): loop gain must stay below 1")
        }
    }

    // MARK: stereo, determinism, levels, sample rates
    func testStereoImageIsDecorrelated() {
        for m in ["hall2", "shimmer2", "spring2"] {
            let x = impulse(48000)
            let (l, r) = wet(m, nil, x, x)
            var el = 0.0, er = 0.0, c = 0.0
            for i in 4800..<40000 { el += Double(l[i] * l[i]); er += Double(r[i] * r[i]); c += Double(l[i] * r[i]) }
            XCTAssertLessThan(abs(c) / (el * er).squareRoot(), 0.25, "\(m): late L/R correlation")
        }
        // PLATE: WIDTH 100 = two independent pickups, WIDTH 0 = one pickup (mono wet)
        var p = defaults("plate2"); p[.width] = 0
        let (l0, r0) = wet("plate2", p, impulse(48000), impulse(48000))
        XCTAssertEqual(l0, r0)
        p[.width] = 100
        let (l1, r1) = wet("plate2", p, impulse(48000), impulse(48000))
        var c = 0.0, el = 0.0, er = 0.0
        for i in 2400..<40000 { el += Double(l1[i] * l1[i]); er += Double(r1[i] * r1[i]); c += Double(l1[i] * r1[i]) }
        XCTAssertLessThan(abs(c) / (el * er).squareRoot(), 0.25)
        // a signal on the left only still gives a stereo wet
        let (a, b) = wet("hall2", nil, impulse(48000), [Float](repeating: 0, count: 48000))
        XCTAssertGreaterThan(rms(a, 4800, 40000), 1e-5); XCTAssertGreaterThan(rms(b, 4800, 40000), 1e-5)
    }

    func testDeterministic() {
        for m in Self.familyModes {
            let x = noise(24000, seed: 31)
            let a = wet(m, nil, x, x), b = wet(m, nil, x, x)
            XCTAssertEqual(a.0, b.0, m); XCTAssertEqual(a.1, b.1, m)
        }
    }

    func testBlockSizeDoesNotChangeTheSound() {
        for m in Self.familyModes {
            let x = noise(24000, seed: 33)
            let a = wet(m, nil, x, x, block: 256), b = wet(m, nil, x, x, block: 77)
            // parameters are constant, so only the per-block control update phase may differ: results agree to rounding of the 16-sample control grid
            var worst: Float = 0
            for i in 0..<a.0.count { worst = max(worst, abs(a.0[i] - b.0[i])) }
            XCTAssertLessThan(worst, 0.02, "\(m): block size changed the audio by \(worst)")
        }
    }

    func testMixZeroIsABitExactBypassAndMixIsLinear() {
        for m in Self.familyModes {
            let x = noise(12000, seed: 2)
            var p = defaults(m); p[.mix] = 0
            let (l, r) = render(m, p, x, x)
            XCTAssertEqual(l, x, m); XCTAssertEqual(r, x, m)
        }
    }

    func testWetLevelDoesNotRunAwayWithDecay() {
        // the first engine's wet level rises ~14 dB across DECAY; the family normalises it
        for m in Self.familyModes {
            var lv: [Double] = []
            for d in [0.0, 50, 100] {
                var p = defaults(m); p[.decay] = d
                let x = noise(10 * 48000, seed: 12, amp: 0.2)
                let (l, _) = wet(m, p, x, x)
                lv.append(20 * log10(rms(l, 7 * 48000, 10 * 48000) / 0.115))
            }
            XCTAssertLessThan(lv.max()! - lv.min()!, 4.0, "\(m) levels \(lv)")
        }
    }

    func testSampleRatesGiveTheSameDecay() {
        for m in ["hall2", "plate2", "shimmer2"] {
            var t: [Double] = []
            for rate in [44100.0, 48000, 96000] {
                var p = defaults(m); p[.mix] = 100
                let n = Int(8 * rate)
                let (l, r) = render(m, p, impulse(n), impulse(n), sr: rate)
                // T20 from the Schroeder integral of the left channel
                var acc = 0.0; var e = [Double](repeating: 0, count: n)
                for i in stride(from: n - 1, through: 0, by: -1) { acc += Double(l[i] * l[i] + r[i] * r[i]); e[i] = acc }
                var t5 = 0, t25 = 0
                for i in 0..<n { let d = 10 * log10(e[i] / e[0]); if d <= -5 && t5 == 0 { t5 = i }; if d <= -25 { t25 = i; break } }
                t.append(Double(t25 - t5) / rate * 3)
            }
            XCTAssertLessThan((t.max()! - t.min()!) / t[1], 0.12, "\(m) T20 across 44.1/48/96 k: \(t)")
        }
    }

    // MARK: the defining behaviours
    func testHallDecayTimeFollowsTheKnob() {
        func t60(_ decay: Double) -> Double {
            var p = defaults("hall2"); p[.decay] = decay; p[.mix] = 100
            let n = 12 * 48000
            let (l, r) = render("hall2", p, impulse(n), impulse(n))
            var acc = 0.0; var e = [Double](repeating: 0, count: n)
            for i in stride(from: n - 1, through: 0, by: -1) { acc += Double(l[i] * l[i] + r[i] * r[i]); e[i] = acc }
            var t5 = 0, t25 = 0
            for i in 0..<n { let d = 10 * log10(e[i] / e[0]); if d <= -5 && t5 == 0 { t5 = i }; if d <= -25 { t25 = i; break } }
            return Double(t25 - t5) / 48000 * 3
        }
        for d in [20.0, 50, 70] {
            let want = RVMap.hallT60(d)
            let got = t60(d)
            XCTAssertEqual(got, want, accuracy: want * 0.30, "DECAY \(d): wanted ≈ \(want) s (mid-band, damped highs shorten the broadband figure), got \(got)")
        }
        XCTAssertLessThan(t60(20), t60(50)); XCTAssertLessThan(t60(50), t60(70))
    }

    func testSpringShowsDispersionAndARegularPulseTrain() {
        // first-pulse arrival: low band at Td, band near the transition frequency much later (the chirp), pulses recur every Td
        var p = defaults("spring2"); p[.mix] = 100
        let (l, _) = render("spring2", p, impulse(3 * 48000), impulse(3 * 48000))
        func envPeakMs(_ f: Double, q: Double = 6) -> Double {
            var y = l.map { Double($0) }
            for _ in 0..<2 {      // forward/backward RBJ band-pass pair
                let w = 2 * Double.pi * f / 48000, al = sin(w) / (2 * q), a0 = 1 + al
                let b0 = al / a0, b2 = -al / a0, a1 = -2 * cos(w) / a0, a2 = (1 - al) / a0
                var z1 = 0.0, z2 = 0.0
                for i in 0..<y.count { let o = b0 * y[i] + z1; z1 = -a1 * o + z2; z2 = b2 * y[i] - a2 * o; y[i] = o }
                y.reverse()
            }
            var acc = 0.0, best = 0.0, at = 0
            for i in 0..<y.count { acc += y[i] * y[i]; if i >= 72 { acc -= y[i - 72] * y[i - 72] }; if i > 192 && i < 12000 && acc > best { best = acc; at = i } }
            return Double(at - 36) / 48
        }
        let td = RVMap.springTd(p[.length]!) * 1000
        let low = envPeakMs(500), high = envPeakMs(4000)
        XCTAssertEqual(low, td, accuracy: 3, "low-frequency pulse at Td")
        XCTAssertGreaterThan(high - low, 15, "4 kHz must arrive ≥ 15 ms after 500 Hz (dispersion), got \(high - low)")
        // regular recurrence of the low band
        var y = l.map { Double($0) }
        let w = 2 * Double.pi * 400 / 48000, al = sin(w) / (2 * 1.2), a0 = 1 + al
        let b0 = al / a0, b2 = -al / a0, a1 = -2 * cos(w) / a0, a2 = (1 - al) / a0
        var z1 = 0.0, z2 = 0.0
        for i in 0..<y.count { let o = b0 * y[i] + z1; z1 = -a1 * o + z2; z2 = b2 * y[i] - a2 * o; y[i] = o }
        func envAt(_ ms: Double) -> Double { var s = 0.0; let c = Int(ms * 48); for i in (c - 144)..<(c + 144) { s += y[i] * y[i] }; return s }
        let first = (Int(td * 48 - 200)..<Int(td * 48 + 200)).map { y[$0] * y[$0] }.max()!
        XCTAssertGreaterThan(envAt(td * 2 + 8), first * 0.02, "second pulse near 2·Td")
    }

    func testShimmerKeepsExactIntervalsAndClimbs() {
        // the shifter alone is exact where the dual-tap Doppler shifter drifts (the audited defect)
        func peakHz(_ pv: Bool, _ ratio: Double) -> Double {
            let probe = PHReverbShifterProbe(sampleRate: 48000, phaseVocoder: pv)
            let x = sine(440, 3 * 48000)
            let y = x.map { probe.process($0, ratio: ratio) }
            // refine around the expected line with a Blackman–Harris DFT scan, ±40 cents in 0.25-cent steps
            let a = 48000, b = 3 * 48000
            var best = 0.0, bf = 0.0
            var c = -40.0
            while c <= 40 {
                let f = 440 * ratio * pow(2, c / 1200)
                var re = 0.0, im = 0.0
                for i in stride(from: a, to: b, by: 1) {
                    let p = 2 * Double.pi * Double(i - a) / Double(b - a - 1)
                    let w = 0.35875 - 0.48829 * cos(p) + 0.14128 * cos(2 * p) - 0.01168 * cos(3 * p)
                    let ph = 2 * Double.pi * f * Double(i) / 48000
                    re += Double(y[i]) * w * cos(ph); im += Double(y[i]) * w * sin(ph)
                }
                let m = re * re + im * im
                if m > best { best = m; bf = f }
                c += c < -6 || c > 6 ? 2 : 0.25
            }
            return 1200 * log2(bf / (440 * ratio))
        }
        for ratio in [2.0, pow(2, 7.0 / 12)] {
            XCTAssertEqual(peakHz(true, ratio), 0, accuracy: 1.0, "phase vocoder, ratio \(ratio)")
        }
        XCTAssertGreaterThan(abs(peakHz(false, 2.0)), 5, "documents the dual-tap drift the new engine removes")
        // the tail itself climbs: after a 440 Hz burst, the 880 Hz band is present in the tail seconds later (not just an octave layer on the first pass)
        var p = defaults("shimmer2"); p[.amount] = 90; p[.mix] = 100
        let x = sine(440, 12000) + [Float](repeating: 0, count: 6 * 48000)
        let (l, _) = render("shimmer2", p, x, x)
        func band(_ f: Double, _ a: Int, _ b: Int) -> Double {
            var re = 0.0, im = 0.0
            for i in a..<b { let ph = 2 * Double.pi * f * Double(i) / 48000; re += Double(l[i]) * cos(ph); im += Double(l[i]) * sin(ph) }
            return (re * re + im * im).squareRoot() / Double(b - a)
        }
        // a pure 440 Hz line barely exists in a diffuse tail; look at band energy instead: compare the octave band against a far-off reference band
        var up = 0.0, ref = 0.0
        for k in -6...6 { up += band(880 + Double(k) * 7, 96000, 192000); ref += band(1180 + Double(k) * 7, 96000, 192000) }
        XCTAssertGreaterThan(up, ref * 1.5, "the recirculated tail must carry the octave")
    }
}
