import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

// PROPOSED chord-suggestion model ("FOUR VOICES"): a tonic-relative scorer with five readable terms, then a
// role-diverse pick (SAFE / MOVING / COLOUR / SURPRISE) and three extra fills. Experimental, lab-only.

func rcPCs(_ c: RC) -> [Int] {
    switch c.q { case "min": return [c.pc, mod12(c.pc + 3), mod12(c.pc + 7)]
                 case "dim": return [c.pc, mod12(c.pc + 3), mod12(c.pc + 6)]
                 default:    return [c.pc, mod12(c.pc + 4), mod12(c.pc + 7)] }
}
func commonTones(_ a: RC, _ b: RC) -> Int { Set(rcPCs(a)).intersection(rcPCs(b)).count }
func scalePCs(_ scale: String) -> Set<Int> { Set((Theory.scales[scale] ?? Theory.scales["Major"]!).map { $0 % 12 }) }
func diatonicSet(_ scale: String) -> Set<RC> {
    Set((0..<7).map { RC(pc: degreePC(root: 0, scale: scale, degree: $0), q: AppState.triadQuality(scale, $0)) })
}
func tonicOf(_ scale: String) -> RC { RC(pc: 0, q: AppState.triadQuality(scale, 0)) }
func chordHash(_ h: [RC]) -> UInt64 {
    var x: UInt64 = 1469598103934665603
    for c in h { x = (x ^ UInt64(c.pc * 3 + (c.q == "maj" ? 0 : c.q == "min" ? 1 : 2) + 1)) &* 1099511628211 }
    return x
}

struct FourVoicesParams {
    // Root-motion prior as a function of circle-of-fifths distance (up and down treated alike): 1 step (P4/P5) 1.0, 2 (M2/m7) 0.6,
    // 3 (m3/M6) 0.45, 4 (M3/m6) 0.35, 5 (m2/M7) 0.25, 6 (tritone) 0.1. Shape taken from de Clercq & Temperley 2011 Table 6
    // (rock root motion falls off regularly with circle-of-fifths distance and is direction-symmetric); the absolute numbers are
    // a POLYHARMONICON DESIGN CHOICE (compressed so rare moves stay reachable) — not fitted.
    var cof: [Double] = [0.0, 1.0, 0.6, 0.45, 0.35, 0.25, 0.1]
    var flow: [Double] { (0..<12).map { i in let p = (i * 7) % 12; return cof[min(p, 12 - p)] } }
    var wFlow = 1.0, wCommon = 0.0, wFit = 0.4
    var homeBase = 0.25, homePerBar = 0.10, homeAfterDominant = 0.5
    var repeatPenalty = 0.35, backAndForthPenalty = 0.6
    var surprisePool = 3
}

final class FourVoices: Suggester {
    let name = "PROPOSED"
    var p = FourVoicesParams()
    lazy var flowTable: [Double] = p.flow
    var slots = 4            // how many role-diverse slots before plain fills
    var total = 7

    /// tier: 1.0 diatonic, 0.9 established-by-history colour, 0.7 borrowed mode, 0.55 secondary dominant, 0.3 chromatic
    func tier(_ x: RC, scale: String, adopted: Set<Int>) -> (Double, String) {
        let dia = diatonicSet(scale)
        if dia.contains(x) { return (1.0, "diatonic") }
        let sp = scalePCs(scale)
        // established colour: all notes belong to the key's scale plus pitches the player's recent chords already introduced
        if Set(rcPCs(x)).isSubset(of: sp.union(adopted)) && !adopted.isEmpty { return (0.9, "established") }
        for other in ["Major", "Minor", "Mixolydian", "Dorian", "Lydian"] where other != scale { if diatonicSet(other).contains(x) { return (0.7, "borrowed") } }
        // secondary dominant: a major chord a fifth above a diatonic chord's root
        if x.q == "maj", dia.contains(where: { $0.pc == mod12(x.pc - 7) && $0.pc != 0 }) { return (0.55, "secondary") }
        return (0.3, "chromatic")
    }

    func score(_ x: RC, cur: RC, history: [RC], scale: String, adopted: Set<Int>, barsAway: Int) -> Double {
        let ri = mod12(x.pc - cur.pc)
        var s = p.wFlow * flowTable[ri] + p.wCommon * Double(commonTones(cur, x)) / 2 + p.wFit * tier(x, scale: scale, adopted: adopted).0
        if x == tonicOf(scale) {
            s += p.homeBase + p.homePerBar * Double(min(4, barsAway))
            let dominantish = cur.pc == 7 || cur.pc == 11
            if dominantish { s += p.homeAfterDominant }
        }
        let prior = history.dropLast()
        if let last = prior.last, last == x { s -= p.backAndForthPenalty }
        else if prior.suffix(3).contains(x) { s -= p.repeatPenalty }
        return s
    }

