import Foundation
import PolyharmoniconCore

// Full-voice measurements through the instrument's real VoicePool (scheduler, voice allocation, both models),
// captured from the track bus before insert FX.

/// The panel knobs of one SUB oscillator (0…100), as AppState stores them (OscParams).
struct Knobs {
    var wave = 0.0, oct = 50.0, cut = 65.0, res = 20.0, att = 8.0, dec = 55.0, sus = 45.0, rel = 40.0
}

/// Mirror of AppState's SynthEngine.resolve (AppState is not part of the core package).
func resolve(_ o: Knobs, detune: Double) -> SubOscParams {
    var s = SubOscParams()
    s.type = Int(floor(o.wave / 26)) % 4
    s.octMult = pow(2.0, Double(Int(floor(o.oct / 20)) - 2))
    s.detune = detune
    s.cutoff = o.cut / 100; s.resonance = o.res / 100
    s.attack = 0.005 + (o.att / 100) * 0.5
    s.decay = 0.05 + (o.dec / 100) * 1.5
    s.sustain = o.sus / 100
    s.release = 0.05 + (o.rel / 100) * 2
    return s
}

struct Patch {
    var o1 = Knobs(), o2 = Knobs(wave: 30, oct: 50, cut: 50, res: 25)
    var morph: Float = 0.5
    var model = 0
    var env = 17.0, fdec = 0.0, velF = 0.0, velA = 100.0      // FILT page
    var drive = 0.5, detune = 0.0                             // analog only
    func params() -> (SubOscParams, SubOscParams) {
        var a = resolve(o1, detune: 1.0), b = resolve(o2, detune: model == 1 ? 1.0 : 1.01)
        let envOct = (env - 50) / 50 * 5
        let fOct = abs(envOct) < 0.1 ? 0 : envOct
        let fDec = fdec < 2 ? -1.0 : 0.05 + fdec / 100 * 3
        for i in 0..<2 {
            var s = i == 0 ? a : b
            s.fenvOct = fOct; s.fenvDecay = fDec; s.velToFilt = velF / 100; s.velToAmp = velA / 100
            s.voiceModel = model; s.drive = drive; s.vcoDetune = detune
            if i == 0 { a = s } else { b = s }
        }
        return (a, b)
    }
}

struct NoteEv { var at: Double; var freq: Double; var level: Double = 0.8; var len: Double? = 0.8; var pan: Float = 0 }

/// Render notes through a fresh VoicePool; returns track 0's pre-FX bus (mono) at 48 kHz.
func renderPool(_ patch: Patch, _ notes: [NoteEv], seconds: Double, block: Int = 256,
                pool existing: VoicePool? = nil, tweak: ((VoicePool, Int) -> Void)? = nil) -> [Float] {
    let pool = existing ?? VoicePool(maxVoices: 16)
    if existing == nil { pool.sampleRate = fs }
    pool.setMorph([Float](repeating: patch.morph, count: 8))
    var out = [Float](); out.reserveCapacity(Int(seconds * fs) + block)
    pool.labPreFXTap = { t, bus in if t == 0 { out.append(contentsOf: bus) } }
    let (p1, p2) = patch.params()
    let start = pool.sampleTime()
    var gid = 1000
    for n in notes {
        gid += 1
        let r = TriggerReq(freq: n.freq, level: n.level, track: 0, p1: p1, p2: p2, gateId: n.len == nil ? 0 : gid, pan: n.pan)
        pool.schedule(.trig(r), at: start + Int64(n.at * fs))
        if let l = n.len { pool.schedule(.off(gid), at: start + Int64((n.at + l) * fs)) }
    }
    var l = [Float](repeating: 0, count: block), r = [Float](repeating: 0, count: block)
    let blocks = Int(seconds * fs) / block
    for b in 0..<blocks {
        tweak?(pool, b)
        pool.render(left: &l, right: &r, frames: block)
    }
    pool.labPreFXTap = nil
    return out
}

func centroid(_ x: [Float], from a: Int, to b: Int) -> Double {
    let ps = powerSpectrum(x, from: a, to: b, n: 8192)
    var num = 0.0, den = 0.0
    for k in 1..<ps.count { let f = Double(k) * fs / 8192; num += f * ps[k]; den += ps[k] }
    return num / max(den, 1e-30)
}

/// Share of the energy above `hz` (dB re total): "air" / brightness that the centroid (fundamental-dominated) hides.
func energyAbove(_ x: [Float], _ hz: Double, from a: Int, to b: Int) -> Double {
    let ps = powerSpectrum(x, from: a, to: b, n: 8192)
    var hi = 0.0, all = 0.0
    for k in 1..<ps.count { all += ps[k]; if Double(k) * fs / 8192 >= hz { hi += ps[k] } }
    return 10 * log10(max(hi, 1e-30) / max(all, 1e-30))
}

