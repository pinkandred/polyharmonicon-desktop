import XCTest
@testable import PolyharmoniconCore

/// SR-1 tape path invariants. The full measurement suite (response, THD, flutter, noise, aliasing, CPU) is
/// linux/tape_lab (`tape-lab measure`); these are the guards that must never regress.
final class SR1TapeTests: XCTestCase {
    let fs = 48000.0
    let refPeak = pow(10.0, -26.0 / 20.0) * 2.0.squareRoot()      // 0 VU at DRIVE 0.4

    func run(_ tape: SR1Tape, _ x: [Float], on: Bool = true, drive: Double = 0.4, speed: SR1TapeSpeed = .ips15,
             speedAt: ((Int) -> SR1TapeSpeed)? = nil, onAt: ((Int) -> Bool)? = nil) -> [Float] {
        var l = x, r = x
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            var i = 0
            while i < x.count {
                let m = min(256, x.count - i)
                tape.process(lp.baseAddress! + i, rp.baseAddress! + i, frames: m, sampleRate: fs,
                             on: onAt?(i) ?? on, drive: drive, speed: speedAt?(i) ?? speed)
                i += m
            }
        } }
        return l
    }
    func sine(_ f: Double, _ a: Double, _ n: Int) -> [Float] { (0..<n).map { Float(a * sin(2 * Double.pi * f * Double($0) / fs)) } }
    func amp(_ y: [Float], _ f: Double, from a: Int) -> Double {
        var re = 0.0, im = 0.0
        for i in a..<y.count { let p = 2 * Double.pi * f * Double(i) / fs; re += Double(y[i]) * cos(p); im += Double(y[i]) * sin(p) }
        return 2 * (re * re + im * im).squareRoot() / Double(y.count - a)
    }

    func testTapeOffIsABitExactBypass() {
        let x = sine(440, 0.3, 48000)
        XCTAssertEqual(run(SR1Tape(), x, on: false, drive: 0.9), x)
    }

    func testTinyInputDoesNotProduceSubnormalWetOutputOrChangeBypass() {
        let tiny = [Float](repeating: Float.leastNonzeroMagnitude * 64, count: 12000)
        XCTAssertEqual(run(SR1Tape(), tiny, on: false), tiny)
        for speed in SR1TapeSpeed.allCases {
            let t = SR1Tape(); t.setLabOptions(noise: false, transport: false)
            let y = run(t, tiny, speed: speed)
            XCTAssertTrue(y.allSatisfy { $0 == 0 || abs($0) >= Float.leastNormalMagnitude })
        }
    }

    func testSmallSignalIsUnityAtBothSpeeds() {
        for sp in SR1TapeSpeed.allCases {
            let t = SR1Tape(); t.setLabOptions(noise: false, transport: false)
            let a = refPeak * 0.1                                   // −20 dB re reference level, 1 kHz: bin-exact over 1 s
            let y = run(t, sine(1000, a, 96000), speed: sp)
            let g = 20 * log10(amp(y, 1000, from: 48000) / a)
            XCTAssertEqual(g, 0, accuracy: 0.3, "\(sp) small-signal gain \(g) dB")
        }
    }

    func testKneeStartsBeforeHeavyDistortionAndProgressesGradually() {
        // Guard operating behavior, not a fit to one tape stock's calibration or exact coefficients.
        for speed in SR1TapeSpeed.allCases {
            var ratios = [Double]()
            for level in [-24.0, -18.0, -12.0, -6.0] {
                let t = SR1Tape(); t.setLabOptions(noise: false, transport: false)
                let y = run(t, sine(1000, pow(10, level / 20), 96000), speed: speed)
                let fundamental = amp(y, 1000, from: 48000)
                let power = (2...9).reduce(0.0) { sum, h in
                    let ratio = amp(y, Double(h) * 1000, from: 48000) / fundamental
                    return sum + ratio * ratio
                }
                ratios.append(sqrt(power))
            }
            XCTAssertGreaterThan(ratios[0], 0.0008, "Useful early nonlinear region at \(speed)")
            XCTAssertLessThan(ratios[0], 0.004, "Normal operation remains subtle at \(speed)")
            XCTAssertLessThan(ratios[3], 0.06, "Do not return to steep high-level overload")
            XCTAssertLessThan(ratios[3] / ratios[0], 45, "Spread the progression across input levels")
            for i in 1..<ratios.count { XCTAssertGreaterThan(ratios[i], ratios[i - 1]) }
        }
    }

    func testExtremeTrebleDoesNotFoldStronglyIntoAudibleMidrange() {
        // Regression for the measured 17,101 Hz / maximum DRIVE failure. At 48 kHz the old
        // internal 4× path folded its eleventh harmonic to 3,889 Hz at about -13 dBc.
        for speed in SR1TapeSpeed.allCases {
            let t = SR1Tape(); t.setLabOptions(noise: false, transport: false)
            let y = run(t, sine(17101, pow(10, -6.0 / 20), 96000), drive: 1, speed: speed)
            let fundamental = amp(y, 17101, from: 48000)
            // Include the first dangerous odd-order folds for each tested internal rate.
            for internalRate in [4.0, 8.0, 16.0] {
                for harmonic in stride(from: 3, through: 101, by: 2) {
                    let rate = fs * internalRate
                    let wrapped = (Double(harmonic) * 17101).truncatingRemainder(dividingBy: rate)
                    let folded = min(wrapped, rate - wrapped)
                    if folded >= 20 && folded < 16000 {
                        XCTAssertLessThan(amp(y, folded, from: 48000) / fundamental, 0.006,
                                          "Strong folded product at \(folded) Hz, \(speed)")
                    }
                }
            }
        }
    }

    func testSilenceGivesOnlyQuietHissAndNoDC() {
        let y = run(SR1Tape(), [Float](repeating: 0, count: 96000))
        let tail = y[48000...]
        let rms = (tail.map { Double($0) * Double($0) }.reduce(0, +) / Double(tail.count)).squareRoot()
        let mean = tail.map { Double($0) }.reduce(0, +) / Double(tail.count)
        XCTAssertTrue(y.allSatisfy { $0.isFinite })
        XCTAssertLessThan(20 * log10(rms), -70)                     // hiss is about −80 dBFS at DRIVE 0.4
        XCTAssertGreaterThan(20 * log10(rms), -100)                 // …but it is there: the tape is running
        XCTAssertLessThan(abs(mean), 1e-4)
    }

    func testNaNInfAndAbsurdLevelsNeitherPropagateNorStick() {
        var x = [Float](repeating: 0, count: 72000)
        for i in 0..<x.count {
            if i < 12000 { x[i] = i % 50 == 0 ? .nan : (i % 70 == 0 ? .infinity : Float(1e7 * sin(Double(i)))) }
            else { x[i] = Float(0.05 * sin(2 * Double.pi * 440 * Double(i) / fs)) }
        }
        let y = run(SR1Tape(), x, drive: 1.0)
        XCTAssertTrue(y.allSatisfy { $0.isFinite })
        XCTAssertLessThan(y[4000..<12000].map { abs($0) }.max()!, 4)      // after the 40 ms fade-in: bounded by the tape
        let a = amp(y, 440, from: 48000)
        XCTAssertEqual(20 * log10(a / 0.05), 0, accuracy: 1.5)            // and afterwards the tone comes through normally
    }

    func testSwitchingOnOffAndSpeedDoesNotClick() {
        let x = zip(sine(110, 0.08, 144000), sine(2000, 0.03, 144000)).map { $0 + $1 }
        let y = run(SR1Tape(), x, drive: 0.6,
                    speedAt: { $0 >= 57600 && $0 < 91200 ? .ips30 : .ips15 }, onAt: { $0 >= 24000 && $0 < 120000 })
        func maxStep(_ a: Int, _ b: Int) -> Float { (a..<b).map { abs(y[$0] - y[$0 - 1]) }.max()! }
        let steady = maxStep(4800, 21600)
        for (a, b) in [(23500, 29000), (57000, 62000), (90600, 96000), (119500, 125000)] {
            XCTAssertLessThan(maxStep(a, b), steady * 1.15)
        }
    }

    func testDeterministic() {
        let x = sine(330, 0.1, 24000)
        XCTAssertEqual(run(SR1Tape(), x, drive: 0.7), run(SR1Tape(), x, drive: 0.7))
    }
}
