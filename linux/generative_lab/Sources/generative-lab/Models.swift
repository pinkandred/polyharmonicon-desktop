import Foundation
@testable import PolyharmoniconInstrument

// ================= PROPOSED MODELS (lab only; nothing here is in the instrument) =================
// Everything is a PURE function: (authored phrase, context, seed, loop index) -> phrase. That is the property that makes
// RETURN, UNDO, exact repetition and "same seed, same result" free — the authored phrase is never overwritten.

typealias RNG = SplitMix64
extension SplitMix64 {
    mutating func unit() -> Double { Double.random(in: 0..<1, using: &self) }
    mutating func int(_ n: Int) -> Int { n <= 1 ? 0 : Int.random(in: 0..<n, using: &self) }
    mutating func chance(_ p: Double) -> Bool { unit() < p }
    mutating func pick<T>(_ a: [T]) -> T? { a.isEmpty ? nil : a[int(a.count)] }
    mutating func weighted(_ w: [Double]) -> Int {
        let s = w.reduce(0, +); if s <= 0 { return 0 }
        var x = unit() * s
        for (i, v) in w.enumerated() { x -= v; if x <= 0 { return i } }
        return w.count - 1
    }
}
func seeded(_ a: UInt64, _ b: UInt64 = 0, _ c: UInt64 = 0) -> RNG {
    RNG(seed: a &* 0x9E3779B97F4A7C15 ^ (b &+ 0x632BE59BD9B4E019) &* 0xBF58476D1CE4E5B9 ^ (c &+ 0x1234567) &* 0x94D049BB133111EB)
}

/// the harmonic frame a transformation sees: which scale degrees (mod 7) are chord tones right now
struct Frame {
    var chord: Set<Int> = [0, 2, 4]
    var tension: Set<Int> { Set(0..<7).subtracting(chord) }
    func isChordTone(_ p: Int) -> Bool { chord.contains(((p % 7) + 7) % 7) }
}

enum Dim: Hashable { case pitch, rhythm, velocity, density }

// ---------- pure transformations (family B) ----------
enum Transform {
    static func rotate(_ p: Phrase, by n: Int) -> Phrase {
        var q = p; q.notes = p.notes.map { var x = $0; x.step = ((x.step + n) % p.length + p.length) % p.length; return x }; return q
    }
    static func retrograde(_ p: Phrase) -> Phrase {
        var q = p; q.notes = p.notes.map { var x = $0; x.step = (p.length - 1 - x.step - max(0, x.len - 1) + p.length) % p.length; return x }; return q
    }
    static func transpose(_ p: Phrase, by n: Int) -> Phrase { var q = p; q.notes = p.notes.map { var x = $0; x.p += n; return x }; return q }
    /// diatonic inversion about an axis (scale-step space): p' = 2·axis − p
    static func invert(_ p: Phrase, axis: Double) -> Phrase { var q = p; q.notes = p.notes.map { var x = $0; x.p = Int((2 * axis - Double(x.p)).rounded()); return x }; return q }
    /// first half of the loop twice as fast, repeated (diminution); notes that land on the same step keep the first
    static func diminish(_ p: Phrase) -> Phrase {
        var seen = Set<[Int]>(); var out: [Note] = []
        for rep in 0..<2 { for n in p.notes {
            var x = n; x.step = (n.step / 2) + rep * (p.length / 2)
            if x.step < p.length, seen.insert([x.step, x.p]).inserted { out.append(x) } } }
        var q = p; q.notes = out; return q
    }
    /// metrical rank of every onset: how much it carries the identity (beat strength + accent + first/last). Higher = keep longer.
    static func ranks(_ p: Phrase) -> [Note: Double] {
        var r: [Note: Double] = [:]
        for n in p.notes { r[n] = Double(level(n.step)) * 1.0 + n.vel * 2.0 + (n.step == 0 ? 3 : 0) }
        return r
    }
    /// Proteus-style density: a FIXED order in which notes disappear (here: weakest first, ties broken by a per-phrase hash),
    /// so turning density down and up again returns the SAME notes. keep ∈ 0…1.
    static func thin(_ p: Phrase, keep: Double, seed: UInt64 = 1) -> Phrase {
        let rk = ranks(p); var rng = seeded(seed, UInt64(p.notes.count))
        let order = p.notes.map { ($0, rk[$0]! + rng.unit() * 0.5) }.sorted { $0.1 > $1.1 }.map { $0.0 }
        let n = Int((keep * Double(order.count)).rounded())
        var q = p; q.notes = Array(order.prefix(max(1, n))); return q
    }
    /// copy the phrase into a derived voice (family B "related material"): shift, transpose, thin
    static func echo(_ p: Phrase, delay: Int, transpose t: Int, keep: Double) -> Phrase { thin(rotate(transpose(p, by: t), by: delay), keep: keep) }
}

