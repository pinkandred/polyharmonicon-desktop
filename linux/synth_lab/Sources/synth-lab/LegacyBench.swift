import Foundation
import PolyharmoniconCore

/// Cost of the legacy SUB chain per output sample: table oscillator + input softSat + inline sp_moogladder (2x,
/// 7 tanh per inner step) + VCA softSat — exactly the per-sample work of renderVoiceChainStandalone.
func legacyChainCost() -> Double {
    var sub = SubState()
    var p = SubOscParams(); p.type = 0; p.cutoff = 0.4; p.resonance = 0.3
    sub.p = p; sub.freq = 110; sub.curSR = 48000
    let n = 1_000_000
    var acc: Float = 0
    let t0 = Date()
    var i = 0
    while i < n {
        sub.ladderCoeffs(cutoff: 2000 + Double(i & 1023), res: 0.3, sr: 48000, frames: 256)
        for _ in 0..<256 {
            let o = softSat(Float(sub.renderCustomOscSample(curSR: 48000)), 1.25)
            acc += softSat(sub.ladderTick(o) * 0.7, 1.1)
        }
        i += 256
    }
    let dt = Date().timeIntervalSince(t0)
    if acc.isNaN { print("nan") }
    return dt / Double(n) * 1e9
}
