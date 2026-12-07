import Foundation
import PolyharmoniconCore

// Experiments B: windows, interpolation/aliasing, stereo, transients/onset, stealing.

let windowNames = ["skew -1 (swell)", "-.75", "-.5", "-.25", "-.12", "-.06", "-.03", "-.01", "Hann (0)", "+.12", "+.25", "+.37", "+.5", "+.62", "+.75", "+.87", "+1 (percussive)",
                   "Gaussian", "Tukey .5", "triangle", "Blackman", "half-sine"]

/// B1. Window functions: leakage (harmonics of a locked tone built from a sine), glitch-freeness, and transient retention.
func expWindows(_ rep: Report) {
    rep.line("\n== B1. window functions (locked C4, GRAIN = 2.4 periods): leakage into the harmonics, edge smoothness, kick retention ==")
    rep.line("   tab window            H2     H3     H5   (dB re fundamental, sine 220 Hz content) | steps>8x | kick peak 0-10 ms (re hann)")
    let ms = Materials.sine(220), md = Materials.drums()
    var rows: [[Double]] = []
    var hannKick = 0.0
    var results: [(Int, [Double], Int, Double)] = []
    for t in [8, 0, 3, 12, 14, 16, 17, 18, 19, 20, 21] {
        var tun = QuantaTuning(); tun.windowOverride = t
        let rig = QRig(ms); var c = lockCfg(ms, rig, grain: 0.35); c.scrub = 0.1
        let o = rig.render(c, notes: [qNote(ms, hz: 261.6256)], frames: 48000, tuning: tun).mid
        let h = harmonics(o, f0: 261.6256, count: 5, from: 12000, to: 40000)
        let steps = discontinuities(o, from: 12000, to: 40000, thresh: 8)
        let rd = QRig(md); var cd = lockCfg(md, rd, grain: 0.35); cd.rate = 1
        var tun2 = tun; tun2.sharpFirst = false
        let od = rd.render(cd, notes: [qNote(md, hz: 130.8, off: 20000)], frames: 24000, tuning: tun2).mid
        var pk = 0.0; for i in 0..<480 { pk = max(pk, Double(abs(od[i]))) }
        if t == 8 { hannKick = pk }
        results.append((t, [db(h[1] / h[0]), db(h[2] / h[0]), db(h[4] / h[0])], steps, pk))
    }
    for (t, h, st, pk) in results {
        rep.line(String(format: "   %3d %-17s %6.1f %6.1f %6.1f | %6d | %6.2f", t, (windowNames[t] as NSString).utf8String!, h[0], h[1], h[2], st, pk / max(hannKick, 1e-9)))
        rows.append([Double(t), h[0], h[1], h[2], Double(st), pk / max(hannKick, 1e-9)])
    }
    rep.csv("q_windows.csv", ["table", "H2", "H3", "H5", "steps", "kickpeak"], rows)
}

