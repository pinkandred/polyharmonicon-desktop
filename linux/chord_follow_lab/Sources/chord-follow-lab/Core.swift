import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

// Shared helpers: names, pitch classes, scale tables, and the real engine instance.

let pcNames = ["C", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
let scaleList = ["Major", "Minor", "Dorian", "Phrygian", "Lydian", "Mixolydian"]
@inline(__always) func mod12(_ x: Int) -> Int { ((x % 12) + 12) % 12 }
func midiOf(_ f: Double) -> Int { Int((69 + 12 * log2(f / 440)).rounded()) }
func noteName(_ m: Int) -> String { "\(pcNames[mod12(m)])\(m / 12 - 1)" }

/// A fresh real AppState (headless; no audio started).
func makeApp(root: Int = 0, scale: String = "Major") -> AppState {
    let a = AppState()
    a.root = root; a.scale = scale
    return a
}

func degreePC(root: Int, scale: String, degree: Int) -> Int {
    mod12(midiOf(Theory.freq(root: root, scale: scale, degree: degree)))
}

/// Triad pitch classes of a ChordRef without variation.
func triadPCs(_ r: ChordRef) -> [Int] {
    [0, 2, 4].map { degreePC(root: r.root, scale: r.scale, degree: r.degree + $0) }
}

/// Chord name from a root pc + triad quality ("maj"/"min"/"dim").
func triadName(rootPC: Int, q: String) -> String {
    pcNames[mod12(rootPC)] + (q == "maj" ? "" : q == "min" ? "m" : q == "dim" ? "dim" : q)
}

func refName(_ r: ChordRef) -> String {
    let rp = degreePC(root: r.root, scale: r.scale, degree: r.degree)
    return triadName(rootPC: rp, q: AppState.triadQuality(r.scale, r.degree))
}

/// Name of a note set (used for voiced chords incl. 7ths): tries each member as root against common templates.
func nameChord(_ pcs: Set<Int>) -> String {
    let t: [(String, Set<Int>)] = [("", [0, 4, 7]), ("m", [0, 3, 7]), ("dim", [0, 3, 6]), ("aug", [0, 4, 8]),
        ("sus4", [0, 5, 7]), ("sus2", [0, 2, 7]), ("7", [0, 4, 7, 10]), ("maj7", [0, 4, 7, 11]),
        ("m7", [0, 3, 7, 10]), ("m7b5", [0, 3, 6, 10]), ("dim7", [0, 3, 6, 9]), ("mMaj7", [0, 3, 7, 11]),
        ("add9", [0, 2, 4, 7]), ("6", [0, 4, 7, 9]), ("m6", [0, 3, 7, 9]), ("7sus4", [0, 5, 7, 10])]
    for (n, s) in t {
        for r in pcs { if Set(pcs.map { mod12($0 - r) }) == s { return pcNames[r] + n } }
    }
    return "{" + pcs.sorted().map { pcNames[$0] }.joined(separator: " ") + "}"
}

func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }

// ---- tonic-relative chord identity (shared by current-engine and proposed-engine analysis) ----
struct RC: Hashable { var pc: Int; var q: String      // root pc relative to tonic 0, "maj"/"min"/"dim"
    var key: String { "\(pc):\(q)" }
    var name: String { triadName(rootPC: pc, q: q) }
}
let degreeRoman: [Int: String] = [0: "I", 1: "bII", 2: "II", 3: "bIII", 4: "III", 5: "IV", 6: "#IV", 7: "V", 8: "bVI", 9: "VI", 10: "bVII", 11: "VII"]
func romanOf(_ c: RC) -> String {
    var r = degreeRoman[c.pc] ?? "?"
    if c.q == "min" { r = r.lowercased() } else if c.q == "dim" { r = r.lowercased() + "°" }
    return r
}

/// The RC a ChordRef (root 0) sounds.
func rcOf(_ r: ChordRef) -> RC {
    RC(pc: mod12(degreePC(root: r.root, scale: r.scale, degree: r.degree) - 0), q: AppState.triadQuality(r.scale, r.degree))
}

/// Best ChordRef (root-0 frame) that sounds `c`, preferring `preferScale`, then scales in the palette the engine itself offers.
func refFor(_ c: RC, preferScale: String) -> ChordRef? {
    let order = [preferScale, "Major", "Minor"] + scaleList
    for s in order {
        for d in 0..<7 where degreePC(root: 0, scale: s, degree: d) == c.pc && AppState.triadQuality(s, d) == c.q {
            return ChordRef(root: 0, scale: s, degree: d, variation: nil, label: "")
        }
    }
    return nil
}

let majorPCs: Set<Int> = [0, 2, 4, 5, 7, 9, 11]
let minorPCs: Set<Int> = [0, 2, 3, 5, 7, 8, 10]
func diatonicTriads(minorKey: Bool) -> Set<RC> {
    let sc = minorKey ? "Minor" : "Major"
    return Set((0..<7).map { RC(pc: degreePC(root: 0, scale: sc, degree: $0), q: AppState.triadQuality(sc, $0)) })
}
