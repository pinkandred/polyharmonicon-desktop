import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

// ---- the lab's own musical representation ----
// Pitched notes live in SCALE-STEP space: p = degree + 7·octave (0 = the key's tonic in the base octave). Drum hits use
// `p` as the lane number. A Phrase is one track's loop.

enum Role: String { case drums, perc, bass, melody, chord, arp, ambient }

struct Note: Hashable {
    var step: Int
    var p: Int
    var vel: Double = 0.7
    var len: Int = 0          // steps held; 0 = one-shot
}

struct Phrase {
    var name: String
    var role: Role
    var length: Int
    var notes: [Note]
    var isDrum: Bool { role == .drums || role == .perc }
    var onsets: Set<Int> { Set(notes.map { $0.step }) }
    var sorted: [Note] { notes.sorted { ($0.step, $0.p) < ($1.step, $1.p) } }
    /// the playing order of pitched notes, one per onset (highest first for a chord stack) — what contour is measured on
    var line: [Note] {
        var seen = Set<Int>(); var out: [Note] = []
        for n in notes.sorted(by: { ($0.step, -$0.p) < ($1.step, -$1.p) }) where seen.insert(n.step).inserted { out.append(n) }
        return out
    }
}

/// A named piece of material the lab can load into the instrument: one phrase per track.
struct Fixture {
    var name: String
    var tracks: [(track: Int, phrase: Phrase)]
    var chordRefs: [Int: [(step: Int, degree: Int, hold: Int)]] = [:]   // track -> chord events (for chord-role fixtures)
    var root = 0
    var scale = "Major"
}

func mk(_ steps: [Int], _ pitches: [Int], vel: Double = 0.7, len: Int = 0) -> [Note] {
    zip(steps, pitches).map { Note(step: $0, p: $1, vel: vel, len: len) }
}

enum Fixtures {
    static var all: [Fixture] {
        [fourOnFloor, syncDrums, sparsePerc, bassOstinato, bassPedal, simpleMelody, syncMelody, motif, arpeggio,
         chordRhythm, sparseAmbient, denseElectronic, oddLength, polymeter]
    }
    static func named(_ n: String) -> Fixture? { all.first { $0.name == n } }

