import Foundation

// =====================================================================================================================
//  GENERATIVE SEQUENCING — pure, deterministic, platform-independent.
//
//  Everything here is a function of (authored phrase, harmonic frame, seed): no globals, no clocks, no state outside the
//  values passed in. That is what makes DICE reproducible, RETURN free and "same project + same seed = same result" true.
//  AppState owns the instrument state and calls into this; nothing in here touches the audio thread.
//
//  Three verbs, three families (see linux/GENERATIVE_SEQUENCING_RESEARCH.md):
//    GENERATE  — GenGenerate / GenRelate        material where little or none existed
//    TRANSFORM — GenTransform / GenMutator / GenDerive     the musician's phrase, reinterpreted
//    EVOLVE    — GenDrift                       the phrase changing over loops without losing its identity
// =====================================================================================================================

/// Deterministic generator (SplitMix64) used by every generative decision.
public struct GenRNG: RandomNumberGenerator {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    public mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    public mutating func int(_ n: Int) -> Int { n <= 1 ? 0 : Int(next() % UInt64(n)) }
    public mutating func chance(_ p: Double) -> Bool { unit() < p }
    public mutating func pick<T>(_ a: [T]) -> T? { a.isEmpty ? nil : a[int(a.count)] }
    public mutating func weighted(_ w: [Double]) -> Int {
        let s = w.reduce(0, +); if s <= 0 { return 0 }
        var x = unit() * s
        for (i, v) in w.enumerated() { x -= v; if x <= 0 { return i } }
        return w.count - 1
    }
}

/// Mix several integers into one well-spread seed (order matters).
public func genSeed(_ parts: [UInt64]) -> UInt64 {
    var h: UInt64 = 0xCBF29CE484222325
    for p in parts {
        h ^= p &+ 0x9E3779B97F4A7C15 &+ (h << 6) &+ (h >> 2)
        h = (h ^ (h >> 30)) &* 0xBF58476D1CE4E5B9
        h = (h ^ (h >> 27)) &* 0x94D049BB133111EB
        h ^= h >> 31
    }
    return h
}
public func genSeed(_ parts: Int...) -> UInt64 { genSeed(parts.map { UInt64(bitPattern: Int64($0)) }) }
public func genSeed(seed: UInt64, _ parts: Int...) -> UInt64 { genSeed([seed] + parts.map { UInt64(bitPattern: Int64($0)) }) }

/// Metrical strength of a step on the 16-grid: 4 = downbeat of the bar, 3 = beat, 2 = eighth, 1 = sixteenth.
@inline(__always) public func genLevel(_ step: Int) -> Int {
    let s = ((step % 16) + 16) % 16
    return s == 0 ? 4 : min(3, s.trailingZeroBitCount + 1)
}

public enum GenRole: Int, Sendable { case drums, bass, melody, ambient }

public struct GenLocks: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let pitch = GenLocks(rawValue: 1)
    public static let rhythm = GenLocks(rawValue: 2)
    public static let velocity = GenLocks(rawValue: 4)
}

/// A note in grid terms: step, row (melodic: grid row 0…7, degree = 7 − row; drum: lane 0…15), octave, and the per-step detail
/// the sequencer keeps. Pitch in scale steps is derived, so a note keeps its exact grid cell until something deliberately moves it.
public struct GenNote: Hashable, Sendable {
    public var step: Int
    public var row: Int
    public var oct: Int = 0
    public var vel: Double = 0.7
    public var len: Int = 0          // gate steps, 0 = AUTO
    public var semi: Int = 0         // accidental: an exact pitch, never re-pitched by the machine
    public var nudge: Int = 0
    public var cond: Int = 0
    public init(step: Int, row: Int, oct: Int = 0, vel: Double = 0.7, len: Int = 0, semi: Int = 0, nudge: Int = 0, cond: Int = 0) {
        self.step = step; self.row = row; self.oct = oct; self.vel = vel; self.len = len; self.semi = semi; self.nudge = nudge; self.cond = cond
    }
    /// scale-step pitch of a melodic note (degree + 7·octave)
    public var pitch: Int { (7 - row) + 7 * oct }
    /// unique key of the grid cell
    public var key: Int { step * 16 + row }
    public static func melodic(step: Int, pitch: Int, vel: Double = 0.7, len: Int = 0) -> GenNote {
        var n = GenNote(step: step, row: 7, oct: 0, vel: vel, len: len); n.setPitch(pitch); return n
    }
    public mutating func setPitch(_ p: Int) {
        let d = ((p % 7) + 7) % 7
        oct = Int(floor(Double(p) / 7.0)); row = 7 - d
    }
}

