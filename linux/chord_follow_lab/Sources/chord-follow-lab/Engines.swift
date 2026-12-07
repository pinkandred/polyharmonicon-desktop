import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

/// What a suggestion engine returns for the lab: a tonic-relative chord and an optional role/slot label.
struct Sug { var chord: RC; var role: String = "" }

/// Context handed to any suggestion engine. `history` ends with the CURRENT chord.
struct SugContext {
    var history: [RC]
    var minorKey: Bool              // key mode the song/row was started in
    var scale: String               // the engine's scale name for the key ("Major", "Minor", "Dorian", ...)
}

protocol Suggester {
    var name: String { get }
    func suggest(_ c: SugContext) -> [Sug]
}

/// The production engine, called for real: AppState.computeSuggestions(from:) on a ChordRef.
/// History is deliberately ignored here because the production code cannot see it (its input is one ChordRef).
final class CurrentEngine: Suggester {
    let name = "NEW"
    let app = makeApp()
    func suggest(_ c: SugContext) -> [Sug] {
        guard let cur = c.history.last else { return [] }
        // A chord the key's palette cannot reach (E major in C) is what the player gets by authoring it directly:
        // a ChordRef rooted on it. The engine then treats it as the I of its own key — suggestions are relative to THAT chord.
        let ref = refFor(cur, preferScale: c.scale)
            ?? ChordRef(root: cur.pc, scale: cur.q == "min" ? "Minor" : "Major", degree: 0, variation: nil, label: "")
        app.chordHistory = c.history.dropLast().map { h in
            refFor(h, preferScale: c.scale) ?? ChordRef(root: h.pc, scale: h.q == "min" ? "Minor" : "Major", degree: 0, variation: nil, label: "") }
        return app.computeSuggestions(from: ref).map { s in
            Sug(chord: rcOf(ChordRef(root: s.root ?? ref.root, scale: s.scale, degree: s.degree, variation: nil, label: s.label)), role: s.label)
        }
    }
    /// Raw ref-level access (scale/degree preserved) for audits.
    func raw(_ ref: ChordRef) -> [SuggestedChord] { app.chordHistory = []; return app.computeSuggestions(from: ref) }
}

// ---- role classification (shared, conceptual labels — not UI) ----
func roleOf(anchor: RC, cand: RC, minorKey: Bool) -> String {
    let dia = diatonicTriads(minorKey: minorKey)
    let tonicPC = 0
    let anchorIsDom = anchor.pc == 7 || anchor.pc == 11 || (anchor.pc == 2 && anchor.q == "dim")
    if cand.pc == tonicPC && ((minorKey && cand.q == "min") || (!minorKey && cand.q == "maj")) {
        return anchorIsDom ? "CADENCE" : "HOME"
    }
    if !dia.contains(cand) {
        if cand.q == "maj", dia.contains(where: { $0.pc == mod12(cand.pc - 7) && $0.pc != 0 }) { return "SECONDARY" }
        let borrowed = diatonicTriads(minorKey: !minorKey)
        return borrowed.contains(cand) ? "BORROWED" : "CHROMATIC"
    }
    if cand.pc == 7 || cand.pc == 11 { return "TENSION" }
    if anchorIsDom && (cand.pc == 9 || cand.pc == 8) { return "DECEPTIVE" }
    if cand.pc == 5 || cand.pc == 2 { return "MOVEMENT" }
    return "SIDE-STEP"
}

func fmt(_ s: [Sug]) -> String { s.map { romanOf($0.chord) + "=" + $0.chord.name }.joined(separator: "  ") }
