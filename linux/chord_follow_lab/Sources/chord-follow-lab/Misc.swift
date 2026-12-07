import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

/// Does SMOOTH override a chord's own variation (Inv1/Inv2/Bass/Ext)? Run the real code and look.
func runVariationProbe() {
    print("##### SMOOTH vs explicit variations (real voiceChordRefPlayback) #####")
    for v in [nil, "Inv1", "Inv2", "Bass", "7th", "sus4", "add9", "Ext"] {
        let rs = RealSmooth()
        let a = ChordRef(root: 0, scale: "Major", degree: 0, variation: nil, label: "I")
        let b = ChordRef(root: 0, scale: "Major", degree: 3, variation: v, label: "IV")
        let first = rs.voice(a)
        let second = rs.voice(b)
        let plain = makeApp().chordFreqsFor(b, octaveShift: 0).sorted().map(midiOf)
        print("  IV variation \(pad(v ?? "none", 5)): authored voicing \(fmtV(plain))   with SMOOTH after I (\(fmtV(first))) -> \(fmtV(second))")
    }
    print("\n  Same, but the IV chord is the FIRST chord (no history): SMOOTH leaves the authored voicing as written")
    for v in ["Inv1", "Bass"] {
        let rs = RealSmooth()
        let b = ChordRef(root: 0, scale: "Major", degree: 3, variation: v, label: "IV")
        print("    \(v): \(fmtV(rs.voice(b)))")
    }
}
