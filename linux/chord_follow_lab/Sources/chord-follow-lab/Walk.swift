import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

struct LCG { var s: UInt64
    mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s >> 33 }
    mutating func pick(_ n: Int) -> Int { Int(next() % UInt64(max(1, n))) } }

/// A virtual player who repeatedly presses one of the first `pads` pads at random. Shows where each engine's rows lead over long
/// stretches: does the harmony stay coherent, drift away from the key, collapse onto four chords, or cycle in a tiny loop?
func runWalks(corpus: CorpusModel?) {
    print("##### LONG-WALK SIMULATION: random presses among the first 4 pads, 3000 chords × 10 seeds, start on C major (major key) #####")
    let engines: [Suggester] = [CurrentEngine(), FourVoices()]
    for e in engines {
        var hist: [String: Int] = [:], total = 0, pop = 0, tonic = 0, offKey = 0, flatSide = 0
        var distinct16 = 0.0, wins = 0.0, loops = 0
        let majorSet = diatonicTriads(minorKey: false), minorSet = diatonicTriads(minorKey: true)
        for seed in 0..<10 {
            var rng = LCG(s: UInt64(seed + 1) &* 7919)
            var h: [RC] = [RC(pc: 0, q: "maj")]
            for _ in 0..<3000 {
                let sugs = e.suggest(SugContext(history: h, minorKey: false, scale: "Major"))
                guard !sugs.isEmpty else { break }
                let pick = sugs[rng.pick(min(4, sugs.count))].chord
                h.append(pick)
                // an engine whose chord leaves the C palette is judged against C major/minor, not re-keyed
                total += 1; hist[romanOf(pick), default: 0] += 1
                if ["I", "IV", "V", "vi"].contains(romanOf(pick)) { pop += 1 }
                if pick.pc == 0 && pick.q == "maj" { tonic += 1 }
                if !majorSet.contains(pick) && !minorSet.contains(pick) { offKey += 1 }
                if [1, 6, 8, 3].contains(pick.pc) && pick.q == "maj" { flatSide += 1 }
            }
            for w in stride(from: 0, to: h.count - 16, by: 16) { distinct16 += Double(Set(h[w..<w + 16]).count); wins += 1 }
            // tiny-loop detector: window of 16 with <=3 distinct chords
            for w in stride(from: 0, to: h.count - 16, by: 16) where Set(h[w..<w + 16]).count <= 3 { loops += 1 }
        }
        let top = hist.sorted { $0.value > $1.value }.prefix(10).map { "\($0.key) \(String(format: "%.1f", 100 * Double($0.value) / Double(total)))%" }.joined(separator: "  ")
        print("\n  \(e.name):")
        print("    chord share  \(top)")
        print("    I/IV/V/vi share \(String(format: "%.0f", 100 * Double(pop) / Double(total)))%   tonic share \(String(format: "%.1f", 100 * Double(tonic) / Double(total)))%   outside C major ∪ C minor \(String(format: "%.1f", 100 * Double(offKey) / Double(total)))%")
        print("    distinct chords per 16-chord window \(String(format: "%.1f", distinct16 / wins))   windows stuck on ≤3 chords \(String(format: "%.1f", 100 * Double(loops) / wins))%")
    }
    if let corpus {
        let tot = Double(corpus.major.uni.values.reduce(0, +))
        let top = corpus.major.uni.sorted { $0.value > $1.value }.prefix(10).map { "\(romanOf(rcFromKey($0.key))) \(String(format: "%.1f", 100 * Double($0.value) / tot))%" }.joined(separator: "  ")
        print("\n  CORPUS (major-tonic songs, chord onsets) for reference: \(top)")
    }
    print("\n=== Deterministic walks: always press the same pad, 12 chords, from C ===")
    for e in engines {
        for padIx in [0, 1, 2, 3] {
            var h: [RC] = [RC(pc: 0, q: "maj")]
            for _ in 0..<12 {
                let s = e.suggest(SugContext(history: h, minorKey: false, scale: "Major"))
                guard padIx < s.count else { break }
                h.append(s[padIx].chord)
            }
            print("  \(pad(e.name, 9)) pad \(padIx + 1): \(h.map(\.name).joined(separator: " → "))")
        }
    }
}
