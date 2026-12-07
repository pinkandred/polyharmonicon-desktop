import Foundation

/// Roman-numeral name of a scale degree's triad. Major and Minor keep the names the panel always showed
/// (`I ii iii IV V vi vii°` / `i ii° III iv v VI VII`); the other modes are named against the major scale
/// (Mixolydian `I ii iii° IV v vi bVII`, Dorian `i ii bIII IV v vi° bVII`, ...) so a mode reads as what it is.
public func romanNumeral(scale: String, degree: Int) -> String {
    let d = ((degree % 7) + 7) % 7
    if scale == "Major" { return ["I", "ii", "iii", "IV", "V", "vi", "vii°"][d] }
    if scale == "Minor" { return ["i", "ii°", "III", "iv", "v", "VI", "VII"][d] }
    let iv = Theory.scales[scale] ?? Theory.scales["Minor"]!
    let q = ChordSense.triadQuality(scale: scale, degree: d)
    return ChordSense.numeral(pc: iv[d], quality: q)
}

/// CHORD SENSE — the suggestion intelligence. Pure, deterministic, integer-cheap, tonic-relative (so it is
/// transposition-invariant by construction).
///
/// Input: the frame's scale (a mode name) and the recent chord HISTORY (oldest → newest, newest = the chord the
/// suggestions grow from), every chord expressed relative to the frame's tonic. Output: exactly seven different
/// chords, ordered from most familiar (left) to most adventurous (right):
///
///   1 SAFE      the natural step: strong root motion / resolution / home pull, inside the key
///   2 MOVING    a different kind of motion inside the key
///   3 SIDE      a chord sharing two notes with where you are (relative / mediant neighbour)
///   4 COLOUR    a borrowed chord (modal interchange), preferring one that adds a single new note
///   5 LEAN      a secondary dominant: a chord that points at somewhere diatonic you have not just been
///   6 SURPRISE  a chromatic mediant or neapolitan: one note shared with now, justified by a clear relation
///   7 FAR       the most distant chord that is still connected (voice-leading ≤ 5 semitones)
///
/// Every non-diatonic pick is connected to the current chord by short voice-leading or by a dominant relation, so
/// the surprise always has a reason that becomes audible once you hear it. Nothing is random: variety comes from
/// the history (a different path gives a different pick among near-equals).
public enum ChordSense {
    public enum Quality: Int, Comparable { case maj = 0, min = 1, dim = 2
        public static func < (a: Quality, b: Quality) -> Bool { a.rawValue < b.rawValue } }
    public struct Chord: Hashable {
        public var pc: Int; public var q: Quality
        public init(_ pc: Int, _ q: Quality) { self.pc = ((pc % 12) + 12) % 12; self.q = q }
    }
    public enum Role: Int { case safe, moving, side, colour, lean, surprise, far, fill }
    public struct Pick { public var chord: Chord; public var role: Role }

    // MARK: pitch-class sets
    static let majorMask: UInt16 = 0xAB5          // {0,2,4,5,7,9,11}
    static let modeNames = ["Major", "Minor", "Dorian", "Phrygian", "Lydian", "Mixolydian"]

    @inline(__always) static func bit(_ pc: Int) -> UInt16 { 1 << UInt16(((pc % 12) + 12) % 12) }
    static func rot(_ m: UInt16, _ n: Int) -> UInt16 {
        var out: UInt16 = 0
        for pc in 0..<12 where m & bit(pc) != 0 { out |= bit(pc + n) }
        return out
    }
    public static func scaleMask(_ scale: String) -> UInt16 {
        (Theory.scales[scale] ?? Theory.scales["Minor"]!).reduce(0) { $0 | bit($1) }
    }
    public static func pcs(_ c: Chord) -> [Int] {
        switch c.q {
        case .maj: return [c.pc, (c.pc + 4) % 12, (c.pc + 7) % 12]
        case .min: return [c.pc, (c.pc + 3) % 12, (c.pc + 7) % 12]
        case .dim: return [c.pc, (c.pc + 3) % 12, (c.pc + 6) % 12]
        }
    }
    static func chordMask(_ c: Chord) -> UInt16 { pcs(c).reduce(0) { $0 | bit($1) } }
    static func popcount(_ m: UInt16) -> Int { m.nonzeroBitCount }

