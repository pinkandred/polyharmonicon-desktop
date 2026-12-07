import Foundation
@testable import PolyharmoniconInstrument

// ---------- generation (family A): material from nothing, but with musical priors ----------

struct MelodyParams {
    var length = 16
    var density = 0.6          // fraction of steps that sound; notes appear/disappear in a FIXED order (Proteus rest-order)
    var complexity = 0.5       // 0 = few pitches, repeated; 0.5 = stepwise runs; 1 = varied, with leaps
    var frame = Frame()
    var lo = 0, hi = 7         // register in scale steps
    var startOnTonic = true
}

enum Generate {
    /// the order in which steps become audible as density rises: strong positions first, random among equals
    static func restOrder(length: Int, seed: UInt64) -> [Int] {
        var rng = seeded(seed, 3)
        return (0..<length).map { ($0, Double(level($0)) + rng.unit() * 1.4) }.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    static func melody(_ m: MelodyParams, seed: UInt64) -> Phrase {
        var rng = seeded(seed, 5)
        let order = restOrder(length: m.length, seed: seed)
        let n = max(1, Int((m.density * Double(m.length)).rounded()))
        let steps = Array(order.prefix(n)).sorted()
        let c = m.complexity
        // step-size mixture over |Δ| = 0, 1, 2, 3, 4+ (scale steps)
        let mix: [Double] = [0.30 * (1 - c) + 0.04, 0.46, 0.20 + 0.10 * c, 0.05 + 0.10 * c, 0.02 + 0.22 * c]
        var cur = m.startOnTonic ? 0 : (m.lo + rng.int(m.hi - m.lo + 1))
        var dir = rng.chance(0.5) ? 1 : -1
        var notes: [Note] = []
        // fewer distinct pitches at low complexity: a small pool the melody keeps returning to
        let pool = c < 0.15 ? Array(Set((0..<2 + Int(c * 10)).map { _ in rng.pick(Array(m.frame.chord)) ?? 0 })) : Array(m.lo...m.hi)
        for (i, s) in steps.enumerated() {
            if i > 0 {
                let size = [0, 1, 2, 3, 4 + rng.int(3)][rng.weighted(mix)]
                if rng.chance(0.62 * min(1, c * 2 + 0.2)) == false { dir = -dir }       // runs: keep direction with persistence
                var cand = cur + dir * size
                if cand > m.hi { cand = m.hi - (cand - m.hi); dir = -1 }
                if cand < m.lo { cand = m.lo + (m.lo - cand); dir = 1 }
                cand = max(m.lo, min(m.hi, cand))
                // pitch weights: chord tones and the tonic on strong steps; otherwise gentle preference for chord tones
                if c < 0.15 { cand = pool.min(by: { abs($0 - cand) < abs($1 - cand) }) ?? cand }
                else if level(s) >= 3 && !m.frame.isChordTone(cand), rng.chance(0.75) {
                    for d in 1...2 { if m.frame.isChordTone(cand + d) && cand + d <= m.hi { cand += d; break }; if m.frame.isChordTone(cand - d) && cand - d >= m.lo { cand -= d; break } }
                }
                cur = cand
            }
            notes.append(Note(step: s, p: cur, vel: 0.55 + 0.1 * Double(level(s)), len: 0))
        }
        return Phrase(name: "gen-melody", role: .melody, length: m.length, notes: notes)
    }

    /// today's WILD zone as a generator (uniform in-scale pitch per note) on the same rest-order rhythm — the control
    static func uniformMelody(_ m: MelodyParams, seed: UInt64) -> Phrase {
        var rng = seeded(seed, 9)
        let order = restOrder(length: m.length, seed: seed)
        let steps = Array(order.prefix(max(1, Int((m.density * Double(m.length)).rounded())))).sorted()
        return Phrase(name: "uniform", role: .melody, length: m.length, notes: steps.map { Note(step: $0, p: rng.int(8), vel: 0.7, len: 0) })
    }

    static func euclid(_ k: Int, _ n: Int, rotate r: Int = 0) -> Set<Int> {          // canonical: a pulse on step 0 at rotation 0
        guard k > 0 else { return [] }
        return Set((0..<n).filter { (($0 * k) % n) < k }.map { ($0 + r) % n })
    }

    /// drum kit generator: kick / snare / hat with a syncopation dial. Backbeat snare is not negotiable.
    static func drums(density: Double, sync: Double, seed: UInt64, length: Int = 16) -> Phrase {
        var rng = seeded(seed, 21)
        var notes: [Note] = []
        // kick: weights shift from the beats toward the 16ths just before them as sync rises
        let strong = (0..<length).map { Double(level($0)) / 4 }
        let before = (0..<length).map { s in Double(max(0, level((s + 1) % length) - level(s))) / 4 }
        var w = (0..<length).map { (1 - sync) * strong[$0] * strong[$0] + sync * before[$0] * 0.9 + 0.02 }
        let k = 3 + Int(density * 3)
        var kicks = Set<Int>()
        if sync < 0.7 { kicks.insert(0); w[0] = 0 }
        while kicks.count < k { let s = rng.weighted(w); kicks.insert(s); w[s] = 0 }
        kicks.forEach { notes.append(Note(step: $0, p: 0, vel: 0.9)) }
        for s in [4, 12] where length >= 16 { notes.append(Note(step: s, p: 1, vel: 0.9)) }
        // ghost snares appear with density at positions before the backbeat
        let ghostN = Int(density * sync * 4)
        for s in [3, 7, 11, 15, 10, 14, 13].prefix(ghostN) where !notes.contains(where: { $0.step == s && $0.p == 1 }) { notes.append(Note(step: s, p: 1, vel: 0.3)) }
        // hats: 8ths always on the grid, 16ths as density rises, accents on the beat
        for s in 0..<length {
            let on = level(s) >= 3 || (level(s) == 2 && density > 0.35) || (level(s) <= 1 && rng.chance(max(0, density - 0.55)))
            if on { notes.append(Note(step: s, p: 2, vel: level(s) >= 3 ? 0.8 : (level(s) == 2 ? 0.55 : 0.35))) }
        }
        return Phrase(name: "gen-drums", role: .drums, length: length, notes: notes)
    }

    /// bass derived from a kick pattern and a chord root: locks to the kick, pickups lead into it
    static func bass(kick: Phrase, frame: Frame, followKick: Double, pickups: Double, seed: UInt64) -> Phrase {
        var rng = seeded(seed, 31)
        var notes: [Note] = []
        let kicks = kick.notes.filter { $0.p == 0 }.map { $0.step }
        let root = frame.chord.min() ?? 0
        for s in kicks.sorted() where s == 0 || rng.chance(followKick) { notes.append(Note(step: s, p: root - 7, vel: 0.85)) }
        for s in kicks.sorted() {
            let pre = (s - 1 + kick.length) % kick.length
            if !notes.contains(where: { $0.step == pre }) && rng.chance(pickups) {
                let tone = frame.chord.sorted()
                notes.append(Note(step: pre, p: (rng.pick(tone) ?? root) - 7 + (rng.chance(0.5) ? 1 : 0), vel: 0.5))
            }
        }
        return Phrase(name: "gen-bass", role: .bass, length: kick.length, notes: notes)
    }
}

// ---------- inter-track relationships ----------
enum Relate {
    /// onsets where `a` is silent (the "answer" slots), thinned to a target density by metrical rank
    static func complement(_ a: Phrase, density: Double, lane: Int = 0, seed: UInt64) -> Phrase {
        var rng = seeded(seed, 41)
        let free = (0..<a.length).filter { !a.onsets.contains($0) }
        let ranked = free.map { ($0, Double(level($0)) + rng.unit()) }.sorted { $0.1 > $1.1 }.map { $0.0 }
        let n = Int((density * Double(a.length)).rounded())
        return Phrase(name: "complement", role: .perc, length: a.length, notes: ranked.prefix(n).sorted().map { Note(step: $0, p: lane, vel: 0.5) })
    }
    /// move or drop melody notes that land on bass onsets (leave room): shift later by one if free, else drop
    static func leaveRoom(_ mel: Phrase, bass: Phrase) -> Phrase {
        var q = mel; var out: [Note] = []
        for n in mel.notes {
            if bass.onsets.contains(n.step) {
                let to = (n.step + 1) % mel.length
                if !bass.onsets.contains(to) && !out.contains(where: { $0.step == to }) { var x = n; x.step = to; out.append(x) }
            } else { out.append(n) }
        }
        q.notes = out; return q
    }
    /// bass density follows kick density: keep a fraction of kick steps and add pickups
    static func bassFromKick(_ kick: Phrase, amount: Double, seed: UInt64) -> Phrase {
        var f = Frame(); f.chord = [0, 2, 4]
        return Generate.bass(kick: kick, frame: f, followKick: amount, pickups: amount * 0.3, seed: seed)
    }
}

// ---------- harmonic-context classification ----------
enum ToneKind: String { case chord, tension, passing, neighbor, appoggiatura, free }
func classify(_ p: Phrase, frame: Frame) -> [(Note, ToneKind)] {
    let line = p.line; var out: [(Note, ToneKind)] = []
    for (i, n) in line.enumerated() {
        if frame.isChordTone(n.p) { out.append((n, .chord)); continue }
        let prev = i > 0 ? line[i - 1] : nil, next = i + 1 < line.count ? line[i + 1] : nil
        guard let nx = next else { out.append((n, .free)); continue }
        let toChord = frame.isChordTone(nx.p) && abs(nx.p - n.p) == 1
        if level(n.step) >= 3 && toChord { out.append((n, .appoggiatura)); continue }
        if let pv = prev, abs(pv.p - n.p) == 1, abs(nx.p - n.p) == 1, (pv.p - n.p) == -(nx.p - n.p) { out.append((n, .passing)); continue }
        if let pv = prev, pv.p == nx.p, abs(pv.p - n.p) == 1 { out.append((n, .neighbor)); continue }
        out.append((n, toChord ? .tension : .free))
    }
    return out
}
