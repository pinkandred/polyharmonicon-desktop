import Foundation

// SMPL engine (shared core). Control thread builds `PreparedSample` / `SamplerBank` (all allocation, decoding, loop baking,
// mip pyramids). The render thread only plays banks: no allocation, no locks, no file IO. See linux/SAMPLER_DSP_RESEARCH.md.

/// A zone, prepared for playback: reversed / loop-baked / mip-pyramided padded buffers + zone metadata. Immutable after init.
public final class PreparedSample {
    public static let pad = 48
    public struct Level { public let l: [Float]; public let r: [Float]?; public let count: Int }
    public let levels: [Level]
    public let sampleRate: Double
    public let root: Double              // MIDI note incl. fine tune
    public let rootMidi: Int
    public let gain: Float
    public let lowKey: Int, highKey: Int, lowVel: Int, highVel: Int
    public let loopMode: Int             // 0 off · 1 forward · 2 ping-pong (after validation)
    public let loopStart: Int, loopEnd: Int
    public let attackMs: Double, releaseMs: Double
    public let oneShot: Bool
    public let slot: Int
    public var isStereo: Bool { levels[0].r != nil }
    public var frames: Int { levels[0].count }
    public var byteCount: Int { levels.reduce(0) { $0 + ($1.l.count + ($1.r?.count ?? 0)) * 4 } }

    /// `maxMipLevels`: octave pyramid depth for un-looped samples (each level costs half the previous).
    public init(_ s: SampleSlice, maxMipLevels: Int = 3) {
        let pad = PreparedSample.pad
        var l = s.samples.map { $0.isFinite ? max(-8, min(8, $0)) : 0 }          // NaN / Inf / absurd values never reach the voices
        var r = s.samplesR.flatMap { $0.count == l.count ? $0.map { $0.isFinite ? max(-8, min(8, $0)) : 0 } : nil }
        let n = l.count
        sampleRate = s.sampleRate; rootMidi = s.rootMidi; root = Double(s.rootMidi) - s.tuneCents / 100      // TUNE + raises the pitch: the sample's effective root drops
        gain = s.gain; lowKey = s.lowKey; highKey = s.highKey; lowVel = s.lowVel; highVel = s.highVel
        attackMs = max(0, s.attackMs); releaseMs = min(8000, max(0, s.releaseMs)); oneShot = s.oneShot; slot = s.slot
        var ls = s.loopStart, le = s.loopEnd, mode = s.loopMode
        if mode != 0 && !(ls >= 0 && le <= n && le - ls >= 64) { mode = 0 }
        if s.reverse && n > 0 {
            l.reverse(); r?.reverse()
            if mode != 0 { let a = n - le, b = n - ls; ls = a; le = b }
        }
        if mode == 1 {                                         // forward loop: bake an equal-power cross-fade into the tail
            let x = min(max(0, s.crossfade), ls, (le - ls) / 2)
            if x > 0 {
                func bake(_ d: inout [Float]) {
                    for i in 0..<x {
                        let t = (Double(i) + 0.5) / Double(x)
                        let go = Float(cos(t * .pi / 2)), gi = Float(sin(t * .pi / 2))
                        d[le - x + i] = d[le - x + i] * go + d[ls - x + i] * gi
                    }
                }
                bake(&l); if r != nil { bake(&r!) }
            }
        }
        loopMode = mode; loopStart = ls; loopEnd = le
        func padded(_ d: [Float]) -> [Float] {
            var p = [Float](repeating: 0, count: d.count + 2 * pad)
            for i in 0..<d.count { p[pad + i] = d[i] }
            if mode == 1 {                                     // guard after the loop end continues the loop, so kernel taps near the seam see the loop
                let len = le - ls
                for j in 0..<pad { p[pad + le + j] = d[ls + (j % len)] }
            }
            return p
        }
        var lv = [Level(l: padded(l), r: r.map(padded), count: n)]
        if mode == 0 && n >= 2048 {                            // octave mips by half-band decimation (64-tap, cutoff 0.485·fs)
            let w0 = SamplerKernels.shared.wide[16]            // class 16 = ratio 2; row 0 = phase 0
            for _ in 0..<maxMipLevels {
                let prev = lv[lv.count - 1]
                let m = prev.count / 2
                if m < 512 { break }
                func dec(_ p: [Float]) -> [Float] {
                    var o = [Float](repeating: 0, count: m + 2 * pad)
                    p.withUnsafeBufferPointer { pp in
                        w0.withUnsafeBufferPointer { w in
                            for j in 0..<m {
                                let base = pad + 2 * j - 31
                                var acc: Float = 0
                                for k in 0..<64 { acc += pp[base + k] * w[k] }
                                o[pad + j] = acc
                            }
                        }
                    }
                    return o
                }
                lv.append(Level(l: dec(prev.l), r: prev.r.map(dec), count: m))
            }
        }
        levels = lv
    }
}