public struct GenPhrase: Sendable {
    public var length: Int
    public var isDrum: Bool
    public var role: GenRole
    public var notes: [GenNote]
    public init(length: Int, isDrum: Bool, role: GenRole, notes: [GenNote] = []) { self.length = length; self.isDrum = isDrum; self.role = role; self.notes = notes }
    public var onsets: Set<Int> { Set(notes.map { $0.step }) }
    public var keys: Set<Int> { Set(notes.map { $0.key }) }
    public func pitch(_ n: GenNote) -> Int { isDrum ? n.row : n.pitch }
    /// one note per onset, highest first: the "line" contour is measured on
    public var line: [GenNote] {
        var seen = Set<Int>(); var out: [GenNote] = []
        for n in notes.sorted(by: { ($0.step, $1.pitch) < ($1.step, $0.pitch) }) where seen.insert(n.step).inserted { out.append(n) }
        return out
    }
    public func hasCell(_ step: Int, _ row: Int) -> Bool { notes.contains { $0.step == step && $0.row == row } }
    /// The shape of the phrase for change detection: identical content ⇒ identical value.
    public var fingerprint: Int {
        var h = Hasher()
        h.combine(length)
        for n in notes.sorted(by: { $0.key < $1.key }) { h.combine(n) }
        return h.finalize()
    }
}

/// The harmonic frame generative operators see: which scale degrees (mod 7) are chord tones right now.
public struct GenFrame: Sendable {
    public var chord: Set<Int>
    public init(chord: Set<Int> = [0, 2, 4]) { self.chord = chord.isEmpty ? [0, 2, 4] : chord }
    public func isChordTone(_ p: Int) -> Bool { chord.contains(((p % 7) + 7) % 7) }
    public var root: Int { chord.min() ?? 0 }
}

// =====================================================================================================================
//  TRANSFORM
// =====================================================================================================================

public enum GenTransform {
    /// Shift every onset by `n` steps inside the loop (negative = earlier).
    public static func rotate(_ p: GenPhrase, by n: Int) -> GenPhrase {
        var q = p
        let len = max(1, p.length)
        q.notes = p.notes.map { var x = $0; x.step = (((x.step + n) % len) + len) % len; return x }
        return q
    }

    /// Play the loop backwards. A held note keeps its length but now ends where it used to start.
    public static func reverse(_ p: GenPhrase) -> GenPhrase {
        var q = p
        let len = max(1, p.length)
        q.notes = p.notes.map { var x = $0; x.step = (len - 1 - x.step + len) % len; x.nudge = 0; return x }
        return q
    }

    /// Move every melodic note by `semitones` (±1 = a half step, ±12 = an octave), keeping the phrase's grid. Each note lands on the
    /// scale step nearest the new pitch with the smallest accidental (`semi`), so repeated bumps never pile up accidentals and a
    /// bump of 12 is exactly one octave with no accidentals added. Ties go back toward the old pitch's side (sharp when going up,
    /// flat when going down). `intervals` = the scale's semitone offsets for one octave (7 notes); results are clamped to ±4 octaves.
    public static func transpose(_ p: GenPhrase, semitones: Int, intervals: [Int]) -> GenPhrase {
        guard !p.isDrum, !p.notes.isEmpty, semitones != 0, intervals.count == 7 else { return p }
        func semis(_ pitch: Int) -> Int {
            let o = Int(floor(Double(pitch) / 7.0)), d = ((pitch % 7) + 7) % 7
            return 12 * o + intervals[d]
        }
        var q = p
        q.notes = p.notes.map { n in
            var x = n
            let target = semis(n.pitch) + n.semi + semitones
            var best = n.pitch, bestErr = Int.max
            for cand in (n.pitch - 20)...(n.pitch + 20) {
                let err = target - semis(cand)                              // the accidental this candidate would need
                let a = abs(err)
                let better = a < bestErr || (a == bestErr && (semitones > 0 ? err > 0 : err < 0))
                if better { best = cand; bestErr = a }
            }
            var oct = Int(floor(Double(best) / 7.0))
            var semi = target - semis(best)
            if oct > 4 { oct = 4; best = 7 * 4 + (((best % 7) + 7) % 7); semi = target - semis(best) }
            if oct < -4 { oct = -4; best = -28 + (((best % 7) + 7) % 7); semi = target - semis(best) }
            x.setPitch(best); x.semi = max(-12, min(12, semi))
            return x
        }
        return q
    }

