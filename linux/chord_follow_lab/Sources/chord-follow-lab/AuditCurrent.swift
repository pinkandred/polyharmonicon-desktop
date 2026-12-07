import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

// Audit of the production suggestion engine (AppState.suggestedChords + computeSuggestions), as called.

func auditCurrent(corpus: CorpusModel?) {
    let eng = CurrentEngine()
    print("##### CURRENT CHORD-SUGGESTION AUDIT (production code, driven through @testable import) #####\n")

    // 1. Full table, key of C, every scale, every degree.
    print("=== 1. What the engine suggests: key C, every scale, every degree (rank order, left = pad 1) ===")
    for sc in scaleList {
        print("\n-- scale \(sc) (row-0 tonic = C) --")
        for d in 0..<7 {
            let ref = ChordRef(root: 0, scale: sc, degree: d, variation: nil, label: "")
            let out = eng.raw(ref)
            let names = out.map { s -> String in
                let r = ChordRef(root: 0, scale: s.scale, degree: s.degree, variation: nil, label: s.label)
                return "\(s.label)[\(refName(r))]"
            }
            print("  from \(pad(romanLabelFor(sc, d) + "[" + refName(ref) + "]", 14)) -> \(names.joined(separator: "  "))")
        }
    }

    // 2. Transposition invariance.
    print("\n=== 2. Transposition invariance (all 12 roots, all scales/degrees: same labels, same order, same relative pcs?) ===")
    var bad = 0, total = 0
    for sc in scaleList { for d in 0..<7 {
        var ref0: [String] = []
        for r in 0..<12 {
            let ref = ChordRef(root: r, scale: sc, degree: d, variation: nil, label: "")
            let out = eng.raw(ref).map { s -> String in
                let rp = degreePC(root: r, scale: s.scale, degree: s.degree)
                return "\(s.label)@\(mod12(rp - r))"
            }
            if r == 0 { ref0 = out } else { total += 1; if out != ref0 { bad += 1; print("  MISMATCH \(sc) deg \(d) root \(r)") } }
        }
    } }
    print("  checked \(total) transposed situations, mismatches: \(bad)")

    // 3. History independence — by API.
    print("\n=== 3. History sensitivity ===")
    print("  computeSuggestions(from: ChordRef) takes ONE chord. Previous chords, the progression holder, the track's progression,")
    print("  recent picks, repetition and phrase position are not inputs. Same chord => same row, always (deterministic, no RNG).")
    let a = ChordRef(root: 0, scale: "Major", degree: 0, variation: nil, label: "I")
    let x1 = eng.raw(a).map(\.label), x2 = eng.raw(a).map(\.label)
    print("  call twice from I: identical = \(x1 == x2)")

    // 4. Row size, duplicates, dead ends.
    print("\n=== 4. Row shape: size, duplicated sounds, fixed borrowed block ===")
    var sizes = [Int: Int]()
    var dupRows = 0
    var borrowedFixed = 0, cells = 0
    for sc in scaleList { for d in 0..<7 {
        let ref = ChordRef(root: 0, scale: sc, degree: d, variation: nil, label: "")
        let out = eng.raw(ref)
        sizes[out.count, default: 0] += 1
        let pcs = out.map { s in Set(triadPCs(ChordRef(root: 0, scale: s.scale, degree: s.degree, variation: nil, label: ""))) }
        if Set(pcs.map { Array($0).sorted() }).count != pcs.count { dupRows += 1 }
        for s in out { cells += 1; if s.label.contains("(Min)") || s.label.contains("(Maj)") { borrowedFixed += 1 } }
    } }
    print("  row sizes (count: situations): \(sizes.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: " "))")
    print("  rows containing two pads with the identical triad: \(dupRows)")
    print("  borrowed-block pads (label has (Min)/(Maj)): \(borrowedFixed) of \(cells) cells — the block is the SAME 3 chords for every anchor chord")

    // 5. Gravity and root-motion shape
    print("\n=== 5. Gravity: which chords occupy pad 1 / top 3 in major (key C) and minor (key Cm) ===")
    for (sc, minor) in [("Major", false), ("Minor", true)] {
        var p1 = [String: Int](), top3 = [String: Int]()
        for d in 0..<7 {
            let ref = ChordRef(root: 0, scale: sc, degree: d, variation: nil, label: "")
            let out = eng.raw(ref).map { rcOf(ChordRef(root: 0, scale: $0.scale, degree: $0.degree, variation: nil, label: "")) }
            if let f = out.first { p1[romanOf(f), default: 0] += 1 }
            for c in out.prefix(3) { top3[romanOf(c), default: 0] += 1 }
        }
        let pop: Set<String> = minor ? ["i", "iv", "v", "VI", "VII", "III"] : ["I", "IV", "V", "vi"]
        let t3 = top3.values.reduce(0, +)
        let inPop = top3.filter { pop.contains($0.key) }.values.reduce(0, +)
        print("  \(sc): pad-1 histogram \(p1.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" }.joined(separator: " "))")
        print("         top-3 histogram \(top3.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" }.joined(separator: " "))")
        print("         share of top-3 slots that are in the pop set \(pop.sorted()): \(inPop)/\(t3)")
    }

    // 6. Root-motion intervals offered / ranked first
    print("\n=== 6. Root-motion intervals (semitones up from anchor root) offered at pad 1, and at any pad, major & minor keys ===")
    for (sc, minor) in [("Major", false), ("Minor", true)] {
        var first = [Int: Int](), any = [Int: Int]()
        for d in 0..<7 {
            let ref = ChordRef(root: 0, scale: sc, degree: d, variation: nil, label: "")
            let ar = rcOf(ref).pc
            let out = eng.raw(ref).map { rcOf(ChordRef(root: 0, scale: $0.scale, degree: $0.degree, variation: nil, label: "")) }
            if let f = out.first { first[mod12(f.pc - ar), default: 0] += 1 }
            for c in out { any[mod12(c.pc - ar), default: 0] += 1 }
        }
        print("  \(sc): pad-1 intervals \(first.sorted { $0.key < $1.key }.map { "\($0.key)×\($0.value)" }.joined(separator: " "))")
        print("         all-pad intervals \(any.sorted { $0.key < $1.key }.map { "\($0.key)×\($0.value)" }.joined(separator: " "))")
        _ = minor
    }

    // 7. Path walks: always pick pad 1, then pad k
    print("\n=== 7. Walks: always press pad N repeatedly from I (key C major) — each step re-anchors on the picked chord's own (scale,degree) ===")
    for padIx in [0, 1, 2, 3] {
        var ref = ChordRef(root: 0, scale: "Major", degree: 0, variation: nil, label: "I")
        var names = [refName(ref)]
        for _ in 0..<12 {
            let out = eng.raw(ref)
            guard padIx < out.count else { break }
            let s = out[padIx]
            ref = ChordRef(root: 0, scale: s.scale, degree: s.degree, variation: nil, label: s.label)
            names.append(refName(ref))
        }
        print("  pad \(padIx + 1): \(names.joined(separator: " → "))")
    }

    // 8. Coverage against the corpus
    if let corpus {
        print("\n=== 8. Coverage vs Rock Corpus (RS200, dt): P(actual next chord ∈ the engine's row), count-weighted over chord changes ===")
        coverage(eng, corpus: corpus, topKs: [1, 3, 5, 7])
    }
}