func noteHz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

func classicDefault() -> Patch { Patch() }
/// A fresh track's SUB patch: the ANALOG voice with AppState's new-track defaults (CUT 84/80, DRIVE 40, DETUNE 45).
func analogDefault() -> Patch { var p = Patch(); p.model = 1; p.drive = 0.4; p.detune = 0.45; p.o1.cut = 84; p.o2.cut = 80; p.env = 25; return p }

func runVoiceLab(_ out: String) {
    let rep = Report(out)
    rep.line("FULL VOICE (through VoicePool, pre-insert-FX track bus)")
    rep.line()
    // 1. level / brightness match of the default patch
    rep.line("1. Default patch, one gated note (0.8 s, velocity 0.8): level and brightness")
    for midi in [36.0, 48, 60, 72] {
        let c = renderPool(classicDefault(), [NoteEv(at: 0.05, freq: noteHz(midi))], seconds: 1.4)
        let a = renderPool(analogDefault(), [NoteEv(at: 0.05, freq: noteHz(midi))], seconds: 1.4)
        let s0 = Int(0.1 * fs), s1 = Int(0.8 * fs)
        rep.line(String(format: "   MIDI %2.0f  classic rms %6.1f dBFS peak %6.1f  >2k %6.1f dB >6k %6.1f dB | analog rms %6.1f peak %6.1f  >2k %6.1f dB >6k %6.1f dB | Δrms %+5.1f dB",
                        midi, db(rms(c, s0, s1)), db(peak(c)), energyAbove(c, 2000, from: s0, to: s1), energyAbove(c, 6000, from: s0, to: s1),
                        db(rms(a, s0, s1)), db(peak(a)), energyAbove(a, 2000, from: s0, to: s1), energyAbove(a, 6000, from: s0, to: s1),
                        db(rms(a, s0, s1)) - db(rms(c, s0, s1))))
    }
    rep.line()
    // 2. drive: THD of a sine VCO through an open filter, and loudness, vs DRIVE; one VCO vs the pair
    rep.line("2. DRIVE (mixer level into the ladder): 110 Hz sine VCO, filter at 1.2 kHz (no resonance) and at 400 Hz (RESO 55 %)")
    var driveRows: [[Double]] = []
    for (cut, res) in [(58.0, 0.0), (43.0, 55.0)] {
        rep.line(String(format: "   cutoff knob %.0f (%.0f Hz at C4), RESO %.0f %%", cut, 20 * pow(2, cut / 10), res))
        for d in [0.0, 0.25, 0.5, 0.65, 0.8, 0.9, 1.0] {
            var line = String(format: "     DRIVE %3.0f%%:", d * 100)
            for pair in [false, true] {
                var p = Patch(); p.model = 1; p.drive = d; p.detune = pair ? 0.2 : 0
                p.o1 = Knobs(wave: 80, oct: 50, cut: cut, res: res, att: 0, dec: 0, sus: 100, rel: 10); p.o2 = p.o1
                p.env = 50; p.morph = 0
                let x = renderPool(p, [NoteEv(at: 0.0, freq: 110, level: 1, len: 1.5)], seconds: 1.4)
                let a = Int(0.4 * fs), b = Int(1.3 * fs)
                let h = harmonics(x, f0: 110, count: 10, from: a, to: b)
                var e = 0.0
                for i in 1..<10 { e += h[i] * h[i] }
                let thd = e.squareRoot() / h[0]
                line += String(format: "  %@ THD %6.2f%% H3 %6.1f dB rms %6.1f dBFS", pair ? "pair(2.2¢)" : "1 VCO", thd * 100, db(h[2] / h[0]), db(rms(x, a, b)))
                driveRows.append([cut, res, d, pair ? 1 : 0, thd * 100, db(h[2] / h[0]), db(rms(x, a, b))])
            }
            rep.line(line)
        }
    }
    rep.csv("voice_drive.csv", ["cut", "res", "drive", "pair", "thd_pct", "h3_db", "rms_dbfs"], driveRows)
    rep.line()
    // 3. envelopes: amplitude contour, classic vs analog, same knobs
    rep.line("3. Loudness contours (sine VCO, filter open): ATTACK 20 / DECAY 30 / SUSTAIN 40 / RELEASE 30, gate 0.9 s")
    var envRows: [[Double]] = []
    for model in [0, 1] {
        var p = Patch(); p.model = model; p.drive = 0.1; p.morph = 0; p.env = 50
        p.o1 = Knobs(wave: 80, oct: 50, cut: 100, res: 0, att: 20, dec: 30, sus: 40, rel: 30); p.o2 = p.o1
        let x = renderPool(p, [NoteEv(at: 0.0, freq: 440, level: 1, len: 0.9)], seconds: 2.0)
        // envelope follower: peak over 1 ms windows
        let w = 48
        var env: [Double] = []
        var i = 0
        while i + w <= x.count { var m = 0.0; for j in i..<(i + w) { m = max(m, Double(abs(x[j]))) }; env.append(m); i += w }
        let pk = env.max() ?? 1
        for (k, v) in env.enumerated() { envRows.append([Double(model), Double(k) / 1000, v / pk]) }
        let tPeak = Double(env.firstIndex(where: { $0 >= 0.99 * pk }) ?? 0) / 1000
        let sus = env[800] / pk
        let tRel = Double((env[900...].firstIndex(where: { $0 < pk * 0.001 }) ?? env.count) - 900) / 1000
        rep.line(String(format: "   %@: reaches peak at %.0f ms (knob: %.0f ms), level at 0.8 s %.3f (knob 0.40), falls to −60 dB %.0f ms after gate off (knob RELEASE %.0f ms)",
                        model == 0 ? "classic" : "analog ", tPeak * 1000, (0.005 + 0.2 * 0.5) * 1000, sus, tRel * 1000, (0.05 + 0.3 * 2) * 1000))
    }
    rep.csv("voice_envelopes.csv", ["model", "s", "level"], envRows)
    // filter contour curves (octaves), classic (linear-in-octaves then hold) vs analog (RC)
    var fcRows: [[Double]] = []
    var s = SubState(); var q = SubOscParams(); q.attack = 0.005; q.decay = 0.5; q.fenvDecay = -1; s.p = q; s.fenvEff = -3.32
    for i in 0..<1000 {
        let t = Double(i) / 1000
        let classic = -3.32 * min(1, t / 0.5)
        fcRows.append([t, classic, AnalogVoice.contourOct(s, t: t)])
    }
    rep.csv("voice_filter_contour.csv", ["s", "classic_oct", "analog_oct"], fcRows)
    rep.line("   filter contour (ENV −3.3 oct, DECAY 0.5 s): classic travels linearly in octaves and stops at 0.5 s; analog rises over the attack then falls as an RC discharge (fast then slow) — voice_filter_contour.csv")
    rep.line()
    // 4. clicks: sample-to-sample jumps at note boundaries (fast repeated notes, steal)
    rep.line("4. Transitions: 24 fast notes (40 ms apart, 30 ms gates) on a 3-voice-deep chord, 16-voice pool (steals)")
    for model in [0, 1] {
        var p = classicDefault(); p.model = model; p.detune = model == 1 ? 0.45 : 0
        p.o1.att = 0; p.o2.att = 0
        var notes: [NoteEv] = []
        for i in 0..<24 { for c in [0.0, 4, 7] { notes.append(NoteEv(at: 0.02 + Double(i) * 0.04, freq: noteHz(48 + c + Double(i % 5)), level: 0.9, len: 0.03)) } }
        let x = renderPool(p, notes, seconds: 3)
        var jump = 0.0, bad = false
        for i in 1..<x.count { if !x[i].isFinite { bad = true }; jump = max(jump, Double(abs(x[i] - x[i - 1]))) }
        rep.line(String(format: "   %@: max step %.3f (peak %.3f), finite: %@", model == 0 ? "classic" : "analog ", jump, peak(x), bad ? "NO" : "yes"))
    }
    rep.line()
    // 5. extremes
    rep.line("5. Extremes (analog): every corner of CUT/RES/DRIVE/DETUNE × MIDI 12…120 × wave, 0.6 s notes")
    var worstPeak = 0.0, nonFinite = 0, cases = 0, worstDC = 0.0
    for cut in [0.0, 100] { for res in [0.0, 100] { for drive in [0.0, 1] { for det in [0.0, 1] { for wave in [0.0, 30, 60, 80] { for midi in [12.0, 60, 120] {
        var p = Patch(); p.model = 1; p.drive = drive; p.detune = det
        p.o1 = Knobs(wave: wave, oct: 50, cut: cut, res: res, att: 0, dec: 10, sus: 100, rel: 0); p.o2 = p.o1
        let x = renderPool(p, [NoteEv(at: 0, freq: noteHz(midi), level: 1, len: 0.5)], seconds: 0.75)
        cases += 1
        if x.contains(where: { !$0.isFinite }) { nonFinite += 1 }
        worstPeak = max(worstPeak, peak(x))
        var m = 0.0; for i in Int(0.1 * fs)..<Int(0.45 * fs) { m += Double(x[i]) }
        worstDC = max(worstDC, abs(m / (0.35 * fs)))
    } } } } } }
    rep.line(String(format: "   %d cases: non-finite %d, worst peak %.2f (%.1f dBFS), worst DC during the note %.5f", cases, nonFinite, worstPeak, db(worstPeak), worstDC))
    // silence after release, voice freed
    let pool = VoicePool(maxVoices: 16); pool.sampleRate = fs
    let x = renderPool(analogDefault(), [NoteEv(at: 0, freq: 110, level: 1, len: 0.3)], seconds: 3, pool: pool)
    let tailPeak = x[Int(2.5 * fs)...].map { abs($0) }.max() ?? 0
    rep.line(String(format: "   after release: voices active %d, tail peak %.1e (exact zero expected)", pool.labActiveVoices, Double(tailPeak)))
    // NaN injection and recovery
    var a = SubState(), b = SubState()
    let pp = analogDefault().params()
    a.p = pp.0; b.p = pp.1; a.fenvEff = pp.0.fenvOct; b.fenvEff = pp.1.fenvOct
    var card = VoiceCard(seed: 3)
    AnalogVoice.noteOn(&a, &b, card: &card, noteFreq: 110, now: 0, sr: fs, phases: SIMD4(0.1, 0.2, 0.3, 0.4))
    var buf = [Float](repeating: 0, count: 256)
    a.an.s1 = .nan
    let ok1 = buf.withUnsafeMutableBufferPointer { AnalogVoice.render(&a, &b, card: card, weightA: 0.5, weightB: 0.5, elapsed: 0, gated: true, releaseAt: -1, level: 1, pan: 0, sr: fs, frames: 256, mid: $0.baseAddress!, side: nil) }
    buf = [Float](repeating: 0, count: 256)
    _ = buf.withUnsafeMutableBufferPointer { AnalogVoice.render(&a, &b, card: card, weightA: 0.5, weightB: 0.5, elapsed: 256 / fs, gated: true, releaseAt: -1, level: 1, pan: 0, sr: fs, frames: 256, mid: $0.baseAddress!, side: nil) }
    rep.line(String(format: "   NaN injected into a ladder state: block reported reset=%@, next block finite=%@, peak %.3f",
                    ok1 ? "no" : "yes", buf.allSatisfy { $0.isFinite } ? "yes" : "NO", peak(buf)))
    rep.line()
    // 6. drift and beating
    rep.line("6. Movement: one VCO (DETUNE 0) held 28 s — pitch of 0.5 s windows re nominal (cents); two voice slots")
    var driftRows: [[Double]] = []
    for slot in 0..<2 {
        var p = Patch(); p.model = 1; p.detune = 0; p.morph = 0
        p.o1 = Knobs(wave: 80, oct: 50, cut: 100, res: 0, att: 0, dec: 0, sus: 100, rel: 0); p.o2 = p.o1
        let pool = VoicePool(maxVoices: 16); pool.sampleRate = fs
        // occupy slot 0 with a silent note first so the second run lands on a different card
        var notes = [NoteEv(at: 0, freq: 220, level: 1, len: 28)]
        if slot == 1 { notes.insert(NoteEv(at: 0, freq: 30, level: 0.0, len: 28), at: 0) }
        let x = renderPool(p, notes, seconds: 28, pool: pool)
        var cents: [Double] = []
        var i = Int(0.2 * fs)
        while i + Int(0.5 * fs) < x.count { cents.append(1200 * log2(measureF0(x, from: i, to: i + Int(0.5 * fs)) / 220)); i += Int(0.5 * fs) }
        let mean = cents.reduce(0, +) / Double(cents.count)
        let sd = (cents.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(cents.count)).squareRoot()
        let short = zip(cents.dropFirst(), cents).map { abs($0 - $1) }.reduce(0, +) / Double(cents.count - 1)
        rep.line(String(format: "   slot %d: mean %+5.2f¢ (calibration residue)  σ %.2f¢ over 28 s  mean |Δ| between 0.5 s windows %.2f¢  range %.2f¢",
                        slot, mean, sd, short, (cents.max() ?? 0) - (cents.min() ?? 0)))
        for (k, c) in cents.enumerated() { driftRows.append([Double(slot), Double(k) * 0.5, c]) }
    }
    rep.csv("voice_drift.csv", ["slot", "s", "cents"], driftRows)
    rep.line("   classic voice for comparison: ±2.2¢ random walk re-aimed every 0.4–2 s, re-seeded per note (Voices.swift)")
    rep.save("voice.txt")
}