    /// Stacked-third triads of a seven-note collection.
    static func diatonic(_ m: UInt16) -> [Chord] {
        let p = (0..<12).filter { m & bit($0) != 0 }
        guard p.count == 7 else { return [] }
        var out: [Chord] = []
        for i in 0..<7 {
            let r = p[i], t = (p[(i + 2) % 7] - r + 12) % 12, f = (p[(i + 4) % 7] - r + 12) % 12
            if t == 4 && f == 7 { out.append(Chord(r, .maj)) }
            else if t == 3 && f == 7 { out.append(Chord(r, .min)) }
            else if t == 3 && f == 6 { out.append(Chord(r, .dim)) }
        }
        return out
    }

    public static func triadQuality(scale: String, degree: Int) -> Quality {
        let iv = Theory.scales[scale] ?? Theory.scales["Minor"]!
        func semi(_ d: Int) -> Int { iv[((d % 7) + 7) % 7] + 12 * Int(floor(Double(d) / 7)) }
        let third = semi(degree + 2) - semi(degree), fifth = semi(degree + 4) - semi(degree)
        if fifth == 6 { return .dim }
        return third == 4 ? .maj : .min
    }
    public static func tonicChord(_ scale: String) -> Chord { Chord(0, triadQuality(scale: scale, degree: 0)) }

    /// Minimal total semitone motion between two triads' notes (best of the six voice assignments, circular).
    static func vl(_ a: Chord, _ b: Chord) -> Int {
        let A = pcs(a), B = pcs(b)
        func d(_ x: Int, _ y: Int) -> Int { let k = abs(x - y) % 12; return min(k, 12 - k) }
        var best = Int.max
        for p in [(0, 1, 2), (0, 2, 1), (1, 0, 2), (1, 2, 0), (2, 0, 1), (2, 1, 0)] {
            best = min(best, d(A[0], B[p.0]) + d(A[1], B[p.1]) + d(A[2], B[p.2]))
        }
        return best
    }
    @inline(__always) static func cofDist(_ interval: Int) -> Int { let p = ((interval % 12 + 12) % 12 * 7) % 12; return min(p, 12 - p) }
    static let cof: [Double] = [0.0, 1.0, 0.6, 0.45, 0.35, 0.25, 0.1]

    /// Roman numeral for any tonic-relative chord (used for pad names). Diatonic chords take the frame's own
    /// numeral; secondary dominants read `V/x`; the rest are named against the major scale (`bII`, `bVI`, `#iv°`).
    public static func label(_ c: Chord, scale: String) -> String {
        let dia = diatonic(scaleMask(scale))
        if dia.contains(c) {
            for d in 0..<7 {
                let iv = Theory.scales[scale] ?? Theory.scales["Minor"]!
                if iv[d] == c.pc && triadQuality(scale: scale, degree: d) == c.q { return romanNumeral(scale: scale, degree: d) }
            }
        }
        if c.q == .maj {
            let tgt = Chord(c.pc + 5, .maj), tgtM = Chord(c.pc + 5, .min)
            for t in [tgtM, tgt] where dia.contains(t) && t.pc != 0 {
                for d in 0..<7 {
                    let iv = Theory.scales[scale] ?? Theory.scales["Minor"]!
                    if iv[d] == t.pc && triadQuality(scale: scale, degree: d) == t.q { return "V/" + romanNumeral(scale: scale, degree: d) }
                }
            }
        }
        return numeral(pc: c.pc, quality: c.q)
    }
    static func numeral(pc: Int, quality: Quality) -> String {
        let base = ["I", "bII", "II", "bIII", "III", "IV", "#IV", "V", "bVI", "VI", "bVII", "VII"][((pc % 12) + 12) % 12]
        switch quality { case .maj: return base
        case .min: return base.lowercased()
        case .dim: return base.lowercased() + "°" }
    }

    // MARK: local collection (what the player has actually established)

