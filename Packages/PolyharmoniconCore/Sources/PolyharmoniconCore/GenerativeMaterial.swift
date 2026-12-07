import Foundation

// =====================================================================================================================
//  GENERATE · DERIVE · RELATE · EUCLID — material and relationships. Pure functions, seeded.
// =====================================================================================================================

public enum GenEuclid {
    /// Canonical Euclidean pulses: `k` of `n`, the first pulse ON step 0 (rotation 0), then rotated to the right by `rot`.
    public static func pulses(_ k: Int, _ n: Int, rotate rot: Int = 0) -> Set<Int> {
        guard n > 0, k > 0 else { return [] }
        let kk = min(k, n)
        return Set((0..<n).filter { (($0 * kk) % n) < kk }.map { (($0 + rot) % n + n) % n })
    }

    /// Re-time the notes the musician already has onto a Euclidean rhythm: the notes (pitch, velocity, length) are dealt onto the
    /// pulses in order, cycling if there are fewer notes than pulses. Nothing about WHAT is played is lost; only WHEN.
    public static func retime(_ source: [GenNote], hits: Int, length: Int, rotate rot: Int) -> [GenNote] {
        let steps = pulses(hits, length, rotate: rot).sorted()
        guard !source.isEmpty, !steps.isEmpty else { return [] }
        // one unit per onset (a chord stack moves together)
        let groups = Dictionary(grouping: source, by: { $0.step }).sorted { $0.key < $1.key }.map { $0.value }
        var out: [GenNote] = []
        for (i, s) in steps.enumerated() {
            for n in groups[i % groups.count] { var x = n; x.step = s; x.nudge = 0; out.append(x) }
        }
        return out
    }
}

// ---------------------------------------------------------------------------------------------------------------------
//  GENERATE
// ---------------------------------------------------------------------------------------------------------------------

public struct GenMelodyParams: Sendable {
    public var length = 16
    public var density = 0.6          // 0…1: fraction of steps that sound; notes appear in a FIXED order (rest-order), so density is reversible
    public var complexity = 0.5       // 0 = one or two pitches repeated · 0.5 = stepwise runs · 1 = varied with leaps
    public var frame = GenFrame()
    public var lo = 0, hi = 7         // register in scale steps
    public var role: GenRole = .melody
    public var onsets: [Int]? = nil   // RHYTHM locked: generate pitches onto these steps
    public var startOnTonic = true
    public init() {}
}

