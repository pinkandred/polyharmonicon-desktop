import Foundation

// =====================================================================================
// WAVE factory set (ids 17…28): twelve tables written for the new wavetable voice. Every table is a journey — frames run
// from dull/simple to bright/complex (or one character to the next), so SCAN ENV and VEL>SCAN, which push the position
// toward the end of the table, always mean "more". All frames are additive (band-limited by construction, sine-series
// phase, so neighbouring frames are phase-aligned and blend as harmonics fading in and out), except ALIEN BLOOM, which
// uses seeded random phases on purpose. Everything is deterministic (no Float.random): the same table every launch.
// 5 frames each (4 for SUB DRONE/SILK): the classic 2…4 limit only applies to drawn tables.
// How they were made and why: linux/WAVETABLE_DSP_RESEARCH.md §11.
// =====================================================================================

public enum WaveFactorySet {
    /// One conditioned (DC-free, peak-normalised) cycle from harmonic amplitudes, with optional per-harmonic phase.
    static func frame(_ amps: [Float], phases: [Double]? = nil) -> [Float] {
        let n = kWavetableFrameLen
        var f = [Float](repeating: 0, count: n)
        for (h, a) in amps.enumerated() where a != 0 {
            let ph = phases?[h] ?? 0
            for i in 0..<n { f[i] += a * Float(sin(Double(h + 1) * 2.0 * Double.pi * Double(i) / Double(n) + ph)) }
        }
        return WavetableDSP.conditioned(f)
    }
    /// Sparse spectrum: [(harmonic number, amplitude)].
    static func sparse(_ p: [(Int, Float)]) -> [Float] {
        var h = [Float](repeating: 0, count: (p.map { $0.0 }.max() ?? 1))
        for (k, a) in p { h[k - 1] = a }
        return h
    }
    static func gauss(_ k: Float, _ c: Float, _ w: Float) -> Float { expf(-powf((k - c) / w, 2)) }