    // lanes: 0 kick · 1 snare · 2 closed hat · 3 open hat · 4 clap/rim · 5 rim · 6 shaker
    static var fourOnFloor: Fixture {
        var n = mk([0, 4, 8, 12], [0, 0, 0, 0], vel: 0.9)
        n += mk([4, 12], [1, 1], vel: 0.85)
        n += (0..<8).map { Note(step: $0 * 2, p: 2, vel: $0 % 2 == 0 ? 0.75 : 0.5) }
        n += [Note(step: 14, p: 3, vel: 0.6)]
        return Fixture(name: "four-on-the-floor", tracks: [(4, Phrase(name: "four-on-the-floor", role: .drums, length: 16, notes: n))])
    }
    static var syncDrums: Fixture {
        var n = mk([0, 3, 6, 10, 13], [0, 0, 0, 0, 0], vel: 0.9)
        n += mk([4, 12], [1, 1], vel: 0.9)
        n += mk([7, 15], [1, 1], vel: 0.3)                                   // ghost snares
        n += (0..<16).map { Note(step: $0, p: 2, vel: [0.8, 0.35, 0.55, 0.35][$0 % 4]) }
        return Fixture(name: "syncopated-drums", tracks: [(4, Phrase(name: "syncopated-drums", role: .drums, length: 16, notes: n))])
    }
    static var sparsePerc: Fixture {
        var n = mk([3, 11], [5, 5], vel: 0.7)
        n += mk([5, 9, 14], [6, 6, 6], vel: 0.45)
        return Fixture(name: "sparse-percussion", tracks: [(4, Phrase(name: "sparse-percussion", role: .perc, length: 16, notes: n))])
    }
    static var bassOstinato: Fixture {
        // root-root-b7-root … in the key's own tones: tonic (−7), tonic, fifth (−3), tonic, fourth (−4) …
        let n = mk([0, 3, 6, 8, 10, 12, 14], [-7, -7, -3, -7, -7, -4, -3], vel: 0.8)
        return Fixture(name: "bass-ostinato", tracks: [(0, Phrase(name: "bass-ostinato", role: .bass, length: 16, notes: n))])
    }
    static var bassPedal: Fixture {
        let n = [Note(step: 0, p: -7, vel: 0.85, len: 8), Note(step: 8, p: -7, vel: 0.75, len: 8)]
        return Fixture(name: "bass-pedal", tracks: [(0, Phrase(name: "bass-pedal", role: .bass, length: 16, notes: n))])
    }
    static var simpleMelody: Fixture {
        let n = mk([0, 2, 4, 6, 8, 10, 12], [0, 1, 2, 4, 2, 1, 0], vel: 0.7)
        return Fixture(name: "simple-melody", tracks: [(1, Phrase(name: "simple-melody", role: .melody, length: 16, notes: n))])
    }
    static var syncMelody: Fixture {
        let n = mk([0, 3, 6, 8, 11, 14], [4, 5, 4, 2, 4, 6], vel: 0.7)
        return Fixture(name: "syncopated-melody", tracks: [(1, Phrase(name: "syncopated-melody", role: .melody, length: 16, notes: n))])
    }
    static var motif: Fixture {
        // A A A B : a three-note cell (0 2 4) stated three times, answered by a falling cell
        var n: [Note]
        n = mk([0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14], [0, 2, 4, 0, 2, 4, 0, 2, 4, 5, 3, 1], vel: 0.7)
        return Fixture(name: "repeating-motif", tracks: [(1, Phrase(name: "repeating-motif", role: .melody, length: 16, notes: n))])
    }
    static var arpeggio: Fixture {
        let n = mk(Array(0..<16), [0, 2, 4, 7, 4, 2, 0, 2, 4, 7, 9, 7, 4, 2, 0, 2], vel: 0.65)
        return Fixture(name: "arpeggio", tracks: [(1, Phrase(name: "arpeggio", role: .arp, length: 16, notes: n))])
    }
    static var chordRhythm: Fixture {
        // I vi IV V as stabs: chord onsets syncopated; notes = triad in scale steps
        let ev: [(Int, Int, Int)] = [(0, 0, 3), (3, 0, 2), (6, 5, 2), (8, 5, 2), (10, 3, 3), (14, 4, 2)]
        var n: [Note] = []
        for (s, d, h) in ev { for k in [0, 2, 4] { n.append(Note(step: s, p: d + k, vel: 0.6, len: h)) } }
        var f = Fixture(name: "chord-rhythm", tracks: [(3, Phrase(name: "chord-rhythm", role: .chord, length: 16, notes: n))])
        f.chordRefs[3] = ev.map { (step: $0.0, degree: $0.1, hold: $0.2) }
        return f
    }
    static var sparseAmbient: Fixture {
        let n = [Note(step: 0, p: 4, vel: 0.6, len: 12), Note(step: 10, p: 2, vel: 0.5, len: 8),
                 Note(step: 20, p: 6, vel: 0.55, len: 10), Note(step: 28, p: 1, vel: 0.5, len: 3)]
        return Fixture(name: "sparse-ambient", tracks: [(1, Phrase(name: "sparse-ambient", role: .ambient, length: 32, notes: n))])
    }
    static var denseElectronic: Fixture {
        let p = [-7, -7, -5, -7, -7, -3, -7, -5, -7, -7, -4, -7, -3, -7, -5, -2]
        let v = [0.9, 0.5, 0.6, 0.5, 0.8, 0.5, 0.6, 0.5, 0.9, 0.5, 0.6, 0.5, 0.8, 0.5, 0.6, 0.7]
        let n = (0..<16).map { Note(step: $0, p: p[$0], vel: v[$0]) }
        return Fixture(name: "dense-electronic", tracks: [(0, Phrase(name: "dense-electronic", role: .bass, length: 16, notes: n))])
    }
    static var oddLength: Fixture {
        let mel = mk([0, 2, 3, 6, 8, 10, 12], [0, 2, 4, 3, 1, 2, 0], vel: 0.7)
        let hat = (0..<13).filter { $0 % 2 == 0 || $0 == 11 }.map { Note(step: $0, p: 2, vel: $0 % 4 == 0 ? 0.7 : 0.45) }
        return Fixture(name: "odd-length", tracks: [(1, Phrase(name: "odd-length-melody", role: .melody, length: 13, notes: mel)),
                                                     (4, Phrase(name: "odd-length-hat", role: .drums, length: 13, notes: hat))])
    }
    static var polymeter: Fixture {
        let kick = Phrase(name: "poly-kick16", role: .drums, length: 16, notes: mk([0, 4, 8, 12], [0, 0, 0, 0], vel: 0.9) + mk([4, 12], [1, 1], vel: 0.85))
        let bass = Phrase(name: "poly-bass12", role: .bass, length: 12, notes: mk([0, 3, 6, 9], [-7, -5, -7, -3], vel: 0.8))
        let mel = Phrase(name: "poly-melody7", role: .melody, length: 7, notes: mk([0, 2, 3, 5], [4, 2, 3, 1], vel: 0.7))
        let hat = Phrase(name: "poly-hat5", role: .drums, length: 5, notes: [Note(step: 0, p: 2, vel: 0.7), Note(step: 2, p: 2, vel: 0.5)])
        return Fixture(name: "polymeter", tracks: [(4, kick), (0, bass), (1, mel), (5, hat)])
    }
}