// ---------- role-aware mutation with protected anchors, dimension locks and a distance dial (family B/C) ----------
enum Mutator {
    /// notes that carry the identity of the phrase for its role — protected until the distance dial is high
    static func anchors(_ p: Phrase) -> Set<Note> {
        switch p.role {
        case .drums, .perc:
            return Set(p.notes.filter { ($0.p == 0 && level($0.step) >= 3) || ($0.p == 1 && ($0.step % 8 == 4)) })     // kick on beats, snare backbeat
        case .bass:
            return Set(p.notes.filter { $0.step == 0 || level($0.step) >= 3 })
        case .chord:
            return Set(p.notes)
        case .ambient:
            return Set(p.notes.filter { $0.step == 0 })
        default:
            let line = p.line
            var a = Set(p.notes.filter { level($0.step) >= 4 })
            if let f = line.first { a.insert(f) }; if let l = line.last { a.insert(l) }
            if let hi = line.max(by: { $0.p < $1.p }) { a.insert(hi) }; if let lo = line.min(by: { $0.p < $1.p }) { a.insert(lo) }
            return a
        }
    }

    static func weights(_ r: Role) -> [(String, Double)] {
        switch r {
        case .drums, .perc: return [("displace", 0.15), ("ghost", 0.35), ("remove", 0.25), ("split", 0.10), ("accent", 0.15)]
        case .bass:         return [("neighbor", 0.12), ("octave", 0.18), ("approach", 0.18), ("displace", 0.15), ("ghost", 0.12), ("remove", 0.10), ("chordtone", 0.15)]
        case .chord:        return [("displace", 0.5), ("remove", 0.2), ("ghost", 0.3)]
        case .ambient:      return [("neighbor", 0.3), ("octave", 0.25), ("displace", 0.2), ("remove", 0.15), ("accent", 0.10)]
        default:            return [("neighbor", 0.28), ("chordtone", 0.10), ("octave", 0.10), ("approach", 0.12), ("displace", 0.14), ("ghost", 0.10), ("remove", 0.10), ("repeat", 0.06)]
        }
    }

    /// n edits of mixed kind. distance ∈ 0…1 scales how many edits (the identity budget); locks forbid whole dimensions.
    static func mutate(_ p0: Phrase, frame: Frame = Frame(), distance: Double, locks: Set<Dim> = [], seed: UInt64, edits: Int? = nil, protect protectAnchors: Bool? = nil) -> Phrase {
        var p = p0
        var rng = seeded(seed, UInt64(p0.notes.count), UInt64(distance * 1000))
        let n = edits ?? max(1, Int((distance * Double(p0.notes.count) * 0.5).rounded()))
        let protect = protectAnchors ?? (distance < 0.75)
        let anch0 = anchors(p0)
        let d0 = Double(p0.notes.count)
        for _ in 0..<n {
            let ws = weights(p.role).filter { op in
                switch op.0 {
                case "neighbor", "octave", "approach", "chordtone", "repeat": return !locks.contains(.pitch) && !p.isDrum
                case "displace": return !locks.contains(.rhythm)
                case "ghost", "split", "remove": return !locks.contains(.rhythm) && !locks.contains(.density)
                case "accent": return !locks.contains(.velocity)
                default: return true
                }
            }
            guard !ws.isEmpty else { break }
            var op = ws[rng.weighted(ws.map { $0.1 })].0
            // keep density near where it started when density is locked, or within ±25% always (density-neutral guard)
            let cur = Double(p.notes.count)
            if op == "ghost" || op == "split" { if cur > d0 * 1.25 { op = "remove" } }
            if op == "remove" { if cur < d0 * 0.75 { op = "ghost" } }
            apply(op, &p, frame: frame, anchors: protect ? anch0 : [], locks: locks, rng: &rng)
        }
        return p
    }