    /// Mirror the melody around an axis in scale steps (default: the centre of its own range, so the register is kept).
    public static func invert(_ p: GenPhrase, axis: Double? = nil, within range: ClosedRange<Int>? = nil) -> GenPhrase {
        guard !p.isDrum, !p.notes.isEmpty else { return p }
        var q = p
        let ps = p.notes.map { $0.pitch }
        let ax = axis ?? (Double((ps.min() ?? 0) + (ps.max() ?? 0)) / 2)
        q.notes = p.notes.map { n in
            var x = n
            if x.semi != 0 { return x }                                    // exact pitches stay exact
            var np = Int((2 * ax - Double(n.pitch)).rounded())
            if let r = range { while np > r.upperBound { np -= 7 }; while np < r.lowerBound { np += 7 } }
            x.setPitch(np)
            return x
        }
        return q
    }

    /// How much a note carries the identity of the phrase: strong beat, accent, first note. Weakest go first when thinning.
    public static func rank(_ n: GenNote, in p: GenPhrase) -> Double {
        var r = Double(genLevel(n.step)) + n.vel * 2.0
        if n.step == 0 { r += 3 }
        if p.isDrum { if n.row == 0 || n.row == 8 { r += 1.5 }; if n.row == 1 || n.row == 9 { r += 1.2 } }
        return r
    }

    /// Remove the single weakest note (ties broken by seed). Returns nil when there is nothing to remove.
    public static func thinOnce(_ p: GenPhrase, protect: Set<Int> = [], seed: UInt64) -> GenPhrase? {
        var rng = GenRNG(seed: seed)
        let cands = p.notes.filter { !protect.contains($0.key) }
        guard cands.count > (protect.isEmpty ? 1 : 0), !p.notes.isEmpty else { return nil }
        guard let n = cands.min(by: { rank($0, in: p) + rng.unit() * 0.4 < rank($1, in: p) + rng.unit() * 0.4 }),
              let i = p.notes.firstIndex(of: n) else { return nil }
        var q = p; q.notes.remove(at: i); return q
    }

    /// Add one quiet note where the phrase leans (a ghost before a strong step).
    public static func fillOnce(_ p: GenPhrase, frame: GenFrame, seed: UInt64) -> GenPhrase? {
        var rng = GenRNG(seed: seed)
        var q = p
        return GenMutator.apply(.ghost, &q, ctx: GenMutator.Context(frame: frame, protect: [], locks: [], bounds: GenMutator.bounds(of: p)), rng: &rng) ? q : nil
    }