// ---- install / read back ----
extension Rig {
    /// Load a fixture into the instrument (all tracks it names). Drum tracks get the identifiable kit.
    func load(_ f: Fixture) {
        app.root = f.root; app.scale = f.scale
        for (t, ph) in f.tracks {
            if ph.isDrum { ensureDrums(t) } else if ph.role == .chord { app.setTrackType(t, "chord") }
            install(ph, track: t, chord: f.chordRefs[t])
        }
    }

    func install(_ ph: Phrase, track t: Int, chord: [(step: Int, degree: Int, hold: Int)]? = nil) {
        app.seqLength[t] = ph.length
        app.seqs[t] = Array(repeating: Array(repeating: false, count: 64), count: AppState.laneRows)
        app.seqOct[t] = Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows)
        app.seqVel[t] = Array(repeating: Array(repeating: 0.7, count: 64), count: AppState.laneRows)
        app.seqGate[t] = Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows)
        app.seqSemi[t] = Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows)
        if let chord {
            var prog = [ChordRef?](repeating: nil, count: 64)
            for e in chord { prog[e.step] = ChordRef(root: app.root, scale: app.scale, degree: e.degree, variation: nil, label: "", hold: e.hold) }
            app.chordTrackProgression[t] = prog
            return
        }
        for n in ph.notes {
            if ph.isDrum { app.seqs[t][n.p][n.step] = true; app.seqVel[t][n.p][n.step] = n.vel; continue }
            let d = ((n.p % 7) + 7) % 7, o = Int(floor(Double(n.p) / 7))
            let row = 7 - d
            app.seqs[t][row][n.step] = true; app.seqOct[t][row][n.step] = o
            app.seqVel[t][row][n.step] = n.vel; app.seqGate[t][row][n.step] = n.len
        }
    }

    /// The grid as a Phrase (authored state, not what plays).
    func grid(_ t: Int, role: Role = .melody, name: String = "grid") -> Phrase {
        let drum = app.trackTypes[t] == "drum"
        var notes: [Note] = []
        let len = app.seqLength[t]
        for s in 0..<len { for r in 0..<AppState.laneRows where app.seqs[t][r][s] {
            if drum { notes.append(Note(step: s, p: r, vel: app.seqVel[t][r][s])) }
            else { notes.append(Note(step: s, p: (7 - r) + 7 * app.seqOct[t][r][s], vel: app.seqVel[t][r][s], len: app.seqGate[t][r][s])) }
        } }
        return Phrase(name: name, role: drum ? .drums : role, length: len, notes: notes)
    }

    /// What one loop actually played (fires on track t in [loop·len, (loop+1)·len)) as a Phrase, pitches mapped back into
    /// scale-step space through the key (so FOLLOW / note zones show up as pitch changes). Fractional positions are rounded.
    func played(_ t: Int, loop: Int, length: Int, role: Role = .melody) -> Phrase {
        var notes: [Note] = []
        let drum = app.trackTypes[t] == "drum"
        for f in fires where f.track == t && f.pos >= Double(loop * length) - 1e-6 && f.pos < Double((loop + 1) * length) - 1e-6 {
            let s = Int(floor(f.pos - Double(loop * length) + 0.5)) % length
            if drum { notes.append(Note(step: s, p: f.lane ?? 0, vel: f.vel)) }
            else { notes.append(Note(step: s, p: Theory.scaleStep(midi: f.pitch ?? 0, root: app.root, scale: app.scale), vel: f.vel)) }
        }
        return Phrase(name: "played", role: drum ? .drums : role, length: length, notes: notes)
    }
}

extension Theory {
    /// MIDI note → scale-step index in the key where step 0 = MIDI 48+root (the tonic of the base octave). Non-scale notes
    /// round to the nearest scale step below (the lab reports them as such).
    static func scaleStep(midi: Int, root: Int, scale: String) -> Int {
        let iv = scales[scale] ?? scales["Minor"]!
        let rel = midi - (48 + root)
        let oct = Int(floor(Double(rel) / 12)); let pc = rel - 12 * oct
        var idx = 0
        for (i, v) in iv.enumerated() where v <= pc { idx = i }
        return oct * iv.count + idx
    }
}