public enum GenGenerate {
    /// The order in which steps become audible as density rises: strong positions first, a seeded shuffle among equals.
    public static func restOrder(length: Int, seed: UInt64) -> [Int] {
        var rng = GenRNG(seed: genSeed(seed: seed, 3))
        return (0..<length).map { ($0, Double(genLevel($0)) + rng.unit() * 1.4) }.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    /// Melody with musical priors (stepwise runs, direction persistence, chord tones on beats, tension on weak steps, bounded register).
    public static func melody(_ m: GenMelodyParams, seed: UInt64) -> GenPhrase {
        var rng = GenRNG(seed: genSeed(seed: seed, 5))
        let order = restOrder(length: m.length, seed: seed)
        let steps: [Int] = m.onsets?.sorted() ?? Array(order.prefix(max(1, Int((m.density * Double(m.length)).rounded())))).sorted()
        let c = m.complexity
        // |Δ| = 0, 1, 2, 3, 4+ scale steps
        let mix: [Double] = [0.30 * (1 - c) + 0.04, 0.46, 0.20 + 0.10 * c, 0.05 + 0.10 * c, 0.02 + 0.22 * c]
        let lo = m.lo, hi = max(m.lo + 2, m.hi)
        var cur = m.startOnTonic ? max(lo, min(hi, m.frame.root + 7 * Int(floor(Double(lo + hi) / 14.0)))) : lo + rng.int(hi - lo + 1)
        var dir = rng.chance(0.5) ? 1 : -1
        let octBase = 7 * Int(floor(Double(lo + hi) / 14.0))
        var pool: [Int] = Array(lo...hi)
        if c < 0.15 {
            var small = Set<Int>()
            for _ in 0..<(2 + Int(c * 10)) { if let t = rng.pick(Array(m.frame.chord)) { small.insert(t + octBase) } }
            pool = Array(small)
        }
        var notes: [GenNote] = []
        for (i, s) in steps.enumerated() {
            if i > 0 {
                let size = [0, 1, 2, 3, 4 + rng.int(3)][rng.weighted(mix)]
                if !rng.chance(0.62 * min(1, c * 2 + 0.2)) { dir = -dir }
                var cand = cur + dir * size
                if cand > hi { cand = hi - (cand - hi); dir = -1 }
                if cand < lo { cand = lo + (lo - cand); dir = 1 }
                cand = max(lo, min(hi, cand))
                if c < 0.15, let near = pool.min(by: { abs($0 - cand) < abs($1 - cand) }) { cand = near }
                else if genLevel(s) >= 3 && !m.frame.isChordTone(cand) && rng.chance(0.75) {
                    for d in 1...2 {
                        if m.frame.isChordTone(cand + d) && cand + d <= hi { cand += d; break }
                        if m.frame.isChordTone(cand - d) && cand - d >= lo { cand -= d; break }
                    }
                }
                cur = cand
            }
            notes.append(GenNote.melodic(step: s, pitch: cur, vel: min(0.95, 0.5 + 0.1 * Double(genLevel(s)))))
        }
        return GenPhrase(length: m.length, isDrum: false, role: m.role, notes: notes)
    }

    /// Re-roll only the pitches of an existing rhythm (RHYTHM locked) — wraps `melody` with fixed onsets and the notes' own velocities.
    public static func repitch(_ p: GenPhrase, complexity: Double, frame: GenFrame, seed: UInt64) -> GenPhrase {
        var m = GenMelodyParams()
        m.length = p.length; m.complexity = complexity; m.frame = frame; m.role = p.role
        m.onsets = Array(p.onsets).sorted()
        let ps = p.notes.map { $0.pitch }
        m.lo = (ps.min() ?? 0) - 1; m.hi = max(m.lo + 6, (ps.max() ?? 7) + 1)
        var q = melody(m, seed: seed)
        // keep the authored velocity / gate / accidental of each onset
        let byStep = Dictionary(p.notes.map { ($0.step, $0) }, uniquingKeysWith: { a, _ in a })
        q.notes = q.notes.map { n in var x = n; if let o = byStep[n.step] { x.vel = o.vel; x.len = o.len; x.nudge = o.nudge; x.cond = o.cond }; return x }
        return q
    }

    /// New rhythm (density, rest-order) for the pitches the musician already has (PITCH locked): the pitch sequence is dealt, in order, onto the new onsets.
    public static func rerhythm(_ p: GenPhrase, density: Double, seed: UInt64) -> GenPhrase {
        let order = restOrder(length: p.length, seed: seed)
        let steps = Array(order.prefix(max(1, Int((density * Double(p.length)).rounded())))).sorted()
        let src = p.line
        guard !src.isEmpty else { return p }
        var q = p
        q.notes = steps.enumerated().map { i, s in var x = src[i % src.count]; x.step = s; x.nudge = 0; x.vel = min(0.95, 0.5 + 0.1 * Double(genLevel(s))); return x }
        return q
    }

    /// Drum kit: kick / snare / hats with a syncopation dial. The backbeat snare is not negotiable; kick weights move from the
    /// beats toward the 16ths just before them as `sync` rises; ghost snares and 16th hats appear with density.
    public static func drums(length: Int = 16, density: Double, sync: Double, seed: UInt64) -> GenPhrase {
        var rng = GenRNG(seed: genSeed(seed: seed, 21))
        var notes: [GenNote] = []
        let strong = (0..<length).map { Double(genLevel($0)) / 4 }
        let before = (0..<length).map { Double(max(0, genLevel(($0 + 1) % length) - genLevel($0))) / 4 }
        var w = (0..<length).map { (1 - sync) * strong[$0] * strong[$0] + sync * before[$0] * 0.9 + 0.02 }
        let kicks0 = 3 + Int(density * 3)
        let k = max(1, min(length, Int((Double(kicks0) * Double(length) / 16.0).rounded())))
        var kicks = Set<Int>()
        if sync < 0.7 { kicks.insert(0); w[0] = 0 }
        while kicks.count < k { let s = rng.weighted(w); kicks.insert(s); w[s] = 0; if w.reduce(0, +) <= 0 { break } }
        for s in kicks.sorted() { notes.append(GenNote(step: s, row: 0, vel: genLevel(s) >= 3 ? 0.92 : 0.8)) }
        let backbeat = stride(from: 4, to: length, by: 8).map { $0 }
        for s in backbeat { notes.append(GenNote(step: s, row: 1, vel: 0.9)) }
        let ghostN = Int((density * sync * 4).rounded())
        for s in ([3, 7, 11, 15, 10, 14, 13].filter { $0 < length }).prefix(ghostN) where !backbeat.contains(s) { notes.append(GenNote(step: s, row: 1, vel: 0.3)) }
        // hats: one of four STYLES (chosen by the seed), then thinned by a fixed rest-order so density only ever adds or removes hits
        //   0 straight 8ths · 1 16ths · 2 off-beat 8ths · 3 8ths with a skip. Accents sit on the beat.
        let style = rng.weighted([0.34, 0.26 + 0.2 * density, 0.2, 0.2])
        func hatBase(_ s: Int) -> Bool {
            let lv = genLevel(s)
            switch style {
            case 0: return lv >= 2
            case 1: return true
            case 2: return lv == 2 || (lv == 3 && s % 8 != 0)
            default: return lv >= 2 && s % 16 != 6
            }
        }
        let cand = (0..<length).filter { hatBase($0) }
        let order = cand.map { ($0, Double(genLevel($0)) + rng.unit() * 0.9) }.sorted { $0.1 > $1.1 }.map { $0.0 }
        let keep = max(2, Int((Double(cand.count) * (0.45 + 0.55 * density)).rounded()))
        for s in order.prefix(keep).sorted() {
            let lv = genLevel(s)
            notes.append(GenNote(step: s, row: 2, vel: lv >= 3 ? 0.8 : (lv == 2 ? 0.55 : 0.35)))
        }
        if density > 0.6, length >= 16 { notes.append(GenNote(step: length - 2, row: 3, vel: 0.6)) }          // open hat before the bar line
        return GenPhrase(length: length, isDrum: true, role: .drums, notes: notes)
    }

    /// Bass with a relationship to the kick: roots on the beats the kick plays, pickups (approach notes) leading into it, and a
    /// chord-tone colour (fifth / octave) on the off-beats. With no kick it falls back to a rest-order rhythm on the beats.
    public static func bass(length: Int = 16, kickSteps: [Int]?, frame: GenFrame, density: Double, seed: UInt64, register: Int = -7) -> GenPhrase {
        var rng = GenRNG(seed: genSeed(seed: seed, 31))
        var notes: [GenNote] = []
        let root = frame.root
        let tones = frame.chord.sorted()
        let base: [Int]
        if let ks = kickSteps, !ks.isEmpty {
            let follow = 0.45 + 0.5 * density
            base = ks.sorted().filter { $0 == 0 || rng.chance(follow) }
        } else {
            base = Array(restOrder(length: length, seed: seed).prefix(max(2, Int((density * Double(length) * 0.6).rounded())))).sorted()
        }
        for s in base {
            let strongStep = genLevel(s) >= 3
            var tone = root
            if !strongStep || s != 0, rng.chance(strongStep ? 0.25 : 0.45), let t = rng.pick(tones) { tone = t }
            let octUp = !strongStep && rng.chance(0.18)
            notes.append(GenNote.melodic(step: s, pitch: tone + register + (octUp ? 7 : 0), vel: strongStep ? 0.88 : 0.7))
        }
        // pickups: the step before a kick, a scale step off the target, quiet
        for s in base where s > 0 {
            let pre = s - 1
            if !notes.contains(where: { $0.step == pre }) && rng.chance(0.15 + 0.35 * density) {
                let target = notes.first(where: { $0.step == s })!.pitch
                notes.append(GenNote.melodic(step: pre, pitch: target + (rng.chance(0.5) ? 1 : -1), vel: 0.5))
            }
        }
        return GenPhrase(length: length, isDrum: false, role: .bass, notes: notes)
    }
}

// ---------------------------------------------------------------------------------------------------------------------
//  RELATE — explicit tools that fit one voice to another
// ---------------------------------------------------------------------------------------------------------------------

public enum GenRelate {
    /// Move or drop the notes of `mel` that land on onsets of other voices, leaving the space to them: a colliding note goes one
    /// step later when that is free, otherwise one step earlier, otherwise it is dropped.
    public static func leaveRoom(_ mel: GenPhrase, others: Set<Int>) -> GenPhrase {
        var q = mel; var out: [GenNote] = []
        let len = max(1, mel.length)
        var taken = Set(mel.notes.filter { !others.contains($0.step) }.map { $0.step })
        for n in mel.notes.sorted(by: { $0.step < $1.step }) {
            if !others.contains(n.step) { out.append(n); continue }
            for d in [1, -1] {
                let s = ((n.step + d) % len + len) % len
                if !others.contains(s) && !taken.contains(s) { var x = n; x.step = s; x.nudge = 0; out.append(x); taken.insert(s); break }
            }
        }
        q.notes = out; return q
    }