    /// Locks as a projection: after a free transformation, hand the dimension the musician locked back to its original order.
    ///   RHYTHM locked → the onsets stay where they were; what the transform did is applied to the notes riding on them
    ///   (ROTATE with RHYTHM locked rotates the melody against its own rhythm; REVERSE becomes a retrograde of the pitches).
    ///   PITCH locked → the pitch sequence stays in its original order; the transform only moves the rhythm.
    ///   VELOCITY locked → the velocities stay on their original positions.
    public static func project(original o: GenPhrase, transformed t: GenPhrase, locks: GenLocks) -> GenPhrase {
        if locks.isEmpty || o.notes.isEmpty || t.notes.isEmpty { return t }
        func groups(_ p: GenPhrase) -> [[GenNote]] {
            Dictionary(grouping: p.notes, by: { $0.step }).sorted { $0.key < $1.key }.map { $0.value.sorted { $0.row < $1.row } }
        }
        let og = groups(o), tg = groups(t)
        var out: [GenNote] = []
        for (i, g) in tg.enumerated() {
            let src = og[i % og.count]
            var gg = g
            if locks.contains(.rhythm) { gg = gg.map { var x = $0; x.step = og[min(i, og.count - 1)].first!.step; return x } }
            if locks.contains(.pitch) && !o.isDrum {
                // the i-th onset carries the i-th original pitch set (same shape as the group it replaces)
                for (j, n) in gg.enumerated() { var x = n; let s = src[min(j, src.count - 1)]; x.row = s.row; x.oct = s.oct; x.semi = s.semi; gg[j] = x }
            }
            if locks.contains(.velocity) { gg = gg.map { var x = $0; x.vel = src.first!.vel; return x } }
            out += gg
        }
        // two notes may now share a cell (rhythm lock on a shorter/longer phrase): keep the first
        var seen = Set<Int>(); var q = t
        q.notes = out.filter { seen.insert($0.key).inserted }
        return q
    }
}

// =====================================================================================================================
//  MUTATE / DRIFT operators
// =====================================================================================================================

public enum GenMutator {
    public enum Op: CaseIterable { case neighbor, chordTone, octave, approach, repeatNote, displace, ghost, split, remove, accent }

    public struct Context {
        public var frame: GenFrame
        public var protect: Set<Int>              // cell keys that must not be touched
        public var locks: GenLocks
        public var bounds: ClosedRange<Int>       // register the pitch operators may not leave
        public var lanes: Set<Int>?               // drums: the only lanes the operators may touch (nil = every lane the phrase uses)
        public var laneRef: [Int: Int]?           // drums: hits per lane in the AUTHORED phrase — a lane may breathe around that, not balloon or vanish
        public init(frame: GenFrame, protect: Set<Int>, locks: GenLocks, bounds: ClosedRange<Int>, lanes: Set<Int>? = nil, laneRef: [Int: Int]? = nil) {
            self.frame = frame; self.protect = protect; self.locks = locks; self.bounds = bounds; self.lanes = lanes; self.laneRef = laneRef
        }
    }

    /// The register a phrase lives in, with two scale steps of headroom: a drifting melody may breathe, not wander.
    public static func bounds(of p: GenPhrase) -> ClosedRange<Int> {
        let ps = p.notes.map { p.pitch($0) }
        guard let lo = ps.min(), let hi = ps.max() else { return -14...21 }
        return (lo - 2)...(hi + 2)
    }

    /// Notes that carry the identity of the phrase for its role. They are the last thing the machine touches.
    public static func anchors(_ p: GenPhrase) -> Set<Int> {
        if p.notes.isEmpty { return [] }
        if p.isDrum {
            return Set(p.notes.filter { (($0.row == 0 || $0.row == 8) && genLevel($0.step) >= 3) || (($0.row == 1 || $0.row == 9) && $0.step % 8 == 4) }.map { $0.key })
        }
        var a = Set<Int>()
        let line = p.line
        switch p.role {
        case .bass: a = Set(p.notes.filter { $0.step == 0 || genLevel($0.step) >= 3 }.map { $0.key })
        case .ambient: a = Set(p.notes.filter { $0.step == 0 }.map { $0.key })
        default:
            a = Set(p.notes.filter { genLevel($0.step) >= 4 }.map { $0.key })
            if let f = line.first { a.insert(f.key) }
            if let l = line.last { a.insert(l.key) }
            if let hi = line.max(by: { $0.pitch < $1.pitch }) { a.insert(hi.key) }
            if let lo = line.min(by: { $0.pitch < $1.pitch }) { a.insert(lo.key) }
        }
        return a
    }