func romanLabelFor(_ sc: String, _ d: Int) -> String {
    (minorLikeScales.contains(sc) ? romanMinor : romanMajor)[d]
}

/// Corpus coverage for any suggester. History for the corpus bigram is [anchor] only (bigram table); see HistoryLab for longer.
func coverage(_ eng: Suggester, corpus: CorpusModel, topKs: [Int]) {
    for minor in [false, true] {
        let side = corpus.side(minorKey: minor)
        let sc = minor ? "Minor" : "Major"
        var hits = [Int: Double](), total = 0.0, unmapped = 0.0, reachableNext = 0.0, rankSum = 0.0, rankN = 0.0
        var missed = [String: Double]()
        for (aKey, nexts) in side.big {
            let a = rcFromKey(aKey)
            guard a.q != "sus", a.q != "aug" else { continue }
            let ctx = SugContext(history: [a], minorKey: minor, scale: sc)
            let sugs = eng.suggest(ctx)
            let isMappable = refFor(a, preferScale: sc) != nil
            for (bKey, n) in nexts {
                let b = rcFromKey(bKey)
                guard b.q != "sus", b.q != "aug" else { continue }
                let w = Double(n)
                guard isMappable else { unmapped += w; continue }
                total += w
                if let ix = sugs.firstIndex(where: { $0.chord == b }) {
                    for k in topKs where ix < k { hits[k, default: 0] += w }
                    rankSum += w * Double(ix + 1); rankN += w
                } else { missed[romanOf(a) + "→" + romanOf(b), default: 0] += w }
                if sugs.contains(where: { $0.chord == b }) { reachableNext += w }
            }
        }
        let tops = topKs.map { k in "top\(k) \(String(format: "%.1f", 100 * (hits[k] ?? 0) / total))%" }.joined(separator: "  ")
        print("  \(minor ? "minor-tonic songs" : "major-tonic songs"): \(tops)   mean rank when hit \(String(format: "%.2f", rankSum / max(1, rankN)))   (anchors not representable: \(Int(unmapped)) changes)")
        let worst = missed.sorted { $0.value > $1.value }.prefix(8).map { "\($0.key) \(Int($0.value))" }.joined(separator: ", ")
        print("     most-frequent real moves the row does NOT offer: \(worst)")
    }
}

/// Side-by-side: for each (history) situation show CURRENT vs PROPOSED rows.
func compareSituations(_ cases: [(String, [RC], String)], cur: Suggester, prop: Suggester) {
    for (title, hist, scale) in cases {
        let minor = minorLikeScales.contains(scale)
        let ctx = SugContext(history: hist, minorKey: minor, scale: scale)
        print("  \(title)   [history: \(hist.map(\.name).joined(separator: " → "))]")
        print("     \(cur.name):  \(fmt(cur.suggest(ctx)))")
        let ps = prop.suggest(ctx)
        print("     \(prop.name):  \(ps.map { "\($0.role.isEmpty ? "" : $0.role + ":")\(romanOf($0.chord))=\($0.chord.name)" }.joined(separator: "  "))")
    }
}
