import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

/// A deterministic musical fixture: a chord sequence in a key frame (tonic = C, pc 0) plus the harmonic language it belongs to.
struct Fixture {
    var name: String
    var language: String
    var scale: String                       // the global scale the track is in (Major, Minor, Dorian, ...)
    var chords: [(RC, String?)]             // (tonic-relative chord, variation)
    var note: String = ""
    func refs() -> [ChordRef] {
        chords.map { (rc, v) in
            let r = refFor(rc, preferScale: scale)
                ?? ChordRef(root: rc.pc, scale: rc.q == "min" ? "Minor" : "Major", degree: 0, variation: nil, label: "")
            return ChordRef(root: r.root, scale: r.scale, degree: r.degree, variation: v, label: "", hold: 0)
        }
    }
}

func seq(_ xs: [(Int, String)], v: String? = nil) -> [(RC, String?)] { xs.map { (RC(pc: $0.0, q: $0.1), v) } }

let fixtures: [Fixture] = [
    Fixture(name: "pop I-V-vi-IV", language: "simple major pop", scale: "Major", chords: seq([(0,"maj"),(7,"maj"),(9,"min"),(5,"maj")])),
    Fixture(name: "pop I-vi-IV-V", language: "simple major pop", scale: "Major", chords: seq([(0,"maj"),(9,"min"),(5,"maj"),(7,"maj")])),
    Fixture(name: "C F G C", language: "simple major pop", scale: "Major", chords: seq([(0,"maj"),(5,"maj"),(7,"maj"),(0,"maj")])),
    Fixture(name: "Dm G C", language: "jazz-influenced ii-V (triads)", scale: "Major", chords: seq([(2,"min"),(7,"maj"),(0,"maj")])),
    Fixture(name: "C E7 Am (secondary dominant)", language: "chromatic / secondary", scale: "Major", chords: seq([(0,"maj"),(4,"maj"),(9,"min")])),
    Fixture(name: "C Bb F C (bVII)", language: "rock / bVII-heavy", scale: "Major", chords: seq([(0,"maj"),(10,"maj"),(5,"maj"),(0,"maj")])),
    Fixture(name: "C Ab Eb Bb (flat side)", language: "rock / bVII-heavy", scale: "Major", chords: seq([(0,"maj"),(8,"maj"),(3,"maj"),(10,"maj")])),
    Fixture(name: "Cm Ab Eb Bb", language: "minor", scale: "Minor", chords: seq([(0,"min"),(8,"maj"),(3,"maj"),(10,"maj")])),
    Fixture(name: "Cm Fm G Cm (harmonic-minor V)", language: "minor", scale: "Minor", chords: seq([(0,"min"),(5,"min"),(7,"maj"),(0,"min")])),
    Fixture(name: "Dorian Cm F Cm F", language: "modal", scale: "Dorian", chords: seq([(0,"min"),(5,"maj"),(0,"min"),(5,"maj")])),
    Fixture(name: "Mixolydian C Bb F C", language: "modal", scale: "Mixolydian", chords: seq([(0,"maj"),(10,"maj"),(5,"maj"),(0,"maj")])),
    Fixture(name: "Lydian C D C D", language: "modal", scale: "Lydian", chords: seq([(0,"maj"),(2,"maj"),(0,"maj"),(2,"maj")])),
    Fixture(name: "soul Cmaj7 Am7 Dm7 G7", language: "soul / R&B extended", scale: "Major",
            chords: [(RC(pc:0,q:"maj"),"7th"),(RC(pc:9,q:"min"),"7th"),(RC(pc:2,q:"min"),"7th"),(RC(pc:7,q:"maj"),"7th")]),
    Fixture(name: "soul Fmaj7 Em7 Dm7 Cmaj7", language: "soul / R&B extended", scale: "Major",
            chords: [(RC(pc:5,q:"maj"),"7th"),(RC(pc:4,q:"min"),"7th"),(RC(pc:2,q:"min"),"7th"),(RC(pc:0,q:"maj"),"7th")]),
    Fixture(name: "jazz Dm7 G7 Cmaj7 Cmaj7", language: "jazz-influenced ii-V-I", scale: "Major",
            chords: [(RC(pc:2,q:"min"),"7th"),(RC(pc:7,q:"maj"),"7th"),(RC(pc:0,q:"maj"),"7th"),(RC(pc:0,q:"maj"),"7th")]),
    Fixture(name: "jazz Em7 A7 Dm7 G7 Cmaj7 (iii-VI-ii-V-I)", language: "jazz-influenced ii-V-I", scale: "Major",
            chords: [(RC(pc:4,q:"min"),"7th"),(RC(pc:9,q:"maj"),"7th"),(RC(pc:2,q:"min"),"7th"),(RC(pc:7,q:"maj"),"7th"),(RC(pc:0,q:"maj"),"7th")]),
    Fixture(name: "chromatic mediants C E Ab C", language: "chromatic mediants", scale: "Major", chords: seq([(0,"maj"),(4,"maj"),(8,"maj"),(0,"maj")])),
    Fixture(name: "chromatic mediants C Eb Gb(F#) A", language: "chromatic mediants", scale: "Major", chords: seq([(0,"maj"),(3,"maj"),(6,"maj"),(9,"maj")])),
    Fixture(name: "drone Dm C Dm Bb", language: "drone / modal", scale: "Dorian", chords: seq([(2,"min"),(0,"maj"),(2,"min"),(10,"maj")])),
    Fixture(name: "strange C F# Eb A Db", language: "deliberately strange", scale: "Major", chords: seq([(0,"maj"),(6,"maj"),(3,"maj"),(9,"maj"),(1,"maj")])),
    Fixture(name: "strange C Db Dm Ebm E", language: "deliberately strange", scale: "Major", chords: seq([(0,"maj"),(1,"maj"),(2,"min"),(3,"min"),(4,"maj")])),
]