    static func weights(_ p: GenPhrase) -> [(Op, Double)] {
        if p.isDrum { return [(.displace, 0.15), (.ghost, 0.35), (.remove, 0.25), (.split, 0.10), (.accent, 0.15)] }
        switch p.role {
        case .bass:    return [(.neighbor, 0.12), (.octave, 0.18), (.approach, 0.18), (.displace, 0.15), (.ghost, 0.12), (.remove, 0.10), (.chordTone, 0.15)]
        case .ambient: return [(.neighbor, 0.3), (.octave, 0.25), (.displace, 0.2), (.remove, 0.15), (.accent, 0.10)]
        default:       return [(.neighbor, 0.28), (.chordTone, 0.10), (.octave, 0.10), (.approach, 0.12), (.displace, 0.14), (.ghost, 0.10), (.remove, 0.10), (.repeatNote, 0.06)]
        }
    }

    static func allowed(_ op: Op, _ locks: GenLocks, drum: Bool) -> Bool {
        switch op {
        case .neighbor, .chordTone, .octave, .approach, .repeatNote: return !locks.contains(.pitch) && !drum
        case .displace, .ghost, .split, .remove: return !locks.contains(.rhythm)
        case .accent: return !locks.contains(.velocity)
        }
    }

    /// `edits` small, role-aware musical edits. Density stays within ±25 % of where the phrase started.
    public static func mutate(_ p0: GenPhrase, edits: Int, frame: GenFrame, locks: GenLocks = [], protect: Set<Int>? = nil, bounds regB: ClosedRange<Int>? = nil, lanes: Set<Int>? = nil, densityRef: Int? = nil, laneRef: [Int: Int]? = nil, seed: UInt64) -> GenPhrase {
        var p = p0
        var rng = GenRNG(seed: seed)
        let prot = protect ?? anchors(p0)
        let ctx = Context(frame: frame, protect: prot, locks: locks, bounds: regB ?? bounds(of: p0), lanes: lanes, laneRef: laneRef)
        let d0 = Double(densityRef ?? p0.notes.count)             // density stays near where the AUTHORED phrase was, not near where the last edit left it
        var done = 0, tries = 0
        while done < max(0, edits) && tries < edits * 8 + 8 {
            tries += 1
            let ws = weights(p).filter { allowed($0.0, locks, drum: p.isDrum) }
            guard !ws.isEmpty else { break }
            var op = ws[rng.weighted(ws.map { $0.1 })].0
            let cur = Double(p.notes.count)
            if (op == .ghost || op == .split) && cur > d0 * 1.25 { op = .remove }
            if op == .remove && cur < d0 * 0.75 { op = .ghost }
            if !allowed(op, locks, drum: p.isDrum) { continue }
            if apply(op, &p, ctx: ctx, rng: &rng) { done += 1 }
        }
        return p
    }

