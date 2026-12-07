import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

// ---------- the line a melodic track plays, as scale degrees (what the grid stores) ----------
struct LinePattern { var name: String; var steps: [(deg: Int, oct: Int)]; var role: String }
let linePatterns: [LinePattern] = [
    LinePattern(name: "arp up", steps: [(0,0),(2,0),(4,0),(2,0)], role: "arpeggio on chord degrees"),
    LinePattern(name: "melody", steps: [(4,0),(5,0),(4,0),(3,0),(2,0),(1,0),(2,0),(0,0)], role: "stepwise melody with passing/neighbour notes"),
    LinePattern(name: "bass", steps: [(0,-1),(0,-1),(4,-1),(0,-1)], role: "bass line on the tonic/fifth (octave -1)"),
    LinePattern(name: "pedal", steps: [(0,0),(0,0),(0,0),(0,0)], role: "root pedal / drone"),
    LinePattern(name: "scale run", steps: [(0,0),(1,0),(2,0),(3,0),(4,0),(5,0),(6,0),(7,0)], role: "all scale degrees up an octave"),
    LinePattern(name: "countermelody", steps: [(7,0),(6,0),(5,0),(4,0),(5,0),(4,0)], role: "high descending line"),
]

struct FollowRun { var src: [Int]; var out: [Int]; var chordIdx: [Int]; var ambiguity: Double = 0 }

/// Real production FOLLOW (noteFreqFollow). SNAP has an unseeded coin-flip on equidistant notes; run `trials` times and
/// return the modal pitch per note plus the share of notes whose result changed between trials.
func realFollowRun(app: AppState, fx: Fixture, pat: LinePattern, mode: Int, trials: Int = 60) -> FollowRun {
    let t = 0
    app.trackTypes[t] = "melodic"; app.follow[t] = true; app.followMode[t] = mode
    let refs = fx.refs()
    var src: [Int] = [], idx: [Int] = []
    var votes: [[Int: Int]] = []
    for (ci, ref) in refs.enumerated() {
        app.registerChord(source: 8, ref: ref, freqs: app.chordFreqsFor(ref, octaveShift: 0))
        for s in pat.steps {
            src.append(midiOf(Theory.freq(root: 0, scale: fx.scale, degree: s.deg, octaveShift: s.oct)))
            idx.append(ci)
            var v: [Int: Int] = [:]
            for _ in 0..<(mode == 0 ? trials : 1) { v[midiOf(app.noteFreqFollow(t, s.deg, s.oct)), default: 0] += 1 }
            votes.append(v)
        }
    }
    let out = votes.map { $0.max { $0.value < $1.value }!.key }
    let amb = Double(votes.filter { $0.count > 1 }.count) / Double(votes.count)
    return FollowRun(src: src, out: out, chordIdx: idx, ambiguity: amb)
}

func chordPCSet(_ app: AppState, _ ref: ChordRef) -> Set<Int> { Set(app.chordFreqsFor(ref, octaveShift: 0).map { mod12(midiOf($0)) }) }

// ---------- proposals (lab only) ----------
/// F1 SNAP-DET: nearest chord tone, deterministic, contour-aware (the out line tries to move like the source line), no coin flips.
func proposedSnap(app: AppState, fx: Fixture, pat: LinePattern, lambda: Double = 0.35) -> FollowRun {
    let refs = fx.refs()
    var src: [Int] = [], out: [Int] = [], idx: [Int] = []
    for (ci, ref) in refs.enumerated() {
        let pcs = chordPCSet(app, ref)
        for s in pat.steps {
            let m = midiOf(Theory.freq(root: 0, scale: fx.scale, degree: s.deg, octaveShift: s.oct))
            var pick = m
            if !pcs.contains(mod12(m)) {
                var best = Double.infinity
                var cands: [Int] = []
                for d in 1...6 { for sgn in [-1, 1] { if pcs.contains(mod12(m + sgn * d)) { cands.append(m + sgn * d) } } }
                let dirSrc = src.last.map { m - $0 } ?? 0
                for c in cands {
                    var cost = Double(abs(c - m))
                    if let ps = src.last, let po = out.last { cost += lambda * Double(abs((c - po) - (m - ps))) }
                    // tie / near-tie: continue the source's direction; otherwise resolve downward
                    let dir = c - m
                    let pref = dirSrc != 0 ? (dir.signum() == dirSrc.signum() ? 0.0 : 0.05) : (dir < 0 ? 0.0 : 0.05)
                    cost += pref
                    if cost < best { best = cost; pick = c }
                }
            }
            src.append(m); out.append(pick); idx.append(ci)
        }
    }
    return FollowRun(src: src, out: out, chordIdx: idx, ambiguity: 0)
}