    static func apply(_ op: String, _ p: inout Phrase, frame: Frame, anchors: Set<Note>, locks: Set<Dim>, rng: inout RNG) {
        let movable = p.notes.filter { !anchors.contains($0) }
        let line = p.line
        func idx(_ n: Note) -> Int? { p.notes.firstIndex(of: n) }
        switch op {
        case "neighbor":
            guard let n = rng.pick(movable), let i = idx(n) else { return }
            let dir = rng.chance(0.5) ? 1 : -1
            let prevN = line.last { $0.step < n.step }, nextN = line.first { $0.step > n.step }
            var np = n.p + dir
            // contour-preserving: do not cross a neighbour (flip an interval sign) — try the other direction if so
            func crosses(_ x: Int) -> Bool {
                if let a = prevN, (n.p - a.p).signum() != 0, (x - a.p).signum() != (n.p - a.p).signum() { return true }
                if let b = nextN, (b.p - n.p).signum() != 0, (b.p - x).signum() != (b.p - n.p).signum() { return true }
                return false
            }
            if crosses(np) { np = n.p - dir; if crosses(np) { return } }
            p.notes[i].p = np
        case "chordtone":
            // on a strong step, a non-chord tone → nearest chord tone; on a weak step, a chord tone → a neighbouring tension tone
            guard let n = rng.pick(movable), let i = idx(n) else { return }
            if level(n.step) >= 3 && !frame.isChordTone(n.p) {
                for d in 1...3 { for s in [-1, 1] where frame.isChordTone(n.p + s * d) { p.notes[i].p = n.p + s * d; return } }
            } else if level(n.step) < 3 && frame.isChordTone(n.p) {
                for s in (rng.chance(0.5) ? [1, -1] : [-1, 1]) where !frame.isChordTone(n.p + s) { p.notes[i].p = n.p + s; return }
            }
        case "octave":
            guard let n = rng.pick(movable.filter { n in !(n.p == line.map { $0.p }.max() || n.p == line.map { $0.p }.min()) }), let i = idx(n) else { return }
            p.notes[i].p += rng.chance(0.5) ? 7 : -7
        case "approach":
            // the note right before an anchor becomes a step (or semitone-ish neighbour) away from it: leads into the identity
            let cand = movable.filter { m in line.first { $0.step > m.step }.map { anchors.contains($0) || level($0.step) >= 3 } ?? false }
            guard let n = rng.pick(cand), let i = idx(n), let tgt = line.first(where: { $0.step > n.step }) else { return }
            p.notes[i].p = tgt.p + (rng.chance(0.5) ? 1 : -1)
        case "repeat":
            guard let n = rng.pick(movable), let i = idx(n), let prev = line.last(where: { $0.step < n.step }) else { return }
            p.notes[i].p = prev.p
        case "displace":
            guard let n = rng.pick(movable), let i = idx(n) else { return }
            let to = (n.step + (rng.chance(0.65) ? -1 : 1) + p.length) % p.length       // anticipation more often than delay
            if p.notes.contains(where: { $0.step == to && $0.p == n.p }) { return }
            p.notes[i].step = to
        case "ghost":
            // an extra quiet note on a weak position that LEADS to a strong one (the syncopation slots)
            if p.isDrum {
                let lanes = Array(Set(p.notes.map { $0.p })).filter { $0 != 0 || p.role == .perc }
                guard let lane = rng.pick(lanes.isEmpty ? [p.notes.first?.p ?? 0] : lanes) else { return }
                let free = (0..<p.length).filter { s in !p.notes.contains { $0.step == s && $0.p == lane } }
                guard !free.isEmpty else { return }
                let w = free.map { s -> Double in Double(max(0, level((s + 1) % p.length) - level(s))) + 0.15 }
                p.notes.append(Note(step: free[rng.weighted(w)], p: lane, vel: 0.32, len: 0))
            } else {
                let free = (0..<p.length).filter { s in !p.onsets.contains(s) }
                guard !free.isEmpty else { return }
                let w = free.map { s -> Double in Double(max(0, level((s + 1) % p.length) - level(s))) + 0.15 }
                let s = free[rng.weighted(w)]
                guard let nb = line.last(where: { $0.step < s }) ?? line.first else { return }
                let pitch = rng.chance(0.5) ? nb.p : nb.p + (rng.chance(0.5) ? 1 : -1)
                p.notes.append(Note(step: s, p: pitch, vel: max(0.3, nb.vel * 0.6), len: 0))
            }
        case "split":
            guard let n = rng.pick(movable) else { return }
            let to = (n.step + 1) % p.length
            if !p.onsets.contains(to) { p.notes.append(Note(step: to, p: n.p, vel: n.vel * 0.7, len: 0)) }
        case "remove":
            let rk = Transform.ranks(p)
            guard let n = movable.min(by: { (rk[$0] ?? 0) + rng.unit() * 0.7 < (rk[$1] ?? 0) + rng.unit() * 0.7 }), let i = idx(n) else { return }
            p.notes.remove(at: i)
        case "accent":
            guard movable.count >= 2, let a = rng.pick(movable), let b = rng.pick(movable), let i = idx(a), let j = idx(b), i != j else { return }
            let v = p.notes[i].vel; p.notes[i].vel = p.notes[j].vel; p.notes[j].vel = v
        default: break
        }
    }
}

