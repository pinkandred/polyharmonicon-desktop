import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

// Listening renders: a tiny additive synth (pad for chords, pluck for the following line) + Standard MIDI Files.
// The synth is deliberately plain so the ear judges HARMONY and LINE, not sound design.

struct NoteEv { var start: Double; var dur: Double; var midi: Int; var vel: Double; var pad: Bool }   // beats

final class WavMix {
    let sr = 44100
    var buf: [Float] = []
    func ensure(_ n: Int) { if buf.count < n { buf += [Float](repeating: 0, count: n - buf.count) } }
    func render(_ evs: [NoteEv], bpm: Double, at offsetSec: Double) {
        let spb = 60.0 / bpm
        for e in evs {
            let f = 440 * pow(2.0, Double(e.midi - 69) / 12)
            let t0 = Int((offsetSec + e.start * spb) * Double(sr))
            let len = Int((e.dur * spb + (e.pad ? 0.35 : 0.2)) * Double(sr))
            ensure(t0 + len + 1)
            let att = e.pad ? 0.04 : 0.004, rel = e.pad ? 0.3 : 0.15
            let hold = e.dur * spb
            var ph1 = 0.0, ph2 = 0.0, ph3 = 0.0
            let d = e.pad ? 1.0006 : 1.0
            for i in 0..<len {
                let t = Double(i) / Double(sr)
                var env: Double
                if e.pad {
                    env = min(1, t / att) * (t < hold ? 1 : max(0, 1 - (t - hold) / rel))
                } else {
                    env = min(1, t / att) * exp(-t * 5.5) * (t < hold ? 1 : max(0, 1 - (t - hold) / rel))
                }
                ph1 += 2 * .pi * f / Double(sr); ph2 += 2 * .pi * f * d / Double(sr); ph3 += 2 * .pi * f * 2 / Double(sr)
                var s: Double
                if e.pad { s = 0.5 * sin(ph1) + 0.3 * sin(ph2) + 0.12 * sin(ph3) + 0.08 * sin(ph1 * 3) }
                else { s = 0.55 * sin(ph1) + 0.25 * sin(ph3) + 0.2 * sin(ph1 * 3) * exp(-t * 14) }
                buf[t0 + i] += Float(s * env * e.vel * (e.pad ? 0.16 : 0.34))
            }
        }
    }
    func silence(_ sec: Double) { ensure(buf.count + Int(sec * Double(sr))) }
    func write(_ path: String) {
        var peak: Float = 0.0001; for x in buf { peak = max(peak, abs(x)) }
        let g = 0.7 / peak
        var data = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        let n = buf.count
        data.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + n * 4)); data.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(2); u32(UInt32(sr)); u32(UInt32(sr * 4)); u16(4); u16(16)
        data.append("data".data(using: .ascii)!); u32(UInt32(n * 4))
        for x in buf { let v = Int16(max(-32767, min(32767, Double(x * g) * 32767))); u16(UInt16(bitPattern: v)); u16(UInt16(bitPattern: v)) }
        try? data.write(to: URL(fileURLWithPath: path))
    }
}

/// Minimal SMF type 1: tempo track + one track per `tracks` entry.
func writeMIDI(_ path: String, bpm: Double, tracks: [(name: String, events: [NoteEv])]) {
    let ppq = 480
    func vlq(_ v: Int) -> [UInt8] { var b = [UInt8(v & 0x7f)]; var x = v >> 7; while x > 0 { b.insert(UInt8((x & 0x7f) | 0x80), at: 0); x >>= 7 }; return b }
    func chunk(_ id: String, _ body: [UInt8]) -> [UInt8] {
        var o = Array(id.utf8); let n = body.count
        o += [UInt8(n >> 24 & 255), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)]; return o + body
    }
    var out: [UInt8] = []
    out += chunk("MThd", [0, 1, UInt8((tracks.count + 1) >> 8), UInt8((tracks.count + 1) & 255), UInt8(ppq >> 8), UInt8(ppq & 255)])
    let us = Int(60_000_000 / bpm)
    var t0: [UInt8] = vlq(0) + [0xFF, 0x51, 0x03, UInt8(us >> 16 & 255), UInt8(us >> 8 & 255), UInt8(us & 255)]
    t0 += vlq(0) + [0xFF, 0x2F, 0x00]
    out += chunk("MTrk", t0)
    for (ti, tr) in tracks.enumerated() {
        var ev: [(Int, [UInt8])] = []
        for e in tr.events {
            let on = Int(e.start * Double(ppq)), off = Int((e.start + e.dur) * Double(ppq))
            let ch = UInt8(ti & 15)
            ev.append((on, [0x90 | ch, UInt8(e.midi), UInt8(max(1, min(127, e.vel * 100)))]))
            ev.append((off, [0x80 | ch, UInt8(e.midi), 0]))
        }
        ev.sort { $0.0 < $1.0 || ($0.0 == $1.0 && $0.1[0] & 0xF0 == 0x80 && $1.1[0] & 0xF0 == 0x90) }
        var body: [UInt8] = vlq(0) + [0xFF, 0x03, UInt8(tr.name.utf8.count)] + Array(tr.name.utf8)
        var last = 0
        for (t, bytes) in ev { body += vlq(t - last) + bytes; last = t }
        body += vlq(0) + [0xFF, 0x2F, 0x00]
        out += chunk("MTrk", body)
    }
    try? Data(out).write(to: URL(fileURLWithPath: path))
}