    /// Apply one operator. Returns false when it found nothing to do (so the caller can try again).
    @discardableResult
    public static func apply(_ op: Op, _ p: inout GenPhrase, ctx: Context, rng: inout GenRNG) -> Bool {
        let movable = p.notes.filter { !ctx.protect.contains($0.key) && (ctx.lanes == nil || !p.isDrum || ctx.lanes!.contains($0.row)) }
        let line = p.line
        func idx(_ n: GenNote) -> Int? { p.notes.firstIndex(of: n) }
        func inBounds(_ x: Int) -> Bool { ctx.bounds.contains(x) }
        switch op {
        case .neighbor:
            guard let n = rng.pick(movable.filter { $0.semi == 0 }), let i = idx(n) else { return false }
            let dir = rng.chance(0.5) ? 1 : -1
            let prev = line.last { $0.step < n.step }, next = line.first { $0.step > n.step }
            func crosses(_ x: Int) -> Bool {
                if let a = prev, (n.pitch - a.pitch).signum() != 0, (x - a.pitch).signum() != (n.pitch - a.pitch).signum() { return true }
                if let b = next, (b.pitch - n.pitch).signum() != 0, (b.pitch - x).signum() != (b.pitch - n.pitch).signum() { return true }
                return false
            }
            var np = n.pitch + dir
            if crosses(np) || !inBounds(np) { np = n.pitch - dir; if crosses(np) || !inBounds(np) { return false } }
            if p.hasCell(n.step, 7 - (((np % 7) + 7) % 7)) && (7 - (((np % 7) + 7) % 7)) != n.row { return false }
            p.notes[i].setPitch(np); return true
        case .chordTone:
            guard let n = rng.pick(movable.filter { $0.semi == 0 }), let i = idx(n) else { return false }
            if genLevel(n.step) >= 3 && !ctx.frame.isChordTone(n.pitch) {
                for d in 1...3 { for s in [-1, 1] where ctx.frame.isChordTone(n.pitch + s * d) && inBounds(n.pitch + s * d) { p.notes[i].setPitch(n.pitch + s * d); return true } }
            } else if genLevel(n.step) < 3 && ctx.frame.isChordTone(n.pitch) {
                for s in (rng.chance(0.5) ? [1, -1] : [-1, 1]) where !ctx.frame.isChordTone(n.pitch + s) && inBounds(n.pitch + s) { p.notes[i].setPitch(n.pitch + s); return true }
            }
            return false
        case .octave:
            let ps = line.map { $0.pitch }
            guard let n = rng.pick(movable.filter { $0.semi == 0 && $0.pitch != ps.max() && $0.pitch != ps.min() }), let i = idx(n) else { return false }
            let np = n.pitch + (rng.chance(0.5) ? 7 : -7)
            guard inBounds(np) else { return false }
            p.notes[i].setPitch(np); return true
        case .approach:
            let cand = movable.filter { m in m.semi == 0 && (line.first { $0.step > m.step }.map { ctx.protect.contains($0.key) || genLevel($0.step) >= 3 } ?? false) }
            guard let n = rng.pick(cand), let i = idx(n), let tgt = line.first(where: { $0.step > n.step }) else { return false }
            let np = tgt.pitch + (rng.chance(0.5) ? 1 : -1)
            guard inBounds(np) else { return false }
            p.notes[i].setPitch(np); return true
        case .repeatNote:
            guard let n = rng.pick(movable.filter { $0.semi == 0 }), let i = idx(n), let prev = line.last(where: { $0.step < n.step }) else { return false }
            p.notes[i].setPitch(prev.pitch); return true
        case .displace:
            guard let n = rng.pick(movable), let i = idx(n) else { return false }
            let len = max(1, p.length)
            let to = (n.step + (rng.chance(0.65) ? -1 : 1) + len) % len                 // anticipations more often than delays
            if p.hasCell(to, n.row) { return false }
            p.notes[i].step = to; p.notes[i].nudge = 0; return true
        case .ghost:
            if p.isDrum {
                var lanes = Array(Set(p.notes.map { $0.row }).filter { ctx.lanes == nil || ctx.lanes!.contains($0) })
                let nonKick = lanes.filter { $0 != 0 && $0 != 8 }
                if !nonKick.isEmpty { lanes = nonKick }
                // a lane may breathe around its authored count (a snare does not turn into a hi-hat): keep to lanes with room, weighted by their size
                func count(_ l: Int) -> Int { p.notes.filter { $0.row == l }.count }
                func cap(_ l: Int) -> Int { Int((Double(ctx.laneRef?[l] ?? count(l)) * 1.4).rounded(.up)) + 1 }
                lanes = lanes.filter { count($0) < cap($0) }
                guard !lanes.isEmpty else { return false }
                let lane = lanes[rng.weighted(lanes.map { Double(max(1, ctx.laneRef?[$0] ?? count($0))) })]
                let free = (0..<p.length).filter { s in !p.hasCell(s, lane) }
                guard !free.isEmpty else { return false }
                let w = free.map { Double(max(0, genLevel(($0 + 1) % p.length) - genLevel($0))) + 0.15 }
                p.notes.append(GenNote(step: free[rng.weighted(w)], row: lane, vel: 0.32))
            } else {
                let free = (0..<p.length).filter { s in !p.onsets.contains(s) }
                guard !free.isEmpty, let nb = line.last(where: { $0.step < free[0] }) ?? line.first else { return false }
                let w = free.map { Double(max(0, genLevel(($0 + 1) % p.length) - genLevel($0))) + 0.15 }
                let s = free[rng.weighted(w)]
                let ref = line.last(where: { $0.step < s }) ?? nb
                let np = (ctx.locks.contains(.pitch) || rng.chance(0.5)) ? ref.pitch : ref.pitch + (rng.chance(0.5) ? 1 : -1)
                guard inBounds(np) || np == ref.pitch else { return false }
                var g = GenNote.melodic(step: s, pitch: np, vel: max(0.3, ref.vel * 0.6)); g.len = 0
                p.notes.append(g)
            }
            return true
        case .split:
            guard let n = rng.pick(movable) else { return false }
            let to = (n.step + 1) % max(1, p.length)
            if p.hasCell(to, n.row) || (!p.isDrum && p.onsets.contains(to)) { return false }
            if p.isDrum, let ref = ctx.laneRef?[n.row], p.notes.filter({ $0.row == n.row }).count >= Int((Double(ref) * 1.4).rounded(.up)) + 1 { return false }
            var g = n; g.step = to; g.vel = n.vel * 0.7; g.len = 0; g.nudge = 0; p.notes.append(g); return true
        case .remove:
            let cands = !p.isDrum ? movable : movable.filter { n in
                guard let ref = ctx.laneRef?[n.row] else { return true }
                return p.notes.filter { $0.row == n.row }.count > Int((Double(ref) * 0.6).rounded(.down))
            }
            guard let n = cands.min(by: { GenTransform.rank($0, in: p) + rng.unit() * 0.7 < GenTransform.rank($1, in: p) + rng.unit() * 0.7 }), let i = idx(n) else { return false }
            p.notes.remove(at: i); return true
        case .accent:
            guard movable.count >= 2, let a = rng.pick(movable), let b = rng.pick(movable), let i = idx(a), let j = idx(b), i != j, abs(p.notes[i].vel - p.notes[j].vel) > 0.05 else { return false }
            let v = p.notes[i].vel; p.notes[i].vel = p.notes[j].vel; p.notes[j].vel = v; return true
        }
    }
}

