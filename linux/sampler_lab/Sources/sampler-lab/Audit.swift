import Foundation
import PolyharmoniconCore

// ---- AUDIT of the first sampler (PortableExtras: one SampleSlice per track, varispeed, linear interpolation) through the real VoicePool ----
func renderOldSampler(sample: [Float], sampleSR: Double, root: Int, notes: [(Int, Double, Int)], seconds: Double, deviceSR: Double = 48000,
                      releaseAt: [Int: Double] = [:], block: Int = 256) -> [Float] {
    let pool = VoicePool(); let ex = PortableExtras(); pool.extras = ex; pool.sampleRate = deviceSR
    ex.reloadSamples(track: 0, slices: [SampleSlice(slot: 0, samples: sample, sampleRate: sampleSR, rootMidi: root)], isDrum: false)
    var l = [Float](repeating: 0, count: Int(seconds * deviceSR)), r = l
    var pos = 0
    var pending = notes.sorted { $0.1 < $1.1 }
    var offs = releaseAt.sorted { $0.value < $1.value }
    while pos < l.count {
        let f = min(block, l.count - pos)
        let t = Double(pos) / deviceSR
        while let n = pending.first, n.1 <= t { ex.samplerMelodicOn(track: 0, note: n.0, level: 0.8, gateId: n.2); pending.removeFirst() }
        while let o = offs.first, o.value <= t { ex.samplerMelodicOff(track: 0, note: o.key); offs.removeFirst() }
        l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in pool.render(left: a.baseAddress! + pos, right: b.baseAddress! + pos, frames: f) } }
        pos += f
    }
    // the master bus glue/limiter is in the path: report as rendered (it is transparent at these levels)
    return l
}