/// F2 TRANSPOSE-FOLD: exactly production TRANSPOSE (parallel, in the chord's own scale) but each CHORD's whole line is
/// moved by whole octaves so the chord's root lands within -5…+6 st of where the tonic was (nearest root), keeping the
/// line's shape intact (folding per note would split a line at the tritone) and its register put.
func proposedTransposeFold(app: AppState, fx: Fixture, pat: LinePattern) -> FollowRun {
    let real = realFollowRun(app: app, fx: fx, pat: pat, mode: 1)
    var out = real.out
    let refs = fx.refs()
    for (ci, ref) in refs.enumerated() {
        app.registerChord(source: 8, ref: ref, freqs: app.chordFreqsFor(ref, octaveShift: 0))
        let rootShift = midiOf(app.noteFreqFollow(0, 0, 0)) - midiOf(Theory.freq(root: 0, scale: fx.scale, degree: 0, octaveShift: 0))
        let folded = ((rootShift + 5) % 12 + 12) % 12 - 5
        let k = (folded - rootShift) / 12
        for i in 0..<out.count where real.chordIdx[i] == ci { out[i] = real.out[i] + 12 * k }
    }
    return FollowRun(src: real.src, out: out, chordIdx: real.chordIdx)
}

/// F3 SNAP-PASS: like SNAP-DET, but a non-chord tone on a WEAK step survives when it is a stepwise passing/neighbour tone
/// (within 2 st of the previous output) and does not clash (m2/M7) with a chord tone. Strong steps always take a chord tone.
func proposedSnapPass(app: AppState, fx: Fixture, pat: LinePattern) -> FollowRun {
    let base = proposedSnap(app: app, fx: fx, pat: pat)
    var out = base.out
    let refs = fx.refs()
    for i in 0..<out.count {
        let pcs = chordPCSet(app, refs[base.chordIdx[i]])
        let m = base.src[i]
        let j = i % pat.steps.count
        let strong = j % 2 == 0
        if !pcs.contains(mod12(m)), !strong, i > 0 {
            let clash = pcs.contains(mod12(m + 1)) || pcs.contains(mod12(m - 1))
            if abs(m - out[i - 1]) <= 2 && !clash { out[i] = m }
        }
    }
    return FollowRun(src: base.src, out: out, chordIdx: base.chordIdx)
}

// ---------- metrics ----------
struct FollowMetrics {
    var meanStep = 0.0, bigLeaps = 0.0, repeats = 0.0, dirChanges = 0.0, contour = 0.0
    var drift = 0.0, maxDev = 0.0, distinct = 0.0, chordTone = 0.0, boundaryLeap = 0.0, clash = 0.0
}
func followMetrics(_ r: FollowRun, app: AppState, fx: Fixture, patLen: Int) -> FollowMetrics {
    var m = FollowMetrics()
    let n = r.out.count
    let refs = fx.refs()
    let pcsByChord = refs.map { chordPCSet(app, $0) }
    var steps = 0.0, big = 0.0, rep = 0.0, dc = 0.0, con = 0.0, conN = 0.0, dcN = 0.0
    var lastDir = 0
    for i in 1..<n {
        let d = r.out[i] - r.out[i - 1]
        steps += Double(abs(d)); if abs(d) > 7 { big += 1 }; if d == 0 { rep += 1 }
        let sd = r.src[i] - r.src[i - 1]
        if sd != 0 { conN += 1; if d.signum() == sd.signum() { con += 1 } }
        if d != 0 { if lastDir != 0 && d.signum() != lastDir { dc += 1 }; if lastDir != 0 { dcN += 1 }; lastDir = d.signum() }
    }
    m.meanStep = steps / Double(n - 1); m.bigLeaps = big / Double(n - 1); m.repeats = rep / Double(n - 1)
    m.dirChanges = dcN > 0 ? dc / dcN : 0; m.contour = conN > 0 ? con / conN : 1
    let dev = zip(r.out, r.src).map { Double($0 - $1) }
    m.drift = dev.reduce(0, +) / Double(n); m.maxDev = dev.map(abs).max()!
    m.distinct = Double(Set(r.out).count)
    m.chordTone = Double(zip(r.out, r.chordIdx).filter { pcsByChord[$1].contains(mod12($0)) }.count) / Double(n)
    m.clash = Double(zip(r.out, r.chordIdx).filter { o, c in let p = pcsByChord[c]; return !p.contains(mod12(o)) && (p.contains(mod12(o + 1)) || p.contains(mod12(o - 1))) }.count) / Double(n)
    var bl = 0.0, bn = 0.0
    for i in stride(from: patLen, to: n, by: patLen) { bl += Double(abs(r.out[i] - r.out[i - 1])); bn += 1 }
    m.boundaryLeap = bn > 0 ? bl / bn : 0
    return m
}
func nameLine(_ xs: [Int]) -> String { xs.map { pcNames[mod12($0)] + String($0 / 12 - 1) }.joined(separator: " ") }

