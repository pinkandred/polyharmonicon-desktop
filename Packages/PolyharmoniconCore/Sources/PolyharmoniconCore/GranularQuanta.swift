import Foundation

// ============================================================
//  QUANTA — the second GRAN voice (voiceModel 1). The old Grainer (voiceModel 0, CLASSIC) is untouched.
//
//  What a note is: a stream of grains read from the source material. Three things are independent:
//    PITCH    the grain clock locks to the key (DENS at the top of its travel), so the note is in tune whatever the material is;
//             below the lock zone the clock free-runs (sparse grains, rhythm, texture) and the keys transpose the material instead.
//    TIMBRE   what each grain contains: the material read at its own speed (formants stay put) plus SHIFT.
//    TIME     where in the material the playhead is and how fast it moves (POS, TIME, SPRAY), restarted by every note.
//  Everything else is how those grains are made: GRAIN (length, in periods when locked), WINDOW (skew), CHAOS (clock jitter, pitch
//  fuzz, grain-length scatter), WIDTH, TONE, and the two expression amounts VEL>POS / TOUCH. Numbers: linux/GRANULAR_DSP_RESEARCH.md.
//
//  Real-time contract: all storage is allocated in init (control thread); the render path only reads/writes raw pointers,
//  never allocates, never locks. Grain scheduling is per voice and sample-accurate (fractional onset), and a note resets its clock.
// ============================================================

/// Lab-only switches. Defaults are the shipped behaviour.
public struct QuantaTuning {
    public var windowOverride = -1        // -1 = from cfg.window; 0…16 skew family; 17 gauss, 18 tukey, 19 triangle, 20 blackman, 21 half-sine
    public var linearInterp = false       // true = 2-point read instead of Hermite
    public var mip = true                 // false = always read the full-band level
    public var snap = true                // grain starts sit on the material's own pitch grid (period of the sample root): grains stay in phase
    public var sharpFirst = true          // first grain of a note uses a fast-attack window and starts at the playhead
    public var stereoMode = 0             // 0 = auto (golden pan free / offset-read locked), 1 = random pan, 2 = golden pan only, 3 = offset-read only
    public var normOverride: Double = 0   // > 0 = fixed grain-sum gain (lab: measure raw levels)
    public init() {}
}

public struct QuantaLive {
    public var base: UnsafePointer<Float>
    public var n: Int
    public var writeIdx: Int
    public var warm: Int
    public init(base: UnsafePointer<Float>, n: Int, writeIdx: Int, warm: Int) { self.base = base; self.n = n; self.writeIdx = writeIdx; self.warm = warm }
}

private enum QTables {
    static let size = 1024
    static let count = 22
    /// count × (size+1) floats, last entry duplicated so the linear read never leaves the table.
    static let data: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: count * (size + 1))
        func hann(_ u: Double) -> Double { 0.5 - 0.5 * cos(2 * Double.pi * u) }
        for t in 0..<count {
            for i in 0...size {
                let x = Double(i) / Double(size)
                var w = 0.0
                switch t {
                case 0...16:
                    let k = Double(t - 8) / 8                 // -1 swell … 0 Hann … +1 percussive
                    let pk = 0.5 - 0.38 * k
                    let gamma = log(0.5) / log(pk)
                    w = hann(pow(x, gamma))
                case 17:                                      // truncated Gaussian, edges pulled to zero
                    let s = 0.18, e = exp(-0.5 * pow(0.5 / s, 2))
                    w = (exp(-0.5 * pow((x - 0.5) / s, 2)) - e) / (1 - e)
                case 18:                                      // Tukey, 50 % taper
                    let a = 0.5
                    w = x < a / 2 ? hann(x / a) : (x > 1 - a / 2 ? hann((1 - x) / a) : 1)
                case 19: w = 1 - abs(2 * x - 1)               // triangle
                case 20: w = 0.42 - 0.5 * cos(2 * Double.pi * x) + 0.08 * cos(4 * Double.pi * x)
                default: w = sin(Double.pi * x)               // half sine
                }
                p[t * (size + 1) + i] = w < 1e-9 ? 0 : Float(w)   // no subnormals in the table (they would make the grain loop crawl)
            }
        }
        return p
    }()
}

private enum QWinStats {
    /// mean of w² per table (Hann = 0.375): the energy a window contributes, for grain-sum normalisation.
    static let power: [Double] = (0..<QTables.count).map { t in
        var a = 0.0; for i in 0...QTables.size { let w = Double(QTables.data[t * (QTables.size + 1) + i]); a += w * w }
        return a / Double(QTables.size + 1)
    }
}