    public static func build() -> [Wavetable] {
        var out: [Wavetable] = []
        func add(_ id: Int, _ name: String, _ frames: [[Float]]) {
            out.append(Wavetable(id: id, name: name, frames: frames, isCurated: true, dateDrawn: nil))
        }
        func F(_ a: [Float]) -> [Float] { frame(a) }

        // 17 SILK — five static waves that are each worth holding: sine, soft triangle, warm, saw-ish, singing
        add(17, "Silk", [
            F([1]),
            F([1, 0, 0.11, 0, 0.04, 0, 0.02]),
            F([1, 0.35, 0.18, 0.10, 0.06, 0.03]),
            F((1...16).map { 1 / Float($0) * (1 - Float($0) / 24) }),
            F((1...28).map { 1 / powf(Float($0), 0.85) }),
        ])
        // 18 GLASS HARP — sparse partials that climb and thin out: struck crystal, then its overtones drifting upward
        add(18, "Glass Harp", [
            F(sparse([(1, 1), (5, 0.45)])),
            F(sparse([(1, 1), (3, 0.30), (7, 0.50), (11, 0.30)])),
            F(sparse([(1, 0.8), (4, 0.4), (7, 0.5), (10, 0.5), (13, 0.4)])),
            F(sparse([(1, 0.6), (6, 0.4), (9, 0.5), (13, 0.5), (17, 0.4), (22, 0.3)])),
            F(sparse([(1, 0.4), (8, 0.4), (13, 0.5), (19, 0.5), (26, 0.45), (34, 0.3)])),
        ])
        // 19 LIQUID VOWEL — a glottal spectrum through moving formants (u o a e i), in harmonic numbers: the vowel rides the pitch
        func vowel(_ f1: Float, _ f2: Float) -> [Float] {
            (1...40).map { k in
                let kf = Float(k)
                return (1 / kf) * (0.25 + 2.6 * gauss(kf, f1, 1.1) + 1.7 * gauss(kf, f2, 1.6))
            }
        }
        add(19, "Liquid Vowel", [ F(vowel(2.3, 6.7)), F(vowel(3.5, 6.2)), F(vowel(5.6, 8.4)), F(vowel(4.1, 14.0)), F(vowel(2.0, 17.6)) ])
        // 20 HOLLOW REED — sine, clarinet (odd), wider clarinet, oboe (all, bump), nasal
        func odd(_ n: Int, _ p: Float, even: Float) -> [Float] { (1...n).map { $0 % 2 == 1 ? 1 / powf(Float($0), p) : even / Float($0) } }
        add(20, "Hollow Reed", [
            F([1]),
            F(odd(15, 0.8, even: 0.03)),
            F(odd(31, 0.9, even: 0.10)),
            F((1...36).map { k in (1 / Float(k).squareRoot()) * (0.3 + 1.6 * gauss(Float(k), 6, 2.5)) }),
            F((1...40).map { k in (1 / Float(k).squareRoot()) * (0.15 + 2.4 * gauss(Float(k), 12, 2.5)) }),
        ])
        // 21 CHOIR STACK — octave-and-fifth stacks filling in from three partials to a full chord of harmonics
        add(21, "Choir Stack", [
            F(sparse([(1, 1), (2, 0.4), (3, 0.3)])),
            F(sparse([(1, 1), (2, 0.5), (3, 0.5), (4, 0.3), (5, 0.3), (7, 0.2)])),
            F(sparse([(1, 1), (2, 0.6), (3, 0.55), (4, 0.4), (5, 0.35), (6, 0.3), (7, 0.25), (8, 0.2)])),
            F(sparse([(1, 1), (2, 0.5), (3, 0.6), (4, 0.5), (5, 0.5), (6, 0.4), (7, 0.3), (8, 0.3), (9, 0.25), (10, 0.2), (12, 0.2), (15, 0.15)])),
            F((1...32).map { powf(0.86, Float($0)) }),
        ])
        // 22 BRASS SWELL — one spectrum with a brightness dial: exp(−k/c), c = 1.2 … 16 (scan up = brighter, always)
        add(22, "Brass Swell", [1.2, 2.2, 4.0, 8.0, 16.0].map { c in F((1...56).map { expf(-Float($0 - 1) / Float(c)) }) })
        // 23 BELL STRIKE — bell-like partial sets; the later frames are the inharmonic-sounding high ones
        add(23, "Bell Strike", [
            F(sparse([(1, 1), (2, 0.5), (3, 0.25)])),
            F(sparse([(1, 1), (2, 0.7), (4, 0.5), (5, 0.4), (6, 0.3)])),
            F(sparse([(1, 0.9), (4, 0.6), (6, 0.6), (9, 0.5), (11, 0.4)])),
            F(sparse([(1, 0.7), (6, 0.5), (9, 0.6), (13, 0.6), (16, 0.5), (21, 0.4)])),
            F(sparse([(1, 0.5), (9, 0.5), (13, 0.6), (19, 0.6), (25, 0.5), (31, 0.4), (38, 0.3)])),
        ])
        // 24 DIGITAL COMB — harmonics kept only at multiples of n (plus the fundamental): n = 6, 4, 3, 2, 1 (sparse → full saw, so scan up = brighter).
        // The PPG-style hard digital scan.
        add(24, "Digital Comb", [6, 4, 3, 2, 1].map { n in F((1...60).map { k in (k == 1 || k % n == 0) ? 1 / Float(k) : 0 }) })
        // 25 ALIEN BLOOM — seeded random spectral peaks, seeded random phases; five unrelated-but-smooth shapes
        var seed: UInt64 = 0xA11E17B100F
        func rnd() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) }
        var alien: [[Float]] = []
        for _ in 0..<5 {
            let peaks = (0..<5).map { _ in (2 + rnd() * 34, 0.8 + rnd() * 2.5, 0.4 + rnd() * 0.8) }
            let amps: [Float] = (1...44).map { k in
                var a: Float = 0.05
                for (c, w, g) in peaks { a += g * gauss(Float(k), c, w) }
                return a / Float(k).squareRoot()
            }
            let ph = (0..<44).map { _ in Double(rnd()) * 2 * Double.pi }
            alien.append(frame(amps, phases: ph))
        }
        add(25, "Alien Bloom", alien)
        // 26 SUB DRONE — low-partial stacks with authority: fundamental, then the second, third and fifth leaning in
        add(26, "Sub Drone", [
            F([1, 0.2]),
            F([1, 0.6, 0.3]),
            F([1, 0.35, 0.6, 0.15, 0.3]),
            F([1, 0.8, 0.7, 0.5, 0.4, 0.3, 0.22, 0.15, 0.1]),
        ])
        // 27 CRYSTAL NOTCH — a saw with a hole that travels up the spectrum: the filter sweep, inside the oscillator
        add(27, "Crystal Notch", [3, 6, 11, 19, 32].map { c in
            F((1...64).map { k in (1 / Float(k)) * (1 - 0.95 * gauss(Float(k), Float(c), Float(c) / 4 + 0.5)) })
        })
        // 28 AIR SHIMMER — a low fundamental with a band of high partials that rises: breath, sparkle, thin glass
        add(28, "Air Shimmer", [10, 14, 19, 26, 35].map { c in
            F((1...60).map { k in k == 1 ? 1 : 0.42 * gauss(Float(k), Float(c), 3.2) })
        })
        return out
    }
}