// ---------- evolution (family C): bounded, deterministic, returns the loop sequence ----------
enum Evolve {
    /// the production model re-implemented in phrase space (validated against the real step() in the lab):
    /// once per loop, with probability m: pick a random step; if it has notes drop one, else add a random degree at the common octave.
    static func productionMutation(_ home: Phrase, m: Double, loops: Int, seed: UInt64) -> [Phrase] {
        var p = home; var rng = seeded(seed); var out: [Phrase] = []
        let oct = 0
        for _ in 0..<loops {
            if rng.chance(m) {
                let s = rng.int(p.length)
                let on = p.notes.indices.filter { p.notes[$0].step == s }
                if let i = rng.pick(on) { p.notes.remove(at: i) }
                else { p.notes.append(Note(step: s, p: rng.int(8) + 7 * oct, vel: 0.7, len: 0)) }
            }
            out.append(p)
        }
        return out
    }
    /// the production DRUM mutation: every lane, once per loop, with probability m toggles one random step (m per lane, 16 lanes)
    static func productionDrumMutation(_ home: Phrase, m: Double, loops: Int, seed: UInt64) -> [Phrase] {
        var p = home; var rng = seeded(seed, 13); var out: [Phrase] = []
        for _ in 0..<loops {
            for lane in 0..<16 where rng.chance(m) {
                let s = rng.int(p.length)
                if let i = p.notes.firstIndex(where: { $0.step == s && $0.p == lane }) { p.notes.remove(at: i) } else { p.notes.append(Note(step: s, p: lane, vel: 0.7)) }
            }
            out.append(p)
        }
        return out
    }
    static func distance(_ a: Phrase, _ b: Phrase) -> Double {
        let A = Set(a.notes.map { [$0.step, $0.p] }), B = Set(b.notes.map { [$0.step, $0.p] })
        return 1 - jaccard(A, B)
    }
    /// role-aware edits with a pull toward the authored phrase: drift that breathes instead of wandering.
    /// each loop: with probability `rate` apply one small mutation; then with probability gravity·distance undo one difference.
    static func tethered(_ home: Phrase, frame: Frame = Frame(), rate: Double, gravity: Double, locks: Set<Dim> = [], loops: Int, seed: UInt64) -> [Phrase] {
        var p = home; var rng = seeded(seed, 7); var out: [Phrase] = []
        for l in 0..<loops {
            if rng.chance(rate) { p = Mutator.mutate(p, frame: frame, distance: 0.12, locks: locks, seed: seed &+ UInt64(l) &* 7919) }
            let dist = distance(home, p)
            if rng.chance(min(1, gravity * dist * 2)) {
                // undo one difference: restore a missing home note, or remove an added one
                let missing = home.notes.filter { h in !p.notes.contains { $0.step == h.step && $0.p == h.p } }
                let extra = p.notes.filter { n in !home.notes.contains { $0.step == n.step && $0.p == n.p } }
                if let m = rng.pick(missing), (extra.isEmpty || rng.chance(0.5)) {
                    // the home note may have moved: drop the nearest extra note on its step if any, then restore
                    if let j = p.notes.firstIndex(where: { $0.step == m.step && !home.notes.contains($0) }) { p.notes.remove(at: j) }
                    p.notes.append(m)
                } else if let e = rng.pick(extra), let j = p.notes.firstIndex(of: e) { p.notes.remove(at: j) }
            }
            out.append(p)
        }
        return out
    }
}