private struct QGrain {
    var pos = 0.0, pos2 = 0.0, step = 0.0
    var x: Float = 0, dx: Float = 0
    var remaining: Int32 = 0
    var gl: Float = 0, gr: Float = 0
    var wB: Float = 0
    var lvA: Int8 = 0, lvB: Int8 = 0, tab: Int8 = 0
    var off: Int32 = 0
    var live = false, dual = false
}

private struct QVoice {
    var active = false, started = false, gated = false, stolen = false
    var gateId = 0
    var ratio = 1.0, freq = 261.6255653, vel: Float = 1, level: Float = 1
    var elapsed = 0.0, releaseAt = -1.0
    var playhead = 0.0            // fraction of the region
    var liveLag = 0.0             // rolling LIVE ring: how far behind the write head the note is reading (samples)
    var clock = 0.0               // samples until the next grain onset
    var rng: UInt64 = 1
    var nG = 0
    var pan: Float = 0
    var stealGain: Float = 1
    var first = true
    var lz1L: Float = 0, lz2L: Float = 0, lz1R: Float = 0, lz2R: Float = 0
    var panPhase = 0.0
}

public final class QuantaEngine {
    public static let slots = 8, maxPoly = 6, grainCap = 40, maxChunk = 1024
    public var tuning = QuantaTuning()
    public var source: GranularSource?

    private let voices: UnsafeMutablePointer<QVoice>
    private let grains: UnsafeMutablePointer<QGrain>
    private let outL: UnsafeMutablePointer<Float>
    private let outR: UnsafeMutablePointer<Float>
    private let vL: UnsafeMutablePointer<Float>
    private let vR: UnsafeMutablePointer<Float>
    private var noteCounter: UInt64 = 0
    private var panCounter = 0.0
    public private(set) var polyphony = 0

    public init() {
        voices = .allocate(capacity: QuantaEngine.slots); voices.initialize(repeating: QVoice(), count: QuantaEngine.slots)
        grains = .allocate(capacity: QuantaEngine.slots * QuantaEngine.grainCap)
        grains.initialize(repeating: QGrain(), count: QuantaEngine.slots * QuantaEngine.grainCap)
        let m = QuantaEngine.maxChunk
        outL = .allocate(capacity: m); outR = .allocate(capacity: m); vL = .allocate(capacity: m); vR = .allocate(capacity: m)
        for p in [outL, outR, vL, vR] { p.initialize(repeating: 0, count: m) }
        _ = QTables.data
    }
    deinit {
        voices.deallocate(); grains.deallocate(); outL.deallocate(); outR.deallocate(); vL.deallocate(); vR.deallocate()
    }

    public func reset() {
        for j in 0..<QuantaEngine.slots { voices[j] = QVoice() }
    }
    public var activeVoices: Int { (0..<QuantaEngine.slots).filter { voices[$0].active }.count }
    public var activeGrains: Int { (0..<QuantaEngine.slots).reduce(0) { $0 + (voices[$1].active ? voices[$1].nG : 0) } }

    // MARK: notes (render thread, between blocks)

    public func noteOn(ratio: Double, level: Double, gateId: Int) {
        // polyphony: at most maxPoly voices that are not already fading out. The victim fades over ~6 ms in its own slot
        // while the new note takes a free one — no grain is cut mid-window.
        var live = 0
        for j in 0..<QuantaEngine.slots where voices[j].active && !voices[j].stolen { live += 1 }
        if live >= QuantaEngine.maxPoly {
            var best = -1; var bestScore = -Double.infinity
            for j in 0..<QuantaEngine.slots where voices[j].active && !voices[j].stolen {
                let score = (voices[j].releaseAt >= 0 ? 1e6 : 0) + voices[j].elapsed
                if score > bestScore { bestScore = score; best = j }
            }
            if best >= 0 { voices[best].stolen = true }
        }
        var slot = -1
        for j in 0..<QuantaEngine.slots where !voices[j].active { slot = j; break }
        if slot < 0 {   // every slot busy (fast retrigger storm): recycle the quietest fading voice
            var q = Float.infinity
            for j in 0..<QuantaEngine.slots where voices[j].stolen && voices[j].stealGain < q { q = voices[j].stealGain; slot = j }
            if slot < 0 { slot = 0 }
        }
        var v = QVoice()
        v.active = true; v.gated = gateId != 0; v.gateId = gateId
        v.ratio = (ratio.isFinite && ratio > 0) ? ratio : 1
        v.level = Float(min(1.5, max(0, level.isFinite ? level : 0)))
        v.vel = min(1, v.level)
        noteCounter &+= 1
        v.rng = noteCounter &* 0x9E3779B97F4A7C15 | 1
        panCounter += 0.6180339887; panCounter -= floor(panCounter)
        v.pan = Float(panCounter * 2 - 1)
        voices[slot] = v
    }

