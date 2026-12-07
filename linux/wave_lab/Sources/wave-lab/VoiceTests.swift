import Foundation
import PolyharmoniconCore

func libTable(_ id: Int) -> Wavetable { CuratedWavetables.build().first { $0.id == id }! }

/// Level parity, tuning, sample-rate independence, silence, DC, finite output.
func runVoice(_ rep: Report) {
    rep.line("FULL VOICE (VoicePool, track bus before insert FX)")
    rep.line("")
    rep.line("1. LEVEL PARITY — integrated loudness (LUFS) of a gated note, classic voice vs new voice, same panel (defaults), scan 30 %, velocity 0.8")
    var deltas: [Double] = []
    rep.line(String(format: "%-14@ %8@ %8@ %8@ %8@ | %-6@", "table" as NSString, "MIDI36" as NSString, "MIDI48" as NSString, "MIDI60" as NSString, "MIDI72" as NSString, "mean Δ" as NSString))
    for t in classicLib() {
        var line = String(format: "%-14@", "\(t.id) \(t.name)" as NSString)
        var ds: [Double] = []
        for midi in [36.0, 48, 60, 72] {
            var pc = WPatch(table: t, tableKey: "p\(t.id)"); pc.model = 0
            var pn = pc; pn.model = 2
            let c = renderPool(pc, [NoteEv(at: 0.02, freq: noteHz(midi), len: 1.6)], seconds: 2.0)
            let n = renderPool(pn, [NoteEv(at: 0.02, freq: noteHz(midi), len: 1.6)], seconds: 2.0)
            let a = Int(0.15 * fs), b = Int(1.5 * fs)
            let lc = monoLufs(Array(c[a..<b])), ln = monoLufs(Array(n[a..<b]))
            ds.append(ln - lc); line += String(format: " %+7.1f", ln - lc)
        }
        let m = ds.reduce(0, +) / Double(ds.count)
        deltas.append(m)
        rep.line(line + String(format: " | %+6.1f", m))
    }
    rep.line(String(format: "   mean Δ over all tables/notes: %+.2f dB (new − classic) at outGain %.2f; per-table spread (σ) %.2f dB",
                    deltas.reduce(0, +) / Double(deltas.count), WaveVoice.outGain,
                    (deltas.map { pow($0 - deltas.reduce(0, +) / Double(deltas.count), 2) }.reduce(0, +) / Double(deltas.count)).squareRoot()))

    rep.line("")
    rep.line("2. TUNING and sample-rate independence (new voice, Classic Sine, filter open, scan 0, unison off): F0 error in cents")
    var sine = WPatch(table: libTable(1), tableKey: "sine"); sine.unison = 0; sine.scan1 = 0; sine.scan2 = 0
    sine.o1.cut = 100; sine.o2.cut = 100
    for sr in [44100.0, 48000.0, 96000.0] {
        var line = String(format: "   %6.0f Hz:", sr)
        for midi in [24.0, 45, 69, 93, 105] {
            let f = noteHz(midi)
            let x = renderPool(sine, [NoteEv(at: 0.02, freq: f, len: 1.6)], seconds: 1.8, rate: sr)
            let a = Int(0.3 * sr), b = Int(1.4 * sr)
            let got = measureF0(x, from: a, to: b, rate: sr)
            line += String(format: "  MIDI %3.0f %+7.3f¢", midi, 1200 * log2(got / f))
        }
        rep.line(line)
    }
    var classicSine = sine; classicSine.model = 0
    let xc = renderPool(classicSine, [NoteEv(at: 0.02, freq: 440, len: 1.6)], seconds: 1.8)
    let gc = measureF0(xc, from: Int(0.3 * fs), to: Int(1.4 * fs))
    rep.line(String(format: "   (classic voice for reference: MIDI 69 %+.3f¢ — its drift walk wanders ±2 ¢)", 1200 * log2(gc / 440)))

    rep.line("")
    rep.line("3. SILENCE / DC / FINITE")
    let empty = renderPool(sine, [], seconds: 0.5)
    rep.line(String(format: "   no note: max|x| = %g", peak(empty)))
    let gate = renderPool(sine, [NoteEv(at: 0.0, freq: 220, len: 0.3)], seconds: 4.0)
    rep.line(String(format: "   after release (last 0.5 s): max|x| = %g   note peak %.3f", peak(Array(gate[(gate.count - 24000)...])), peak(gate)))
    for t in [1, 2, 7, 12, 13] {
        var p = WPatch(table: libTable(t), tableKey: "p\(t)"); p.scan1 = 0.5; p.scan2 = 0.5
        let x = renderPool(p, [NoteEv(at: 0.0, freq: 110, len: 1.5)], seconds: 1.8)
        let dc = x.reduce(0, +) / Float(x.count)
        rep.line(String(format: "   table %2d: DC %+8.5f (rms %.4f)  non-finite %d", t, Double(dc), rms(x), x.filter { !$0.isFinite }.count))
    }
}