// ---------- accumulators (OXI / Cirklon idea): a counter that shifts an authored parameter each loop ----------
enum Accumulator {
    enum Mode { case clip, wrap, pendulum, hold }
    /// pitch offset (scale steps) for loop `l`: amount per loop, limit ±lim
    static func offset(loop l: Int, amount: Int, limit: Int, mode: Mode) -> Int {
        let span = 2 * limit + 1
        switch mode {
        case .hold: return max(-limit, min(limit, l * amount))
        case .clip: return (l * amount) > limit ? 0 : l * amount          // snaps back to zero when the limit is passed
        case .wrap: return ((l * amount + limit) % span + span) % span - limit
        case .pendulum:
            let period = max(1, 4 * limit)                                // up limit, down 2·limit, up limit
            let x = (l * amount) % period
            let tri = x <= limit ? x : (x <= 3 * limit ? 2 * limit - x : x - 4 * limit)
            return tri
        }
    }
    static func apply(_ p: Phrase, loop l: Int, amount: Int, limit: Int, mode: Mode, only: ((Note) -> Bool)? = nil) -> Phrase {
        let o = offset(loop: l, amount: amount, limit: limit, mode: mode)
        var q = p; q.notes = p.notes.map { var x = $0; if only?(x) ?? true { x.p += o }; return x }; return q
    }
}

// ---------- unmasking an authored second layer over time (Cirklon accumulator-defeat idea) ----------
enum Unmask {
    /// layer B is a ranked list of extra notes; `count(loop)` of them are audible. Deterministic, base never touched.
    static func layerB(_ base: Phrase, frame: Frame, size: Int, seed: UInt64) -> [Note] {
        var cur = base; var rng = seeded(seed, 11)
        var tries = 0
        while cur.notes.count < base.notes.count + size && tries < size * 20 {
            Mutator.apply("ghost", &cur, frame: frame, anchors: [], locks: [], rng: &rng); tries += 1
        }
        return Array(cur.notes.dropFirst(base.notes.count))
    }
    static func count(loop l: Int, size: Int, period: Int) -> Int {
        let x = l % (2 * period); let tri = x <= period ? x : 2 * period - x          // up then down
        return Int((Double(tri) / Double(period) * Double(size)).rounded())
    }
}

// ---------- Fugue-Machine style derived voices: ONE authored phrase read by several playheads ----------
struct Playhead {
    var num = 1, den = 1          // speed = num/den of the master loop
    var offset = 0                // start offset in source steps
    var transpose = 0             // scale steps
    var reverse = false
    var invertAxis: Double? = nil
    var vel = 1.0
}
enum Canon {
    /// render a playhead on a grid of `res` sub-steps per step (speeds above 1× need finer than the 16th grid — the sequencer
    /// already has half-step timing for DBL-TIME). The output phrase length is period·res sub-steps.
    static func render(_ src: Phrase, _ h: Playhead, period: Int, res: Int = 1) -> Phrase {
        var notes: [Note] = []
        let L = src.length
        let total = period * res
        let passes = Int(ceil(Double(period) * Double(h.num) / Double(h.den) / Double(L))) + 2
        for n in 0..<passes { for note in src.notes {
            var k = note.step
            if h.reverse { k = L - 1 - k }
            let tNum = (n * L + k - h.offset) * h.den * res
            if tNum < 0 { continue }
            let t = Int((Double(tNum) / Double(h.num)).rounded())
            guard t < total else { continue }
            var x = note; x.step = t; x.p = note.p + h.transpose; x.vel = note.vel * h.vel
            if let ax = h.invertAxis { x.p = Int((2 * ax - Double(note.p)).rounded()) + h.transpose }
            notes.append(x)
        } }
        var seen = Set<[Int]>(); notes = notes.filter { seen.insert([$0.step, $0.p]).inserted }
        return Phrase(name: "voice", role: src.role, length: total, notes: notes)
    }
    static func period(_ src: Phrase, _ hs: [Playhead], cap: Int = 128) -> Int {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        var per = src.length
        for h in hs { let cyc = src.length * h.den / max(1, gcd(src.length * h.den, h.num)); per = per / gcd(per, cyc) * cyc; if per > cap { return cap } }
        return per
    }
}
