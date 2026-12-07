import Foundation

/// Pure mapping rules for MULTI-SAMPLE and AUTO SAMPLE (shared by the live zone editor, the AUTO SAMPLE planner and the tests).
public enum ZoneMapping {
    /// Notes AUTO SAMPLE plays: LOW, LOW+STEP, … up to HIGH (HIGH is always included, even if STEP does not land on it).
    public static func sampledNotes(low: Int, high: Int, step: Int) -> [Int] {
        let lo = max(0, min(127, min(low, high))), hi = max(0, min(127, max(low, high))), st = max(1, step)
        var n = Array(stride(from: lo, through: hi, by: st))
        if n.last != hi { n.append(hi) }
        return n
    }
    /// Inclusive velocity ranges for `count` layers over 1…127 (the last layer always ends at 127).
    public static func velocityLayers(_ count: Int) -> [(low: Int, high: Int)] {
        let c = max(1, min(8, count))
        return (0..<c).map { i in (low: i * 127 / c + 1, high: (i + 1) * 127 / c) }
    }
    /// The velocity AUTO SAMPLE plays for each layer: the middle of the layer's range (a layer is "typical of its range", not its edge).
    public static func layerVelocity(_ layer: Int, of count: Int) -> Int {
        let r = velocityLayers(count)[max(0, min(count - 1, layer))]
        return (r.low + r.high) / 2
    }
    /// Contiguous key ranges for sampled roots: every key goes to its NEAREST root; a key exactly between two roots goes to the LOWER one
    /// (the same tie rule as `SamplerBank.select`). The first zone reaches key 0 and the last key 127. Roots may repeat (velocity layers):
    /// duplicates share one range.
    public static func keyRanges(roots: [Int]) -> [(low: Int, high: Int)] {
        let uniq = Array(Set(roots)).sorted()
        guard !uniq.isEmpty else { return [] }
        var range: [Int: (Int, Int)] = [:]
        for (i, r) in uniq.enumerated() {
            let lo = i == 0 ? 0 : (uniq[i - 1] + r) / 2 + 1               // note equidistant (when the gap is even) stays with the lower root
            let hi = i == uniq.count - 1 ? 127 : (r + uniq[i + 1]) / 2
            range[r] = (lo, hi)
        }
        return roots.map { (low: range[$0]!.0, high: range[$0]!.1) }
    }
    /// Seconds of audio an AUTO SAMPLE session will capture (for the cap / memory bound).
    public static func sessionSeconds(notes: Int, layers: Int, noteLength: Double, tail: Double, preroll: Double) -> Double {
        Double(notes * layers) * (noteLength + tail + preroll)
    }
}
