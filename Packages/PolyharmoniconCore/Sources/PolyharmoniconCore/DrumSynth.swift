import Foundation

public struct DrumRawParams: Codable {
    public var pitch = 50.0; public var decay = 50.0; public var punch = 50.0; public var noise = 50.0
    public init() {}
}
public struct DrumParams: Hashable {
    public var pitch = 1.0; public var decay = 1.1; public var punch = 0.5; public var noise = 0.5
    public init() {}
    public init(pitch: Double, decay: Double, punch: Double, noise: Double) {
        self.pitch = pitch; self.decay = decay; self.punch = punch; self.noise = noise
    }
}

// One-pole highpass for noise shaping
private struct OnePoleHP {
    var a = 0.0, px = 0.0, py = 0.0
    mutating func setFc(_ fc: Double, _ sr: Double) { a = exp(-2 * Double.pi * max(20, fc) / sr) }
    mutating func process(_ x: Double) -> Double { let y = a * (py + x - px); px = x; py = y; return y }
}

// TPT state-variable bandpass
private struct BP {
    var ic1 = 0.0, ic2 = 0.0, a1 = 0.0, a2 = 0.0, a3 = 0.0
    mutating func set(_ fc: Double, _ q: Double, _ sr: Double) {
        let g = tan(Double.pi * min(fc, sr * 0.49) / sr); let k = 1 / q
        a1 = 1 / (1 + g * (g + k)); a2 = g * a1; a3 = g * a2
    }
    mutating func process(_ x: Double) -> Double {
        let v3 = x - ic2; let v1 = a1 * ic1 + a2 * v3; let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1; ic2 = 2 * v2 - ic2; return v1
    }
}

@inline(__always) private func expSweep(_ f0: Double, _ f1: Double, _ t: Double, _ dur: Double) -> Double {
    f0 * pow(f1 / f0, min(1, t / max(1e-4, dur)))
}
@inline(__always) private func expDecay(_ peak: Double, _ t: Double, _ dur: Double) -> Double {
    peak * exp(-t / max(1e-4, dur) * 6.9)
}

// Ported from the prototype's playDrum() switch. dt = drum index % 16.
public enum DrumSynth {
    private struct CacheKey: Hashable {
        let dt: Int
        let params: DrumParams
        let sampleRate: Double
    }
    private static let cacheLock = NSLock()
    private static var cache: [CacheKey: [Float]] = [:]

    public static func resolve(_ r: DrumRawParams) -> DrumParams {
        DrumParams(pitch: 0.5 + r.pitch / 100,
                   decay: 0.1 + (r.decay / 100) * 2,
                   punch: r.punch / 100,
                   noise: r.noise / 100)
    }

    public static func render(dt rawDt: Int, p: DrumParams, sr: Double) -> [Float] {
        let dt = ((rawDt % 16) + 16) % 16
        // Noise-based voices intentionally receive fresh random samples on every hit. The
        // remaining voices are deterministic for (type, params, sample rate) and are safe to
        // reuse without changing their musical behavior.
        let deterministic = dt == 0 || dt == 5 || dt == 6 || dt == 7 || dt == 8 || dt == 10 || dt == 14 || dt == 15
        if deterministic {
            let key = CacheKey(dt: dt, params: p, sampleRate: sr)
            cacheLock.lock()
            if let cached = cache[key] {
                cacheLock.unlock()
                return cached
            }
            cacheLock.unlock()
            let rendered = renderUncached(dt: dt, p: p, sr: sr)
            cacheLock.lock()
            // Bounded by count x hit size: a kick is up to ~160 KB, and an LFO / strip / SPIRAL on
            // drum pitch makes every hit a new key — 512 entries could reach ~80 MB before clearing.
            if cache.count >= 48 { cache.removeAll(keepingCapacity: true) }
            cache[key] = rendered
            cacheLock.unlock()
            return rendered
        }
        return renderUncached(dt: dt, p: p, sr: sr)
    }

