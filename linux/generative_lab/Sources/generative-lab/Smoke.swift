import Foundation
@testable import PolyharmoniconInstrument
func smoke() {
    let t0 = Date()
    let r = Rig()
    print("init \(Date().timeIntervalSince(t0) * 1000) ms")
    r.load(Fixtures.fourOnFloor); r.load(Fixtures.bassOstinato); r.load(Fixtures.simpleMelody)
    let t1 = Date(); r.start(); r.run(16 * 100)
    let dt = Date().timeIntervalSince(t1)
    print("1600 ticks \(dt * 1000) ms  (\(dt / 1600 * 1e6) µs/tick) fires \(r.fires.count)")
    let t2 = Date(); for _ in 0..<10 { _ = Rig() }
    print("10 more rigs \(Date().timeIntervalSince(t2) * 1000) ms")
}