/// B2. Resampling kernel quality, and what the mip pyramid buys.
func expInterp(_ rep: Report) {
    rep.line("\n== B2. read interpolation: error of resampling a sine (dB re the sine), offline kernels ==")
    rep.line("   ratio   linear     hermite4   sinc16(ref)")
    func sinc16(_ x: [Float], _ pos: Double) -> Float {
        let i = Int(floor(pos)); var s = 0.0
        for k in -7...8 { let j = i + k; if j < 0 || j >= x.count { continue }; let d = pos - Double(j)
            let sc = abs(d) < 1e-9 ? 1.0 : sin(.pi * d) / (.pi * d); let w = 0.5 + 0.5 * cos(.pi * d / 8.5)
            s += Double(x[j]) * sc * w }
        return Float(s)
    }
    for ratio in [0.5, 0.707, 0.9, 1.26, 1.5, 1.9] {
        let f = 3000.0, n = 48000
        let src = (0..<n).map { Float(sin(2 * .pi * f * Double($0) / fs)) }
        var errs: [Double] = []
        for kind in 0..<3 {
            var out = [Float](repeating: 0, count: 20000)
            for i in 0..<out.count {
                let p = 100 + Double(i) * ratio; let ip = Int(p), fr = Float(p - Double(ip))
                switch kind {
                case 0: out[i] = src[ip] + fr * (src[ip + 1] - src[ip])
                case 1:
                    let s0 = src[ip - 1], s1 = src[ip], s2 = src[ip + 1], s3 = src[ip + 2]
                    out[i] = ((0.5 * (s3 - s0) + 1.5 * (s1 - s2)) * fr + (s0 - 2.5 * s1 + 2 * s2 - 0.5 * s3)) * fr * fr + 0.5 * (s2 - s0) * fr + s1
                default: out[i] = sinc16(src, p)
                }
            }
            let fo = f * ratio * 1.0
            // error = everything except the sine at fo: subtract best-fit sine
            var ca = 0.0, cb = 0.0
            for i in 2000..<18000 { ca += Double(out[i]) * cos(2 * .pi * fo * Double(i) / fs); cb += Double(out[i]) * sin(2 * .pi * fo * Double(i) / fs) }
            ca *= 2 / 16000; cb *= 2 / 16000
            var e = 0.0, sgn = 0.0
            for i in 2000..<18000 { let t = Double(i) / fs; let fit = ca * cos(2 * .pi * fo * t) + cb * sin(2 * .pi * fo * t); let d = Double(out[i]) - fit; e += d * d; sgn += fit * fit }
            errs.append(10 * log10(max(e, 1e-30) / max(sgn, 1e-30)))
        }
        rep.line(String(format: "   %.3f  %7.1f   %7.1f   %7.1f", ratio, errs[0], errs[1], errs[2]))
    }
    rep.line("\n   aliasing under upward transposition, engine end to end (18 kHz sine, SHIFT +7 st -> 26.97 kHz folds to 21.03 kHz; free clock, band 20-22 kHz vs total):")
    for mip in [false, true] {
        let m = Materials.sine(18000, seconds: 3); let rig = QRig(m)
        var c = rig.cfg(); c.qDensity = 0.55; c.qGrain = 0.6; c.qShift = 7; c.qChaos = 0.4; c.scrub = 0.1
        var tun = QuantaTuning(); tun.mip = mip
        let o = rig.render(c, notes: [qNote(m, hz: m.rootHz)], frames: 96000, tuning: tun).mid
        let ps = powerSpectrum(o, from: 24000, to: 90000, n: 16384)
        var band = 0.0, tot = 0.0
        for k in 1..<ps.count { let f = Double(k) * fs / 16384; tot += ps[k]; if f > 20000 && f < 22000 { band += ps[k] } }
        rep.line(String(format: "   mip %-5s : alias-band energy %.1f dB re total output; total output rms %.4f", mip ? "ON" : "OFF", 10 * log10(band / tot), rms(o, 24000, 90000)))
    }
    rep.line("   (the OLD engine, ratio 1.498 on the same tone: ~0 dB, see classic_audit.txt section 5)")
}