// =====================================================================================================================
//  EVOLVE / DRIFT
// =====================================================================================================================

public enum GenDrift {
    /// Gravity detents (TETHER): how hard the phrase is pulled back toward the authored one. 0 = FREE (no pull).
    public static let gravities: [Double] = [0, 0.10, 0.25, 0.45, 0.80, 1.60]
    public static let tetherNames = ["FREE", "LOOSE", "EASY", "MEDIUM", "TIGHT", "HOME"]

    static func laneCounts(_ p: GenPhrase) -> [Int: Int]? {
        guard p.isDrum else { return nil }
        var c: [Int: Int] = [:]; for n in p.notes { c[n.row, default: 0] += 1 }; return c
    }

    /// Edits per loop for a DRIFT amount 0…1 on a phrase of `notes` notes: scales with phrase size, never zero when amount > 0.
    public static func expectedEdits(amount: Double, notes: Int) -> Double { amount * 2.0 * max(1.0, Double(notes) / 8.0) }

    /// Difference between the authored phrase and the drifted one: 0 = identical, 1 = no cell in common.
    public static func distance(_ a: GenPhrase, _ b: GenPhrase) -> Double {
        let A = a.keys, B = b.keys
        if A.isEmpty && B.isEmpty { return 0 }
        return 1 - Double(A.intersection(B).count) / Double(A.union(B).count)
    }

    /// One loop of persistent drift: a few role-aware edits, then a pull toward home proportional to how far it has gone.
    public static func step(home: GenPhrase, current: GenPhrase, frame: GenFrame, amount: Double, gravity: Double, locks: GenLocks, lanes: Set<Int>? = nil, pins: Set<Int> = [], seed: UInt64) -> GenPhrase {
        guard amount > 0, !home.notes.isEmpty else { return home }
        var rng = GenRNG(seed: seed)
        var p = current
        let e = expectedEdits(amount: amount, notes: home.notes.count)
        var n = Int(e); if rng.chance(e - Double(n)) { n += 1 }
        if n > 0 {
            // anchors of the HOME phrase stay protected for the whole drift: the identity never leaves
            p = GenMutator.mutate(p, edits: n, frame: frame, locks: locks, protect: GenMutator.anchors(home).union(pins), bounds: GenMutator.bounds(of: home), lanes: lanes, densityRef: home.notes.count, laneRef: laneCounts(home), seed: rng.next())
        }
        let dist = distance(home, p)
        if gravity > 0 && dist > 0 {
            // the farther it has gone, the harder it is pulled: several differences may be handed back in one loop
            let x = gravity * dist * 3
            var pulls = Int(x); if rng.chance(x - Double(pulls)) { pulls += 1 }
            for _ in 0..<pulls { p = pullHome(p, toward: home, locks: locks, rng: &rng) }
        }
        return p
    }