    /// The seven-note collection the recent harmony lives in. It is the frame's own collection unless the last few
    /// chords fit a different key signature clearly better; it is ALWAYS a real seven-note scale, so established
    /// colour can never accumulate past one key (no ratcheting).
    static func localCollection(home H: UInt16, history: [Chord]) -> UInt16 {
        guard history.count >= 2 else { return H }
        let w: [Double] = [1.0, 0.85, 0.7, 0.55, 0.4]
        let recent = Array(history.reversed().prefix(5))
        func fit(_ m: UInt16) -> Double {
            var s = 0.0
            for (i, c) in recent.enumerated() { s += w[i] * Double(popcount(chordMask(c) & m)) / 3 }
            return s
        }
        let hFit = fit(H)
        var best = H, bestFit = hFit, bestDist = 0
        for r in 0..<12 {
            let m = rot(majorMask, r)
            let f = fit(m), dist = popcount(m ^ H)
            if f > bestFit + 1e-9 || (abs(f - bestFit) < 1e-9 && dist < bestDist) { best = m; bestFit = f; bestDist = dist }
        }
        return bestFit > hFit + 0.55 ? best : H
    }

    // MARK: determinism: a stable hash of the path, used only to choose between near-equal candidates
    static func hash(_ h: [Chord], _ salt: Int) -> UInt64 {
        var x: UInt64 = 1469598103934665603 ^ UInt64(salt &* 7919)
        for c in h { x = (x ^ UInt64(c.pc * 3 + c.q.rawValue + 1)) &* 1099511628211 }
        return x
    }