/// B3. Stereo: what each way of spreading grains does to the pitch, the image and the mono sum.
func expStereo(_ rep: Report) {
    rep.line("\n== B3. stereo (locked A3, pad and vowel): per-channel periodicity, L/R correlation, mono-sum loss ==")
    rep.line("   mode            WIDTH   periodicity L/R    corr L,R   mono vs sum-of-channel-rms (dB)")
    let modes: [(Int, String)] = [(1, "random pan"), (2, "golden pan"), (3, "offset read"), (0, "AUTO (shipped)")]
    for m in [Materials.pad(), Materials.vowel()] {
        rep.line("   material \(m.name)")
        for (mode, name) in modes { for w in [0.0, 0.5, 1.0] {
            if w == 0 && mode != 0 { continue }
            var tun = QuantaTuning(); tun.stereoMode = mode
            let rig = QRig(m); var c = lockCfg(m, rig); c.width = w; c.rate = 0.3
            let s = rig.render(c, notes: [qNote(m, hz: 220)], frames: 96000, tuning: tun)
            let pl = pitchCheck(s.l, expected: 220, from: 24000, to: 90000).strength, pr = pitchCheck(s.r, expected: 220, from: 24000, to: 90000).strength
            var sl = 0.0, sr = 0.0, slr = 0.0
            for i in 24000..<90000 { sl += Double(s.l[i] * s.l[i]); sr += Double(s.r[i] * s.r[i]); slr += Double(s.l[i] * s.r[i]) }
            let corr = slr / max((sl * sr).squareRoot(), 1e-12)
            let monoRMS = rms(s.mid, 24000, 90000), chan = 0.5 * (rms(s.l, 24000, 90000) + rms(s.r, 24000, 90000))
            rep.line(String(format: "   %-15s %.1f    %5.2f / %5.2f    %+6.2f     %+5.1f", (name as NSString).utf8String!, w, pl, pr, corr, db(monoRMS / chan)))
        } }
    }
    rep.line("   free-running clock (DENS 0.6, pad): corr L,R by WIDTH (AUTO): ")
    let m = Materials.pad(); var line = "   "
    for w in [0.0, 0.25, 0.5, 0.75, 1.0] {
        let rig = QRig(m); var c = rig.cfg(); c.qDensity = 0.6; c.qGrain = 0.5; c.width = w; c.rate = 0.3
        let s = rig.render(c, notes: [qNote(m, hz: 220)], frames: 96000)
        var sl = 0.0, sr = 0.0, slr = 0.0
        for i in 24000..<90000 { sl += Double(s.l[i] * s.l[i]); sr += Double(s.r[i] * s.r[i]); slr += Double(s.l[i] * s.r[i]) }
        line += String(format: "W%.2f: %+.2f   ", w, slr / max((sl * sr).squareRoot(), 1e-12))
    }
    rep.line(line)
}

/// B4. Onset: time from note-on to sound, and the kick's transient with and without the sharp first grain.
func expOnset(_ rep: Report) {
    rep.line("\n== B4. onset latency and transient (note-on at a random clock phase = every note-on; QUANTA resets the clock) ==")
    let md = Materials.drums()
    rep.line("   DENS 0 / .2 / .4 / .6 / .8 / 1.0 : time to 10 % of peak (ms), kick source, TIME 0, 24 notes each")
    var line = "   "
    for d in [0.0, 0.2, 0.4, 0.6, 0.8, 1.0] {
        var worst = 0.0, mean = 0.0
        for k in 0..<24 {
            let rig = QRig(md); var c = rig.cfg(); c.qDensity = d; c.qGrain = 0.4; c.scrub = 0.0; c.rate = 1; c.synA = 0.001
            let at = 777 + k * 313
            let o = rig.render(c, notes: [qNote(md, hz: midiHz(48), at: at, off: at + 12000)], frames: at + 12000).mid
            var pk: Float = 0; for i in at..<(at + 6000) { pk = max(pk, abs(o[i])) }
            var t = at; while t < o.count && abs(o[t]) < 0.1 * pk { t += 1 }
            let ms = Double(t - at) / fs * 1000; worst = max(worst, ms); mean += ms / 24
        }
        line += String(format: "d%.1f: %.2f/%.2f   ", d, mean, worst)
    }
    rep.line(line + "(mean/max ms)")
    rep.line("   kick attack (peak in first 5 ms, locked A2, TIME 1) with sharpFirst off / on, re source peak after normalisation:")
    for sf in [false, true] {
        var tun = QuantaTuning(); tun.sharpFirst = sf
        let rig = QRig(md); var c = lockCfg(md, rig, grain: 0.3); c.rate = 1; c.synA = 0.001
        let o = rig.render(c, notes: [qNote(md, hz: 110, off: 12000)], frames: 12000, tuning: tun).mid
        var pk5 = 0.0, pk40 = 0.0; for i in 0..<240 { pk5 = max(pk5, Double(abs(o[i]))) }; for i in 0..<1920 { pk40 = max(pk40, Double(abs(o[i]))) }
        rep.line(String(format: "     sharpFirst %-5s : peak 0-5 ms %.3f, peak 0-40 ms %.3f  (ratio %.2f)", sf ? "ON" : "OFF", pk5, pk40, pk5 / pk40))
    }
}

