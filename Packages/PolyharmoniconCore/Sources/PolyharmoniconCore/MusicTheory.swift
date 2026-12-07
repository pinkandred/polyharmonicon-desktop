import Foundation

// Ported from the prototype's scale/frequency math.
public enum Theory {
    public static let scales: [String: [Int]] = [
        "Major":      [0, 2, 4, 5, 7, 9, 11],
        "Minor":      [0, 2, 3, 5, 7, 8, 10],
        "Dorian":     [0, 2, 3, 5, 7, 9, 10],
        "Phrygian":   [0, 1, 3, 5, 7, 8, 10],
        "Lydian":     [0, 2, 4, 6, 7, 9, 11],
        "Mixolydian": [0, 2, 4, 5, 7, 9, 10]
    ]

    public static let scaleNames: [String: String] = [
        "Major": "IONIAN", "Minor": "AEOLIAN", "Dorian": "DORIAN",
        "Phrygian": "PHRYGIAN", "Lydian": "LYDIAN", "Mixolydian": "MIXOLYDIAN"
    ]

    public static let keys = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    public static func freq(root: Int, scale: String, degree: Int, octaveShift: Int = 0) -> Double {
        let iv = scales[scale] ?? scales["Minor"]!
        let oct = Int(floor(Double(degree) / Double(iv.count)))
        let idx = ((degree % iv.count) + iv.count) % iv.count
        let midi = 48 + root + iv[idx] + 12 * (oct + octaveShift)
        return 440.0 * pow(2.0, Double(midi - 69) / 12.0)
    }

    // Absolute-semitone frequency (chromatic 4ths grid — bypasses the scale).
    public static func freqChromatic(root: Int, semitone: Int, octaveShift: Int = 0) -> Double {
        let midi = 48 + root + semitone + 12 * octaveShift
        return 440.0 * pow(2.0, Double(midi - 69) / 12.0)
    }

    // Continuous (fractional degree) frequency for the theremin strip.
    public static func freqFloat(root: Int, scale: String, degreeFloat: Double, octaveShift: Int = 0) -> Double {
        let d1 = Int(floor(degreeFloat))
        let f1 = freq(root: root, scale: scale, degree: d1, octaveShift: octaveShift)
        let f2 = freq(root: root, scale: scale, degree: d1 + 1, octaveShift: octaveShift)
        let frac = degreeFloat - Double(d1)
        return f1 * pow(f2 / f1, frac)
    }
}
