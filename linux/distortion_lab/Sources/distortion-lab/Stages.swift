import Foundation

// Small Double-precision DSP parts for the candidate experiments (lab only).

struct BQ {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0, z1 = 0.0, z2 = 0.0
    @inline(__always) mutating func run(_ x: Double) -> Double { let y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y }
    static func lp(_ f: Double, _ q: Double, _ fs: Double) -> BQ { let w = 2 * Double.pi * min(f, fs * 0.49) / fs, al = sin(w) / (2 * q), c = cos(w), a0 = 1 + al
        return BQ(b0: (1 - c) / 2 / a0, b1: (1 - c) / a0, b2: (1 - c) / 2 / a0, a1: -2 * c / a0, a2: (1 - al) / a0) }
    static func hp(_ f: Double, _ q: Double, _ fs: Double) -> BQ { let w = 2 * Double.pi * min(f, fs * 0.49) / fs, al = sin(w) / (2 * q), c = cos(w), a0 = 1 + al
        return BQ(b0: (1 + c) / 2 / a0, b1: -(1 + c) / a0, b2: (1 + c) / 2 / a0, a1: -2 * c / a0, a2: (1 - al) / a0) }
    static func peak(_ f: Double, _ dB: Double, _ q: Double, _ fs: Double) -> BQ { let A = pow(10, dB / 40), w = 2 * Double.pi * min(f, fs * 0.49) / fs, al = sin(w) / (2 * q), c = cos(w), a0 = 1 + al / A
        return BQ(b0: (1 + al * A) / a0, b1: -2 * c / a0, b2: (1 - al * A) / a0, a1: -2 * c / a0, a2: (1 - al / A) / a0) }
    static func lowShelf(_ f: Double, _ dB: Double, _ fs: Double) -> BQ { let A = pow(10, dB / 40), w = 2 * Double.pi * min(f, fs * 0.49) / fs, c = cos(w), s = sin(w), al = s / 2 * 2.0.squareRoot(), tA = 2 * A.squareRoot() * al
        let a0 = (A + 1) + (A - 1) * c + tA
        return BQ(b0: A * ((A + 1) - (A - 1) * c + tA) / a0, b1: 2 * A * ((A - 1) - (A + 1) * c) / a0, b2: A * ((A + 1) - (A - 1) * c - tA) / a0,
                  a1: -2 * ((A - 1) + (A + 1) * c) / a0, a2: ((A + 1) + (A - 1) * c - tA) / a0) }
    static func highShelf(_ f: Double, _ dB: Double, _ fs: Double) -> BQ { let A = pow(10, dB / 40), w = 2 * Double.pi * min(f, fs * 0.49) / fs, c = cos(w), s = sin(w), al = s / 2 * 2.0.squareRoot(), tA = 2 * A.squareRoot() * al
        let a0 = (A + 1) - (A - 1) * c + tA
        return BQ(b0: A * ((A + 1) + (A - 1) * c + tA) / a0, b1: -2 * A * ((A - 1) + (A + 1) * c) / a0, b2: A * ((A + 1) + (A - 1) * c - tA) / a0,
                  a1: 2 * ((A - 1) - (A + 1) * c) / a0, a2: ((A + 1) - (A - 1) * c - tA) / a0) }
}
struct OP1 { var z = 0.0; var k = 0.0
    init(_ f: Double, _ fs: Double) { k = 1 - exp(-2 * Double.pi * f / fs) }
    @inline(__always) mutating func lp(_ x: Double) -> Double { z += k * (x - z); return z }
    @inline(__always) mutating func hp(_ x: Double) -> Double { z += k * (x - z); return x - z } }
@inline(__always) func lncosh(_ x: Double) -> Double { let a = abs(x); return a + log1p(exp(-2 * a)) - log(2.0) }
@inline(__always) func softCurve(_ x: Double, s: Double, p: Double) -> Double { x / pow(1 + pow(abs(x / s), p), 1 / p) }