    private static func renderUncached(dt: Int, p: DrumParams, sr: Double) -> [Float] {
        var total = 0.5
        switch dt {
        case 0, 8: total = max(0.45, 0.35 * p.decay + 0.1)
        case 1, 9, 12: total = 0.25 * p.decay + 0.06
        case 2, 10: total = 0.3 * p.decay + 0.05
        case 3, 4, 11, 13:
            let base = (dt == 4 || dt == 13) ? 0.45 : (dt == 11 ? 0.18 : 0.08)
            total = base * p.decay * (dt == 13 ? 2 : 1) + 0.03
        default: total = (dt >= 14 ? 0.2 : 0.45) * p.decay + 0.05
        }
        let n = max(1, Int(total * sr))
        var out = [Float](repeating: 0, count: n)
        let tau = 2 * Double.pi

        if dt == 0 || dt == 8 {                              // kick
            let sf = (dt == 8 ? 200.0 : 150.0) * p.pitch * (1 + p.punch)
            let ef = 45 * p.pitch
            let dec = 0.35 * p.decay, sweep = 0.12 * p.decay
            var ph = 0.0
            for i in 0..<n {
                let t = Double(i) / sr
                ph += expSweep(sf, ef, t, sweep) / sr
                out[i] = Float(sin(tau * ph) * expDecay(1 + p.punch * 0.5, t, dec))
            }
        } else if dt == 1 || dt == 9 || dt == 12 {           // snare / clap / rim
            let isRim = dt == 12
            let nDur = (isRim ? 0.05 : 0.18) * p.decay
            let ng = isRim ? 0.2 : 0.8
            let of = isRim ? 300.0 : 180.0
            let oDec = 0.1 * p.decay
            var hp = OnePoleHP(); hp.setFc((isRim ? 2200 : 1200) * p.pitch, sr)
            var ph = 0.0
            for i in 0..<n {
                let t = Double(i) / sr
                let nz = hp.process(Double.random(in: -1...1)) * ng * p.noise * exp(-t / max(1e-4, nDur) * 6.9)
                let f = expSweep(of * p.pitch * (1 + p.punch), of * p.pitch, t, 0.05)
                ph += f / sr
                let tri = 4 * abs((ph - floor(ph)) - 0.5) - 1
                let oEnv = expDecay(0.8 * (1 - p.noise) * (1 + p.punch), t, oDec)
                out[i] = Float(nz + tri * oEnv)
            }
        } else if dt == 2 || dt == 10 {                      // closed hat / cowbell
            let dec = 0.25 * p.decay
            if dt == 10 {
                var bp = BP(); bp.set(800, 2.0, sr)
                var p1 = 0.0, p2 = 0.0
                for i in 0..<n {
                    let t = Double(i) / sr
                    p1 += 540 * p.pitch / sr; p2 += 800 * p.pitch / sr
                    let sq = ((p1 - floor(p1)) < 0.5 ? 1.0 : -1.0) + ((p2 - floor(p2)) < 0.5 ? 1.0 : -1.0)
                    let env = (t < 0.01 ? t / 0.01 : 1) * expDecay(0.8, max(0, t - 0.01), dec)
                    out[i] = Float(bp.process(sq * 0.5) * env)
                }
            } else {
                var bp = BP(); bp.set(1500 * p.pitch, 0.8, sr)
                for i in 0..<n {
                    let t = Double(i) / sr
                    let env = (t < 0.005 ? t / 0.005 : 1) * expDecay(0.8 * p.noise, max(0, t - 0.005), dec)
                    out[i] = Float(bp.process(Double.random(in: -1...1)) * env)
                }
            }
        } else if dt == 3 || dt == 4 || dt == 11 || dt == 13 {  // hats / shaker / cymbal
            let isLong = dt == 4 || dt == 13, isShaker = dt == 11
            let dur = (isLong ? 0.4 : isShaker ? 0.15 : 0.06) * p.decay * (dt == 13 ? 2 : 1)
            let atk = isShaker ? 0.03 : 0.005
            let peak = 0.5 * p.noise * (isShaker ? 0.4 : 1)
            var hp = OnePoleHP(); hp.setFc((isShaker ? 4000 : 7000) * p.pitch, sr)
            for i in 0..<n {
                let t = Double(i) / sr
                let env = t < atk ? peak * (t / atk) : expDecay(peak, t - atk, dur)
                out[i] = Float(hp.process(Double.random(in: -1...1)) * env)
            }
        } else {                                             // toms / perc / zap / laser / noise
            let bf: Double = dt == 5 ? 90 : dt == 6 ? 140 : dt == 7 ? 300 : dt == 14 ? 400 : dt == 15 ? 1200 : 100
            let pm = dt >= 14 ? 4 + p.punch * 5 : 1 + p.punch
            let dec2 = (dt >= 14 ? 0.15 : 0.4) * p.decay
            let sweepDur = (dt >= 14 ? 0.1 : 0.15) * p.decay
            var ph = 0.0
            for i in 0..<n {
                let t = Double(i) / sr
                ph += expSweep(bf * p.pitch * pm, bf * p.pitch * 0.8, t, sweepDur) / sr
                let frac = ph - floor(ph)
                var o = 0.0
                if dt == 7 { o = 4 * abs(frac - 0.5) - 1 }
                else if dt >= 14 { o = frac < 0.5 ? 1 : -1 }
                else { o = sin(tau * ph) }
                out[i] = Float(o * expDecay(1 + p.punch * 0.3, t, dec2))
            }
        }
        return out
    }
}