func runFollowLab(detail: Bool = true) {
    print("##### FOLLOW LAB: production SNAP / TRANSPOSE (real noteFreqFollow) vs lab proposals #####")
    print("SNAP in production flips an unseeded coin on equidistant notes: the shown line is the modal result; 'amb' = share of notes whose result varies run to run.\n")
    let app = makeApp()
    var agg: [String: [FollowMetrics]] = [:]
    var ambs: [Double] = []
    let shown: Set<String> = ["pop I-V-vi-IV", "C Ab Eb Bb (flat side)", "C E7 Am (secondary dominant)", "chromatic mediants C E Ab C", "strange C F# Eb A Db", "soul Cmaj7 Am7 Dm7 G7"]
    for fx in fixtures {
        app.scale = fx.scale
        for pat in linePatterns {
            let snap = realFollowRun(app: app, fx: fx, pat: pat, mode: 0)
            let trans = realFollowRun(app: app, fx: fx, pat: pat, mode: 1)
            let psnap = proposedSnap(app: app, fx: fx, pat: pat)
            let pfold = proposedTransposeFold(app: app, fx: fx, pat: pat)
            let ppass = proposedSnapPass(app: app, fx: fx, pat: pat)
            let raw = FollowRun(src: snap.src, out: snap.src, chordIdx: snap.chordIdx)
            ambs.append(snap.ambiguity)
            let rows: [(String, FollowRun)] = [("OFF (source)", raw), ("SNAP", snap), ("TRANSPOSE", trans), ("SNAP-DET*", psnap), ("SNAP-PASS*", ppass), ("TRANS-FOLD*", pfold)]
            for (k, r) in rows { agg["\(pat.name) | \(k)", default: []].append(followMetrics(r, app: app, fx: fx, patLen: pat.steps.count)) }
            if detail && shown.contains(fx.name) && ["arp up", "melody", "bass"].contains(pat.name) {
                print("--- \(fx.name) × \(pat.name) ---")
                for (k, r) in rows {
                    let m = followMetrics(r, app: app, fx: fx, patLen: pat.steps.count)
                    print("  \(pad(k, 12)) \(nameLine(r.out))")
                    print("               step \(String(format: "%.1f", m.meanStep))  leaps>5th \(String(format: "%.0f", 100*m.bigLeaps))%  repeats \(String(format: "%.0f", 100*m.repeats))%  contour \(String(format: "%.0f", 100*m.contour))%  chord-tone \(String(format: "%.0f", 100*m.chordTone))%  clash \(String(format: "%.0f", 100*m.clash))%  dev(max) \(String(format: "%.0f", m.maxDev))\(k == "SNAP" ? "  amb \(String(format: "%.0f", 100*r.ambiguity))%" : "")")
                }
            }
        }
    }
    print("\n=== Averages over \(fixtures.count) fixtures, per pattern and mode ===")
    print("step = mean semitone motion between consecutive notes; leaps = share of >7st jumps; rep = repeated notes; contour = share of source up/down moves preserved; ct = chord-tone share; clash = notes a semitone from a chord tone (m2/M7 against the chord); dev = worst register deviation from the source note (semitones); bnd = mean jump across chord changes")
    for pat in linePatterns {
        print("  [\(pat.name)]")
        for k in ["OFF (source)", "SNAP", "TRANSPOSE", "SNAP-DET*", "SNAP-PASS*", "TRANS-FOLD*"] {
            let ms = agg["\(pat.name) | \(k)"]!
            func a(_ f: (FollowMetrics) -> Double) -> Double { ms.map(f).reduce(0, +) / Double(ms.count) }
            print("    \(pad(k, 12)) step \(String(format: "%.2f", a { $0.meanStep }))  leaps \(String(format: "%.1f", 100*a { $0.bigLeaps }))%  rep \(String(format: "%.0f", 100*a { $0.repeats }))%  contour \(String(format: "%.0f", 100*a { $0.contour }))%  ct \(String(format: "%.0f", 100*a { $0.chordTone }))%  clash \(String(format: "%.0f", 100*a { $0.clash }))%  dev \(String(format: "%.1f", a { $0.maxDev }))  bnd \(String(format: "%.1f", a { $0.boundaryLeap }))  distinct \(String(format: "%.1f", a { $0.distinct }))")
        }
    }
    print("\nSNAP run-to-run ambiguity: mean \(String(format: "%.0f", 100 * ambs.reduce(0, +) / Double(ambs.count)))% of notes (max \(String(format: "%.0f", 100 * (ambs.max() ?? 0)))%)")
}

