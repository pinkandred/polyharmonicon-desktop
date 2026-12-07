import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

func timeIt(_ n: Int, _ f: () -> Void) -> Double {
    let t0 = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<n { f() }
    return Double(DispatchTime.now().uptimeNanoseconds - t0) / Double(n) / 1000   // microseconds per call
}

func runBench() {
    print("##### CPU / COMPLEXITY (microseconds per call, this build) #####")
    let cur = CurrentEngine(), prop = FourVoices()
    let ctx = SugContext(history: [c(0), c(9, "min"), c(5)], minorKey: false, scale: "Major")
    let ref = ChordRef(root: 0, scale: "Major", degree: 3, variation: nil, label: "IV")
    _ = cur.suggest(ctx); _ = prop.suggest(ctx)
    print("  CURRENT  computeSuggestions(from:)         \(String(format: "%.1f", timeIt(2000) { _ = cur.raw(ref) })) µs")
    print("  PROPOSED suggest (24-chord universe, 4 slots+3 fills) \(String(format: "%.1f", timeIt(2000) { _ = prop.suggest(ctx) })) µs")
    let sv = SmoothVoicer()
    let prev: Voicing = [48, 52, 55]
    print("  PROPOSED voicer pick (triad)               \(String(format: "%.1f", timeIt(2000) { _ = sv.pick(pcs: [5, 9, 0], rootPC: 5, prev: prev, anchorCenter: 52) })) µs")
    print("  PROPOSED voicer pick (7th chord)           \(String(format: "%.1f", timeIt(2000) { _ = sv.pick(pcs: [5, 9, 0, 4], rootPC: 5, prev: [48, 52, 55, 59], anchorCenter: 54) })) µs")
    let app = makeApp(); app.trackTypes[0] = "melodic"; app.follow[0] = true
    let ch = ChordRef(root: 0, scale: "Major", degree: 3, variation: nil, label: "IV")
    app.registerChord(source: 8, ref: ch, freqs: app.chordFreqsFor(ch, octaveShift: 0))
    print("  CURRENT  noteFreqFollow SNAP (per note)    \(String(format: "%.2f", timeIt(20000) { _ = app.noteFreqFollow(0, 1, 0) })) µs")
    print("  Budget: one sequencer tick at 120 bpm, 16ths = 125 000 µs; a chord press happens at human rate.")
}
