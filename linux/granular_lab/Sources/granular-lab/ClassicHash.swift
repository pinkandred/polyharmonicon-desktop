import Foundation
import PolyharmoniconCore

/// Renders a spread of CLASSIC granular patches (texture clouds with feedback and scatter, melodic notes, live source) through
/// the shipped Grainer and hashes every output bit. classic_hash_check.sh compares this against a core with the QUANTA hooks removed.
func classicHash() -> String {
    var h: UInt64 = 0xcbf29ce484222325
    func feed(_ x: [Float]) { for v in x { h = (h ^ UInt64(v.bitPattern)) &* 0x100000001b3 } }
    let mats = [Materials.pad(), Materials.drums(), Materials.vowel()]
    var rnd = LCG(77)
    for (k, m) in mats.enumerated() {
        for variant in 0..<6 {
            let rig = ClassicRig(m)
            var c = GranularConfig(); c.active = true
            c.density = 20 + rnd.next() * 600; c.grainSize = 0.01 + rnd.next() * 0.3; c.jitter = rnd.next(); c.width = rnd.next()
            c.feedback = variant % 2 == 0 ? 0 : rnd.next() * 0.8; c.pitchRand = rnd.next() * 7; c.scatterMode = variant % 5
            c.keyIvals = [3, 7, -5, 12]; c.spray = rnd.next() * 0.4; c.rate = variant == 3 ? 0.5 : 0; c.window = rnd.next(); c.filterScatter = rnd.next() * 0.6
            c.mode = variant % 3; c.reverse = variant == 5; c.scrub = rnd.next()
            if variant < 3 {   // texture personality: gate-driven
                rig.g.handleGate(action: 1, sampleRate: fs)
                feed(rig.render(c, notes: [], frames: 48000).l)
                rig.g.handleGate(action: 0, sampleRate: fs)
                feed(rig.render(c, notes: [], frames: 20000).r)
            } else {           // melodic synth personality
                c.synthMode = true; c.synA = 0.01; c.synD = 0.2; c.synS = 0.6; c.synR = 0.3
                var notes: [NoteEv] = []
                for i in 0..<8 { notes.append(NoteEv(at: i * 3000, ratio: pow(2, Double(i % 5 - 2) / 6), level: 0.5 + 0.1 * Double(i % 4), gate: i + 1, offAt: i * 3000 + 9000)) }
                let o = rig.render(c, notes: notes, frames: 60000)
                feed(o.l); feed(o.r)
            }
        }
        _ = k
    }
    return String(h, radix: 16)
}