    public func noteOff(gateId: Int) {
        guard gateId != 0 else { return }
        for j in 0..<QuantaEngine.slots where voices[j].active && voices[j].gated && voices[j].gateId == gateId && voices[j].releaseAt < 0 {
            voices[j].releaseAt = voices[j].elapsed
        }
    }

    // MARK: envelope (same contract as the classic voice: release guard, held curve until the gate lifts)

    private static func env(_ v: QVoice, at t: Double, _ c: GranularConfig) -> Float {
        let a = c.synA, d = c.synD, s = c.synS, r = c.synR
        @inline(__always) func held(_ tt: Double) -> Double {
            if tt < a { return a > 0 ? tt / a : 1 }
            if tt < a + d { return s + (1 - s) * exp(-4 * (tt - a) / max(d, 1e-9)) }
            return s
        }
        if v.gated {
            if v.releaseAt < 0 { return Float(held(t)) }
            let rel = max(v.releaseAt, a * 0.35)
            if t < rel { return Float(held(t)) }
            let x = r > 0 ? (t - rel) / r : 1
            if x >= 1 { return 0 }
            return Float(held(rel) * exp(-5 * x))
        }
        if t >= a + d + r { return 0 }
        if t < a { return Float(a > 0 ? t / a : 1) }
        if t < a + d { return Float(s + (1 - s) * exp(-4 * (t - a) / max(d, 1e-9))) }
        let x = r > 0 ? (t - a - d) / r : 1
        return Float(s * exp(-5 * x))
    }