func runFollowQuirks() {
    print("##### FOLLOW / CHORD STATE QUIRKS (production behaviour, demonstrated) #####\n")
    let app = makeApp(root: 0, scale: "Major"); let t = 0
    app.trackTypes[t] = "melodic"; app.follow[t] = true; app.followMode[t] = 0
    func snapped(_ deg: Int, _ oct: Int = 0) -> String { noteName(midiOf(app.noteFreqFollow(t, deg, oct))) }
    print("1. No chord yet: SNAP degree 1 (D) -> \(snapped(1)) (unchanged: passes through)")
    let F = ChordRef(root: 0, scale: "Major", degree: 3, variation: nil, label: "IV")
    app.registerChord(source: 8, ref: F, freqs: app.chordFreqsFor(F, octaveShift: 0))
    print("2. After chord F: SNAP D -> \(Set((0..<40).map { _ in snapped(1) }).sorted()) (F chord = F A C: D is 2 below... only C is nearest -> no tie)")
    let Cc = ChordRef(root: 0, scale: "Major", degree: 0, variation: nil, label: "I")
    app.registerChord(source: 8, ref: Cc, freqs: app.chordFreqsFor(Cc, octaveShift: 0))
    print("   After chord C: SNAP D -> \(Set((0..<60).map { _ in snapped(1) }).sorted())   (C E G: D is 2 from C and 2 from E: an unseeded coin flip every time the step fires)")
    print("   After chord C: SNAP A (degree 5) -> \(Set((0..<60).map { _ in snapped(5) }).sorted())")
    print("   After chord C: SNAP B (degree 6) -> \(Set((0..<60).map { _ in snapped(6) }).sorted())")

    // 3. Live scale change rewrites the active chord
    app.registerChord(source: 8, ref: F, freqs: app.chordFreqsFor(F, octaveShift: 0))
    print("3. Active chord F major (IV of C major): PCs \(app.currentChordPCs.map { pcNames[$0] })")
    app.scale = "Minor"
    print("   User switches global scale to Minor -> the ACTIVE chord is re-derived at the same degree: PCs \(app.currentChordPCs.map { pcNames[$0] }) (the stored progression is untouched)")
    app.root = 7
    print("   User moves root to G -> active chord re-rooted: PCs \(app.currentChordPCs.map { pcNames[$0] })")
    app.root = 0; app.scale = "Major"

    // 4. multi-chord-track: last voiced wins
    let a2 = makeApp(); a2.trackTypes[0] = "chord"; a2.trackTypes[1] = "chord"
    a2.voiceChordRefPlayback(ChordRef(root: 0, scale: "Major", degree: 0, variation: nil, label: "I"), track: 0)
    a2.voiceChordRefPlayback(ChordRef(root: 0, scale: "Major", degree: 3, variation: nil, label: "IV"), track: 1)
    print("4. Two chord tracks, C then F voiced in the same tick: FOLLOW sees only \(a2.currentChordPCs.map { pcNames[$0] }) (last voiced chord track wins; no union)")

    // 5. accidental after snap
    let b = makeApp(); b.trackTypes[0] = "melodic"; b.follow[0] = true; b.followMode[0] = 0
    b.registerChord(source: 8, ref: F, freqs: b.chordFreqsFor(F, octaveShift: 0))
    let g = Set((0..<60).map { _ in midiOf(b.noteFreqFollow(0, 4, 0)) }).sorted().map(noteName)
    print("5. Recorded exact pitch G#3 (degree G + accidental +1) replayed over F: SNAP maps the G (degree 4) to \(g), THEN the +1 accidental is added -> \(g.map { _ in "result is off the chord" }.first!) (accidental rides the snapped note, so it is not the pitch that was recorded)")
    print("   FOLLOW off => G#3 exactly. FOLLOW on => the intent of an exact-pitch step is replaced.")

    // 6. TRANSPOSE register ride
    let c = makeApp(); c.trackTypes[0] = "melodic"; c.follow[0] = true; c.followMode[0] = 1
    var line: [String] = []
    for d in [0, 3, 4, 5] {
        let r = ChordRef(root: 0, scale: "Major", degree: d, variation: nil, label: "")
        c.registerChord(source: 8, ref: r, freqs: c.chordFreqsFor(r, octaveShift: 0))
        line.append(noteName(midiOf(c.noteFreqFollow(0, 0, -1))))
    }
    print("6. TRANSPOSE of a bass pedal (degree 0, octave -1) under I, IV, V, vi: \(line.joined(separator: " → ")) (parallel transposition: the pedal becomes the chord roots, but a vi chord sits a major sixth above the I chord, so the register climbs rather than folding to the nearest root)")
}
