import Foundation
import PolyharmoniconCore

// Experiments A: clock, density continuum, periodicity, formants, level.

func centroid(_ x: [Float], from a: Int, to b: Int, maxHz: Double = 16000) -> Double {
    let n = 8192; let ps = powerSpectrum(x, from: a, to: min(b, a + 4 * n), n: n)
    var num = 0.0, den = 0.0
    for k in 1..<ps.count { let f = Double(k) * fs / Double(n); if f > maxHz { break }; num += f * ps[k]; den += ps[k] }
    return den > 0 ? num / den : 0
}
func lockCfg(_ m: Material, _ rig: QRig, grain: Double = 0.25) -> GranularConfig {
    var c = rig.cfg(); c.qDensity = 1; c.qGrain = grain; return c
}

/// A1. Pitch accuracy of the locked clock across the keyboard, materials, playhead motion and sample rates.
func expPitch(_ rep: Report) {
    rep.line("\n== A1. locked-clock pitch accuracy (cents; periodicity = autocorrelation peak at the key's period) ==")
    var rows: [[Double]] = []
    for m in [Materials.sine(220), Materials.pad(), Materials.vowel(), Materials.bass()] {
        for time in [0.0, 1.0] {
            var worst = 0.0; var pmin = 9.0
            for midi in stride(from: 28.0, through: 96.0, by: 4) {
                let rig = QRig(m); var c = lockCfg(m, rig); c.rate = time; c.scrub = 0.2
                let hz = midiHz(midi)
                let o = rig.render(c, notes: [qNote(m, hz: hz)], frames: 72000).mid
                let pc = pitchCheck(o, expected: hz, from: 12000, to: 60000)
                worst = max(worst, abs(pc.cents)); pmin = min(pmin, pc.strength)
                rows.append([m.rootHz, time, midi, pc.cents, pc.strength])
            }
            rep.line(String(format: "   %-6s TIME %.0f : worst |error| over MIDI 28…96 = %.2f cents, lowest periodicity %.2f", (m.name as NSString).utf8String!, time, worst, pmin))
        }
    }
    rep.csv("q_pitch.csv", ["root", "time", "midi", "cents", "periodicity"], rows)
    rep.line("   sample-rate behaviour (engine rate vs material rate 48 kHz; pitch error in cents at MIDI 36/60/84):")
    for sr in [44100.0, 48000, 96000] {
        var line = String(format: "   engine %6.0f Hz:", sr)
        for midi in [36.0, 60, 84] {
            let m = Materials.pad(); let rig = QRig(m, sr: sr); var c = lockCfg(m, rig); c.scrub = 0.2
            let hz = midiHz(midi); let n = Int(sr * 1.5)
            let o = rig.render(c, notes: [qNote(m, hz: hz)], frames: n, sr: sr).mid
            let lo = Int(sr * 0.25), hi = Int(sr * 1.25)
            // autocorrelation at engine rate
            let lag0 = sr / hz; var best = Int(lag0 * 0.97), bv = -2.0
            for l in Int(lag0 * 0.97)...Int(lag0 * 1.03) + 1 { var s = 0.0, e1 = 0.0, e2 = 0.0; for i in lo..<(hi - l) { s += Double(o[i] * o[i + l]); e1 += Double(o[i] * o[i]); e2 += Double(o[i + l] * o[i + l]) }; let v = s / max((e1 * e2).squareRoot(), 1e-12); if v > bv { bv = v; best = l } }
            func ac(_ l: Int) -> Double { var s = 0.0, e1 = 0.0, e2 = 0.0; for i in lo..<(hi - l) { s += Double(o[i] * o[i + l]); e1 += Double(o[i] * o[i]); e2 += Double(o[i + l] * o[i + l]) }; return s / max((e1 * e2).squareRoot(), 1e-12) }
            let y0 = ac(best - 1), y1 = bv, y2 = ac(best + 1), d = y0 - 2 * y1 + y2
            let lag = Double(best) + (d != 0 ? 0.5 * (y0 - y2) / d : 0)
            line += String(format: "  %+.2f", 1200 * log2((sr / lag) / hz))
        }
        rep.line(line)
    }
}

/// A2. DENS continuum: from sparse grains through texture into the locked tone.
func expDensity(_ rep: Report) {
    rep.line("\n== A2. DENS travel at a held A3 (pad, GRAIN 0.30, TIME 1): grain rate, overlap, pitch-lock ==")
    rep.line("   DENS   grain Hz   overlap   periodicity@A3   rms")
    let m = Materials.pad(); var rows: [[Double]] = []
    for d in stride(from: 0.0, through: 1.0, by: 0.05) {
        let rig = QRig(m); var c = rig.cfg(); c.qDensity = d; c.qGrain = 0.3; c.rate = 1
        let hz = 220.0
        let o = rig.render(c, notes: [qNote(m, hz: hz)], frames: 96000).mid
        let pc = pitchCheck(o, expected: hz, from: 24000, to: 90000)
        let wl = smoothstep(0.80, 0.92, d), ff = 0.4 * pow(600, min(d, 0.92) / 0.92)
        let fg = exp((1 - wl) * log(ff) + wl * log(hz))
        let dur = exp((1 - wl) * log(0.004 * pow(125, 0.3)) + wl * log(pow(12, 0.3) / hz))
        rep.line(String(format: "   %.2f  %8.1f  %8.2f  %14.2f  %.3f", d, fg, fg * dur, pc.strength, rms(o, 24000, 90000)))
        rows.append([d, fg, fg * dur, pc.strength, rms(o, 24000, 90000)])
    }
    rep.csv("q_density.csv", ["dens", "grain_hz", "overlap", "periodicity", "rms"], rows)
}
func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }

