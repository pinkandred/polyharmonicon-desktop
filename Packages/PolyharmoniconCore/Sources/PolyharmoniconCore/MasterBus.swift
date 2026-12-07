import Foundation

// ============================================================
//  MasterBus — glue compressor + soft-clip ceiling on the summed mix.
//  The 8 track buses sum raw into the output; without this stage a
//  busy pattern hard-clips the DAC. Glue: stereo-linked peak detector,
//  1.8:1 above −12 dBFS with a 6 dB soft knee — cohesion, not pumping.
//  Ceiling: transparent below the shoulder, then a tanh curve into a
//  1.0 asymptote, slope-continuous at the joint.
// ============================================================
public final class MasterBus {
    public init() {}
    private var env: Float = 0
    private var atkK: Float = 0
    private var relK: Float = 0
    private var coeffSR: Double = 0

    private static let threshDB: Float = -12
    private static let slope: Float = 1 - 1 / 1.8       // ratio 1.8:1
    private static let kneeDB: Float = 6
    private static let makeup: Float = 1.26              // +2 dB

    private func updateCoeffs(_ sr: Double) {
        guard sr != coeffSR, sr > 0 else { return }
        coeffSR = sr
        atkK = Float(1 - exp(-1.0 / (0.008 * sr)))       // 8 ms attack
        relK = Float(1 - exp(-1.0 / (0.180 * sr)))       // 180 ms release
    }

    public func processGlue(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>,
                     frames: Int, sr: Double) {
        updateCoeffs(sr)
        let stereo = l != r
        let halfKnee = MasterBus.kneeDB * 0.5
        // Self-heal: a single NaN/Inf sample from any voice/engine used to poison `env`
        // permanently (NaN comparisons are always false, so the follower could never recover)
        // and then pass straight through to AudioKit's limiter — killing all output for seconds.
        if !env.isFinite { env = 0 }
        for i in 0..<frames {
            // Sanitize the summed mix BEFORE it reaches the follower or the downstream limiter.
            // NaN/Inf here is the root of the "distortion then silence" dropout on rapid notes / strum.
            var sl = l[i]; if !sl.isFinite { sl = 0; l[i] = 0 }
            var sr_ = sl
            if stereo { sr_ = r[i]; if !sr_.isFinite { sr_ = 0; r[i] = 0 } }
            let peak = stereo ? max(abs(sl), abs(sr_)) : abs(sl)
            env += (peak > env ? atkK : relK) * (peak - env)
            if env < 1e-12 || !env.isFinite { env = 0 } // denormal flush + non-finite guard
            var grDB: Float = 0
            if env > 1e-6 {
                let over = 20 * log10f(env) - MasterBus.threshDB
                if over > halfKnee {
                    grDB = over * MasterBus.slope
                } else if over > -halfKnee {
                    let t = over + halfKnee
                    grDB = MasterBus.slope * t * t / (2 * MasterBus.kneeDB)
                }
            }
            let g = powf(10, -grDB / 20) * MasterBus.makeup
            l[i] *= g
            if stereo { r[i] *= g }
        }
    }

    @inline(__always) private static func clip(_ x: Float) -> Float {
        if !x.isFinite { return 0 }                      // final guard: never emit NaN/Inf to AudioKit
        let a: Float = 0.5                               // shoulder: linear below −6 dBFS
        let ax = abs(x)
        if ax <= a { return x }
        let y = a + (1 - a) * tanhf((ax - a) / (1 - a))
        return x < 0 ? -y : y
    }

    public func softClip(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, frames: Int) {
        let stereo = l != r
        for i in 0..<frames {
            l[i] = MasterBus.clip(l[i])
            if stereo { r[i] = MasterBus.clip(r[i]) }
        }
    }
}