    /// Percussion that answers a voice: hits only where the partner rests, strongest free positions first.
    public static func answer(partnerOnsets: Set<Int>, length: Int, lane: Int, density: Double, seed: UInt64) -> GenPhrase {
        var rng = GenRNG(seed: genSeed(seed: seed, 41))
        let free = (0..<length).filter { !partnerOnsets.contains($0) }
        let ranked = free.map { ($0, Double(genLevel($0)) + rng.unit()) }.sorted { $0.1 > $1.1 }.map { $0.0 }
        let n = max(1, Int((density * Double(length)).rounded()))
        return GenPhrase(length: length, isDrum: true, role: .drums, notes: ranked.prefix(n).sorted().map { GenNote(step: $0, row: lane, vel: 0.5 + 0.05 * Double(genLevel($0))) })
    }
}

// ---------------------------------------------------------------------------------------------------------------------
//  DERIVE — one authored phrase read by another playhead (the Fugue Machine idea), checked against the source
// ---------------------------------------------------------------------------------------------------------------------

public enum GenDerive {
    public enum Kind: Int, CaseIterable, Sendable {
        case echo, canon, counter, half, swirl, mirror
        public var name: String { ["ECHO", "CANON", "COUNTER", "HALF", "SWIRL", "MIRROR"][rawValue] }
    }