    /// Undo one difference: restore a missing home note (replacing whatever stands in its place) or remove an extra one.
    public static func pullHome(_ p: GenPhrase, toward home: GenPhrase, locks: GenLocks, rng: inout GenRNG) -> GenPhrase {
        var q = p
        let homeKeys = home.keys, curKeys = q.keys
        let missing = home.notes.filter { !curKeys.contains($0.key) }
        let extra = q.notes.filter { !homeKeys.contains($0.key) }
        if let m = rng.pick(missing), extra.isEmpty || rng.chance(0.5) {
            // the home note may have been moved or re-pitched: take back a stray note on its step first
            if let j = q.notes.firstIndex(where: { $0.step == m.step && !homeKeys.contains($0.key) }) { q.notes.remove(at: j) }
            q.notes.append(m)
        } else if let e = rng.pick(extra), let j = q.notes.firstIndex(of: e) {
            // an extra note that STANDS IN for a home note (re-pitched / moved on its step) is handed back as that note: never lose one
            if let m = missing.first(where: { $0.step == e.step }) { q.notes[j] = m } else { q.notes.remove(at: j) }
        } else {
            // same cells, different detail (accent swaps): hand one velocity back
            if !locks.contains(.velocity), let n = rng.pick(q.notes.filter { c in home.notes.contains { $0.key == c.key && abs($0.vel - c.vel) > 0.01 } }),
               let h = home.notes.first(where: { $0.key == n.key }), let i = q.notes.firstIndex(of: n) { q.notes[i].vel = h.vel }
        }
        return q
    }

    public enum Turnaround { case none, small, answer, breakdown }

    /// A phrase has a shape without a timeline: every 4th loop a small turnaround, every 8th a bigger answer, every 16th a breakdown.
    /// These are EPHEMERAL (they colour that loop only, on top of the persistent drift). `loop` counts from the pattern's start.
    public static func turnaround(forLoop loop: Int) -> Turnaround {
        let l = loop + 1
        if l % 16 == 0 { return .breakdown }
        if l % 8 == 0 { return .answer }
        if l % 4 == 0 { return .small }
        return .none
    }

    public static func applyTurnaround(_ kind: Turnaround, to p: GenPhrase, home: GenPhrase, frame: GenFrame, amount: Double, locks: GenLocks, lanes: Set<Int>? = nil, pins: Set<Int> = [], seed: UInt64) -> GenPhrase {
        guard kind != .none, amount > 0, !p.notes.isEmpty else { return p }
        let prot = GenMutator.anchors(home).union(pins)                 // anchors the machine finds + notes the player pinned
        let reg = GenMutator.bounds(of: home)
        switch kind {
        case .small:
            return GenMutator.mutate(p, edits: max(1, Int((amount * Double(p.notes.count) * 0.30).rounded())), frame: frame, locks: locks, protect: prot, bounds: reg, lanes: lanes, densityRef: home.notes.count, laneRef: laneCounts(home), seed: seed)
        case .answer:
            return GenMutator.mutate(p, edits: max(2, Int((amount * Double(p.notes.count) * 0.55).rounded())), frame: frame, locks: locks, protect: prot, bounds: reg, lanes: lanes, densityRef: home.notes.count, laneRef: laneCounts(home), seed: seed)
        case .breakdown:
            if locks.contains(.rhythm) { return p }
            var q = p
            let target = max(1, Int((Double(p.notes.count) * (1 - 0.4 * min(1, amount * 2))).rounded()))
            var i: UInt64 = 0
            while q.notes.count > target, let t = GenTransform.thinOnce(q, protect: prot, seed: seed &+ i) { q = t; i += 1 }
            return q
        case .none: return p
        }
    }
}