/// One track's set of zones plus selection options. Immutable once built; replaced wholesale on every reload.
public final class SamplerBank {
    public let zones: [PreparedSample]
    public let isDrum: Bool
    public var velocityFade: Int
    public var legacyInterpolation: Bool
    public var byteCount: Int { zones.reduce(0) { $0 + $1.byteCount } }
    public init(slices: [SampleSlice], isDrum: Bool, velocityFade: Int = 0, legacyInterpolation: Bool = false) {
        // Deterministic order: key range, then velocity range, then slot, then root.
        zones = slices.filter { !$0.samples.isEmpty }.map { PreparedSample($0, maxMipLevels: legacyInterpolation ? 0 : 3) }
            .sorted { ($0.lowKey, $0.lowVel, $0.slot, $0.rootMidi) < ($1.lowKey, $1.lowVel, $1.slot, $1.rootMidi) }
        self.isDrum = isDrum; self.velocityFade = max(0, min(32, velocityFade)); self.legacyInterpolation = legacyInterpolation
    }

    /// Zone selection for a melodic note. Pure and deterministic (tests rely on it): at most two zones (second = velocity cross-fade partner).
    ///  1. zones whose key range holds the note; if none, the zone(s) with the nearest root (ties: lower root);
    ///  2. of those, the zone whose velocity range holds `vel` (1…127); overlaps → higher lowVel, then nearer root, then order;
    ///     no velocity match → the nearest velocity range;
    ///  3. with velocityFade > 0, within `fade` steps of a layer boundary the neighbouring layer joins, equal-power.
    public func select(note: Int, velocity vel: Int) -> [(zone: PreparedSample, gain: Float)] {
        guard !zones.isEmpty else { return [] }
        var cand = zones.filter { note >= $0.lowKey && note <= $0.highKey }
        if cand.isEmpty {
            let d = zones.map { abs(note - $0.rootMidi) }.min()!
            let nearest = zones.filter { abs(note - $0.rootMidi) == d }
            let lowestRoot = nearest.map { $0.rootMidi }.min()!
            cand = nearest.filter { $0.rootMidi == lowestRoot }
        }
        let v = max(1, min(127, vel))
        func vdist(_ z: PreparedSample) -> Int { v < z.lowVel ? z.lowVel - v : (v > z.highVel ? v - z.highVel : 0) }
        let best = cand.min { a, b in
            let da = vdist(a), db = vdist(b)
            if da != db { return da < db }
            if a.lowVel != b.lowVel { return a.lowVel > b.lowVel }
            let ra = abs(note - a.rootMidi), rb = abs(note - b.rootMidi)
            if ra != rb { return ra < rb }
            return false
        }!
        guard velocityFade > 0 else { return [(best, 1)] }
        let f = velocityFade
        // neighbour below: the candidate whose highVel is the greatest value below best.lowVel
        if v - best.lowVel < f, let lo = cand.filter({ $0.highVel < best.lowVel && $0 !== best }).max(by: { $0.highVel < $1.highVel }) {
            let x = Double(v - best.lowVel + f) / Double(2 * f)            // 0.5 at the boundary → 1 at +f
            return [(best, Float(sin(x * .pi / 2))), (lo, Float(cos(x * .pi / 2)))]
        }
        if best.highVel - v < f, let hi = cand.filter({ $0.lowVel > best.highVel && $0 !== best }).min(by: { $0.lowVel < $1.lowVel }) {
            let x = Double(best.highVel - v + f) / Double(2 * f)
            return [(best, Float(sin(x * .pi / 2))), (hi, Float(cos(x * .pi / 2)))]
        }
        return [(best, 1)]
    }
}

/// Render-thread side. Single-owner: every method runs on the audio thread (or on a test thread acting as one).
public final class SamplerEngine {
    public static let voiceCount = 32, ghostCount = 8
    struct Voice {
        var active = false
        var prep: PreparedSample? = nil
        var level = 0
        var pos = 0.0, dir = 1.0, rate = 1.0
        var cls = 0                      // 0 = narrow kernel, k > 0 = wide class k
        var legacy = false
        var gain: Float = 1
        var track = 0, note = 0, gateId = 0
        var releasing = false
        var atk: Float = 1, atkStep: Float = 1
        var rel: Float = 1, relStep: Float = 0.01
        var age = 0
        var oneShot = false
    }
    private(set) var voices = [Voice](repeating: Voice(), count: SamplerEngine.voiceCount + SamplerEngine.ghostCount)
    public private(set) var banks = [SamplerBank?](repeating: nil, count: phTrackCount)
    public private(set) var sampleRate: Double
    private var scratchL: [Float], scratchR: [Float]
    public private(set) var steals = 0