/// B5. Voices: stealing, retrigger, release.
func expVoices(_ rep: Report) {
    rep.line("\n== B5. note stealing / retrigger / release (QUANTA vs the old engine) ==")
    let m = Materials.sine(150, seconds: 4)
    var notes: [NoteEv] = []
    for i in 0..<9 { notes.append(NoteEv(at: i * 4800, ratio: 1, gate: i + 1)) }
    func stealStat(_ o: [Float]) -> (Double, Double) {
        var typical = 0.0; for i in stride(from: 2400, to: 4000, by: 1) { typical = max(typical, abs(Double(o[i] - o[i - 1]))) }
        var at = 0.0; for k in 6..<9 { for i in (k * 4800 - 8)..<(k * 4800 + 96) { at = max(at, abs(Double(o[i] - o[i - 1]))) } }
        return (at, typical)
    }
    let rigC = ClassicRig(m); var cc = synthCfg(); cc.density = 300; cc.grainSize = 0.05; cc.synA = 0.001; cc.attack = 0
    let oc = rigC.render(cc, notes: notes, frames: 48000).mid
    let rigQ = QRig(m); var cq = rigQ.cfg(); cq.qDensity = 1; cq.synA = 0.001
    let oq = rigQ.render(cq, notes: notes.map { var n = $0; n.ratio = 1; return n }, frames: 48000).mid
    let (a1, t1) = stealStat(oc), (a2, t2) = stealStat(oq)
    rep.line(String(format: "   steal step: classic %.4f (typical %.4f)   QUANTA %.4f (typical %.4f)", a1, t1, a2, t2))
    var maxStep = 0.0, base = 0.0
    for i in 1..<oq.count { maxStep = max(maxStep, abs(Double(oq[i] - oq[i - 1]))) }
    for i in 30000..<31000 { base = max(base, abs(Double(oq[i] - oq[i - 1]))) }
    _ = base
    rep.line(String(format: "   QUANTA 9 notes (6-voice limit): largest sample step in the whole render %.4f (settled-signal step %.4f)", maxStep, base))
    // release
    let rigR = QRig(Materials.pad()); var cr = rigR.cfg(); cr.qDensity = 1; cr.rate = 0.5; cr.synR = 0.01; cr.synA = 0.003
    let orr = rigR.render(cr, notes: [qNote(Materials.pad(), hz: 220, off: 24000)], frames: 40000).mid
    let rigR2 = QRig(Materials.pad()); let ctl = rigR2.render(cr, notes: [qNote(Materials.pad(), hz: 220)], frames: 40000).mid
    rep.line(String(format: "   QUANTA release 10 ms: detector count %d vs %d for the same render with no release (detector floor); step at release %.4f vs %.4f typical",
                    discontinuities(orr, from: 1000), discontinuities(ctl, from: 1000),
                    (24000..<24400).map { abs(Double(orr[$0] - orr[$0 - 1])) }.max()!, (20000..<23000).map { abs(Double(ctl[$0] - ctl[$0 - 1])) }.max()!))
    // retrigger storm
    var storm: [NoteEv] = []; for i in 0..<40 { storm.append(NoteEv(at: i * 700, ratio: 1 + Double(i % 5) * 0.1, gate: i + 1, offAt: i * 700 + 400)) }
    let rigS = QRig(Materials.pad()); var cs = rigS.cfg(); cs.qDensity = 1; cs.rate = 0.5
    let os = rigS.render(cs, notes: storm, frames: 48000).mid
    rep.line(String(format: "   40 notes 15 ms apart: peak %.2f, finite %@, discontinuities %d", peak(os), os.allSatisfy { $0.isFinite } ? "yes" : "NO", discontinuities(os, from: 1000)))
}