    func suggest(_ c: SugContext) -> [Sug] {
        guard let cur = c.history.last else { return [] }
        let scale = c.scale
        let tonic = tonicOf(scale)
        let dia = diatonicSet(scale)
        let recent = Array(c.history.suffix(4))
        let adopted = Set(recent.filter { !dia.contains($0) }.flatMap { rcPCs($0) }).subtracting(scalePCs(scale))
        var barsAway = 0
        for h in c.history.reversed() { if h == tonic { break }; barsAway += 1 }

        // Universe: every major triad (secondary dominants, mediants, bII, bVI ... all live here) + every triad of the
        // key and of the five neighbouring modes. Chromatic MINOR triads (bii, #iv, bvi ...) are not offered: they are
        // legal but not useful as suggestions.
        var uni = Set<RC>()
        for pc in 0..<12 { uni.insert(RC(pc: pc, q: "maj")) }
        for sc in ["Major", "Minor", "Mixolydian", "Dorian", "Lydian"] { uni.formUnion(diatonicSet(sc)) }
        uni.formUnion(dia)
        var universe = Array(uni).filter { $0 != cur && ($0.q != "dim" || dia.contains($0)) }
        universe.sort { ($0.pc, $0.q) < ($1.pc, $1.q) }
        let scored = universe.map { x -> (RC, Double, String) in
            (x, score(x, cur: cur, history: c.history, scale: scale, adopted: adopted, barsAway: barsAway), tier(x, scale: scale, adopted: adopted).1)
        }.sorted { $0.1 > $1.1 || ($0.1 == $1.1 && $0.0.pc < $1.0.pc) }

        var out: [Sug] = []
        func used(_ x: RC) -> Bool { out.contains { $0.chord == x } }
        func take(_ role: String, _ f: ((RC, Double, String)) -> Bool) {
            if let m = scored.first(where: { !used($0.0) && f($0) }) { out.append(Sug(chord: m.0, role: role)) }
        }
        let establishedOK: (String) -> Bool = { $0 == "diatonic" || $0 == "established" }
        // SAFE: the best-flowing chord the key (or the colours the player has already established) contains.
        take("SAFE") { establishedOK($0.2) }
        // MOVING: best diatonic/established chord with a DIFFERENT root motion than SAFE, still sharing a note or moving by 4th/5th.
        let safeInt = out.first.map { mod12($0.chord.pc - cur.pc) }
        take("MOVING") { establishedOK($0.2) && mod12($0.0.pc - cur.pc) != safeInt && (commonTones(cur, $0.0) >= 1 || [5, 7].contains(mod12($0.0.pc - cur.pc))) }
        // COLOUR: best borrowed-mode / secondary-dominant chord that connects (shares a note or is a dominant-type move).
        take("COLOUR") { ($0.2 == "borrowed" || $0.2 == "secondary") && (commonTones(cur, $0.0) >= 1 || mod12($0.0.pc - cur.pc) == 5) }
        // SURPRISE: a chromatic mediant of the CURRENT chord (major chord a third away, sharing exactly one note: the
        // classic "lift" move), or failing that the best connected chromatic chord. Picked from the candidates by a hash
        // of the history: deterministic for a given progression, different for a different one.
        let mediants = scored.filter { !used($0.0) && $0.0.q == "maj" && [3, 4, 8, 9].contains(mod12($0.0.pc - cur.pc))
                                       && commonTones(cur, $0.0) >= 1 && !establishedOK($0.2) }
        let pool = mediants.isEmpty ? Array(scored.filter { !used($0.0) && $0.2 == "chromatic" && commonTones(cur, $0.0) >= 1 }.prefix(p.surprisePool))
                                    : mediants
        if !pool.isEmpty {
            let pick = pool[Int(chordHash(c.history) % UInt64(pool.count))]
            out.append(Sug(chord: pick.0, role: "SURPRISE"))
        }
        // fill: best remaining by score, each with its conceptual role
        // (MMR-style: each extra pad pays 0.2 per already-shown pad of the same kind, so the row is not three borrowed minors.)
        while out.count < total {
            var best: (RC, Double)? = nil
            for s in scored where !used(s.0) {
                let same = out.filter { tier($0.chord, scale: scale, adopted: adopted).1 == s.2 }.count
                let v = s.1 - (s.2 == "diatonic" || s.2 == "established" ? 0 : 0.2) * Double(same)
                if best == nil || v > best!.1 { best = (s.0, v) }
            }
            guard let b = best else { break }
            out.append(Sug(chord: b.0, role: roleOf(anchor: cur, cand: b.0, minorKey: scale == "Minor" || minorLikeScales.contains(scale))))
        }
        return out
    }
}
