import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

func c(_ pc: Int, _ q: String = "maj") -> RC { RC(pc: pc, q: q) }

func runComparison(corpus: CorpusModel?) {
    let cur = CurrentEngine(), prop = FourVoices()
    print("##### CURRENT vs PROPOSED suggestions #####\n")
    print("=== A. Single-chord situations (key C major) ===")
    compareSituations([
        ("I", [c(0)], "Major"), ("IV", [c(5)], "Major"), ("V", [c(7)], "Major"), ("vi", [c(9, "min")], "Major"),
        ("ii", [c(2, "min")], "Major"), ("bVII", [c(10)], "Major"), ("iii", [c(4, "min")], "Major"),
    ], cur: cur, prop: prop)
    print("\n=== B. History fragments (key C major) — CURRENT cannot see these ===")
    compareSituations([
        ("C → F", [c(0), c(5)], "Major"),
        ("C → G", [c(0), c(7)], "Major"),
        ("C → Am → F", [c(0), c(9, "min"), c(5)], "Major"),
        ("Dm → G", [c(2, "min"), c(7)], "Major"),
        ("C → E7 (as E)", [c(0), c(4)], "Major"),
        ("C → Bb", [c(0), c(10)], "Major"),
        ("C → Bb → F", [c(0), c(10), c(5)], "Major"),
        ("C → F → C (returning)", [c(0), c(5), c(0)], "Major"),
        ("C → Ab → Eb → Bb (player went flat)", [c(0), c(8), c(3), c(10)], "Major"),
        ("C → Ab → Eb → Bb → F", [c(0), c(8), c(3), c(10), c(5)], "Major"),
        ("C → Am → C → Am (looping)", [c(0), c(9, "min"), c(0), c(9, "min")], "Major"),
    ], cur: cur, prop: prop)
    print("\n=== C. Minor key (key Cm) ===")
    compareSituations([
        ("i", [c(0, "min")], "Minor"), ("iv", [c(5, "min")], "Minor"), ("bVII", [c(10)], "Minor"),
        ("bVI → bVII", [c(8), c(10)], "Minor"), ("i → bVI → bIII → bVII", [c(0, "min"), c(8), c(3), c(10)], "Minor"),
        ("V (maj) in minor", [c(7)], "Minor"),
    ], cur: cur, prop: prop)
    print("\n=== D. Modes ===")
    compareSituations([
        ("Dorian: i", [c(0, "min")], "Dorian"), ("Dorian: i → IV", [c(0, "min"), c(5)], "Dorian"),
        ("Mixolydian: I → bVII", [c(0), c(10)], "Mixolydian"), ("Lydian: I → II", [c(0), c(2)], "Lydian"),
        ("Phrygian: i → bII", [c(0, "min"), c(1)], "Phrygian"),
    ], cur: cur, prop: prop)

    if let corpus {
        print("\n=== E. Coverage vs corpus: how often the real next chord is in the row ===")
        print(" CURRENT:"); coverage(cur, corpus: corpus, topKs: [1, 3, 5, 7])
        print(" PROPOSED:"); coverage(prop, corpus: corpus, topKs: [1, 3, 4, 7])
        diversityReport(cur, prop)
    }
}

/// Shape metrics: diversity inside rows, pop-gravity share, mean voice-leading/common-tone distance of the row from the anchor.
func diversityReport(_ cur: Suggester, _ prop: Suggester) {
    print("\n=== F. Row-shape metrics over all 12 (diatonic anchors of major + minor) × scale (CURRENT vs PROPOSED, top 4 pads) ===")
    for e in [cur, prop] {
        var rows = 0, distinctRoots = 0.0, pop = 0.0, popN = 0.0, ct = 0.0, ctN = 0.0, intervals = Set<Int>(), nonDia = 0.0
        var roles = [String: Int]()
        for sc in ["Major", "Minor"] {
            let dia = Array(diatonicSet(sc))
            for a in dia {
                let ctx = SugContext(history: [a], minorKey: sc == "Minor", scale: sc)
                let r = Array(e.suggest(ctx).prefix(4))
                rows += 1
                distinctRoots += Double(Set(r.map { $0.chord.pc }).count) / Double(max(1, r.count))
                let popSet: Set<String> = sc == "Major" ? ["I", "IV", "V", "vi"] : ["i", "iv", "v", "VI", "VII", "III"]
                for s in r { popN += 1; if popSet.contains(romanOf(s.chord)) { pop += 1 }
                    ct += Double(commonTones(a, s.chord)); ctN += 1; intervals.insert(mod12(s.chord.pc - a.pc))
                    if !diatonicSet(sc).contains(s.chord) { nonDia += 1 }
                    roles[roleOf(anchor: a, cand: s.chord, minorKey: sc == "Minor"), default: 0] += 1 }
            }
        }
        print("  \(pad(e.name, 9)) distinct-root share \(String(format: "%.2f", distinctRoots / Double(rows)))  pop-set share \(String(format: "%.0f", 100 * pop / popN))%  mean common tones with anchor \(String(format: "%.2f", ct / ctN))  non-diatonic pads \(String(format: "%.0f", 100 * nonDia / popN))%  root intervals used \(intervals.count)/11")
        print("            roles in top 4: \(roles.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" }.joined(separator: " "))")
    }
}

/// Sensitivity sweep: how the proposed model's corpus coverage (non-SURPRISE pads) moves with its three weights.
func sweepProposed(corpus: CorpusModel) {
    print("##### PROPOSED sensitivity sweep (corpus coverage of pads 1-3 / 1-7; weights wCommon, wFit) #####")
    for wc in [0.0, 0.3, 0.6] { for wf in [0.0, 0.4, 0.8] {
        let e = FourVoices(); e.p.wCommon = wc; e.p.wFit = wf
        var line = "  wCommon \(wc) wFit \(wf):"
        for minor in [false, true] {
            let side = corpus.side(minorKey: minor); let sc = minor ? "Minor" : "Major"
            var h3 = 0.0, h7 = 0.0, tot = 0.0
            for (aKey, nexts) in side.big { let a = rcFromKey(aKey); guard a.q != "sus", a.q != "aug" else { continue }
                let sugs = e.suggest(SugContext(history: [a], minorKey: minor, scale: sc))
                for (bKey, n) in nexts { let b = rcFromKey(bKey); guard b.q != "sus", b.q != "aug" else { continue }
                    tot += Double(n)
                    if let ix = sugs.firstIndex(where: { $0.chord == b }) { if ix < 3 { h3 += Double(n) }; if ix < 7 { h7 += Double(n) } } } }
            line += "  \(minor ? "minor" : "major") top3 \(String(format: "%.0f", 100*h3/tot))% top7 \(String(format: "%.0f", 100*h7/tot))%"
        }
        print(line)
    } }
}