func runAudit(_ r: Report) {
    r.line("== AUDIT of the first sampler (PortableExtras, via the real VoicePool + master bus), 256-frame blocks")
    let sr = 48000.0
    r.line("\n-- pitch accuracy: 440 Hz sine sample (root A4 = 69) played at notes 33…105; measured f0 vs expected")
    var worst = 0.0
    for sampleSR in [44100.0, 48000, 96000] {
        let src = (0..<Int(sampleSR * 3)).map { Float(0.5 * sin(2 * Double.pi * 440 * Double($0) / sampleSR)) }
        var line = String(format: "  sample at %.0f Hz:", sampleSR)
        for note in [45, 57, 69, 81, 93] {
            let y = renderOldSampler(sample: src, sampleSR: sampleSR, root: 69, notes: [(note, 0.05, 0)], seconds: 1.2)
            let want = 440 * pow(2, Double(note - 69) / 12)
            guard want < 20000 else { continue }
            let a = Int(0.2 * sr), b = Int(1.0 * sr)
            let f = measureF0(y, from: a, to: min(b, y.count - 1))
            let err = 1200 * log2(f / want); worst = max(worst, abs(err))
            line += String(format: " n%d %+.2f¢", note, err)
        }
        r.line(line)
    }
    r.line(String(format: "  worst %.2f cents", worst))
    r.line("\n-- aliasing under upward transposition: sample = pure tone, played N semitones up; energy NOT at the expected pitch (dB re the expected partial)")
    for (f, up) in [(3000.0, 12), (6000, 12), (9000, 12), (6000, 19), (6000, 24), (12000, 7)] {
        let src = (0..<Int(sr * 2)).map { Float(0.5 * sin(2 * Double.pi * f * Double($0) / sr)) }
        let y = renderOldSampler(sample: src, sampleSR: sr, root: 60, notes: [(60 + up, 0.05, 0)], seconds: 1.0)
        let want = f * pow(2, Double(up) / 12)
        let a = Int(0.2 * sr), b = Int(0.9 * sr)
        let expected = want < sr / 2 ? amplitude(y, want, from: a, to: b) : 0
        let inh = want < sr / 2 ? inharmonicity(y, f0: want, from: a, to: b, maxHz: 23000) : (totalDB: 0.0, worstDB: 0.0, worstHz: 0.0)
        r.line(String(format: "  %5.0f Hz sample +%d st → %.0f Hz%@: expected partial %.3f, strongest non-harmonic component %.1f dB at %.0f Hz (total %.1f dB)", f, up, want, (want >= sr / 2 ? " (beyond Nyquist: pure alias)" : "") as NSString, expected, inh.worstDB, inh.worstHz, inh.totalDB))
    }
    r.line("\n-- interpolation: linear. Passband droop of a 10 kHz tone played at the root with a half-sample fractional step (note −1 cent = continuous fraction), level re a clean copy")
    do {
        let src = (0..<Int(sr * 2)).map { Float(0.5 * sin(2 * Double.pi * 10000 * Double($0) / sr)) }
        let y0 = renderOldSampler(sample: src, sampleSR: sr, root: 60, notes: [(60, 0.05, 0)], seconds: 1.0)
        let y1 = renderOldSampler(sample: src, sampleSR: sr * 1.0000104, root: 60, notes: [(60, 0.05, 0)], seconds: 1.0)   // a hair off 1:1 → every fraction occurs
        r.line(String(format: "  integer-step playback %.3f, fractional-step playback %.3f (%.2f dB): linear interpolation attenuates the top octave by up to −3.9 dB at Nyquist/2 per fractional phase", amplitude(y0, 10000, from: 20000, to: 40000), amplitude(y1, 10000, from: 20000, to: 40000), db(amplitude(y1, 10000, from: 20000, to: 40000) / amplitude(y0, 10000, from: 20000, to: 40000))))
    }
    r.line("\n-- envelope: fixed 1 ms attack / 5 ms release. Note start: 300 Hz sine sample; first-sample jump and 10–90 % rise; note-off: tail length")
    do {
        let src = (0..<Int(sr * 2)).map { Float(0.7 * sin(2 * Double.pi * 300 * Double($0) / sr)) }
        let y = renderOldSampler(sample: src, sampleSR: sr, root: 60, notes: [(60, 0.1, 5)], seconds: 1.0, releaseAt: [60: 0.5])
        let on = y.firstIndex { abs($0) > 1e-4 } ?? 0
        var maxStep: Float = 0; for i in on..<(on + 200) { maxStep = max(maxStep, abs(y[i] - y[i - 1])) }
        let off = Int(0.5 * sr)
        var end = off; while end < y.count - 1 && abs(y[end]) > 1e-4 { end += 1 }
        r.line(String(format: "  onset at %.1f ms after the request (block-quantised queue: ≤ 5.3 ms) | largest step in the first 4 ms %.3f (a 300 Hz 0.7 sine steps ≤ 0.027) | release: silent %.1f ms after note-off", Double(on) / 48 - 100, maxStep, Double(end - off) / 48))
    }
    r.line("\n-- voice stealing: 48 notes within 0.2 s into the 32-voice pool (sustained 200 Hz sample); largest sample step across the whole render and during steals")
    do {
        let src = (0..<Int(sr * 3)).map { Float(0.3 * sin(2 * Double.pi * 200 * Double($0) / sr)) }
        var notes: [(Int, Double, Int)] = []
        for i in 0..<48 { notes.append((36 + i, 0.1 + Double(i) * 0.004, 0)) }
        let y = renderOldSampler(sample: src, sampleSR: sr, root: 60, notes: notes, seconds: 0.8)
        var maxStep: Float = 0; for i in 1..<y.count { maxStep = max(maxStep, abs(y[i] - y[i - 1])) }
        var steps: [Float] = []; for i in Int(0.2 * sr)..<Int(0.35 * sr) { steps.append(abs(y[i] - y[i - 1])) }
        r.line(String(format: "  max step %.3f overall; the stolen voice is cut instantly (no fade): a hard step of up to its own amplitude (0.3)", maxStep))
    }
    r.line("\n-- stereo: a stereo sample is summed to mono at import (AppState/SampleLoader average the channels). Loops: none (the voice ends at the buffer's end). Gain: Sample.gain is applied by AppState before the note-on (level = velocity·gain). Velocity: linear amplitude.")
    r.line("-- level: no normalisation; a full-scale sample at velocity 0.8 renders at 0.8 × the sample's own peak (× the master bus).")
    r.line("-- real-time safety (code read): `Cmd` array appended under a PHLock (control) and drained with tryTake (render): the array hand-off allocates on the control side only; `SVoice` holds a Swift array: assigning it on the render thread can free the previous voice's last reference there (a possible deallocation on the audio thread after a sample reload).")
}
