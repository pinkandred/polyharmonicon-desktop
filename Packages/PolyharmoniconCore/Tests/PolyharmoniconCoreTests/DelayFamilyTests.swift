import XCTest
@testable import PolyharmoniconCore

/// Delay family guards (TAPE ECHO · MULTI-TAP · SLAPBACK · REVERSE · PITCH SHIFT · GRANULAR) and the compatibility contract for
/// the first delay engine (PING-PONG / SLAPBACK v1 / MULTI-TAP v1). The full measurement suite (timing, repeat evolution, interval
/// accuracy, seams, grain statistics, CPU) is linux/delay_lab.
final class DelayFamilyTests: XCTestCase {
    static let family = ["tape2", "multitap2", "slap2", "reverse2", "pitch2", "gran2"]
    static let legacy = ["pingpong", "slapback", "multitap"]

    // MARK: helpers
    func defaults(_ mode: String, mix: Double = 100) -> [FXParam: Double] {
        var p: [FXParam: Double] = [:]
        for n in fxParams("delay", mode) { if let k = FXParam.allCases.first(where: { fxParamName($0) == n }) { p[k] = fxParamDefault(mode: mode, key: n) } }
        p[.mix] = mix
        return p
    }
    func noise(_ n: Int, seed: UInt32 = 1, amp: Float = 0.3) -> [Float] {
        var s = seed
        return (0..<n).map { _ in s = s &* 1664525 &+ 1013904223; return Float(Int32(bitPattern: s)) / 2147483648 * amp }
    }
    func sine(_ f: Double, _ n: Int, amp: Float = 0.3, sr: Double = 48000) -> [Float] { (0..<n).map { amp * Float(sin(2 * Double.pi * f * Double($0) / sr)) } }
    func peak(_ x: [Float], _ a: Int = 0, _ b: Int? = nil) -> Float { var m: Float = 0; for i in a..<(b ?? x.count) { m = max(m, abs(x[i])) }; return m }
    func rms(_ x: [Float], _ a: Int, _ b: Int) -> Double { var s = 0.0; for i in a..<b { s += Double(x[i]) * Double(x[i]) }; return (s / Double(b - a)).squareRoot() }
    func fnv(_ a: [Float], _ h: UInt64 = 0xcbf29ce484222325) -> UInt64 {
        var h = h
        for v in a { var b = v.bitPattern; for _ in 0..<4 { h ^= UInt64(b & 0xff); h = h &* 0x100000001b3; b >>= 8 } }
        return h
    }
    func gridMusic(bpm: Int = 120, sr: Double = 48000) -> DLMusic {
        var m = DLMusic(); m.running = true; m.gridAnchor = 0; m.samplesPer16th = sr * 60 / Double(bpm) / 4; return m
    }
    /// Runs the family wrapper in `block`-sized chunks; parameters (and bpm) per block from `ctl`.
    @discardableResult
    func render(_ mode: String, _ params: [FXParam: Double], _ l: [Float], _ r: [Float], block: Int = 256, sr: Double = 48000,
                synced: Bool = false, bpm: Int = 120, music: DLMusic? = nil, ctl: ((Int) -> [FXParam: Double])? = nil,
                fam: PHDelayFamily? = nil, startClock: Int64 = 0) -> ([Float], [Float]) {
        var l = l, r = r
        var cur = params
        let f0 = fam ?? PHDelayFamily(sampleRate: sr)
        for m in Self.family { f0.prepare(mode: m) }
        var pos = 0, b = 0
        while pos < l.count {
            let f = min(block, l.count - pos)
            if let c = ctl { cur = c(b) }
            var mu = music ?? DLMusic(); mu.sampleTime = startClock + Int64(pos)
            l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in
                f0.process(mode: mode, P: { cur[$0] ?? 50 }, synced: synced, bpm: bpm, music: mu, outL: a.baseAddress! + pos, outR: c.baseAddress! + pos, frames: f) } }
            pos += f; b += 1
        }
        return (l, r)
    }
    func wet(_ mode: String, _ params: [FXParam: Double]? = nil, _ l: [Float], _ r: [Float]? = nil, synced: Bool = false, bpm: Int = 120,
             music: DLMusic? = nil, sr: Double = 48000, startClock: Int64 = 0) -> ([Float], [Float]) {
        var p = params ?? defaults(mode); p[.mix] = 100
        return render(mode, p, l, r ?? l, sr: sr, synced: synced, bpm: bpm, music: music, startClock: startClock)
    }
    func impulse(_ n: Int, at: Int = 0, amp: Float = 0.5) -> [Float] { var x = [Float](repeating: 0, count: n); x[at] = amp; return x }
    func peaks(_ x: [Float], min thr: Float, gap: Int) -> [(Int, Float)] {
        var out: [(Int, Float)] = []; var i = 0
        while i < x.count {
            if abs(x[i]) > thr {
                var bi = i, bv = abs(x[i]); var j = i
                while j < min(x.count, i + gap) { if abs(x[j]) > bv { bv = abs(x[j]); bi = j }; j += 1 }
                out.append((bi, bv)); i = bi + gap
            } else { i += 1 }
        }
        return out
    }
    /// Frequency by rising zero crossings (clean tones).
    func f0(_ x: [Float], _ a: Int, _ b: Int, sr: Double = 48000) -> Double {
        var first = -1.0, last = -1.0, count = 0
        var prev = Double(x[a])
        for i in (a + 1)..<b { let v = Double(x[i]); if prev < 0 && v >= 0 { let t = Double(i - 1) + (-prev) / (v - prev); if first < 0 { first = t } else { count += 1 }; last = t }; prev = v }
        return count > 0 ? Double(count) / ((last - first) / sr) : 0
    }
    func gran(time: Double = 25, grainMs: Double = 80, o: Double = 2, pitch: Int = 3, dir: Double = 0, scatter: Double = 0, fb: Double = 0,
              shape: Double = 40, width: Double = 0, freeze: Double = 0, damp: Double = 0) -> [FXParam: Double] {
        var p = defaults("gran2")
        p[.time] = time; p[.grain] = 100 * log(grainMs / 1000 / 0.005) / log(0.8 / 0.005); p[.dens] = 100 * log(o / 0.2) / log(16 / 0.2)
        p[.pitch] = Double(pitch) / 13 * 100; p[.dir] = dir; p[.scatter] = scatter; p[.fback] = fb; p[.shape] = shape; p[.width] = width
        p[.freeze] = freeze; p[.damp] = damp
        return p
    }
    func granTime(_ s: Double) -> Double { 100 * (s / 4).squareRoot() }

    // MARK: catalogue / controls
    func testCatalogueFamilyFirstLegacyKeptAndEveryPageFitsTheEncoders() {
        let t = fxType("delay")!
        XCTAssertEqual(t.modes.map { $0.id }, Self.family + Self.legacy)
        XCTAssertEqual(t.modes.map { $0.label }.prefix(6), ["TAPE ECHO", "MULTI-TAP", "SLAPBACK", "REVERSE", "PITCH SHIFT", "GRANULAR"])
        XCTAssertEqual(t.modes.suffix(3).map { $0.label }, ["PING-PONG", "SLAPBACK v1", "MULTI-TAP v1"])
        for m in t.modes where dlFamilyCode(m.id) >= 0 {
            XCTAssertLessThanOrEqual(m.params.count, 12, "\(m.id): two banks of six")
            XCTAssertTrue(m.params.prefix(6).contains("MIX"), "\(m.id): MIX on bank A")
            XCTAssertEqual(m.params.first, "TIME")
            XCTAssertEqual(Set(m.params).count, m.params.count)
            for n in m.params { XCTAssertTrue(FXParam.allCases.contains { fxParamName($0) == n }, "\(n) has no FXParam") }
        }
        // the old modes keep their TIME · x · MIX pages
        XCTAssertEqual(fxParams("delay", "pingpong"), ["TIME", "FBACK", "WIDTH", "MIX"])
        XCTAssertEqual(fxParams("delay", "slapback"), ["TIME", "FBACK", "TONE", "MIX"])
        XCTAssertEqual(fxParams("delay", "multitap"), ["TIME", "SPREAD", "FBACK", "MIX"])
    }

    func testDefaultsAreInRangeAndNewFXParamCasesAreAppended() {
        for m in Self.family { for n in fxParams("delay", m) { let v = fxParamDefault(mode: m, key: n); XCTAssertTrue((0...100).contains(v), "\(m).\(n)=\(v)") } }
        // LFO target codes are built from raw values: nothing older may move
        XCTAssertEqual(FXParam.predly.rawValue, 28); XCTAssertEqual(FXParam.length.rawValue, 29); XCTAssertEqual(FXParam.chirp.rawValue, 30)
        XCTAssertEqual(FXParam.heads.rawValue, 31); XCTAssertEqual(FXParam.freeze.rawValue, 44)
        // the distortion family appended its cases after these (focus … oct = 45 … 55); nothing above moved
        XCTAssertEqual(FXParam.focus.rawValue, 45); XCTAssertEqual(FXParam.oct.rawValue, 55)
        XCTAssertEqual(FXParam.allCases.count, 56)
    }

    func testReadoutsUseMusiciansUnits() {
        XCTAssertEqual(dlValueLabel(mode: "tape2", key: "HEADS", value: 100, synced: false, bpm: 120), "1+2+3")
        XCTAssertEqual(dlValueLabel(mode: "pitch2", key: "PITCH", value: 78, synced: false, bpm: 120), "OCT+")
        XCTAssertEqual(dlValueLabel(mode: "gran2", key: "PITCH", value: 0, synced: false, bpm: 120), "OCT-")
        XCTAssertEqual(dlValueLabel(mode: "gran2", key: "DIR", value: 0, synced: false, bpm: 120), "FWD")
        XCTAssertEqual(dlValueLabel(mode: "gran2", key: "DIR", value: 100, synced: false, bpm: 120), "REV")
        XCTAssertEqual(dlValueLabel(mode: "multitap2", key: "PATTERN", value: 0, synced: false, bpm: 120), "EVEN")
        XCTAssertEqual(dlValueLabel(mode: "slap2", key: "TIME", value: 0, synced: false, bpm: 120), "20ms")
        XCTAssertEqual(dlValueLabel(mode: "multitap2", key: "TIME", value: knobFromSyncDiv(5), synced: true, bpm: 120), "1/8 · 250ms")
        XCTAssertEqual(dlValueLabel(mode: "tape2", key: "TIME", value: knobFromSyncDiv(3), synced: true, bpm: 120), "1/4 · 500ms")
        XCTAssertNil(dlValueLabel(mode: "tape2", key: "FBACK", value: 50, synced: false, bpm: 120))
    }

    // MARK: compatibility — old projects must not change sound
    func testOldSavesDecodeToTheFirstEngine() throws {
        func decode(_ json: String) throws -> FXSlotConfig { try JSONDecoder().decode(FXSlotConfig.self, from: json.data(using: .utf8)!) }
        // a delay slot with no mode: the first engine's first mode = PING-PONG, NOT TAPE ECHO
        let noMode = try decode(#"{"type":"delay","params":{"TIME":50,"FBACK":40,"WIDTH":50,"MIX":35}}"#)
        XCTAssertEqual(fxMode("delay", noMode.mode)?.id, "pingpong")
        XCTAssertEqual(fxMode("delay", "")?.id, "pingpong")
        // the retired flat types still fold into the old modes
        XCTAssertEqual(fxMode("delay", try decode(#"{"type":"tape-echo","params":{}}"#).mode)?.id, "slapback")
        XCTAssertEqual(fxMode("delay", try decode(#"{"type":"multi-tap","params":{"FEEDBACK":30}}"#).mode)?.id, "multitap")
        XCTAssertEqual(fxMode("delay", try decode(#"{"type":"delay","mode":"tapeflutter","params":{}}"#).mode)?.id, "slapback")
        // explicit old ids keep the old engine and parameter names
        for m in Self.legacy { XCTAssertEqual(dlFamilyCode(m), -1); XCTAssertEqual(fxMode("delay", m)?.id, m) }
    }

    func testNewModesSurviveSaveAndLoad() throws {
        var s = FXSlotConfig(type: "delay", mode: "gran2", params: ["TIME": 33, "GRAIN": 41, "DENS": 77, "PITCH": 92, "DIR": 61, "MIX": 44, "FBACK": 12, "SCATTER": 5, "SHAPE": 9, "FREEZE": 100, "DAMP": 8, "WIDTH": 71],
                             synced: true, syncDiv: 5, tone: 50)
        s.mode = "gran2"
        let d = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(FXSlotConfig.self, from: d)
        XCTAssertEqual(back.mode, "gran2"); XCTAssertEqual(back.params, s.params); XCTAssertTrue(back.synced); XCTAssertEqual(back.syncDiv, 5)
        for m in Self.family { XCTAssertEqual(fxMode("delay", m)?.id, m) }
    }

    func stimulus() -> ([Float], [Float]) {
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
        return (x, y)
    }
    func legacyParams(_ mode: String, _ second: Bool) -> (Double, Double, Double, Double) {
        switch mode {
        case "pingpong": return second ? (0.31, 0.7, 0.9, 0.5) : (0.18, 0.55, 0.4, 0.4)
        case "slapback": return second ? (0.1, 0.3, 0.8, 0.6) : (0.06, 0.45, 0.2, 0.5)
        default:         return second ? (0.42, 0.6, 0.9, 0.5) : (0.27, 0.4, 0.3, 0.45)
        }
    }

    /// Pinned fingerprint of the first engine's output (same stimulus as `delay-lab classichash`); delay_lab/classic_hash_check.sh
    /// proves the same numbers against the class as it was at git HEAD.
    func testLegacyDelayIsBitIdentical() {
        let (x, y) = stimulus()
        let golden: [String: UInt64] = ["pingpong": 0xc794b4fee2689fe4, "slapback": 0x81d42027daca8091, "multitap": 0x461b7539664d367e]
        var got: [String: UInt64] = [:]
        for mode in Self.legacy {
            let d = PHDelay(sampleRate: 48000)
            var l = x, r = y
            var cur = legacyParams(mode, false)
            var pos = 0, b = 0
            while pos < l.count {
                let f = min(256, l.count - pos)
                if b == 3 * 48000 / 2 / 256 { cur = legacyParams(mode, true) }
                l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in
                    d.process(mode: mode, timeSec: cur.0, feedback: cur.1, aux: cur.2, mix: cur.3, outL: a.baseAddress! + pos, outR: c.baseAddress! + pos, frames: f) } }
                pos += f; b += 1
            }
            got[mode] = fnv(r, fnv(l))
        }
        if golden.values.contains(0) { XCTFail("fill in the goldens: \(got.map { "\"\($0.key)\": 0x\(String($0.value, radix: 16))" })"); return }
        for m in Self.legacy { XCTAssertEqual(got[m], golden[m], "\(m): the first delay engine changed its output") }
    }

    /// An old save's slot, decoded from JSON and run through the real per-track processor, equals the first engine fed directly.
    func testOldSlotThroughTheTrackProcessorMatchesTheFirstEngine() throws {
        let bus = noise(24000, seed: 7)
        for m in Self.legacy {
            let json = #"{"type":"delay","mode":"\#(m)","params":{"TIME":40,"FBACK":45,"WIDTH":50,"TONE":50,"SPREAD":50,"MIX":60}}"#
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
            // reference: the same engine fed the panned bus directly, with the time mapping the processor uses
            let ref = PHDelay(sampleRate: 48000)
            ref.primeMix(0.6)                                                       // a slot starts AT its MIX (the old engine ramped up from zero: the TRUE-WET fix)
            var rl = bus.map { $0 * g }, rr = rl
            let t = delayFreeTimeSeconds(mode: m, knob0to100: 40)
            let aux = m == "pingpong" ? 0.5 : (m == "multitap" ? 0.5 : 0.5)
            var pos = 0
            while pos < bus.count {
                let f = min(256, bus.count - pos)
                rl.withUnsafeMutableBufferPointer { a in rr.withUnsafeMutableBufferPointer { c in
                    ref.process(mode: m, timeSec: t, feedback: 0.45, aux: aux, mix: 0.6, outL: a.baseAddress! + pos, outR: c.baseAddress! + pos, frames: f) } }
                pos += f
            }
            XCTAssertEqual(l, rl, "\(m): left"); XCTAssertEqual(r, rr, "\(m): right")
        }
    }

    // MARK: silence, DC, NaN, denormals
    func testSilenceIsExactlySilent() {
        for m in Self.family {
            let z = [Float](repeating: 0, count: 48000)
            let (l, r) = wet(m, nil, z, z)
            XCTAssertEqual(peak(l), 0, m); XCTAssertEqual(peak(r), 0, m)
        }
    }

    func testDCStaysBoundedAndFinite() {
        for m in Self.family {
            let x = [Float](repeating: 0.5, count: 5 * 48000)
            var p = defaults(m); p[.fback] = 60
            let (l, r) = wet(m, p, x, x)
            XCTAssertTrue(l.allSatisfy { $0.isFinite } && r.allSatisfy { $0.isFinite }, m)
            // (MULTI-TAP sums its taps: a constant input adds up coherently, ≈ Σ tap gains)
            XCTAssertLessThanOrEqual(peak(l, 48000), m == "multitap2" ? 4.0 : 1.0, m)
        }
    }

    func testNaNAndInfinityNeverReachAnEngine() {
        for m in Self.family {
            var x = noise(48000, seed: 3); x[10000] = .nan; x[10001] = .infinity; x[20000] = -.infinity
            let (l, r) = render(m, defaults(m, mix: 60), x, x)
            XCTAssertTrue(l.allSatisfy { $0.isFinite } && r.allSatisfy { $0.isFinite }, m)
            // and the engine is still alive afterwards
            let (l2, _) = render(m, defaults(m, mix: 60), noise(48000, seed: 4), noise(48000, seed: 4), fam: nil)
            XCTAssertTrue(l2.allSatisfy { $0.isFinite })
        }
    }

    func testTailsDecayWithoutDenormalResidue() {
        for m in Self.family where m != "reverse2" {
            var p = defaults(m); p[.fback] = 50; p[.mix] = 100
            if m == "gran2" { p = gran(time: granTime(0.3), fb: 50) ; p[.mix] = 100 }
            var x = [Float](repeating: 0, count: 30 * 48000)
            let nz = noise(24000, seed: 5, amp: 0.4)
            for i in 0..<24000 { x[i] = nz[i] }
            let (l, r) = render(m, p, x, x)
            let tailPeak = max(peak(l, 20 * 48000), peak(r, 20 * 48000))
            XCTAssertLessThan(tailPeak, 3e-3, "\(m): tail after 20 s of silence")
            var sub = 0
            for i in (25 * 48000)..<(30 * 48000) { if l[i].isSubnormal || r[i].isSubnormal { sub += 1 } }
            XCTAssertEqual(sub, 0, "\(m): denormal samples in the tail")
        }
    }

    func testReverseTailAfterInputStopsEndsWithinTwoWindows() {
        var p = defaults("reverse2"); p[.fback] = 0; p[.time] = 50; p[.mix] = 100
        var x = [Float](repeating: 0, count: 6 * 48000); let nz = noise(24000, seed: 5, amp: 0.4); for i in 0..<24000 { x[i] = nz[i] }
        let (l, _) = render("reverse2", p, x, x)
        let W = Int(DLMap.reverseW(50) * 48000)
        XCTAssertGreaterThan(peak(l, 0, 3 * W), 0.01)
        XCTAssertEqual(peak(l, 24000 + 2 * W + 4000), 0, accuracy: 1e-6)
    }

    // MARK: stress
    func randomParams(_ mode: String, _ s: inout UInt32) -> [FXParam: Double] {
        var p = defaults(mode)
        for n in fxParams("delay", mode) {
            s = s &* 1664525 &+ 1013904223
            if let k = FXParam.allCases.first(where: { fxParamName($0) == n }) { p[k] = Double(s >> 8) / Double(1 << 24) * 100 }
        }
        return p
    }
    func testRandomisedParameterStress() {
        var s: UInt32 = 99
        for m in Self.family {
            for trial in 0..<6 {
                let p = randomParams(m, &s)
                let x = noise(2 * 48000, seed: UInt32(trial + 1)), t = sine(300 + Double(trial) * 170, 2 * 48000, amp: 0.3)
                var inp = x; for i in 0..<inp.count { inp[i] += t[i] }
                let (l, r) = render(m, p, inp, inp, synced: trial % 2 == 1, bpm: 60 + trial * 30)
                XCTAssertTrue(l.allSatisfy { $0.isFinite } && r.allSatisfy { $0.isFinite }, "\(m) trial \(trial)")
                XCTAssertLessThanOrEqual(max(peak(l), peak(r)), 8, "\(m) trial \(trial)")
            }
        }
    }

    func testEveryParameterCornerIsStable() {
        for m in Self.family {
            let names = fxParams("delay", m)
            var combos: [[FXParam: Double]] = []
            for v in [0.0, 100.0] { var p = defaults(m); for n in names { if let k = FXParam.allCases.first(where: { fxParamName($0) == n }) { p[k] = v } }; p[.mix] = 100; combos.append(p) }
            for (i, n) in names.enumerated() {                       // alternating corners and each parameter alone at its extremes
                var a = defaults(m), b = defaults(m)
                for (j, n2) in names.enumerated() {
                    if let k = FXParam.allCases.first(where: { fxParamName($0) == n2 }) { a[k] = j % 2 == 0 ? 0 : 100; b[k] = j % 2 == 0 ? 100 : 0 }
                }
                a[.mix] = 100; b[.mix] = 100; combos.append(a); combos.append(b)
                _ = (i, n)
            }
            for n in names { if let k = FXParam.allCases.first(where: { fxParamName($0) == n }) { for v in [0.0, 100.0] { var p = defaults(m); p[k] = v; p[.mix] = 100; p[.fback] = max(p[.fback] ?? 0, 90); combos.append(p) } } }
            for (ci, p) in combos.enumerated() {
                let x = noise(48000, seed: UInt32(ci + 1), amp: 0.4)
                let (l, r) = render(m, p, x, x, synced: ci % 3 == 0)
                XCTAssertTrue(l.allSatisfy { $0.isFinite } && r.allSatisfy { $0.isFinite }, "\(m) combo \(ci)")
                XCTAssertLessThanOrEqual(max(peak(l), peak(r)), 8, "\(m) combo \(ci)")
            }
        }
    }

    func testRapidAutomationStaysFiniteAndBounded() {
        var s: UInt32 = 5
        for m in Self.family {
            let x = noise(3 * 48000, seed: 9)
            var seed = s
            let (l, r) = render(m, defaults(m), x, x, ctl: { _ in self.randomParams(m, &seed) })
            s = seed
            XCTAssertTrue(l.allSatisfy { $0.isFinite } && r.allSatisfy { $0.isFinite }, m)
            XCTAssertLessThanOrEqual(max(peak(l), peak(r)), 8, m)
        }
    }

    func testAlgorithmSwitchingWithActiveTailsIsContinuousAndFinite() {
        let fam = PHDelayFamily(sampleRate: 48000)
        for m in Self.family { fam.prepare(mode: m) }
        var l = noise(8 * 48000, seed: 11, amp: 0.4), r = l
        var order: [String] = []
        for k in 0..<30 { order.append(Self.family[(k * 5 + 1) % 6]) }
        var pos = 0, b = 0
        var prev: Float = 0, maxJump: Float = 0
        while pos < l.count {
            let f = min(256, l.count - pos)
            let m = order[(b / 40) % order.count]
            var p = defaults(m, mix: 70); p[.fback] = 70
            l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in
                fam.process(mode: m, P: { p[$0] ?? 50 }, synced: false, bpm: 120, music: DLMusic(), outL: a.baseAddress! + pos, outR: c.baseAddress! + pos, frames: f) } }
            for i in pos..<(pos + f) { maxJump = max(maxJump, abs(l[i] - prev)); prev = l[i] }
            pos += f; b += 1
        }
        XCTAssertTrue(l.allSatisfy { $0.isFinite } && r.allSatisfy { $0.isFinite })
        XCTAssertLessThan(peak(l), 4)
        XCTAssertLessThan(maxJump, 1.5, "no click at an engine switch")
    }

    func testTempoChangesWhileEchoesAreInFlightStayFinite() {
        for m in Self.family {
            var s: UInt32 = 3
            let x = noise(6 * 48000, seed: 13, amp: 0.4)
            let (l, r) = render(m, defaults(m, mix: 80), x, x, synced: true, bpm: 100, music: gridMusic(), ctl: { b in
                s = s &* 1664525 &+ 1013904223; var p = self.defaults(m, mix: 80); p[.time] = Double(s >> 8) / Double(1 << 24) * 100; return p })
            XCTAssertTrue(l.allSatisfy { $0.isFinite } && r.allSatisfy { $0.isFinite }, m)
        }
        // bpm change through the processor path
        let fam = PHDelayFamily(sampleRate: 48000)
        var l = noise(4 * 48000, seed: 17, amp: 0.4), r = l
        var pos = 0, b = 0
        for m in Self.family { fam.prepare(mode: m) }
        while pos < l.count {
            let f = min(256, l.count - pos)
            let p = defaults("gran2", mix: 80)
            l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in
                fam.process(mode: "gran2", P: { p[$0] ?? 50 }, synced: true, bpm: 60 + (b % 50) * 4, music: DLMusic(), outL: a.baseAddress! + pos, outR: c.baseAddress! + pos, frames: f) } }
            pos += f; b += 1
        }
        XCTAssertTrue(l.allSatisfy { $0.isFinite })
    }

    func testSampleRatesStayFiniteAndKeepTheirTiming() {
        for sr in [44100.0, 96000.0] {
            for m in Self.family {
                let x = noise(Int(sr * 2), seed: 2, amp: 0.4)
                let (l, r) = render(m, defaults(m, mix: 100), x, x, sr: sr)
                XCTAssertTrue(l.allSatisfy { $0.isFinite } && r.allSatisfy { $0.isFinite }, "\(m) @\(sr)")
            }
            // a tape echo's head 1 lands at TIME at any rate
            var p = defaults("tape2"); p[.wow] = 0; p[.fback] = 0; p[.heads] = 0; p[.mix] = 100
            let (l, _) = render("tape2", p, impulse(Int(sr * 1.5), at: 4000), impulse(Int(sr * 1.5), at: 4000), sr: sr)
            let pk = peaks(Array(l[10000...]), min: 0.01, gap: 500)
            let want = DLMap.tapeT1(65) * sr + 4000 - 10000
            XCTAssertEqual(Double(pk.first?.0 ?? 0), want, accuracy: 3, "tape head 1 timing @\(sr)")
        }
    }

    func testDeterministic() {
        for m in Self.family {
            let x = noise(2 * 48000, seed: 21, amp: 0.4)
            let a = render(m, defaults(m, mix: 70), x, x), b = render(m, defaults(m, mix: 70), x, x)
            XCTAssertEqual(a.0, b.0, m); XCTAssertEqual(a.1, b.1, m)
        }
    }

    func testMixZeroIsABitExactBypassAndTheLawKeepsDryAtUnityToFiftyPercent() {
        for m in Self.family {
            let x = noise(48000, seed: 31)
            var p = defaults(m); p[.mix] = 0
            let (l, r) = render(m, p, x, x)
            XCTAssertEqual(l, x, m); XCTAssertEqual(r, x, m)
        }
        // at 50 % the dry path is untouched (unity) and the wet path is added at unity: out − dry = wet(MIX 100)
        let x = noise(24000, seed: 33)
        var p = defaults("slap2"); p[.mix] = 50
        let mixed = render("slap2", p, x, x).0
        p[.mix] = 100
        let wetOnly = render("slap2", p, x, x).0
        for i in 12000..<24000 { XCTAssertEqual(mixed[i] - x[i], wetOnly[i], accuracy: 1e-5) }
    }

    // MARK: TAPE ECHO
    func testTapeHeadsLandAtTheSetTimeWithinTwoSamples() {
        var p = defaults("tape2"); p[.wow] = 0; p[.drive] = 0; p[.age] = 0; p[.fback] = 0; p[.heads] = 100; p[.width] = 0; p[.mix] = 100
        for t in [30.0, 65, 90] {
            p[.time] = t
            let want = DLMap.tapeT1(t) * 48000
            let (l, _) = render("tape2", p, impulse(4 * 48000, at: 1000), impulse(4 * 48000, at: 1000))
            let pk = peaks(Array(l[3000...]), min: 0.01, gap: 2000).map { $0.0 + 3000 - 1000 }
            XCTAssertGreaterThanOrEqual(pk.count, 3)
            for h in 0..<min(3, pk.count) { XCTAssertEqual(Double(pk[h]), want * Double(h + 1), accuracy: 2.5, "TIME \(t) head \(h + 1)") }
        }
    }

    func testTapeSyncedTimeIsTheDivision() {
        var p = defaults("tape2"); p[.wow] = 0; p[.drive] = 0; p[.age] = 0; p[.fback] = 0; p[.heads] = 0; p[.mix] = 100; p[.time] = knobFromSyncDiv(3)
        let (l, _) = render("tape2", p, impulse(3 * 48000, at: 1000), impulse(3 * 48000, at: 1000), synced: true, bpm: 120)
        let pk = peaks(Array(l[3000...]), min: 0.01, gap: 2000)
        XCTAssertEqual(Double(pk[0].0 + 2000), 24000, accuracy: 2.5)            // 1/4 @ 120 = 500 ms
    }

    func testTapeRepeatsEvolveWithEveryTraversalAndSelfOscillationIsBounded() {
        // generation level falls by the loop gain and the spectrum darkens pass after pass
        var p = defaults("tape2"); p[.wow] = 0; p[.heads] = 0; p[.fback] = 60; p[.mix] = 100; p[.age] = 25; p[.drive] = 35
        p[.time] = 100 * log(0.2 / 0.045) / log(0.7 / 0.045)
        var x = [Float](repeating: 0, count: 6 * 48000)
        let nz = noise(1440, seed: 7, amp: 0.5); for i in 0..<1440 { x[i] = nz[i] }
        let (l, _) = render("tape2", p, x, x)
        var lv: [Double] = []
        for g in 1...6 { let a = Int(48000 * 0.2 * Double(g)) - 200; lv.append(rms(l, a, a + 1840)) }
        for g in 1..<lv.count { XCTAssertLessThan(lv[g], lv[g - 1], "generation \(g + 1) louder than \(g)") }
        // self-oscillation: FBACK/DRIVE/AGE at maximum for 30 s of noisy input stays below full scale and finite
        var q = defaults("tape2"); q[.fback] = 100; q[.drive] = 100; q[.age] = 100; q[.wow] = 100; q[.mix] = 100
        let y = noise(30 * 48000, seed: 9, amp: 0.4)
        let (a, b) = render("tape2", q, y, y)
        XCTAssertTrue(a.allSatisfy { $0.isFinite } && b.allSatisfy { $0.isFinite })
        XCTAssertLessThan(max(peak(a), peak(b)), 1.0)
    }

    func testTapeWowIsOffAtZeroAndGrowsWithTheKnob() {
        func dev(_ wow: Double) -> Double {
            var p = defaults("tape2"); p[.wow] = wow; p[.heads] = 0; p[.fback] = 0; p[.drive] = 0; p[.age] = 0; p[.mix] = 100; p[.time] = 65
            let x = sine(1000, 8 * 48000, amp: 0.2)
            let (l, _) = render("tape2", p, x, x)
            var crossings: [Double] = []; var prev = Double(l[3 * 48000])
            for i in (3 * 48000 + 1)..<(8 * 48000) { let v = Double(l[i]); if prev < 0 && v >= 0 { crossings.append(Double(i - 1) + (-prev) / (v - prev)) }; prev = v }
            let fr = (1..<crossings.count).map { 1200 * log2(48000 / (crossings[$0] - crossings[$0 - 1]) / 1000) }
            let m = fr.reduce(0, +) / Double(fr.count)
            return (fr.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(fr.count)).squareRoot()
        }
        XCTAssertLessThan(dev(0), 0.2)
        XCTAssertGreaterThan(dev(100), 4 * dev(25) * 0.7)
        XCTAssertGreaterThan(dev(25), 1.0)
    }

    func testTapeTimeChangeRepitchesTheRepeatsAndSettlesBack() {
        var p = defaults("tape2"); p[.wow] = 0; p[.heads] = 0; p[.fback] = 0; p[.drive] = 0; p[.age] = 0; p[.mix] = 100; p[.time] = 30
        let x = sine(1000, 12 * 48000, amp: 0.2)
        let (l, _) = render("tape2", p, x, x, ctl: { b in var z = p; if b * 256 > 2 * 48000 { z[.time] = 90 }; return z })
        let during = f0(l, 2 * 48000 + 24000, 2 * 48000 + 24000 + 4800)
        let after = f0(l, 11 * 48000, 11 * 48000 + 4800)
        XCTAssertLessThan(during, 1000 * pow(2, -100.0 / 1200), "slowing the tape drops the pitch of the repeats while it glides")
        XCTAssertEqual(1200 * log2(after / 1000), 0, accuracy: 3, "…and it settles back to unison")
    }

    func corr(_ a: [Float], _ b: [Float], _ from: Int, _ to: Int) -> Double {
        var s = 0.0, ea = 0.0, eb = 0.0
        for i in from..<to { s += Double(a[i]) * Double(b[i]); ea += Double(a[i] * a[i]); eb += Double(b[i] * b[i]) }
        return s / max((ea * eb).squareRoot(), 1e-12)
    }
    func testWidthWidensAMonoSourceInEveryEngine() {
        // a plain channel swap would do nothing for a mono source: WIDTH must really place / decorrelate the echoes
        let x = noise(6 * 48000, seed: 2, amp: 0.2)
        func c(_ mode: String, _ width: Double, _ extra: [FXParam: Double] = [:]) -> Double {
            var p = defaults(mode); p[.width] = width; p[.mix] = 100
            for (k, v) in extra { p[k] = v }
            let (l, r) = render(mode, p, x, x)
            return corr(l, r, 3 * 48000, 6 * 48000)
        }
        XCTAssertGreaterThan(c("tape2", 0, [.heads: 100, .wow: 0]), 0.99)
        XCTAssertLessThan(c("tape2", 100, [.heads: 100, .wow: 0]), 0.8)
        XCTAssertGreaterThan(c("multitap2", 0), 0.99); XCTAssertLessThan(c("multitap2", 100), 0.5)
        XCTAssertLessThan(c("slap2", 100), 0.3)
        XCTAssertGreaterThan(c("reverse2", 0), 0.99); XCTAssertLessThan(c("reverse2", 100), 0.3)
        XCTAssertGreaterThan(c("pitch2", 0), 0.99); XCTAssertLessThan(c("pitch2", 100), 0.3)
        XCTAssertGreaterThan(c("gran2", 0, [.scatter: 0]), 0.99); XCTAssertLessThan(c("gran2", 100, [.scatter: 20]), 0.95)
    }

    // MARK: MULTI-TAP
    func testMultiTapPatternsLandOnTheGridAndTempoChangeKeepsOldEchoes() {
        let step = 12000                                              // 1/8 @ 120 bpm
        for pat in [0, 1, 2, 3, 6, 10, 11] {
            var p = defaults("multitap2"); p[.fback] = 0; p[.shape] = 50; p[.taps] = 100; p[.swing] = 0; p[.time] = knobFromSyncDiv(5); p[.mix] = 100
            p[.pattern] = Double(pat) / Double(DLMap.patternNames.count - 1) * 100 + 0.01
            let ev = DLPatterns.events(pat)
            let (l, r) = render("multitap2", p, impulse(12 * 48000, at: 100), impulse(12 * 48000, at: 100), synced: true, bpm: 120, music: gridMusic())
            var mono = [Float](repeating: 0, count: l.count); for i in 0..<l.count { mono[i] = abs(l[i]) + abs(r[i]) }
            let pk = peaks(Array(mono[200...]), min: 0.01, gap: 200).map { $0.0 + 200 - 100 }
            var n = 0
            for t in ev.t where t * Double(step) * 1 < 4.5 * 48000 { n += 1 }
            XCTAssertGreaterThanOrEqual(pk.count, min(n, DLPatterns.maxTaps(pat)) - 1, "pattern \(pat)")
            for i in 0..<min(pk.count, 5) { XCTAssertEqual(Double(pk[i]), ev.t[i] * Double(step), accuracy: 1.0, "pattern \(pat) tap \(i)") }
        }
        // tempo change: a click played BEFORE the change keeps its echoes; one played after adopts the new tempo
        var p = defaults("multitap2"); p[.fback] = 0; p[.shape] = 50; p[.taps] = 100.0 / 14.0; p[.time] = knobFromSyncDiv(5); p[.width] = 0; p[.mix] = 100
        let fam = PHDelayFamily(sampleRate: 48000); fam.prepare(mode: "multitap2")
        var x = [Float](repeating: 0, count: 4 * 48000); x[0] = 0.5; x[48000] = 0.5
        var l = x, r = x
        var pos = 0
        while pos < x.count {
            let f = min(256, x.count - pos); let bpm = pos < 4800 ? 120 : 90
            l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in
                var m = DLMusic(); m.sampleTime = Int64(pos)
                fam.process(mode: "multitap2", P: { p[$0] ?? 50 }, synced: true, bpm: bpm, music: m, outL: a.baseAddress! + pos, outR: c.baseAddress! + pos, frames: f) } }
            pos += f
        }
        let pk = peaks(l, min: 0.02, gap: 200).map { $0.0 }.filter { $0 > 20 && abs($0 - 48000) > 20 }
        XCTAssertEqual(pk.count, 6)
        for (i, want) in [12000, 24000, 36000, 64000, 80000, 96000].enumerated() { XCTAssertEqual(Double(pk[i]), Double(want), accuracy: 2.0) }
    }

    func testMultiTapWholePatternFeedbackRepeatsAtTheLastTap() {
        var p = defaults("multitap2"); p[.fback] = 50; p[.shape] = 50; p[.taps] = 100.0 / 14.0; p[.time] = 75; p[.width] = 0; p[.damp] = 0; p[.mix] = 100
        let unit = DLMap.tapUnit(75) * 48000
        let (l, _) = render("multitap2", p, impulse(5 * 48000, at: 100), impulse(5 * 48000, at: 100))
        let pk = peaks(Array(l[200...]), min: 0.003, gap: 200).map { Double($0.0 + 200 - 100) }
        XCTAssertGreaterThanOrEqual(pk.count, 9)
        XCTAssertEqual(pk[3], pk[0] + 3 * unit, accuracy: 2); XCTAssertEqual(pk[4], pk[1] + 3 * unit, accuracy: 2)
        let lv = peaks(Array(l[200...]), min: 0.003, gap: 200).map { Double($0.1) }
        XCTAssertEqual(lv[3] / lv[0], 0.5 * 0.95, accuracy: 0.02)                    // one pass = FBACK (capped at 95 %)
    }

    // MARK: SLAPBACK
    func testSlapbackPrimaryLandsAtTimeAndRegenIsCapped() {
        var p = defaults("slap2"); p[.fback] = 0; p[.width] = 0; p[.mix] = 100; p[.time] = 68
        let (l, _) = render("slap2", p, impulse(48000, at: 1000), impulse(48000, at: 1000))
        let first = peaks(Array(l[2000...]), min: 0.01, gap: 300).first!.0 + 2000 - 1000
        XCTAssertEqual(Double(first), DLMap.slapT(68) * 48000, accuracy: 70, "primary near TIME (the repeat's tone filters add a little group delay)")
        // FBACK at maximum recirculates but each pass is far quieter than the last (cap 0.62 and darker each pass)
        p[.fback] = 100
        let (m, _) = render("slap2", p, impulse(3 * 48000, at: 1000), impulse(3 * 48000, at: 1000))
        let pk = peaks(Array(m[2000...]), min: 0.002, gap: 3000)
        XCTAssertGreaterThanOrEqual(pk.count, 2)
        XCTAssertLessThan(Double(pk[1].1) / Double(pk[0].1), 0.8)
        XCTAssertTrue(m.allSatisfy { $0.isFinite })
    }

    func testSlapbackPunchLiftsTransientsButNotSustainedMaterial() {
        var burst = [Float](repeating: 0, count: 3 * 48000)
        let nz = noise(3 * 48000, seed: 3, amp: 0.3)
        for k in 0..<7 { for i in 0..<2400 { burst[k * 19200 + i] = nz[k * 19200 + i] * Float(exp(-Double(i) / 500)) } }
        let sus = noise(3 * 48000, seed: 5, amp: 0.1)
        func run(_ x: [Float], _ punch: Double) -> [Float] { var p = defaults("slap2"); p[.fback] = 0; p[.punch] = punch; p[.mix] = 100; return render("slap2", p, x, x).0 }
        XCTAssertGreaterThan(peak(run(burst, 100), 24000), 2.0 * peak(run(burst, 0), 24000))
        XCTAssertEqual(rms(run(sus, 100), 24000, 3 * 48000), rms(run(sus, 0), 24000, 3 * 48000), accuracy: 0.002)
    }

    // MARK: REVERSE
    func testReverseOnGridEventsLandOnTheGridAndTheSeamIsClickFree() {
        let s16 = 6000
        var p = defaults("reverse2"); p[.fback] = 0; p[.width] = 0; p[.time] = knobFromSyncDiv(3); p[.blend] = 40; p[.mix] = 100
        var worst = 0
        for k in [0, 1, 3, 4, 7, 10, 15] {
            var x = [Float](repeating: 0, count: 4 * 48000); let at = 2 * 24000 + k * s16 + 2; x[at] = 0.8
            let (l, _) = render("reverse2", p, x, x, synced: true, bpm: 120, music: gridMusic())
            let pk = peaks(l, min: 0.05, gap: 600).filter { $0.0 > at }
            XCTAssertFalse(pk.isEmpty, "16th \(k)")
            if let q = pk.first { let ph = q.0 % s16; worst = max(worst, min(ph, s16 - ph)) }
        }
        XCTAssertLessThanOrEqual(worst, 4, "on-grid onsets land on the grid (the click sits 2 samples after the grid line)")
        // seams: a 440 Hz sine through free-running windows has no step larger than 2× its own, at every BLEND
        for bl in [0.0, 40, 100] {
            var q = defaults("reverse2"); q[.fback] = 0; q[.width] = 0; q[.blend] = bl; q[.mix] = 100
            let x = sine(440, 4 * 48000, amp: 0.3)
            let (l, _) = render("reverse2", q, x, x)
            var maxStep: Float = 0
            for i in 48000..<(4 * 48000) { maxStep = max(maxStep, abs(l[i] - l[i - 1])) }
            XCTAssertLessThan(maxStep, 2 * Float(0.3 * 2 * Double.pi * 440 / 48000), "BLEND \(bl)")
        }
    }

    func testReverseLatencyIsPositionDependentWithinTwoWindows() {
        let W = 24000
        var p = defaults("reverse2"); p[.fback] = 0; p[.width] = 0; p[.time] = knobFromSyncDiv(3); p[.blend] = 40; p[.mix] = 100
        var lats: [Int] = []
        for k in 0..<16 {
            var x = [Float](repeating: 0, count: 4 * 48000); let at = 2 * W + k * 6000 + 2; x[at] = 0.8
            let (l, _) = render("reverse2", p, x, x, synced: true, bpm: 120, music: gridMusic())
            if let q = peaks(l, min: 0.05, gap: 600).first(where: { $0.0 > at }) { lats.append(q.0 - at) }
        }
        XCTAssertEqual(lats.count, 16)
        XCTAssertLessThanOrEqual(lats.max()!, 2 * W)
        XCTAssertGreaterThanOrEqual(lats.min()!, 0)
        XCTAssertGreaterThan(lats.max()! - lats.min()!, W / 2, "latency is not a constant")
    }

    func testReverseFeedbackIsAnOutputCombOfOneWindow() {
        var p = defaults("reverse2"); p[.fback] = 60; p[.width] = 0; p[.time] = knobFromSyncDiv(3); p[.blend] = 40; p[.mix] = 100
        var x = [Float](repeating: 0, count: 8 * 48000); x[2 * 24000 + 100] = 0.8
        let (l, _) = render("reverse2", p, x, x, synced: true, bpm: 120, music: gridMusic())
        let pk = peaks(l, min: 0.01, gap: 600)
        XCTAssertGreaterThanOrEqual(pk.count, 4)
        for i in 1..<4 { XCTAssertEqual(Double(pk[i].0 - pk[i - 1].0), 24000, accuracy: 4) }
        XCTAssertLessThan(pk[2].1, pk[1].1)
    }

    // MARK: PITCH SHIFT
    func testPitchEchoesLandAtTimeAndClimbByTheInterval() {
        func echoFreq(_ chain: Double, _ pitchIdx: Int, _ g: Int) -> Double {
            var p = defaults("pitch2"); p[.fback] = 75; p[.damp] = 0; p[.width] = 0; p[.chain] = chain
            p[.pitch] = Double(pitchIdx) / 9 * 100; p[.time] = 100 * log(0.25 / 0.1) / log(10); p[.mix] = 100
            var x = [Float](repeating: 0, count: 3 * 48000)
            for i in 0..<14400 { let w = min(1, min(Double(i), Double(14400 - i)) / 480); x[100 + i] = 0.4 * Float(w * sin(2 * Double.pi * 440 * Double(i) / 48000)) }
            let (l, _) = render("pitch2", p, x, x)
            let a = 100 + g * 12000 + 6000
            return f0(l, a, a + 4800)
        }
        // STACK: every pass adds the interval (+7 st per echo)
        for g in 1...3 { XCTAssertEqual(1200 * log2(echoFreq(50, 6, g) / (440 * pow(2, 7.0 * Double(g) / 12))), 0, accuracy: 3, "STACK 5TH+ g\(g)") }
        // FIXED: every echo is the same interval above the source
        for g in 1...3 { XCTAssertEqual(1200 * log2(echoFreq(10, 7, g) / 880), 0, accuracy: 3, "FIXED OCT+ g\(g)") }
        // echo timing: the first echo's energy centre lands at TIME
        var p = defaults("pitch2"); p[.fback] = 0; p[.damp] = 0; p[.width] = 0; p[.pitch] = 78; p[.time] = 100 * log(0.25 / 0.1) / log(10); p[.mix] = 100
        var x = [Float](repeating: 0, count: 2 * 48000)
        for i in 0..<2400 { x[100 + i] = 0.4 * Float(sin(2 * Double.pi * 440 * Double(i) / 48000) * 0.5 * (1 - cos(2 * Double.pi * Double(i) / 2400))) }
        let (l, _) = render("pitch2", p, x, x)
        var num = 0.0, den = 0.0
        for i in 10000..<16000 { let e = Double(l[i] * l[i]); num += Double(i) * e; den += e }
        XCTAssertEqual(num / den - 100 - 1200, 12000, accuracy: 120, "echo centre at TIME (a Hann pulse's centre is 1200 samples in)")
    }

    func testPitchFeedbackIsBoundedForEveryIntervalAndChain() {
        for chain in [10.0, 50, 90] {
            for ii in [0, 3, 7, 8, 9] {
                var p = defaults("pitch2"); p[.fback] = 100; p[.damp] = 0; p[.chain] = chain; p[.pitch] = Double(ii) / 9 * 100; p[.time] = 30; p[.mix] = 100
                let x = noise(8 * 48000, seed: UInt32(ii + 1), amp: 0.4)
                let (l, r) = render("pitch2", p, x, x)
                XCTAssertTrue(l.allSatisfy { $0.isFinite } && r.allSatisfy { $0.isFinite })
                XCTAssertLessThan(max(peak(l, 6 * 48000), peak(r, 6 * 48000)), 1.5, "chain \(chain) interval \(ii)")
            }
        }
    }

    // MARK: GRANULAR
    func testGrainDensityMatchesTheRequest() {
        for (o, ms) in [(1.0, 80.0), (4, 80), (8, 40), (2, 400)] {
            let fam = PHDelayFamily(sampleRate: 48000)
            let x = noise(10 * 48000, seed: 3, amp: 0.1)
            _ = render("gran2", gran(time: granTime(0.5), grainMs: ms, o: o), x, x, fam: fam)
            let st = fam.granularStats()
            let want = min(800.0, o / (ms / 1000)) * 9.9
            XCTAssertEqual(Double(st.started), want, accuracy: want * 0.03 + 2, "O \(o) L \(ms)")
            XCTAssertEqual(st.refused, 0)
        }
    }

    func testGrainPitchIsExactForwardAndReversed() {
        for (pi, semis) in [(0, -12.0), (1, -7.0), (2, -5.0), (4, 5.0), (5, 7.0), (6, 12.0)] {
            for dir in [0.0, 100.0] {
                let x = sine(440, 6 * 48000, amp: 0.3)
                let (l, _) = wet("gran2", gran(time: granTime(1.2), grainMs: 400, o: 0.3, pitch: pi, dir: dir, shape: 0), x)
                var best = 48000, bv = 0.0
                for a in stride(from: 48000, to: 5 * 48000, by: 2400) { let v = rms(l, a, a + 7200); if v > bv { bv = v; best = a } }
                XCTAssertEqual(1200 * log2(f0(l, best, best + 7200) / (440 * pow(2, semis / 12))), 0, accuracy: 0.05, "pitch \(pi) dir \(dir)")
            }
        }
    }

    func testReversedGrainsRunTheSourceBackwardsAndPitchedReversedGrainsCombineBoth() {
        // a slow linear chirp 300 Hz + 500 Hz/s: inside any grain the frequency rises with source time
        let n = 8 * 48000
        var x = [Float](repeating: 0, count: n)
        var ph = 0.0
        for i in 0..<n { let t = Double(i) / 48000; ph += 2 * Double.pi * (300 + 500 * t) / 48000; x[i] = 0.3 * Float(sin(ph)) }
        func slope(_ l: [Float]) -> (Double, Double) {
            var best = 48000, bv = 0.0
            for a in stride(from: 3 * 48000, to: 7 * 48000, by: 2400) { let v = rms(l, a, a + 9600); if v > bv { bv = v; best = a } }
            let early = f0(l, best + 1200, best + 3600), late = f0(l, best + 6000, best + 8400)
            return (early, late)
        }
        let fwd = slope(wet("gran2", gran(time: granTime(1.0), grainMs: 400, o: 0.3, pitch: 3, dir: 0, shape: 0), x).0)
        let rev = slope(wet("gran2", gran(time: granTime(1.0), grainMs: 400, o: 0.3, pitch: 3, dir: 100, shape: 0), x).0)
        let revUp = slope(wet("gran2", gran(time: granTime(1.0), grainMs: 400, o: 0.3, pitch: 6, dir: 100, shape: 0), x).0)
        XCTAssertGreaterThan(fwd.1, fwd.0 * 1.015, "forward grain rises")
        XCTAssertLessThan(rev.1, rev.0 * 0.985, "reversed grain falls")
        XCTAssertLessThan(revUp.1, revUp.0 * 0.985, "pitched reversed grain still falls")
        XCTAssertGreaterThan(revUp.0, 1.6 * 2 * 300 * 0.9 / 2, "…and sits an octave up")
    }

    func testReversedClimaxSurvivesWhenTheWindowLivesInSourceTime() {
        func climax(order: Int) -> Float {
            DLLab.granOrder = order; defer { DLLab.granOrder = 0 }
            var p = gran(time: granTime(0.98), grainMs: 200, o: 0.2, pitch: 3, dir: 100, shape: 100); p[.dens] = 0
            var x = [Float](repeating: 0, count: 8 * 48000)
            for k in 0..<6 { for i in 0..<24000 { let t = Double(i) / 48000; x[k * 48000 + 4000 + i] = 0.5 * Float(sin(2 * Double.pi * 330 * t) * (1 - exp(-t / 0.0007)) * exp(-t / 0.12)) } }
            let l = wet("gran2", p, x).0
            return peak(l, 2 * 48000, 6 * 48000)
        }
        XCTAssertGreaterThan(climax(order: 0), 1.5 * climax(order: 1))
    }

    func testGrainReadsNeverReachTheWriteHeadAndExtremesAreSafe() {
        let combos: [[FXParam: Double]] = [
            gran(time: 0, grainMs: 800, o: 16, pitch: 6, dir: 100, scatter: 100, fb: 100),
            gran(time: 0, grainMs: 5, o: 16, pitch: 13, dir: 50, scatter: 100, fb: 100),
            gran(time: 100, grainMs: 800, o: 0.2, pitch: 0, dir: 100),
            gran(time: 100, grainMs: 800, o: 16, pitch: 6, dir: 100, scatter: 100),
            gran(time: 50, grainMs: 800, o: 16, pitch: 7, dir: 50, scatter: 50, fb: 90, freeze: 100),
        ]
        for (i, p) in combos.enumerated() {
            let fam = PHDelayFamily(sampleRate: 48000)
            let x = noise(25 * 48000, seed: UInt32(i + 1), amp: 0.4)      // longer than the 5.4 s history: wrap-around is exercised
            var q = p; q[.mix] = 100
            let (l, r) = render("gran2", q, x, x, fam: fam)
            XCTAssertTrue(l.allSatisfy { $0.isFinite } && r.allSatisfy { $0.isFinite }, "combo \(i)")
            XCTAssertLessThanOrEqual(max(peak(l), peak(r)), 4, "combo \(i)")
            XCTAssertLessThanOrEqual(fam.granularStats().active, 96)
            XCTAssertEqual(fam.granularStats().refused, 0, "combo \(i): the pool never ran dry")
        }
    }

    func testFeedbackGenerationsStayBoundedAndTransformed() {
        // pitched + reversed grains recirculating for 30 s never exceed full scale, and a second generation really exists
        var p = gran(time: granTime(0.5), grainMs: 120, o: 3, pitch: 5, dir: 50, scatter: 10, fb: 100, damp: 40); p[.mix] = 100
        let x = noise(30 * 48000, seed: 41, amp: 0.3)
        let (l, r) = render("gran2", p, x, x)
        XCTAssertLessThan(max(peak(l, 20 * 48000), peak(r, 20 * 48000)), 1.0)
        // burst into an empty room: with feedback, energy appears one grain-position later than the first pass
        func tail(_ fb: Double) -> Double {
            var q = gran(time: granTime(0.4), grainMs: 100, o: 2, pitch: 3, dir: 0, fb: fb); q[.mix] = 100
            var b = [Float](repeating: 0, count: 6 * 48000); let nz = noise(4800, seed: 3, amp: 0.4); for i in 0..<4800 { b[i] = nz[i] }
            let y = render("gran2", q, b, b).0
            return rms(y, Int(1.2 * 48000), Int(2.4 * 48000))
        }
        XCTAssertGreaterThan(tail(80), 4 * tail(0) + 1e-6)
    }

    func testFreezeHoldsTheHistoryAfterTheInputStops() {
        var p = gran(time: granTime(0.8), grainMs: 150, o: 3, freeze: 0); p[.mix] = 100
        let x = noise(8 * 48000, seed: 51, amp: 0.3)
        // input for 3 s then silence; freeze engages at 2 s
        var inp = x; for i in (3 * 48000)..<inp.count { inp[i] = 0 }
        let frozen = render("gran2", p, inp, inp, ctl: { b in var z = p; if b * 256 > 2 * 48000 { z[.freeze] = 100 }; return z }).0
        let live = render("gran2", p, inp, inp).0
        XCTAssertGreaterThan(rms(frozen, 6 * 48000, 8 * 48000), 0.05)
        XCTAssertLessThan(rms(live, 6 * 48000, 8 * 48000), 0.001)
    }

    func testScaleAwareGrainPitchStaysInTheProjectScale() {
        // A minor, the track's last note is A3 (57): scale degrees +0 / +2 / +4 / +7 are A, C, E, A
        var m = DLMusic(); m.scaleMask = 0b0101_1010_1101; m.rootPC = 9; m.refNote = 57
        XCTAssertEqual(DLScale.degreeShift(0, music: m), 0, accuracy: 1e-9)
        XCTAssertEqual(DLScale.degreeShift(2, music: m), 3, accuracy: 1e-9)
        XCTAssertEqual(DLScale.degreeShift(4, music: m), 7, accuracy: 1e-9)
        XCTAssertEqual(DLScale.degreeShift(7, music: m), 12, accuracy: 1e-9)
        XCTAssertEqual(DLScale.degreeShift(-2, music: m), -4, accuracy: 1e-9)        // A → F
        XCTAssertEqual(DLScale.degreeShift(-7, music: m), -12, accuracy: 1e-9)
        // from C (60) the same degrees give C → E (+4), G (+7): a different shift for the same degree, because the key is respected
        m.refNote = 60
        XCTAssertEqual(DLScale.degreeShift(2, music: m), 4, accuracy: 1e-9)
        XCTAssertEqual(DLScale.degreeShift(4, music: m), 7, accuracy: 1e-9)
        // every random SCALE target, for every note of the scale as the reference, is a scale tone
        for root in [0, 2, 9] {
            for ref in 48...72 {
                var mu = DLMusic(); mu.scaleMask = 0b0101_1010_1101; mu.rootPC = root; mu.refNote = Double(ref)
                for d in [-7, -4, -2, 2, 4, 7] {
                    let target = Double(ref) + DLScale.degreeShift(d, music: mu)
                    let pc = ((Int(target.rounded()) - root) % 12 + 12) % 12
                    XCTAssertNotEqual(mu.scaleMask & (1 << pc), 0, "root \(root) ref \(ref) degree \(d) → \(target)")
                }
            }
        }
    }

    func testScaleArpeggioThroughTheEngineSoundsTheScaleTones() {
        // ARP ▲ (stop 11): grains cycle degrees 0, +2, +4, +7 of the reference note's scale
        var mu = DLMusic(); mu.scaleMask = 0b0101_1010_1101; mu.rootPC = 9; mu.refNote = 57
        var p = gran(time: granTime(1.2), grainMs: 200, o: 0.4, pitch: 11, dir: 0, shape: 0); p[.mix] = 100
        let x = sine(220, 8 * 48000, amp: 0.3)
        let fam = PHDelayFamily(sampleRate: 48000)
        let (l, _) = render("gran2", p, x, x, music: mu, fam: fam)
        // 2 grains/s of 200 ms: sample the centre of grains and read their pitch; they must all be A3-based scale tones
        var found: [Double] = []
        var a = 2 * 48000
        while a < 7 * 48000 {
            if rms(l, a, a + 4800) > 0.05 { found.append(1200 * log2(f0(l, a + 1200, a + 3600) / 220)) }
            a += 24000
        }
        XCTAssertGreaterThanOrEqual(found.count, 3)
        let allowed: [Double] = [0, 300, 700, 1200]
        for c in found { XCTAssertTrue(allowed.contains { abs($0 - c) < 8 }, "grain pitch \(c) ¢ is not one of A, C, E, A'") }
    }

    func testGranularGridLockedOnsetsSitOnTheGrid() {
        // synced 1/8 grains at O 1: the Hann nulls of the wet envelope fall on multiples of 250 ms at 120 bpm
        var p = gran(time: 0, grainMs: 250, o: 1, shape: 0); p[.time] = knobFromSyncDiv(3)
        p[.grain] = 100 * log(0.25 / 0.005) / log(0.8 / 0.005); p[.dens] = 100 * log(1.0 / 0.2) / log(16 / 0.2); p[.mix] = 100
        let x = sine(1000, 8 * 48000, amp: 0.3)
        let (l, _) = render("gran2", p, x, x, synced: true, bpm: 120, music: gridMusic())
        var env: [Double] = []
        for a in stride(from: 0, to: l.count - 96, by: 96) { env.append(rms(l, a, a + 96)) }
        let top = env.max() ?? 1
        var nulls: [Double] = []
        var i = 2
        while i < env.count - 2 {
            if env[i] < 0.12 * top { var j = i; var ws = 0.0, ts = 0.0; while j < env.count && env[j] < 0.12 * top { let w = 0.12 * top - env[j]; ws += w; ts += w * Double(j * 96 + 48); j += 1 }; if j - i >= 2 { nulls.append(ts / ws) }; i = j } else { i += 1 }
        }
        let late = nulls.filter { $0 > 2 * 48000 && $0 < 7.5 * 48000 }
        XCTAssertGreaterThanOrEqual(late.count, 10)
        for n in late { let ph = n.truncatingRemainder(dividingBy: 12000); XCTAssertLessThan(min(ph, 12000 - ph), 100, "null at \(n / 48) ms") }
    }

    // MARK: whole processor / pool
    func testDelayFamilyThroughTheTrackProcessorAndAllFourSlots() {
        let bus = noise(48000, seed: 61, amp: 0.3)
        var slots = [FXSlotConfig(), FXSlotConfig(), FXSlotConfig(), FXSlotConfig()]
        let kinds = ["tape2", "pitch2", "reverse2", "gran2"]
        for i in 0..<4 {
            var s = FXSlotConfig(type: "delay", mode: kinds[i], params: [:])
            for n in fxParams("delay", kinds[i]) { s.params[n] = fxParamDefault(mode: kinds[i], key: n) }
            for k in FXParam.allCases { s.runtimeParams[k.rawValue] = s.params[fxParamName(k)] ?? 50 }
            slots[i] = s
        }
        slots[1].type = "reverb"; slots[1].mode = "hall2"
        for n in fxParams("reverb", "hall2") { slots[1].params[n] = fxParamDefault(mode: "hall2", key: n) }
        for k in FXParam.allCases { slots[1].runtimeParams[k.rawValue] = slots[1].params[fxParamName(k)] ?? 50 }
        let proc = TrackFXProcessor(); proc.prepare(slots: slots)
        var b = bus
        var l = [Float](repeating: 0, count: bus.count), r = l
        let lfos = [LFOConfig](repeating: LFOConfig(), count: 3)
        var mus = DLMusic(); mus.refNote = 60
        b.withUnsafeMutableBufferPointer { bp in l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            var pos = 0
            while pos < bus.count {
                let f = min(256, bus.count - pos)
                mus.sampleTime = Int64(pos)
                proc.process(bp.baseAddress! + pos, frames: f, outL: lp.baseAddress! + pos, outR: rp.baseAddress! + pos,
                             slots: slots, lfos: lfos, track: 0, panGainL: 0.7, panGainR: 0.7, bpm: 120, music: mus)
                pos += f
            } } } }
        XCTAssertTrue(l.allSatisfy { $0.isFinite } && r.allSatisfy { $0.isFinite })
        XCTAssertGreaterThan(peak(l), 0.05)
    }

    func testSampleRateChangeOnTheProcessorRebuildsTheEnginesAndKeepsSounding() {
        var slot = FXSlotConfig(type: "delay", mode: "gran2", params: [:])
        for n in fxParams("delay", "gran2") { slot.params[n] = fxParamDefault(mode: "gran2", key: n) }
        slot.params["MIX"] = 100
        for k in FXParam.allCases { slot.runtimeParams[k.rawValue] = slot.params[fxParamName(k)] ?? 50 }
        let slots = [slot, FXSlotConfig(), FXSlotConfig(), FXSlotConfig()]
        let proc = TrackFXProcessor(); proc.prepare(slots: slots)
        let lfos = [LFOConfig](repeating: LFOConfig(), count: 3)
        func run(_ n: Int, _ seed: UInt32) -> [Float] {
            var b = noise(n, seed: seed, amp: 0.3)
            var l = [Float](repeating: 0, count: n), r = l
            b.withUnsafeMutableBufferPointer { bp in l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
                var pos = 0
                while pos < n { let f = min(256, n - pos)
                    proc.process(bp.baseAddress! + pos, frames: f, outL: lp.baseAddress! + pos, outR: rp.baseAddress! + pos, slots: slots, lfos: lfos, track: 0, panGainL: 0.7, panGainR: 0.7, bpm: 120)
                    pos += f } } } }
            return l
        }
        XCTAssertGreaterThan(peak(run(2 * 48000, 1)), 0.01)
        proc.sampleRate = 44100                                    // the device changed: engines are rebuilt for the new rate
        let a = run(2 * 44100, 2)
        XCTAssertTrue(a.allSatisfy { $0.isFinite }); XCTAssertGreaterThan(peak(a, 44100), 0.01)
        proc.sampleRate = 96000
        let b = run(2 * 96000, 3)
        XCTAssertTrue(b.allSatisfy { $0.isFinite }); XCTAssertGreaterThan(peak(b, 96000), 0.01)
    }

    func testVoicePoolCarriesTheMusicalStateToTheEffects() {
        let pool = VoicePool(); pool.extras = PortableExtras(); pool.sampleRate = 48000
        var slot = FXSlotConfig(type: "delay", mode: "gran2", params: [:])
        for n in fxParams("delay", "gran2") { slot.params[n] = fxParamDefault(mode: "gran2", key: n) }
        slot.params["MIX"] = 100; slot.params["PITCH"] = 100.0 / 13 * 10; slot.params["DENS"] = 60
        var chains = Array(repeating: Array(repeating: FXSlotConfig(), count: 4), count: 8)
        chains[0][0] = slot
        pool.setFX(chains: chains, lfos: Array(repeating: Array(repeating: LFOConfig(), count: 3), count: 8), bpm: 120)
        pool.setFXMusic(scaleMask: 0b0101_1010_1101, rootPC: 9)
        pool.setFXClock(anchor: 0, samplesPer16th: 6000, running: true)
        var req = TriggerReq(freq: 220, level: 0.8, track: 0); req.p1.attack = 0.005; req.p2.attack = 0.005
        pool.queue(req)
        var l = [Float](repeating: 0, count: 48000), r = l
        var pos = 0
        while pos < 48000 {
            let n = min(256, 48000 - pos)
            l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in pool.render(left: lp.baseAddress! + pos, right: rp.baseAddress! + pos, frames: n) } }
            pos += n
        }
        XCTAssertTrue(l.allSatisfy { $0.isFinite })
        XCTAssertGreaterThan(peak(l), 0.01)
    }
}
