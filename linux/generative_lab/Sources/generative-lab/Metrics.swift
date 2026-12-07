import Foundation

// Descriptive metrics. None of these is a quality score; each answers one narrow question about how two phrases (or one
// phrase over time) relate. They are reported side by side and never combined.

@inline(__always) func level(_ i: Int) -> Int { i == 0 ? 4 : min(4, i.trailingZeroBitCount) }   // metrical weight: beat 4, 8th 3 … (16-grid tree)

struct Fingerprint {
    var notes: Int
    var onsets: Int
    var density: Double            // onsets per step
    var syncopation: Double        // LHL-style: onset on a weak position, silence on the stronger one after it, summed, per bar
    var meanPitch: Double          // scale steps (melodic) — meaningless for drums
    var range: Int
    var distinctGrams: Double      // distinct interval-trigrams / possible (1 = no repetition, low = repetitive)
    var onsetEntropy: Double       // bits, of the onset distribution over the 16 grid positions (circular)
    var accentSteps: Set<Int>
}

func fingerprint(_ p: Phrase) -> Fingerprint {
    let on = p.onsets
    var sync = 0.0
    for i in on where !on.contains((i + 1) % p.length) {
        let d = level((i + 1) % p.length) - level(i)
        if d > 0 { sync += Double(d) }
    }
    sync *= 16.0 / Double(max(1, p.length))
    let line = p.line
    let ps = line.map { $0.p }
    let mean = ps.isEmpty ? 0 : Double(ps.reduce(0, +)) / Double(ps.count)
    var grams = Set<[Int]>(); var possible = 0
    if ps.count >= 4 { let iv = zip(ps, ps.dropFirst()).map { $1 - $0 }
        for i in 0..<(iv.count - 2) { grams.insert(Array(iv[i..<i + 3])); possible += 1 } }
    // onset entropy over positions modulo 16 (so odd lengths compare)
    var h = [Double](repeating: 0, count: 16)
    for s in on { h[s % 16] += 1 }
    let tot = h.reduce(0, +)
    let ent = tot == 0 ? 0 : -h.filter { $0 > 0 }.map { ($0 / tot) * log2($0 / tot) }.reduce(0, +)
    let vs = p.notes.map { $0.vel }.sorted()
    let med = vs.isEmpty ? 0 : vs[vs.count / 2]
    let acc = Set(p.notes.filter { $0.vel > med + 0.05 }.map { $0.step })
    return Fingerprint(notes: p.notes.count, onsets: on.count, density: Double(on.count) / Double(max(1, p.length)),
                       syncopation: sync, meanPitch: mean, range: (ps.max() ?? 0) - (ps.min() ?? 0),
                       distinctGrams: possible == 0 ? 1 : Double(grams.count) / Double(possible),
                       onsetEntropy: ent, accentSteps: acc)
}

func jaccard<T: Hashable>(_ a: Set<T>, _ b: Set<T>) -> Double {
    if a.isEmpty && b.isEmpty { return 1 }
    return Double(a.intersection(b).count) / Double(a.union(b).count)
}

struct Diff {
    var onsetKept: Double        // fraction of the original onsets still there
    var onsetAdded: Double       // fraction of the new onsets that were not in the original
    var noteKept: Double         // original (step, pitch) pairs still there
    var rhythmEdit: Double       // Hamming distance of onset vectors / length (0 = same rhythm)
    var rhythmEditRot: Double    // the same, minimised over rotation (0 = same rhythm possibly rotated)
    var densityRatio: Double
    var syncDelta: Double
    var contour: Double          // agreement of up/down/same direction between consecutive shared onsets (1 = same shape)
    var pcDist: Double           // total-variation distance of the scale-degree histograms (0..1)
    var registerShift: Double    // change of mean pitch, scale steps
    var intervalDist: Double     // total-variation distance of the interval histograms
    var accentKept: Double       // Jaccard of the accented-step sets
    var motif: Double            // Jaccard of interval-trigram sets
}