    // MARK: the suggestion row
    public static func suggest(scale: String, history: [Chord]) -> [Pick] {
        let H = scaleMask(scale)
        let tonic = tonicChord(scale)
        var hist = Array(history.suffix(8))
        if hist.isEmpty { hist = [tonic] }
        let cur = hist.last!
        let prior = Array(hist.dropLast())
        let L = localCollection(home: H, history: hist)
        let cw = (scale == "Major" || scale == "Minor") ? 1.0 : 0.5     // leading-tone cadence pull belongs to the tonal keys

        // tiers
        var F = Set(diatonic(L))
        if scale == "Minor" && L == H { F.insert(Chord(7, .maj)) }          // the harmonic-minor dominant is part of the minor key
        var T1 = Set<Chord>()
        for n in modeNames { T1.formUnion(diatonic(scaleMask(n))) }
        T1.subtract(F)
        var secondaryTarget: [Chord: Chord] = [:]
        for y in F.sorted(by: { ($0.pc, $0.q) < ($1.pc, $1.q) }) where y.q != .dim {
            let x = Chord(y.pc + 7, .maj)
            if !F.contains(x) && !T1.contains(x) && secondaryTarget[x] == nil { secondaryTarget[x] = y }
        }
        var cands = Set<Chord>()
        for pc in 0..<12 { cands.insert(Chord(pc, .maj)); cands.insert(Chord(pc, .min)) }
        cands.formUnion(F); cands.formUnion(T1.filter { $0.q != .dim || F.contains($0) })
        cands.remove(cur)
        let order = cands.sorted { ($0.pc, $0.q) < ($1.pc, $1.q) }

        func tier(_ x: Chord) -> Int { F.contains(x) ? 0 : T1.contains(x) ? 1 : secondaryTarget[x] != nil ? 2 : 3 }
        func flow(_ x: Chord) -> Double { cof[cofDist(x.pc - cur.pc)] }
        func smooth(_ x: Chord) -> Double { max(0, 1 - Double(vl(cur, x)) / 6) }
        let recentMask = hist.suffix(4).reduce(UInt16(0)) { $0 | chordMask($1) }
        func fresh(_ x: Chord) -> Double { Double(popcount(chordMask(x) & ~recentMask)) / 3 }          // notes not heard lately
        func outside(_ x: Chord) -> Int { popcount(chordMask(x) & ~L) }                                // notes outside the key in use
        var away = 0
        for c in hist.reversed() { if c == tonic { break }; away += 1 }
        let dominantish = (cur.q == .maj && (cur.pc == 7 || secondaryTarget[cur] != nil || cur == Chord(1, .maj)))
        func resolve(_ x: Chord) -> Double {
            var target: Int? = nil
            if cur.q == .dim { target = (cur.pc + 1) % 12 }
            else if dominantish { target = cur == Chord(1, .maj) ? 0 : (cur.pc + 5) % 12 }
            guard let t = target, x.pc == t else { return 0 }
            return (F.contains(x) ? 1.0 : 0.6) * cw
        }
        func home(_ x: Chord) -> Double {
            guard x == tonic else { return 0 }
            var v = min(1.0, 0.2 + 0.2 * Double(away))
            if dominantish || cur.q == .dim { v += 0.5 }
            return v * (cw < 1 ? 0.8 : 1)
        }
        func rep(_ x: Chord) -> Double {
            var p = 0.3 * Double(prior.suffix(4).filter { $0 == x }.count)
            if prior.last == x { p += 0.25 }
            return p * (x == tonic ? 0.4 : 1)
        }
        let flavorSet: [Chord: Double] = {
            switch scale {
            case "Dorian": return [Chord(5, .maj): 0.4]
            case "Mixolydian": return [Chord(10, .maj): 0.4]
            case "Lydian": return [Chord(2, .maj): 0.4]
            case "Phrygian": return [Chord(1, .maj): 0.4]
            case "Minor": return [Chord(10, .maj): 0.4, Chord(8, .maj): 0.3, Chord(3, .maj): 0.25]
            default: return [Chord(5, .maj): 0.2, Chord(7, .maj): 0.2]
            }
        }()
        let classic: Set<Chord> = [Chord(10, .maj), Chord(8, .maj), Chord(5, .min), Chord(5, .maj), Chord(3, .maj),
                                   Chord(0, .maj), Chord(0, .min), Chord(1, .maj), Chord(2, .maj)]
        func mediantCur(_ x: Chord) -> Bool { x.q == cur.q && x.q != .dim && [3, 4, 8, 9].contains((x.pc - cur.pc + 12) % 12) && vl(cur, x) <= 2 }
        func mediantHome(_ x: Chord) -> Bool { x.q == tonic.q && x.q != .dim && [3, 4, 8, 9].contains(x.pc) && vl(cur, x) <= 4 }
        func allowedOff(_ x: Chord) -> Bool { tier(x) < 3 || x.q == .maj || mediantCur(x) || mediantHome(x) }
        let curMask = chordMask(cur)
        func shares(_ x: Chord) -> Bool { chordMask(x) & curMask != 0 }          // a pivot note: the surprise is always connected

        var used = Set<Chord>()
        var picks: [Pick?] = Array(repeating: nil, count: 7)
        func choose(_ slot: Int, _ role: Role, _ pool: [Chord], _ score: (Chord) -> Double) {
            let scored = pool.filter { !used.contains($0) }.map { ($0, score($0)) }
                .sorted { $0.1 > $1.1 || ($0.1 == $1.1 && ($0.0.pc, $0.0.q) < ($1.0.pc, $1.0.q)) }
            guard let top = scored.first else { return }
            let near = scored.filter { $0.1 >= top.1 - 0.18 }
            let c = near[Int(hash(hist, slot) % UInt64(near.count))].0
            used.insert(c); picks[slot] = Pick(chord: c, role: role)
        }

        let inKey = order.filter { F.contains($0) }
        // 1 SAFE
        choose(0, .safe, inKey) { 0.8 * flow($0) + 0.6 * resolve($0) + 0.8 * home($0) + 0.3 * smooth($0) + 0.5 * (flavorSet[$0] ?? 0) - rep($0) }
        let safeIC = picks[0].map { min(($0.chord.pc - cur.pc + 12) % 12, 12 - ($0.chord.pc - cur.pc + 12) % 12) }
        // 2 MOVING: a different root-motion size than SAFE
        choose(1, .moving, inKey.filter { x in
            let i = (x.pc - cur.pc + 12) % 12; return min(i, 12 - i) != safeIC }) {
            0.7 * flow($0) + 0.5 * smooth($0) + 0.3 * min(1, fresh($0) * 3) + 0.5 * resolve($0) + 0.3 * home($0) + (flavorSet[$0] ?? 0) - rep($0) }
        // 3 SIDE: two shared notes
        choose(2, .side, inKey.filter { vl(cur, $0) <= 3 }) { 0.7 * smooth($0) + 0.3 * min(1, fresh($0) * 3) + 0.3 * flow($0) + (flavorSet[$0] ?? 0) - rep($0) }
        // 4 COLOUR: borrowed, preferably adding exactly one note from outside the key
        choose(3, .colour, order.filter { tier($0) == 1 && vl(cur, $0) <= 4 }) { x in
            let o = outside(x)
            let newNote = o == 1 ? 1.0 : o == 2 ? 0.6 : o == 0 ? 0.3 : 0.1
            return 0.5 * flow(x) + 0.7 * smooth(x) + 0.4 * newNote + (classic.contains(x) ? 0.3 : 0) - rep(x) }
        // 5 LEAN: a secondary dominant aimed at a diatonic chord you have not just been on
        choose(4, .lean, order.filter { tier($0) == 2 && vl(cur, $0) <= 4 && secondaryTarget[$0] != cur }) { x in
            let y = secondaryTarget[x]!
            let strength = cof[cofDist(y.pc)]
            let targetFresh = prior.suffix(3).contains(y) ? 0.3 : 1.0
            return 0.5 * smooth(x) + 0.4 * strength + 0.3 * targetFresh + 0.3 * flow(x) - rep(x) }
        // 6 SURPRISE: related by a named relation (chromatic mediant of now or of home; neapolitan)
        let surprisePool = order.filter { tier($0) > 0 && (mediantCur($0) || (mediantHome($0) && shares($0)) || ($0 == Chord(1, .maj) && vl(cur, $0) <= 4)) }
        choose(5, .surprise, surprisePool) { x in
            0.6 * smooth(x) + 0.5 * min(1, fresh(x) * 3) + (mediantHome(x) ? 0.3 : 0) + (mediantCur(x) ? 0.3 : 0) - rep(x) }
        if picks[5] == nil {
            choose(5, .surprise, order.filter { tier($0) > 0 && allowedOff($0) && shares($0) && vl(cur, $0) <= 4 }) { 0.6 * smooth($0) + 0.4 * fresh($0) - rep($0) }
        }
        // 7 FAR: the most distinct chord that still connects
        choose(6, .far, order.filter { tier($0) > 0 && allowedOff($0) && (shares($0) || tier($0) == 2) && vl(cur, $0) <= 5 }) { x in
            let spread = used.map { Double(cofDist(x.pc - $0.pc)) / 6 }.min() ?? 0.5
            let o = outside(x)
            return 0.3 * smooth(x) + 0.6 * spread + 0.3 * (o == 1 ? 1 : 0.5) + 0.2 * fresh(x) - rep(x) }
        // any slot a pool could not fill is dealt from what is left, so there are always seven
        for slot in 0..<7 where picks[slot] == nil {
            choose(slot, .fill, order.filter { tier($0) < 3 || allowedOff($0) }) { 0.5 * flow($0) + 0.5 * smooth($0) - rep($0) }
        }
        return picks.compactMap { $0 }
    }