    @inline(__always) private static func rnd(_ s: inout UInt64) -> Double {
        s ^= s << 13; s ^= s >> 7; s ^= s << 17
        return Double(s >> 11) / Double(1 << 53)
    }
    @inline(__always) private static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t)
    }

    // MARK: derived per-block behaviour of one voice

    fileprivate struct Derived {
        var fg = 100.0            // grain rate, Hz
        var durSamples = 1000.0   // nominal grain length
        var speed = 1.0           // source samples per output sample (before direction / fuzz)
        var wl = 1.0              // 0 = free-running clock … 1 = locked to the key
        var neff = 2.0            // expected overlap (grains sounding at once)
        var norm = 1.0
        var window = 8
        var jitter = 0.0
        var chaos = 0.0
        var spraySamples = 0.0
    }

    private func derive(_ v: QVoice, _ c: GranularConfig, sr: Double, srcRate: Double, regionN: Double, isLive: Bool) -> Derived {
        var d = Derived()
        let dens = min(1, max(0, c.qDensity)), g = min(1, max(0, c.qGrain)), chaos = min(1, max(0, c.qChaos))
        d.wl = QuantaEngine.smooth(0.80, 0.92, dens)
        let fnote = min(8000, max(8, v.freq))
        let fFree = 0.4 * pow(600, min(dens, 0.92) / 0.92)
        d.fg = exp((1 - d.wl) * log(fFree) + d.wl * log(fnote))
        let dFree = 0.004 * pow(125, g)                                // 4 ms … 500 ms
        let dLock = pow(12, g) / fnote                                 // 1 … 12 periods
        var dur = exp((1 - d.wl) * log(dFree) + d.wl * log(dLock))
        // TOUCH: harder = shorter grains (brighter, more transient); softer = longer
        let t = Double(c.qTouch) * (2 * Double(v.vel) - 1)
        dur *= pow(2, -0.9 * t)
        d.durSamples = max(24, dur * sr)
        d.neff = d.durSamples * d.fg / sr
        if d.neff > 36 { d.durSamples = 36 * sr / d.fg; d.neff = 36 }
        let rsr = isLive ? 1.0 : srcRate / sr
        let sh = pow(2, c.qShift / 12)
        let s0 = sh * rsr, s1 = (v.freq / max(1, c.rootHz)) * sh * rsr
        d.speed = exp((1 - d.wl) * log(max(1e-4, s1)) + d.wl * log(max(1e-4, s0)))
        d.chaos = chaos; d.jitter = chaos * chaos
        let sp = min(1, max(0, c.qSpray))
        d.spraySamples = sp < 0.02 ? 0 : min(0.5 * regionN, 0.003 * pow(2700, sp) * (isLive ? sr : srcRate))
        let wi = tuning.windowOverride >= 0 ? tuning.windowOverride
            : Int((min(1, max(0, c.window)) * 16).rounded()) + Int((t * 3).rounded())
        d.window = min(tuning.windowOverride >= 0 ? QTables.count - 1 : 16, max(0, wi))
        // grain-sum normalisation (measured: linux/GRANULAR_DSP_RESEARCH.md §7): output energy follows overlap x window energy,
        // so scale by 1/sqrt(that). Below 0.5 overlap the grains are separate events and are left to get quieter.
        let nPow = max(0.5, d.neff * QWinStats.power[min(QTables.count - 1, d.window)] / 0.375)
        d.norm = tuning.normOverride > 0 ? tuning.normOverride : 1.0 / (0.612 * nPow.squareRoot())
        return d
    }

    // MARK: render

    /// Adds this track's QUANTA voices into mid/side (the engine's stereo convention: L = mid + side, R = mid − side).
    public func render(cfg c: GranularConfig, frames: Int, sr: Double, live: QuantaLive?,
                       bus: UnsafeMutablePointer<Float>, side: UnsafeMutablePointer<Float>) {
        var done = 0
        while done < frames {
            let f = min(QuantaEngine.maxChunk, frames - done)
            renderChunk(cfg: c, frames: f, sr: sr, live: live, bus: bus + done, side: side + done)
            done += f
        }
    }

    private func renderChunk(cfg c: GranularConfig, frames f: Int, sr: Double, live: QuantaLive?,
                             bus: UnsafeMutablePointer<Float>, side: UnsafeMutablePointer<Float>) {
        guard c.active, c.synthMode else { reset(); return }
        let useLive = c.liveSource >= 0
        var regionN = 0.0, liveBase = 0, liveU = 0
        if useLive {
            guard let lv = live, lv.warm > 256 else { return }
            liveU = min(lv.warm, lv.n); liveBase = lv.warm < lv.n ? 0 : lv.writeIdx; regionN = Double(liveU)
        } else {
            guard let s = source else { return }
            regionN = Double(s.count)
        }
        let srcRate = source?.rate ?? sr
        for i in 0..<f { outL[i] = 0; outR[i] = 0 }
        let dt = Double(f) / sr
        let amp = c.mix * c.level
        let tone = Float(min(1, max(0, c.qTone)))
        polyphony = 0
        for j in 0..<QuantaEngine.slots where voices[j].active {
            polyphony += 1
            let vp = voices + j, gp = grains + j * QuantaEngine.grainCap
            if !vp.pointee.started {
                vp.pointee.started = true
                vp.pointee.freq = vp.pointee.ratio * max(1, c.rootHz)
                let ph = c.scrub + c.qVelPos * Double(vp.pointee.vel) * 0.5
                vp.pointee.playhead = ph - floor(ph)
                vp.pointee.liveLag = (1 - vp.pointee.playhead) * regionN
                vp.pointee.clock = 0; vp.pointee.first = true
            }
            var e0 = QuantaEngine.env(vp.pointee, at: vp.pointee.elapsed, c)
            var e1 = QuantaEngine.env(vp.pointee, at: vp.pointee.elapsed + dt, c)
            let sg0 = vp.pointee.stealGain
            var sg1 = sg0
            if vp.pointee.stolen { sg1 = max(0, sg0 - Float(dt / 0.006)) }
            e0 *= sg0; e1 *= sg1
            if !e0.isFinite { e0 = 0 }
            if !e1.isFinite { e1 = 0 }
            let dv = derive(vp.pointee, c, sr: sr, srcRate: srcRate, regionN: regionN, isLive: useLive)
            let timeInc = c.rate * (useLive ? 1.0 / regionN : (srcRate / sr) / regionN)

            // schedule: onsets inside this block (sample-accurate, fractional)
            let audible = e0 > 1e-4 || e1 > 1e-4 || (vp.pointee.gated && vp.pointee.releaseAt < 0)
            var clock = vp.pointee.clock
            while audible && clock < Double(f) {
                let off = max(0, Int(clock.rounded(.up)))
                if off >= f { break }
                if vp.pointee.nG < QuantaEngine.grainCap {
                    spawn(vp, gp, c, dv, sr: sr, srcRate: srcRate, regionN: regionN, offset: off, age: Double(off) - clock,
                          live: useLive, liveBase: liveBase, liveU: liveU, timeInc: timeInc)
                }
                var T = sr / dv.fg
                if dv.jitter > 0 { T *= 1 + dv.jitter * (QuantaEngine.rnd(&vp.pointee.rng) * 2 - 1) }
                clock += max(4, T)
            }
            vp.pointee.clock = clock - Double(f)
            if useLive && !c.frozen { vp.pointee.liveLag += (1 - c.rate) * Double(f) }     // the ring moves on; TIME 0 holds the moment
            vp.pointee.playhead += timeInc * Double(f)
            vp.pointee.playhead -= floor(vp.pointee.playhead)

            // mix the voice's grains (grain-major: each grain's state stays in registers for the whole block)
            for i in 0..<f { vL[i] = 0; vR[i] = 0 }
            var k = vp.pointee.nG - 1
            while k >= 0 {
                renderGrain(gp + k, to: f, live: live, liveBase: liveBase)
                if gp[k].remaining <= 0 { vp.pointee.nG -= 1; gp[k] = gp[vp.pointee.nG] }
                k -= 1
            }
            // voice pan (chord notes spread with WIDTH), envelope ramp, normalisation, tone
            let vpan = Double(vp.pointee.pan) * c.width * 0.6
            let th = (vpan + 1) * Double.pi / 4
            let pl = Float(cos(th) * 2.0.squareRoot()), pr = Float(sin(th) * 2.0.squareRoot())
            let gain = Float(dv.norm) * vp.pointee.level
            var tcoef: (g: Float, k: Float)? = nil
            let tt = Double(c.qTouch) * (2 * Double(vp.pointee.vel) - 1)
            if tone < 0.995 || abs(tt) > 0.01 {
                var fc = 20000 * pow(0.0125, Double(1 - tone)) * pow(2, 2.5 * tt)
                fc = min(0.45 * sr, max(60, fc))
                tcoef = (Float(tan(Double.pi * fc / sr)), Float(2.0.squareRoot()))
            }
            var z1L = vp.pointee.lz1L, z2L = vp.pointee.lz2L, z1R = vp.pointee.lz1R, z2R = vp.pointee.lz2R
            let inv = 1 / Float(f)
            for i in 0..<f {
                let e = (e0 + (e1 - e0) * Float(i) * inv) * gain
                var l = vL[i] * e * pl, r = vR[i] * e * pr
                if let tc = tcoef {
                    let a1 = 1 / (1 + tc.g * (tc.g + tc.k)), a2 = tc.g * a1
                    let v3L = l - z2L; let v1L = a1 * z1L + a2 * v3L; let v2L = z2L + tc.g * v1L
                    z1L = 2 * v1L - z1L; z2L = 2 * v2L - z2L; l = v2L
                    let v3R = r - z2R; let v1R = a1 * z1R + a2 * v3R; let v2R = z2R + tc.g * v1R
                    z1R = 2 * v1R - z1R; z2R = 2 * v2R - z2R; r = v2R
                }
                outL[i] += l; outR[i] += r
            }
            if abs(z1L) < 1e-20 { z1L = 0 }; if abs(z2L) < 1e-20 { z2L = 0 }
            if abs(z1R) < 1e-20 { z1R = 0 }; if abs(z2R) < 1e-20 { z2R = 0 }
            vp.pointee.lz1L = z1L; vp.pointee.lz2L = z2L; vp.pointee.lz1R = z1R; vp.pointee.lz2R = z2R
            if !(z1L.isFinite && z2L.isFinite && z1R.isFinite && z2R.isFinite) {
                vp.pointee.lz1L = 0; vp.pointee.lz2L = 0; vp.pointee.lz1R = 0; vp.pointee.lz2R = 0
            }

            // lifecycle
            vp.pointee.elapsed += dt
            vp.pointee.stealGain = sg1
            let a = c.synA, total = a + c.synD + c.synR
            var dead = false
            if vp.pointee.stolen { dead = sg1 <= 0 }
            else if vp.pointee.gated {
                let rel = vp.pointee.releaseAt
                dead = rel >= 0 && vp.pointee.elapsed >= max(rel, a * 0.35) + c.synR + 0.05
                if vp.pointee.releaseAt < 0 && vp.pointee.elapsed > 60 { vp.pointee.releaseAt = vp.pointee.elapsed }   // stuck-gate guard
            } else { dead = vp.pointee.elapsed >= total + 0.05 }
            if dead { vp.pointee.active = false; vp.pointee.nG = 0 }
        }
        let a = Float(amp)
        for i in 0..<f {
            var l = outL[i], r = outR[i]
            if !l.isFinite { l = 0 }; if !r.isFinite { r = 0 }
            l = max(-6, min(6, l)); r = max(-6, min(6, r))
            if abs(l) < 1e-20 { l = 0 }; if abs(r) < 1e-20 { r = 0 }
            bus[i] += (l + r) * 0.5 * a
            side[i] += (l - r) * 0.5 * a
        }
    }

    // MARK: grains

    private func spawn(_ vp: UnsafeMutablePointer<QVoice>, _ gp: UnsafeMutablePointer<QGrain>, _ c: GranularConfig, _ d: Derived,
                       sr: Double, srcRate: Double, regionN: Double, offset: Int, age: Double, live: Bool, liveBase: Int, liveU: Int,
                       timeInc: Double) {
        var rng = vp.pointee.rng
        defer { vp.pointee.rng = rng }
        let chaos = d.chaos
        var dir = 1.0
        if c.mode == 1 { dir = -1 } else if c.mode == 2 && QuantaEngine.rnd(&rng) < 0.5 { dir = -1 }
        if c.reverse { dir = -dir }
        var mult = 1.0
        if chaos > 0 { mult *= pow(2, 45 * chaos * chaos * (QuantaEngine.rnd(&rng) * 2 - 1) / 1200) }
        if c.scatterMode != 0 && chaos > 0 && QuantaEngine.rnd(&rng) < 0.9 * chaos {
            let table: [Double]
            switch c.scatterMode {
            case 1: table = [12, -12]
            case 2: table = [12, 7, -12]
            case 4: table = c.keyIvals.isEmpty ? [12, -12] : c.keyIvals
            default: table = [12, -12, 24, -24]
            }
            mult *= pow(2, table[Int(QuantaEngine.rnd(&rng) * Double(table.count)) % table.count] / 12)
        }
        let step = d.speed * mult * dir
        let aStep = max(1e-4, abs(step))
        var dur = d.durSamples
        if chaos > 0 { dur *= 1 + 0.35 * chaos * (QuantaEngine.rnd(&rng) * 2 - 1) }
        dur = max(24, dur)
        let first = vp.pointee.first && tuning.sharpFirst
        vp.pointee.first = false

        // region geometry: lo/hi bound the grain's start so it never leaves the material (no grain is cut off mid-window)
        let frozen = c.frozen
        var lo = 1.0, hi = regionN - 2
        if live && !frozen {
            lo = max(0, dur * (1 - aStep)) + 64
            hi = regionN - 64 - max(0, aStep - 1) * dur
            if dir < 0 { lo += (aStep + 1) * dur }
        }
        var span = aStep * dur
        if hi - lo < span + 2 { dur = max(24, (hi - lo - 2) / aStep); span = aStep * dur }
        if hi - lo < span + 2 || dur < 24 { return }
        let fwd = step > 0
        // PITCH-SYNCHRONOUS PLACEMENT: a grain may only start a whole number of root periods from the region start, so every
        // grain holds the same phase of the material's cycle and the output repeats at the grain clock (the key), however the
        // playhead moves or sprays. Without it a moving playhead at natural speed just reconstructs the source (measured).
        let tr = (live || !tuning.snap) ? 0 : srcRate / max(1, c.rootHz)
        // free-running clocks are texture, not pitch: grains there land on random phases of the cycle instead (decorrelated, so
        // a frozen playhead does not turn into a comb filter); the lock zone fades the grid back in.
        let snapThis = tr > 4 && QuantaEngine.rnd(&rng) < d.wl
        let ditherAmt = tr > 4 && !snapThis ? (QuantaEngine.rnd(&rng) - 0.5) * tr : 0
        @inline(__always) func clampStart(_ s0: Double) -> Double {
            let s = snapThis ? (s0 / tr).rounded() * tr : s0 + ditherAmt
            return fwd ? min(max(s, lo), hi - span) : min(max(s, lo + span), hi)
        }
        let ph = vp.pointee.playhead + timeInc * Double(offset)
        var cpos = (ph - floor(ph)) * regionN
        if live && !c.frozen {
            // rolling ring: a note holds the MOMENT it asked for (POS = how far back), so with TIME at its centre detent the grains are
            // identical and the key locks; once that moment would be overwritten (or TIME outruns the head) it is picked again
            cpos = regionN - vp.pointee.liveLag + c.rate * Double(offset)
            if cpos < lo + span + 8 || cpos > hi {
                vp.pointee.liveLag = (1 - min(0.98, max(0.02, c.scrub))) * regionN
                cpos = regionN - vp.pointee.liveLag
            }
        }
        if d.spraySamples > 0 {
            cpos += d.spraySamples * (QuantaEngine.rnd(&rng) * 2 - 1)
            var n = 0
            while (cpos < 0 || cpos > regionN) && n < 4 { if cpos < 0 { cpos = -cpos }; if cpos > regionN { cpos = 2 * regionN - cpos }; n += 1 }
        }
        var start = first ? cpos : cpos - 0.5 * span * (fwd ? 1 : -1)

        // stereo: free-running clocks scatter grains in the field; locked clocks keep every grain identical in time and
        // instead read the left and right channels from slightly different places in the material
        var gl: Float = 1.4142135, gr: Float = 1.4142135
        var dual = false
        var start2 = 0.0
        let w = min(1, max(0, c.width))
        let mode = tuning.stereoMode
        if w > 0 {
            let panAmt = mode == 3 ? 0 : (mode == 0 ? w * (1 - d.wl) : w)
            if panAmt > 0 {
                let u: Double
                if mode == 1 { u = QuantaEngine.rnd(&rng) * 2 - 1 }
                else { vp.pointee.panPhase += 0.6180339887; vp.pointee.panPhase -= floor(vp.pointee.panPhase); u = vp.pointee.panPhase * 2 - 1 }
                let th = (u * panAmt + 1) * Double.pi / 4
                gl = Float(cos(th) * 2.0.squareRoot()); gr = Float(sin(th) * 2.0.squareRoot())
            }
            let dualAmt = mode == 3 ? w : (mode == 0 ? w * d.wl : 0)
            if dualAmt > 0.001 {
                let delta = dualAmt * 0.03 * (live ? sr : srcRate)
                dual = true
                // the right channel also sits up to 0.15 of the material period later than the left (a 54-degree phase
                // offset of the fundamental): stationary, perfectly periodic material would otherwise read identically at any
                // whole number of periods and WIDTH would do nothing
                let quarter = tr > 4 && tuning.stereoMode != 4 ? 0.15 * dualAmt * tr : 0
                start2 = min(clampStart(start + delta) + quarter, hi - span)
                start = clampStart(start - delta)
            }
        }
        if !dual { start = clampStart(start) }
        let al = Double(age)
        var g = QGrain()
        g.step = step
        g.pos = start + step * al
        g.pos2 = dual ? start2 + step * al : 0
        g.dual = dual
        g.gl = gl; g.gr = gr
        g.remaining = Int32(max(8, dur.rounded()))
        g.dx = Float(Double(QTables.size) / dur)
        g.x = Float(al) * g.dx
        g.off = Int32(offset)
        var tab = d.window
        if first && tuning.windowOverride < 0 { tab = max(tab, 15) }
        g.tab = Int8(tab)
        if live {
            g.live = true
            g.pos += Double(liveBase); if dual { g.pos2 += Double(liveBase) }
        } else if tuning.mip && aStep > 1 {
            let k = Int(floor(log2(aStep))) + 1
            let kk = min(GranularSource.levelCount - 1, k)
            if k > kk { g.lvA = Int8(kk); g.lvB = Int8(kk); g.wB = 0 }
            else {
                let lower = Double(1 << (k - 1))
                let t = min(1, max(0, (aStep - lower) / (0.35 * lower)))
                g.lvA = Int8(k - 1); g.lvB = Int8(k); g.wB = Float(t)
            }
        }
        // source level (the sample's loudness normalisation; a live ring is already at mix level)
        if !live, let s = source { let sg = s.gain; g.gl *= sg; g.gr *= sg } else { g.gl *= 0.8; g.gr *= 0.8 }
        gp[vp.pointee.nG] = g
        vp.pointee.nG += 1
    }

    @inline(__always) private static func hermite(_ p: UnsafePointer<Float>, _ pos: Double) -> Float {
        let i = Int(pos), fr = Float(pos - Double(i))
        let s0 = p[i - 1], s1 = p[i], s2 = p[i + 1], s3 = p[i + 2]
        let c1 = 0.5 * (s2 - s0), c2 = s0 - 2.5 * s1 + 2.0 * s2 - 0.5 * s3, c3 = 0.5 * (s3 - s0) + 1.5 * (s1 - s2)
        return ((c3 * fr + c2) * fr + c1) * fr + s1
    }
    @inline(__always) private static func lerp(_ p: UnsafePointer<Float>, _ pos: Double) -> Float {
        let i = Int(pos), fr = Float(pos - Double(i)); return p[i] + fr * (p[i + 1] - p[i])
    }
    @inline(__always) private static func ringRead(_ p: UnsafePointer<Float>, _ n: Int, _ pos: Double) -> Float {
        var i = Int(pos); let fr = Float(pos - Double(i))
        if i >= n { i -= n }
        let im1 = i == 0 ? n - 1 : i - 1
        let i1 = i + 1 >= n ? i + 1 - n : i + 1
        let i2 = i1 + 1 >= n ? i1 + 1 - n : i1 + 1
        let s0 = p[im1], s1 = p[i], s2 = p[i1], s3 = p[i2]
        let c1 = 0.5 * (s2 - s0), c2 = s0 - 2.5 * s1 + 2.0 * s2 - 0.5 * s3, c3 = 0.5 * (s3 - s0) + 1.5 * (s1 - s2)
        return ((c3 * fr + c2) * fr + c1) * fr + s1
    }

    /// Accumulates one grain's samples [off, to) into vL/vR and advances it.
    private func renderGrain(_ gptr: UnsafeMutablePointer<QGrain>, to: Int, live: QuantaLive?, liveBase: Int) {
        let from = Int(gptr.pointee.off)
        gptr.pointee.off = 0
        let n = min(Int(gptr.pointee.remaining), to - from)
        guard n > 0 else { if to - from <= 0 { return }; gptr.pointee.remaining = 0; return }
        var pos = gptr.pointee.pos, pos2 = gptr.pointee.pos2
        let step = gptr.pointee.step
        var x = gptr.pointee.x
        let dx = gptr.pointee.dx, gl = gptr.pointee.gl, gr = gptr.pointee.gr, wB = gptr.pointee.wB
        let tab = QTables.data + Int(gptr.pointee.tab) * (QTables.size + 1)
        let dual = gptr.pointee.dual, herm = !tuning.linearInterp
        let top = Float(QTables.size)
        if gptr.pointee.live {
            guard let lv = live else { gptr.pointee.remaining = 0; return }
            let ring = lv.base, rn = lv.n, rnD = Double(rn)
            for i in from..<(from + n) {
                let xi = min(Int(x), QTables.size - 1), fr = min(x, top) - Float(xi)
                let w = tab[xi] + fr * (tab[xi + 1] - tab[xi])
                var p = pos; if p >= rnD || p < 0 { p -= (p / rnD).rounded(.down) * rnD }          // a single subtraction was not enough at extreme speeds
                let a = QuantaEngine.ringRead(ring, rn, p)
                var b = a
                if dual { var q = pos2; if q >= rnD || q < 0 { q -= (q / rnD).rounded(.down) * rnD }; b = QuantaEngine.ringRead(ring, rn, q) }
                vL[i] += w * a * gl; vR[i] += w * b * gr
                x += dx; pos += step; pos2 += step
            }
        } else if let src = source {
            let A = src.level(Int(gptr.pointee.lvA)), B = src.level(Int(gptr.pointee.lvB))
            let blend = wB > 0
            // A grain at a huge read speed (key × SHIFT × long GRAIN) can walk far past the end of a short region. The read position is kept
            // inside [0, count−2] so the 4-point read never leaves the guard samples (before this, such a grain read neighbouring heap memory:
            // a flaky blow-up in the randomised-patch test, and undefined behaviour in the instrument). Positions inside the region are untouched.
            let maxPos = Double(src.count - 2)
            for i in from..<(from + n) {
                let xi = min(Int(x), QTables.size - 1), fr = min(x, top) - Float(xi)
                let w = tab[xi] + fr * (tab[xi + 1] - tab[xi])
                let pc = pos < 0 ? 0 : (pos > maxPos ? maxPos : pos)
                var a = herm ? QuantaEngine.hermite(A, pc) : QuantaEngine.lerp(A, pc)
                if blend { let bb = herm ? QuantaEngine.hermite(B, pc) : QuantaEngine.lerp(B, pc); a += wB * (bb - a) }
                var b = a
                if dual {
                    let qc = pos2 < 0 ? 0 : (pos2 > maxPos ? maxPos : pos2)
                    b = herm ? QuantaEngine.hermite(A, qc) : QuantaEngine.lerp(A, qc)
                    if blend { let bb = herm ? QuantaEngine.hermite(B, qc) : QuantaEngine.lerp(B, qc); b += wB * (bb - b) }
                }
                vL[i] += w * a * gl; vR[i] += w * b * gr
                x += dx; pos += step; pos2 += step
            }
        } else { gptr.pointee.remaining = 0; return }
        gptr.pointee.pos = pos; gptr.pointee.pos2 = pos2; gptr.pointee.x = x
        gptr.pointee.remaining -= Int32(n)
    }
}