/// A3. How much stability survives CHAOS and SPRAY, and how GRAIN (periods per grain) shapes pitch strength.
func expStability(_ rep: Report) {
    rep.line("\n== A3. pitch strength (periodicity) vs CHAOS, SPRAY and GRAIN length, locked, A3 on the vowel / pad ==")
    for m in [Materials.vowel(), Materials.pad()] {
        rep.line("   material \(m.name):")
        var line = "     CHAOS 0 .25 .5 .75 1   : "
        for ch in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let rig = QRig(m); var c = lockCfg(m, rig); c.qChaos = ch; c.rate = 0.5
            let o = rig.render(c, notes: [qNote(m, hz: 220)], frames: 96000).mid
            line += String(format: "%6.2f", pitchCheck(o, expected: 220, from: 24000, to: 90000).strength)
        }
        rep.line(line)
        line = "     SPRAY 0 .25 .5 .75 1   : "
        for sp in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let rig = QRig(m); var c = lockCfg(m, rig); c.qSpray = sp; c.rate = 0.5
            let o = rig.render(c, notes: [qNote(m, hz: 220)], frames: 96000).mid
            line += String(format: "%6.2f", pitchCheck(o, expected: 220, from: 24000, to: 90000).strength)
        }
        rep.line(line)
        line = "     GRAIN periods 1 1.5 2.4 4 7 12 : "
        for g in [0.0, 0.16, 0.35, 0.56, 0.78, 1.0] {
            let rig = QRig(m); var c = lockCfg(m, rig, grain: g); c.rate = 0.5
            let o = rig.render(c, notes: [qNote(m, hz: 220)], frames: 96000).mid
            line += String(format: "%6.2f", pitchCheck(o, expected: 220, from: 24000, to: 90000).strength)
        }
        rep.line(line)
    }
}

/// A4. Formant behaviour: spectral centroid of the vowel across the keyboard — locked (formants stay) vs the sampler-style read the old engine had.
func expFormant(_ rep: Report) {
    rep.line("\n== A4. vowel spectral centroid (Hz) across the keyboard: QUANTA locked vs a plain varispeed read (the old engine) ==")
    let m = Materials.vowel()
    rep.line("   MIDI   QUANTA locked   QUANTA free(keys transpose)   old engine (rate 1, density 200)")
    for midi in [40.0, 52, 64, 76] {
        let hz = midiHz(midi)
        let rig = QRig(m); var c = lockCfg(m, rig); c.scrub = 0.1; c.qSpray = 0
        let a = centroid(rig.render(c, notes: [qNote(m, hz: hz)], frames: 72000).mid, from: 12000, to: 60000)
        var c2 = c; c2.qDensity = 0.6; c2.qGrain = 0.5
        let b = centroid(rig.render(c2, notes: [qNote(m, hz: hz)], frames: 72000).mid, from: 12000, to: 60000)
        let old = ClassicRig(m); var cc = synthCfg(); cc.density = 200; cc.grainSize = 0.08; cc.scrub = 0.1; cc.jitter = 1
        let d = centroid(old.render(cc, notes: [NoteEv(at: 0, ratio: hz / m.rootHz)], frames: 72000).mid, from: 12000, to: 60000)
        rep.line(String(format: "   %4.0f   %12.0f   %26.0f   %24.0f", midi, a, b, d))
    }
}

/// A5. Output level across the control space (dB re the source's own RMS), the data the grain-sum normalisation is fitted to.
func expLevel(_ rep: Report) {
    rep.line("\n== A5. level (dB) over DENS x GRAIN x CHAOS, A3 note, RMS of the output re RMS of the normalised source ==")
    var rows: [[Double]] = []
    var all: [Double] = []
    for m in [Materials.pad(), Materials.vowel(), Materials.drums(), Materials.noisy()] {
        let src = GranularSource(buffer: m.buf, sampleRate: fs, start: 0, end: m.buf.count)
        var vals: [Double] = []
        for d in [0.2, 0.5, 0.7, 0.85, 1.0] { for g in [0.1, 0.4, 0.8] { for ch in [0.0, 0.5, 1.0] {
            let rig = QRig(m); var c = rig.cfg(); c.qDensity = d; c.qGrain = g; c.qChaos = ch; c.rate = 0.5; c.qSpray = ch * 0.5
            let o = rig.render(c, notes: [qNote(m, hz: 220)], frames: 96000).mid
            let level = db(rms(o, 24000, 90000)) - db(0.176)   // normalised source targets 0.176 K-weighted RMS
            vals.append(level); rows.append([Double(m.rootMidi), d, g, ch, level]); _ = src
        } } }
        let mn = vals.min()!, mx = vals.max()!, mean = vals.reduce(0, +) / Double(vals.count)
        rep.line(String(format: "   %-6s level range %.1f … %.1f dB (mean %.1f, spread %.1f dB)", (m.name as NSString).utf8String!, mn, mx, mean, mx - mn))
        all += vals
    }
    rep.csv("q_level.csv", ["root", "dens", "grain", "chaos", "level_db"], rows)
}