    // MARK: committing: which key (frame) the chosen chord becomes the I of

    /// Mode names whose tonic triad has the given quality, plain tonal mode first.
    static func modes(for q: Quality) -> [String] {
        switch q { case .maj: return ["Major", "Lydian", "Mixolydian"]
        case .min: return ["Minor", "Dorian", "Phrygian"]
        case .dim: return ["Minor", "Phrygian", "Dorian"] }
    }

    /// Committing makes `chord` the I of a new frame. If the chord belongs to the collection the harmony is living in,
    /// the new frame is that SAME collection re-centred (C major + Dm → D Dorian; the notes do not change, the home
    /// moves): modal harmony stays modal. A chord from outside the collection takes the mode of its quality that
    /// takes the plain major/minor frame (a new key).
    public static func bestFrame(chord: Chord, scale: String, history: [Chord]) -> (pc: Int, scale: String) {
        let H = scaleMask(scale)
        let L = localCollection(home: H, history: history.isEmpty ? [tonicChord(scale)] : Array(history.suffix(8)))
        if chordMask(chord) & ~L == 0 {
            for name in modes(for: chord.q) where rot(scaleMask(name), chord.pc) == L { return (chord.pc, name) }
        }
        return (chord.pc, modes(for: chord.q)[0])
    }
}