    public init(sampleRate: Double, maxFrames: Int = 8192) {
        self.sampleRate = sampleRate
        scratchL = [Float](repeating: 0, count: maxFrames); scratchR = scratchL
        _ = SamplerKernels.shared
    }
    public var activeVoices: Int { voices.reduce(0) { $0 + ($1.active ? 1 : 0) } }

    public func setBank(track t: Int, _ b: SamplerBank?) {
        guard t >= 0, t < phTrackCount else { return }
        banks[t] = b
        for i in voices.indices where voices[i].active && voices[i].track == t { voices[i].releasing = true; }
    }

    public func noteOn(track t: Int, note: Int, velocity: Double, level: Double, gateId: Int) {
        guard t >= 0, t < phTrackCount, let bank = banks[t] else { return }
        let v = max(1, min(127, Int((velocity * 127).rounded(.up))))
        let picks: [(zone: PreparedSample, gain: Float)]
        if bank.isDrum {
            var chosen: PreparedSample?
            for z in bank.zones { let root = 30 + z.slot * 5; if note == root || note == root - 12 || note == root + 12 { chosen = z; break } }
            guard let z = chosen else { return }
            picks = [(z, 1)]
        } else { picks = bank.select(note: note, velocity: v) }
        for p in picks where p.gain > 0.0005 { start(p.zone, bank: bank, t: t, note: note, level: level * Double(p.gain), gateId: gateId) }
    }

    private func start(_ z: PreparedSample, bank: SamplerBank, t: Int, note: Int, level: Double, gateId: Int) {
        let n = SamplerEngine.voiceCount
        var idx = -1
        for i in 0..<n where !voices[i].active { idx = i; break }
        if idx < 0 {                                     // steal: a releasing voice first (quietest), else the oldest — it fades out as a ghost
            var best = -1
            for i in 0..<n where voices[i].releasing && (best < 0 || voices[i].rel < voices[best].rel) { best = i }
            if best < 0 { for i in 0..<n where best < 0 || voices[i].age > voices[best].age { best = i } }
            idx = best; steals += 1
            for g in n..<voices.count where !voices[g].active {
                voices[g] = voices[best]; voices[g].releasing = true; voices[g].oneShot = false
                voices[g].relStep = Float(1 / max(1, 0.003 * sampleRate)); break
            }
        }
        let legacy = bank.legacyInterpolation
        var ratio = pow(2.0, (Double(note) - z.root) / 12) * z.sampleRate / sampleRate
        let hasMips = z.levels.count > 1
        var lvl = 0, rr = ratio
        if legacy { lvl = 0 }
        else if hasMips && ratio >= 2 { lvl = min(z.levels.count - 1, Int(log2(ratio))); rr = ratio / Double(1 << lvl) }
        if rr > 8 && !legacy { rr = 8; ratio = rr * Double(1 << lvl) }          // beyond +36 st on a sample without mips the read is capped (looped samples have none)
        var v = Voice()
        v.active = true; v.prep = z; v.level = lvl; v.pos = 0; v.dir = 1; v.rate = rr; v.legacy = legacy
        v.cls = (legacy || rr <= 1.0000001) ? 0 : SamplerKernels.classFor(ratio: rr)
        v.gain = Float(max(0, min(4, level))) * z.gain
        v.track = t; v.note = note; v.gateId = gateId; v.oneShot = z.oneShot
        v.atk = 0; v.atkStep = Float(1 / max(1, z.attackMs * 0.001 * sampleRate))
        v.rel = 1; v.relStep = Float(1 / max(1, z.releaseMs * 0.001 * sampleRate))
        voices[idx] = v
    }

    public func noteOff(track t: Int, note: Int) {
        for i in voices.indices where voices[i].active && !voices[i].oneShot && voices[i].track == t && voices[i].note == note { voices[i].releasing = true }
    }
    public func gateOff(_ gid: Int) {
        guard gid != 0 else { return }
        for i in voices.indices where voices[i].active && !voices[i].oneShot && voices[i].gateId == gid { voices[i].releasing = true }
    }
    /// Every voice of one track leaves through its own release (one-shots and loops included): the track's engine changed away from SMPL.
    public func releaseTrack(_ t: Int) {
        for i in voices.indices where voices[i].active && voices[i].track == t { voices[i].releasing = true; voices[i].oneShot = false }
    }
    public func allOff() { for i in voices.indices { voices[i].active = false } }