func chordEvents(_ vs: [Voicing], barsPer: Double = 1) -> [NoteEv] {
    vs.enumerated().flatMap { i, v in v.map { NoteEv(start: Double(i) * 4 * barsPer, dur: 3.9 * barsPer, midi: $0, vel: 0.8, pad: true) } }
}
func lineEvents(_ out: [Int], perChord: Int) -> [NoteEv] {
    let stepBeats = 4.0 / Double(perChord)
    return out.enumerated().map { i, m in NoteEv(start: Double(i) * stepBeats, dur: stepBeats * 0.9, midi: m + 12, vel: 0.85, pad: false) }
}

func renderListening(into dir: String) {
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let app = makeApp()
    let bpm = 84.0
    // 1. voicing comparisons: chords only
    var readme = "POLYHARMONICON — CHORD + FOLLOW listening tests (lab renders, plain additive synth; not the instrument's voices)\n\n"
    readme += "VOICING files: each file plays the same progression three times, 1 s apart: (1) plain — what the instrument plays with SMOOTH off, root position stacked;\n"
    readme += "(2) SMOOTH — the production voice-leading, real code; (3) PROPOSED — assignment-cost voicer. Listen for: does it feel like one connected hand, and does the bass still say the chord?\n\n"
    let voiceFx = ["pop I-V-vi-IV", "C Bb F C (bVII)", "C Ab Eb Bb (flat side)", "soul Cmaj7 Am7 Dm7 G7", "jazz Em7 A7 Dm7 G7 Cmaj7 (iii-VI-ii-V-I)", "chromatic mediants C E Ab C", "strange C F# Eb A Db"]
    for (n, name) in voiceFx.enumerated() {
        guard let fx = fixtures.first(where: { $0.name == name }) else { continue }
        app.scale = fx.scale
        let refs = fx.refs()
        let rootPCs = refs.map { degreePC(root: $0.root, scale: $0.scale, degree: $0.degree) }
        let pcsList = refs.map { r in Array(Set(app.chordFreqsFor(r, octaveShift: 0).map { mod12(midiOf($0)) })) }
        let plain = refs.map { plainVoicing(app, $0) }
        let rs = RealSmooth(); rs.app.scale = fx.scale
        let smooth = refs.map { rs.voice($0) }
        let anchor = plain.map { Double($0.reduce(0, +)) / Double($0.count) }.reduce(0, +) / Double(plain.count)
        var prop: [Voicing] = []
        let sv = SmoothVoicer()
        for i in 0..<refs.count { prop.append(sv.pick(pcs: pcsList[i], rootPC: rootPCs[i], prev: prop.last, anchorCenter: anchor)) }
        let mix = WavMix(); var t = 0.0
        let spb = 60.0 / bpm
        for vs in [plain, smooth, prop] {
            mix.render(chordEvents(vs), bpm: bpm, at: t); t += Double(vs.count) * 4 * spb + 1.0
        }
        mix.silence(0.5)
        let base = String(format: "voicing_%02d_%@", n + 1, name.replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: ""))
        mix.write("\(dir)/\(base).wav")
        writeMIDI("\(dir)/\(base).mid", bpm: bpm, tracks: [("plain", chordEvents(plain)), ("SMOOTH", chordEvents(smooth).map { var e = $0; e.start += Double(plain.count) * 4 + 1; return e }),
                  ("PROPOSED", chordEvents(prop).map { var e = $0; e.start += Double(plain.count + smooth.count) * 4 + 2; return e })])
        readme += "  \(base).wav   \(name)   [\(fx.language)]\n"
    }
    // 2. FOLLOW files
    readme += "\nFOLLOW files: SMOOTH chords underneath; the line (an octave up) plays the SAME pattern five times, 1 s apart:\n"
    readme += "(1) source — FOLLOW off, the pattern untouched in the key; (2) SNAP — production (modal result of its coin flips); (3) TRANSPOSE — production;\n"
    readme += "(4) SNAP-PASS — proposed deterministic snap that lets weak-beat stepwise passing tones through; (5) TRANS-FOLD — proposed: TRANSPOSE, but each chord's line stays in the nearest register.\n\n"
    let followCases: [(String, String)] = [("pop I-V-vi-IV", "melody"), ("pop I-V-vi-IV", "arp up"), ("pop I-V-vi-IV", "bass"), ("C Ab Eb Bb (flat side)", "melody"),
        ("C E7 Am (secondary dominant)", "arp up"), ("chromatic mediants C E Ab C", "melody"), ("jazz Em7 A7 Dm7 G7 Cmaj7 (iii-VI-ii-V-I)", "melody"),
        ("soul Cmaj7 Am7 Dm7 G7", "arp up"), ("strange C F# Eb A Db", "melody"), ("Dorian Cm F Cm F", "melody")]
    for (n, (name, pname)) in followCases.enumerated() {
        guard let fx = fixtures.first(where: { $0.name == name }), let pat = linePatterns.first(where: { $0.name == pname }) else { continue }
        app.scale = fx.scale
        let refs = fx.refs()
        let rs = RealSmooth(); rs.app.scale = fx.scale
        let chords = refs.map { rs.voice($0) }
        let src = realFollowRun(app: app, fx: fx, pat: pat, mode: 0)
        let variants: [(String, [Int])] = [("source", src.src), ("SNAP", src.out), ("TRANSPOSE", realFollowRun(app: app, fx: fx, pat: pat, mode: 1).out),
                                           ("SNAP-PASS", proposedSnapPass(app: app, fx: fx, pat: pat).out), ("TRANS-FOLD", proposedTransposeFold(app: app, fx: fx, pat: pat).out)]
        let mix = WavMix(); var t = 0.0; let spb = 60.0 / bpm
        var tracks: [(String, [NoteEv])] = [("chords", chordEvents(chords))]
        for (vi, (vn, line)) in variants.enumerated() {
            mix.render(chordEvents(chords), bpm: bpm, at: t)
            let le = lineEvents(line, perChord: pat.steps.count)
            mix.render(le, bpm: bpm, at: t)
            tracks.append((vn, le.map { var e = $0; e.start += Double(vi) * (Double(chords.count) * 4 + 1.0 / spb); return e }))
            t += Double(chords.count) * 4 * spb + 1.0
        }
        mix.silence(0.5)
        let base = String(format: "follow_%02d_%@_%@", n + 1, name.replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: ""), pname.replacingOccurrences(of: " ", with: "_"))
        mix.write("\(dir)/\(base).wav")
        writeMIDI("\(dir)/\(base).mid", bpm: bpm, tracks: tracks.map { ($0.0, $0.1) })
        readme += "  \(base).wav   \(name) × \(pname)   [\(fx.language)]\n"
    }
    // 3. suggestion audition files
    readme += "\nSUGGESTION files: the history plays, then each suggested chord in turn (one bar each), CURRENT row first, then PROPOSED row; chords are voiced by the proposed\n"
    readme += "voicer so you hear the HARMONY, not the voicing. Row order is pad order (CURRENT: its rank; PROPOSED: SAFE / MOVING / COLOUR / SURPRISE / then fills).\n\n"
    let cur = CurrentEngine(), prop = FourVoices()
    let sugCases: [(String, [RC], String)] = [
        ("C", [c(0)], "Major"), ("C_F", [c(0), c(5)], "Major"), ("C_Am_F", [c(0), c(9, "min"), c(5)], "Major"), ("Dm_G", [c(2, "min"), c(7)], "Major"),
        ("C_Bb", [c(0), c(10)], "Major"), ("C_Ab_Eb_Bb", [c(0), c(8), c(3), c(10)], "Major"), ("Cm_Ab_Eb_Bb", [c(0, "min"), c(8), c(3), c(10)], "Minor"),
        ("Cm", [c(0, "min")], "Minor")]
    for (n, (nm, hist, sc)) in sugCases.enumerated() {
        let ctx = SugContext(history: hist, minorKey: minorLikeScales.contains(sc), scale: sc)
        let mix = WavMix(); let spb = 60.0 / bpm
        let sv = SmoothVoicer()
        func voice(_ chords: [RC], from prev: Voicing?) -> [Voicing] {
            var out: [Voicing] = []
            var p = prev
            for ch in chords { let v = sv.pick(pcs: rcPCs(ch), rootPC: ch.pc, prev: p, anchorCenter: 52); out.append(v); p = v }
            return out
        }
        let hv = voice(hist, from: nil)
        var t = 0.0
        mix.render(chordEvents(hv), bpm: bpm, at: t); t += Double(hv.count) * 4 * spb + 0.8
        var tracks: [(String, [NoteEv])] = []
        var sections = ""
        for (label, sugs) in [("CURRENT", cur.suggest(ctx)), ("PROPOSED", prop.suggest(ctx))] {
            sections += "\(label): \(sugs.map { ($0.role.isEmpty ? "" : $0.role + " ") + $0.chord.name }.joined(separator: ", "))   "
            for s in sugs {
                let v = voice([s.chord], from: hv.last)
                mix.render(chordEvents(v), bpm: bpm, at: t); t += 4 * spb + 0.15
            }
            t += 1.2
        }
        mix.silence(0.5)
        let base = String(format: "suggest_%02d_%@", n + 1, nm)
        mix.write("\(dir)/\(base).wav")
        tracks.append(("history", chordEvents(hv)))
        readme += "  \(base).wav   history \(hist.map(\.name).joined(separator: " → "))   \(sections)\n"
    }
    try? readme.write(toFile: "\(dir)/LISTENING_README.txt", atomically: true, encoding: .utf8)
    print("rendered into \(dir)")
}