func compare(_ a: Phrase, _ b: Phrase) -> Diff {
    let A = a.onsets, B = b.onsets
    let len = max(a.length, b.length)
    func vec(_ s: Set<Int>) -> [Int] { (0..<len).map { s.contains($0) ? 1 : 0 } }
    let va = vec(A), vb = vec(B)
    let ham = Double(zip(va, vb).filter { $0 != $1 }.count) / Double(len)
    var best = ham
    for r in 1..<max(1, len) {
        let rot = (0..<len).map { vb[($0 + r) % len] }
        best = min(best, Double(zip(va, rot).filter { $0 != $1 }.count) / Double(len))
    }
    let na = Set(a.notes.map { [$0.step, $0.p] }), nb = Set(b.notes.map { [$0.step, $0.p] })
    let fa = fingerprint(a), fb = fingerprint(b)
    // contour on shared onsets
    let la = Dictionary(a.line.map { ($0.step, $0.p) }, uniquingKeysWith: { x, _ in x })
    let lb = Dictionary(b.line.map { ($0.step, $0.p) }, uniquingKeysWith: { x, _ in x })
    let shared = Set(la.keys).intersection(lb.keys).sorted()
    var agree = 0, total = 0
    for (x, y) in zip(shared, shared.dropFirst()) {
        let da = (la[y]! - la[x]!).signum(), db = (lb[y]! - lb[x]!).signum()
        total += 1; if da == db { agree += 1 }
    }
    func hist(_ p: Phrase) -> [Double] {
        var h = [Double](repeating: 0, count: 7); for n in p.notes { h[((n.p % 7) + 7) % 7] += 1 }
        let s = h.reduce(0, +); return s == 0 ? h : h.map { $0 / s }
    }
    func tv(_ x: [Double], _ y: [Double]) -> Double { 0.5 * zip(x, y).map { abs($0 - $1) }.reduce(0, +) }
    func ivh(_ p: Phrase) -> [Double] {
        let ps = p.line.map { $0.p }; var h = [Double](repeating: 0, count: 9)
        for (x, y) in zip(ps, ps.dropFirst()) { h[min(8, abs(y - x))] += 1 }
        let s = h.reduce(0, +); return s == 0 ? h : h.map { $0 / s }
    }
    func grams(_ p: Phrase) -> Set<[Int]> {
        let ps = p.line.map { $0.p }; guard ps.count >= 4 else { return [] }
        let iv = zip(ps, ps.dropFirst()).map { $1 - $0 }
        return Set((0..<(iv.count - 2)).map { Array(iv[$0..<$0 + 3]) })
    }
    return Diff(onsetKept: A.isEmpty ? 1 : Double(A.intersection(B).count) / Double(A.count),
                onsetAdded: B.isEmpty ? 0 : Double(B.subtracting(A).count) / Double(B.count),
                noteKept: na.isEmpty ? 1 : Double(na.intersection(nb).count) / Double(na.count),
                rhythmEdit: ham, rhythmEditRot: best,
                densityRatio: fa.density == 0 ? (fb.density == 0 ? 1 : .infinity) : fb.density / fa.density,
                syncDelta: fb.syncopation - fa.syncopation,
                contour: total == 0 ? 1 : Double(agree) / Double(total),
                pcDist: tv(hist(a), hist(b)), registerShift: fb.meanPitch - fa.meanPitch,
                intervalDist: tv(ivh(a), ivh(b)), accentKept: jaccard(fa.accentSteps, fb.accentSteps),
                motif: jaccard(grams(a), grams(b)))
}

/// fraction of notes whose scale degree (p mod 7) belongs to the harmonic frame (a set of degrees)
func chordToneRatio(_ p: Phrase, frame: Set<Int>, strongOnly: Bool = false) -> Double {
    let ns = p.line.filter { !strongOnly || $0.step % 4 == 0 }
    if ns.isEmpty { return 0 }
    return Double(ns.filter { frame.contains((($0.p % 7) + 7) % 7) }.count) / Double(ns.count)
}

/// fraction of A's onsets that land on the same step as an onset of B
func collision(_ a: Phrase, _ b: Phrase) -> Double {
    let A = a.onsets; if A.isEmpty { return 0 }
    return Double(A.filter { b.onsets.contains($0 % b.length) }.count) / Double(A.count)
}

/// first index at which a state sequence repeats an earlier state, and the period (nil = no repeat within the run)
func firstRepeat(_ hashes: [Int]) -> (first: Int, period: Int)? {
    var seen: [Int: Int] = [:]
    for (i, h) in hashes.enumerated() { if let j = seen[h] { return (i, i - j) }; seen[h] = i }
    return nil
}

/// smallest period P such that the whole sequence repeats with period P (needs at least two full periods in the run); nil = no exact cycle visible
func exactPeriod(_ h: [Int]) -> Int? {
    guard h.count >= 2 else { return nil }
    for p in 1...(h.count / 2) { if (0..<(h.count - p)).allSatisfy({ h[$0] == h[$0 + p] }) { return p } }
    return nil
}

func hashPhrase(_ p: Phrase) -> Int {
    var h = Hasher(); for n in p.sorted { h.combine(n.step); h.combine(n.p); h.combine(Int(n.vel * 100)) }; return h.finalize()
}

func f2(_ x: Double) -> String { x.isInfinite ? " inf" : String(format: "%.2f", x) }
func mean(_ x: [Double]) -> Double { x.isEmpty ? 0 : x.reduce(0, +) / Double(x.count) }
func sd(_ x: [Double]) -> Double { let m = mean(x); return x.count < 2 ? 0 : (x.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(x.count - 1)).squareRoot() }

func diffRow(_ d: Diff) -> String {
    "onKept \(f2(d.onsetKept)) onAdd \(f2(d.onsetAdded)) noteKept \(f2(d.noteKept)) rhythmEd \(f2(d.rhythmEdit)) (rot \(f2(d.rhythmEditRot))) dens× \(f2(d.densityRatio)) syncΔ \(f2(d.syncDelta)) contour \(f2(d.contour)) pcΔ \(f2(d.pcDist)) regΔ \(f2(d.registerShift)) ivΔ \(f2(d.intervalDist)) accent \(f2(d.accentKept)) motif \(f2(d.motif))"
}
func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }

let pcNames = ["C", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
func noteName(_ m: Int) -> String { "\(pcNames[((m % 12) + 12) % 12])\(m / 12 - 1)" }