    struct Playhead { var num = 1, den = 1, delay = 0, transpose = 0, reverse = false, invertAxis: Double? = nil, vel = 1.0, keep = 1.0 }

    /// Pitch (scale-step) offsets worth considering for each relationship, with a small taste bias: a canon or counter-voice at the same pitch or
    /// the octave is consonant but says little; a third, a fifth or a sixth gives the line its own colour.
    static func candidates(_ k: Kind) -> [(shift: Int, bias: Double)] {
        switch k {
        case .echo: return [(0, 0.1), (7, 0)]
        case .canon: return [(2, 0.35), (4, 0.35), (-3, 0.25), (-5, 0.25), (7, 0), (0, -0.4)]
        case .counter: return [(-7, 0.05), (-5, 0.2), (-3, 0.2), (0, -0.3), (2, 0.2), (4, 0.2)]
        case .half: return [(-7, 0.2), (0, 0)]
        case .swirl: return [(2, 0.3), (4, 0.3), (7, 0), (-3, 0.2)]
        case .mirror: return [(0, 0), (2, 0.2), (4, 0.2), (-3, 0.2), (7, 0)]
        }
    }

    static func playhead(_ k: Kind, phase: Int, srcLen: Int, axis: Double) -> Playhead {
        var h = Playhead()
        switch k {
        case .echo: h.delay = 3 + phase; h.vel = 0.62; h.keep = 0.75
        case .canon: h.delay = 4 + phase; h.vel = 0.85
        case .counter: h.delay = 2 + phase; h.invertAxis = axis; h.vel = 0.78; h.keep = 0.85
        case .half: h.num = 1; h.den = 2; h.delay = phase; h.vel = 0.9
        case .swirl: h.num = 2; h.den = 3; h.delay = phase; h.vel = 0.8
        case .mirror: h.reverse = true; h.delay = phase; h.vel = 0.82
        }
        return h
    }

    /// The length (steps) of one full cycle of the derived voice; nil if it would exceed 64 steps.
    static func cycleLength(srcLen: Int, _ h: Playhead) -> Int? {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let cyc = srcLen * h.den / max(1, gcd(srcLen * h.den, h.num))
        return cyc <= 64 ? cyc : nil
    }

    /// Render a playhead's reading of the phrase over `period` steps. A note at source step k, read on pass n, sounds at
    /// (n·L + k + delay)·den/num (rounded to the grid).
    static func render(_ src: GenPhrase, _ h: Playhead, period: Int, shift: Int) -> [GenNote] {
        var out: [GenNote] = []
        let L = max(1, src.length)
        let passes = Int(ceil(Double(period) * Double(h.num) / Double(h.den) / Double(L))) + 2
        for n in 0..<passes { for note in src.notes {
            var k = note.step
            if h.reverse { k = L - 1 - k }
            let tNum = (n * L + k + h.delay) * h.den
            let t = Int((Double(tNum) / Double(h.num)).rounded())
            guard t >= 0, t < period else { continue }
            var x = note
            x.step = t; x.nudge = 0; x.vel = min(1, note.vel * h.vel)
            if !src.isDrum {
                var p = note.pitch
                if let ax = h.invertAxis, note.semi == 0 { p = Int((2 * ax - Double(p)).rounded()) }
                x.setPitch(p + shift)
            }
            out.append(x)
        } }
        var seen = Set<Int>()
        return out.filter { seen.insert($0.key).inserted }
    }