/// FNV-1a hash of the classic voice's raw output bits over a spread of patches (tables 1…16 except BUZZY, which used to be
/// random per launch). Compared against the same render from a core with every WAVE-voice hook removed
/// (`linux/wave_lab/classic_hash_check.sh`): equal hashes ⇒ the classic path is bit-identical.
func classicHash() -> String {
    var h: UInt64 = 0xcbf29ce484222325
    func mix(_ x: [Float]) { for v in x { h = (h ^ UInt64(v.bitPattern)) &* 0x100000001b3 } }
    for t in classicLib() where t.id != 7 {
        for (un, mo, sc) in [(0.0, 0.0, 0.2), (0.5, 0.6, 0.45), (1.0, -0.8, 0.9)] {
            var p = WPatch(table: t, tableKey: "h\(t.id)"); p.model = 0
            p.unison = un; p.motion = mo; p.motionHz = 2.5; p.scan1 = sc; p.scan2 = 1 - sc; p.morph = 0.4
            mix(renderPool(p, [NoteEv(at: 0.0, freq: noteHz(36), len: 0.4), NoteEv(at: 0.2, freq: noteHz(60), level: 0.5, len: 0.3),
                               NoteEv(at: 0.35, freq: noteHz(84), level: 1.0, len: nil)], seconds: 0.9))
        }
    }
    return String(h, radix: 16)
}

/// Top register through the whole voice (filter wide open): inharmonic (alias) energy and brightness, classic vs new.
func runHighNotes(_ rep: Report) {
    rep.line("")
    rep.line("4. HIGH NOTES through the voice (filter open, unison off, velocity 0.9): inharmonic energy (dB re total) and share of energy above 6 kHz (dB re total)")
    rep.line(String(format: "%-14@ %-5@ | %22@ | %22@", "table" as NSString, "MIDI" as NSString, "CLASSIC alias / >6k" as NSString, "FLOW alias / >6k" as NSString))
    for tid in [13, 2, 15, 23, 25] {
        let t = libTable(tid)
        for midi in [72.0, 84, 96, 108] {
            var cells: [String] = []
            for model in [0, 2] {
                var p = WPatch(table: t, tableKey: "hi\(tid)"); p.model = model
                p.unison = 0; p.scan1 = 0.55; p.scan2 = 0.55; p.o1.cut = 100; p.o2.cut = 100; p.o1.res = 0; p.o2.res = 0; p.env = 50
                p.o1.att = 0; p.o2.att = 0; p.o1.sus = 100; p.o2.sus = 100
                let f = noteHz(midi)
                let x = renderPool(p, [NoteEv(at: 0, freq: f, level: 0.9, len: 1.2)], seconds: 1.4)
                let a = Int(0.3 * fs), b = a + 16384
                let ia = inharmonicity(x, f0: f, from: a, to: b)
                cells.append(String(format: "%6.1f / %6.1f", ia.totalDB, energyAbove(x, 6000, from: a, to: b)))
            }
            rep.line(String(format: "%-14@ %-5.0f | %22@ | %22@", "\(tid) \(t.name)" as NSString, midi, cells[0] as NSString, cells[1] as NSString))
        }
    }
}