    /// Adds into the per-track mid / side buses (L = mid + side, R = mid − side).
    public func render(frames f: Int, buses: inout [[Float]], sides: inout [[Float]]) {
        guard f <= scratchL.count else { return }
        for vi in voices.indices where voices[vi].active {
            guard let prep = voices[vi].prep else { voices[vi].active = false; continue }
            renderVoice(vi, prep, frames: f, bus: &buses[voices[vi].track], side: &sides[voices[vi].track])
        }
    }

    @inline(__always) private static func ld(_ p: UnsafePointer<Float>) -> SIMD8<Float> {
        UnsafeRawPointer(p).loadUnaligned(as: SIMD8<Float>.self)
    }

    private func renderVoice(_ vi: Int, _ prep: PreparedSample, frames f: Int, bus: inout [Float], side: inout [Float]) {
        var v = voices[vi]
        let lev = prep.levels[v.level]
        let n = lev.count
        let pad = PreparedSample.pad
        let stereo = lev.r != nil
        let mode = prep.loopMode
        let ls = Double(prep.loopStart) / Double(1 << v.level), le = Double(prep.loopEnd) / Double(1 << v.level)
        let loopLen = le - ls
        let K = SamplerKernels.shared
        let taps = v.cls == 0 ? SamplerKernels.narrowTaps : SamplerKernels.wideTaps
        let phases = Double(v.cls == 0 ? SamplerKernels.narrowPhases : SamplerKernels.widePhases)
        let table = v.cls == 0 ? K.narrow : K.wide[v.cls]
        let rate = v.rate
        bus.withUnsafeMutableBufferPointer { bp in
        side.withUnsafeMutableBufferPointer { sp in
        table.withUnsafeBufferPointer { tp in
        lev.l.withUnsafeBufferPointer { lp in
        (lev.r ?? lev.l).withUnsafeBufferPointer { rp in
            let wbase = tp.baseAddress!, lb = lp.baseAddress!, rb = rp.baseAddress!
            var i = 0
            while i < f {
                if mode == 0 { if v.pos >= Double(n) { v.active = false; break } }
                else if mode == 1 { while v.pos >= le { v.pos -= loopLen } }
                else {
                    if v.dir > 0 && v.pos >= le { v.pos = le - (v.pos - le); v.dir = -1 }
                    else if v.dir < 0 && v.pos < ls { v.pos = ls + (ls - v.pos); v.dir = 1 }
                }
                let ip = Int(v.pos)
                var yl: Float, yr: Float
                if v.legacy {
                    let fr = Float(v.pos - Double(ip))
                    if ip + 1 >= n { v.active = false; break }
                    yl = lb[pad + ip] * (1 - fr) + lb[pad + ip + 1] * fr
                    yr = stereo ? rb[pad + ip] * (1 - fr) + rb[pad + ip + 1] * fr : yl
                } else {
                    let fph = (v.pos - Double(ip)) * phases
                    let pi0 = Int(fph); let a = Float(fph - Double(pi0))
                    let w0 = wbase + pi0 * taps, w1 = w0 + taps
                    let o = pad + ip - (taps / 2 - 1)
                    let av = SIMD8<Float>(repeating: a)
                    var accL = SIMD8<Float>(repeating: 0), accR = accL
                    var k = 0
                    while k < taps {
                        let a0 = SamplerEngine.ld(w0 + k)
                        let wv = a0 + av * (SamplerEngine.ld(w1 + k) - a0)
                        accL += SamplerEngine.ld(lb + o + k) * wv
                        if stereo { accR += SamplerEngine.ld(rb + o + k) * wv }
                        k += 8
                    }
                    yl = accL.sum(); yr = stereo ? accR.sum() : yl
                }
                var g = v.gain
                if v.atk < 1 { v.atk = min(1, v.atk + v.atkStep); g *= v.atk }
                if v.releasing { v.rel -= v.relStep; if v.rel <= 0 { v.active = false; break }; g *= v.rel }
                if stereo { bp[i] += (yl + yr) * 0.5 * g; sp[i] += (yl - yr) * 0.5 * g } else { bp[i] += yl * g }
                v.pos += v.dir * rate
                v.age += 1
                i += 1
            }
        }}}}}
        voices[vi] = v
    }
}
