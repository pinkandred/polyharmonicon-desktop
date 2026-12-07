import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

/// reset the shared rig, load a fixture, apply a configuration, start the transport
@discardableResult
func setup(_ f: Fixture, bpm: Int = 120, _ cfg: (AppState) -> Void = { _ in }) -> Rig {
    let r = sharedRig
    r.reset(root: f.root, scale: f.scale, bpm: bpm)
    r.load(f)
    cfg(r.app)
    r.start()
    return r
}

func header(_ s: String) { print("\n== \(s) ==") }

func fixtureTrack(_ f: Fixture) -> (track: Int, phrase: Phrase) { f.tracks[0] }

/// mean of a Diff field over trials
struct DiffAcc {
    var rows: [Diff] = []
    mutating func add(_ d: Diff) { rows.append(d) }
    func avg(_ k: KeyPath<Diff, Double>) -> Double { mean(rows.map { $0[keyPath: k] }.filter { $0.isFinite }) }
    func line() -> String {
        "onKept \(f2(avg(\.onsetKept))) onAdd \(f2(avg(\.onsetAdded))) noteKept \(f2(avg(\.noteKept))) rhythmEd \(f2(avg(\.rhythmEdit))) dens× \(f2(avg(\.densityRatio))) syncΔ \(f2(avg(\.syncDelta))) contour \(f2(avg(\.contour))) pcΔ \(f2(avg(\.pcDist))) regΔ \(f2(avg(\.registerShift))) ivΔ \(f2(avg(\.intervalDist)))"
    }
}