    /// Score a candidate transposition by how the voices sound TOGETHER: consonance of coincident onsets (thirds, fifths, sixths,
    /// octaves good; seconds and sevenths bad; a unison doubling wasted), chord tones on the beats.
    static func score(_ voice: [GenNote], period: Int, src: GenPhrase, frame: GenFrame) -> Double {
        var s = 0.0
        let L = max(1, src.length)
        var bySrcStep: [Int: [GenNote]] = [:]
        for n in src.notes { bySrcStep[n.step, default: []].append(n) }
        for v in voice {
            if let ss = bySrcStep[v.step % L] {
                for o in ss {
                    let d = ((v.pitch - o.pitch) % 7 + 7) % 7
                    switch d {
                    case 0: s += v.pitch == o.pitch ? -0.6 : 0.5
                    case 2, 4: s += 1.0
                    case 5: s += 0.9
                    case 3: s -= 0.3
                    default: s -= 1.2
                    }
                }
            }
            if genLevel(v.step) >= 3 { s += frame.isChordTone(v.pitch) ? 0.3 : -0.15 }
        }
        return s / Double(max(1, voice.count))
    }

    public struct Result: Sendable {
        public var phrase: GenPhrase
        public var kind: Kind
        public var shift: Int           // chosen transposition in scale steps (for the readout)
    }

    /// Derive a voice from a (melodic) phrase. `phase` adds steps of delay (the player's nudge). Falls back to CANON when the
    /// requested time ratio would need more than 64 steps.
    public static func derive(_ src: GenPhrase, kind: Kind, phase: Int = 0, frame: GenFrame, seed: UInt64) -> Result? {
        guard !src.isDrum, !src.notes.isEmpty else { return nil }
        let ps = src.notes.map { $0.pitch }
        let axis = Double((ps.min() ?? 0) + (ps.max() ?? 0)) / 2
        var kind = kind
        var h = playhead(kind, phase: phase, srcLen: src.length, axis: axis)
        var cyc = cycleLength(srcLen: src.length, h)
        if cyc == nil { kind = .canon; h = playhead(kind, phase: phase, srcLen: src.length, axis: axis); cyc = cycleLength(srcLen: src.length, h) }
        guard let period = cyc else { return nil }
        // evaluate candidates against the source over the common cycle
        var best = (shift: 0, score: -Double.infinity)
        for c in candidates(kind) {
            let v = render(src, h, period: period, shift: c.shift)
            let sc = score(v, period: period, src: src, frame: frame) + c.bias - 0.01 * Double(abs(c.shift))
            if sc > best.score + 1e-9 { best = (c.shift, sc) }
        }
        var notes = render(src, h, period: period, shift: best.shift)
        // fold into a register a seventh either side of the source
        let lo = (ps.min() ?? 0) - 7, hi = (ps.max() ?? 0) + 7
        notes = notes.map { n in
            var x = n; var p = n.pitch
            while p > hi { p -= 7 }; while p < lo { p += 7 }
            if p != n.pitch && x.semi == 0 { x.setPitch(p) }
            return x
        }
        var voice = GenPhrase(length: period, isDrum: false, role: kind == .half ? .bass : src.role, notes: notes)
        if h.keep < 1 {
            let target = max(1, Int((Double(voice.notes.count) * h.keep).rounded()))
            var i: UInt64 = 0
            while voice.notes.count > target, let t = GenTransform.thinOnce(voice, seed: genSeed(seed: seed, 77, Int(i))) { voice = t; i += 1 }
        }
        return Result(phrase: voice, kind: kind, shift: best.shift)
    }

    /// A voice that takes its RHYTHM from a chord track: the chord's own onsets (and a restated pulse inside long chords) carry
    /// the chord tones in turn — an accompaniment born from the progression, not invented beside it.
    public static func accompany(chords: [(step: Int, degree: Int, hold: Int)], length: Int, register: Int = 0) -> GenPhrase {
        var notes: [GenNote] = []
        var turn = 0
        for c in chords.sorted(by: { $0.step < $1.step }) {
            let tones = [c.degree, c.degree + 2, c.degree + 4, c.degree + 7]
            notes.append(GenNote.melodic(step: c.step, pitch: tones[turn % 4] + register, vel: 0.62)); turn += 1
            if c.hold >= 4 {
                var s = c.step + 2
                while s < c.step + c.hold && s < length { notes.append(GenNote.melodic(step: s, pitch: tones[turn % 4] + register, vel: 0.5)); turn += 1; s += 2 }
            }
        }
        return GenPhrase(length: length, isDrum: false, role: .melody, notes: notes)
    }
}
