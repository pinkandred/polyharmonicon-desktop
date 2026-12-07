import Foundation
import PolyharmoniconCore

// Listening-test packaging for the distortion family. Every folder shares one dry source; each file is loudness-matched (ITU-R BS.1770, see Loudness.swift)
// to that folder's DRY reference, so what differs is the distortion, not the level. Where a peak would pass −1 dBFS the whole folder comes down together.
// Everything goes through the shipping code: TrackFXProcessor (mono mid + side bus exactly as the instrument feeds it), the shipping delays and reverbs and SR-1.
// Nothing here ranks anything.

struct DFx { var type: String; var mode: String; var over: [String: Double] = [:] }
struct DEx { var file: String; var chain: [DFx] = []; var tape: Double? = nil          // SR-1 (15 ips) with this DRIVE knob on the result
             var tapeFirst = false }                                                    // SR-1 BEFORE the chain (rare)

func processChain(_ ex: DEx, _ l: [Float], _ r: [Float], tail: Double) -> ([Float], [Float]) {
    let pad = Int(tail * 48000)
    var L = l + [Float](repeating: 0, count: pad), R = r + [Float](repeating: 0, count: pad)
    func sr1(_ k: Double) {
        let t = SR1Tape(); t.prepare(sampleRate: 48000)
        L.withUnsafeMutableBufferPointer { lp in R.withUnsafeMutableBufferPointer { rp in
            var pos = 0
            while pos < lp.count { let f = min(256, lp.count - pos); t.process(lp.baseAddress! + pos, rp.baseAddress! + pos, frames: f, sampleRate: 48000, on: true, drive: k, speed: .ips15); pos += f }
        } }
    }
    if ex.tapeFirst, let k = ex.tape { sr1(k) }
    if !ex.chain.isEmpty {
        var slots = ex.chain.map { fxSlot($0.type, $0.mode, $0.over) }
        while slots.count < 4 { slots.append(FXSlotConfig()) }
        let n = L.count
        var mid = [Float](repeating: 0, count: n), side = mid
        for i in 0..<n { mid[i] = 0.5 * (L[i] + R[i]); side[i] = 0.5 * (L[i] - R[i]) }
        let proc = TrackFXProcessor(); proc.prepare(slots: slots)
        let lfos = [LFOConfig](repeating: LFOConfig(), count: 3)
        var oL = [Float](repeating: 0, count: n), oR = oL
        mid.withUnsafeMutableBufferPointer { mp in side.withUnsafeMutableBufferPointer { sp in oL.withUnsafeMutableBufferPointer { lp in oR.withUnsafeMutableBufferPointer { rp in
            var pos = 0
            while pos < n {
                let f = min(256, n - pos)
                proc.process(mp.baseAddress! + pos, frames: f, outL: lp.baseAddress! + pos, outR: rp.baseAddress! + pos, slots: slots, lfos: lfos, track: 0,
                             panGainL: 1, panGainR: 1, bpm: 120, music: DLMusic(), side: UnsafePointer(sp.baseAddress! + pos))
                pos += f
            } } } } }
        L = oL; R = oR
    }
    if !ex.tapeFirst, let k = ex.tape { sr1(k) }
    return (L, R)
}

struct DGroup { var name: String; var source: String; var tail: Double; var items: [DEx] }

// ---- sources ----------------------------------------------------------------------------------------------------------
func listenSources() -> [String: ([Float], [Float])] {
    var m: [String: ([Float], [Float])] = [:]
    let sr = 48000.0
    for (n, x) in makeMaterials() { m[n] = (x, x) }
    func env(_ t: Double, _ dur: Double) -> Double { min(1, t / 0.008) * exp(-t * 1.4) * (t < dur ? 1 : max(0, 1 - (t - dur) / 0.15)) }
    // sine: a four-note phrase, 220 Hz family (the cleanest test of what a nonlinearity adds)
    var sine = [Double](repeating: 0, count: Int(6.5 * sr))
    for (k, f) in [220.0, 277.18, 329.63, 220.0].enumerated() { let s0 = Int(Double(k) * 1.5 * sr); for i in 0..<Int(1.4 * sr) where s0 + i < sine.count { let t = Double(i) / sr; sine[s0 + i] += 0.6 * env(t, 1.2) * sin(2 * Double.pi * f * t) } }
    m["sine"] = (sine.map { Float($0) }, sine.map { Float($0) })
    // saw: four detuned saw notes, a phrase on E
    var saw = [Double](repeating: 0, count: Int(6.5 * sr))
    for (k, f) in [82.41, 110.0, 123.47, 82.41].enumerated() { let s0 = Int(Double(k) * 1.5 * sr); for i in 0..<Int(1.4 * sr) where s0 + i < saw.count { let t = Double(i) / sr; saw[s0 + i] += 0.35 * env(t, 1.2) * synthSaw(f: f, t: t, detune: [0, 0.003], harmonics: 40) } }
    let sp = saw.map { abs($0) }.max() ?? 1
    m["saw"] = (saw.map { Float($0 / sp * 0.7) }, saw.map { Float($0 / sp * 0.7) })
    // power: E2 + B2 saws (the classic sludge test), then a G major triad of saws
    var pw = [Double](repeating: 0, count: Int(6.5 * sr))
    for (k, fs) in [[82.41, 123.47], [110.0, 164.81], [98.0, 146.83, 196.0], [82.41, 123.47, 164.81, 207.65, 246.94]].enumerated() {
        let s0 = Int(Double(k) * 1.6 * sr)
        for i in 0..<Int(1.5 * sr) where s0 + i < pw.count { let t = Double(i) / sr; for f in fs { pw[s0 + i] += 0.2 * env(t, 1.3) * synthSaw(f: f, t: t, detune: [0, 0.002], harmonics: 36) } }
    }
    let pp = pw.map { abs($0) }.max() ?? 1
    m["power"] = (pw.map { Float($0 / pp * 0.7) }, pw.map { Float($0 / pp * 0.7) })
    // hat loop: 16ths at 120 bpm with open hats on the off-beats
    var hat = [Double](repeating: 0, count: Int(6 * sr))
    for s in 0..<48 { let t0 = Int(Double(s) * 0.125 * sr); let h = synthHat(seed: UInt64(s + 3), open: s % 8 == 6); for i in 0..<h.count where t0 + i < hat.count { hat[t0 + i] += h[i] * (s % 2 == 0 ? 0.9 : 0.55) } }
    let hp = hat.map { abs($0) }.max() ?? 1
    m["hat"] = (hat.map { Float($0 / hp * 0.8) }, hat.map { Float($0 / hp * 0.8) })
    return m
}

func normalizePeak(_ l: inout [Float], _ r: inout [Float], _ p: Float = 0.7) {
    let m = max(l.map { abs($0) }.max() ?? 0, r.map { abs($0) }.max() ?? 0); if m > 0 { let g = p / m; l = l.map { $0 * g }; r = r.map { $0 * g } }
}

// ---- the plan ---------------------------------------------------------------------------------------------------------
let strength = ["SUBTLE", "MEDIUM", "HEAVY", "ABSURD"]
func label(_ mode: String, _ key: String, _ v: Double) -> String { "\(key) \(Int(v.rounded())) = " + (dsValueLabel(mode: mode, key: key, value: v) ?? "\(Int(v))%") }

func listeningPlan() -> [DGroup] {
    var g: [DGroup] = []
    let dry = DEx(file: "A dry")
    func one(_ mode: String, _ over: [String: Double] = [:]) -> DFx { DFx(type: "distortion", mode: mode, over: over) }
    let letters = ["B", "C", "D", "E", "F", "G", "H", "I"]
    func ladder(_ mode: String, _ steps: [[String: Double]], _ names: [String]) -> [DEx] {
        var out = [dry]
        for (i, s) in steps.enumerated() { out.append(DEx(file: "\(letters[i]) \(names[i])", chain: [one(mode, s)])) }
        return out
    }
    let materials: [(String, String, Double)] = [("sine", "sine", 1), ("bass", "bass", 1), ("saw", "saw", 1), ("chord", "pad", 1.5), ("epiano", "epiano", 1.5), ("drums", "drums", 1), ("hat", "hat", 0.5),
                                                  ("SMPL", "stem_smpl", 1), ("FLOW", "stem_wave", 1.5), ("QUANTA", "stem_gran", 1.5), ("full music", "stem_song", 1)]
    var nn = 1
    func num() -> String { defer { nn += 1 }; return String(format: "%02d", nn) }
    // ---------- per mode: SUBTLE / MEDIUM / HEAVY / ABSURD on every material ----------
    let tapeSteps: [[String: Double]] = [["DRIVE": 25], ["DRIVE": 50], ["DRIVE": 75], ["DRIVE": 100, "KNEE": 70]]
    let distSteps: [[String: Double]] = [["DRIVE": 25], ["DRIVE": 50], ["DRIVE": 75], ["DRIVE": 100, "CLIP": 100]]
    let fuzzSteps: [[String: Double]] = [["GAIN": 40], ["GAIN": 60], ["GAIN": 80], ["GAIN": 100, "STARVE": 40]]
    let crushSteps: [[String: Double]] = [["BITS": 85, "RATE": 92], ["BITS": 65, "RATE": 75], ["BITS": 45, "RATE": 55], ["BITS": 12, "RATE": 25]]
    func names(_ mode: String, _ steps: [[String: Double]]) -> [String] {
        steps.enumerated().map { (i, s) in
            let key = s.keys.contains("DRIVE") ? "DRIVE" : (s.keys.contains("GAIN") ? "GAIN" : "BITS")
            var t = "\(strength[i]) \(key) \(Int(s[key]!))"
            if key == "BITS" { t += " RATE \(Int(s["RATE"]!))" }
            return t
        }
    }
    for (mode, title, steps) in [("tapesat2", "TAPE SAT", tapeSteps), ("dist2", "DISTORTION", distSteps), ("fuzz2", "FUZZ", fuzzSteps), ("crush2", "BIT CRUSH", crushSteps)] {
        for (mn, src, tail) in materials { g.append(DGroup(name: "\(num()) \(title) - SUBTLE to ABSURD (\(mn))", source: src, tail: tail, items: ladder(mode, steps, names(mode, steps)))) }
    }
    // ---------- TAPE SAT against clean and against SR-1 ----------
    for (mn, src, tail) in [("drums", "drums", 1.0), ("e-piano", "epiano", 1.5), ("full music", "stem_song", 1.0), ("bass", "bass", 1.0)] {
        g.append(DGroup(name: "\(num()) TAPE SAT vs SR-1 (\(mn))", source: src, tail: tail, items: [dry,
            DEx(file: "B TAPE SAT DRIVE 50", chain: [one("tapesat2", ["DRIVE": 50])]),
            DEx(file: "C SR-1 DRIVE 0.5 (the master tape machine, 15 ips)", tape: 0.5),
            DEx(file: "D TAPE SAT DRIVE 75", chain: [one("tapesat2", ["DRIVE": 75])]),
            DEx(file: "E SR-1 DRIVE 0.8", tape: 0.8),
            DEx(file: "F TAPE SAT DRIVE 75 BIAS 0 (under-biased: crossover grit)", chain: [one("tapesat2", ["DRIVE": 75, "BIAS": 0])]),
            DEx(file: "G TAPE SAT DRIVE 75 FOCUS 0 (bass compresses first)", chain: [one("tapesat2", ["DRIVE": 75, "FOCUS": 0])]),
            DEx(file: "H TAPE SAT DRIVE 75 FOCUS 100 (treble compresses first)", chain: [one("tapesat2", ["DRIVE": 75, "FOCUS": 100])]),
            DEx(file: "I TAPE SAT 75 then SR-1 0.5 (both)", chain: [one("tapesat2", ["DRIVE": 75])], tape: 0.5)]))
    }
    // ---------- DISTORTION: drive, clip shape, tightness, body, symmetry on chords and bass ----------
    g.append(DGroup(name: "\(num()) DISTORTION - drive sweep on a power chord (sludge test)", source: "power", tail: 1, items: ladder("dist2", [20, 40, 60, 80, 100].map { ["DRIVE": $0] }, [20, 40, 60, 80, 100].map { "DRIVE \($0)" })))
    g.append(DGroup(name: "\(num()) DISTORTION - clip shape at DRIVE 70 (saw chord)", source: "power", tail: 1, items: ladder("dist2", [0, 25, 50, 75, 100].map { ["DRIVE": 70, "CLIP": $0] }, [0, 25, 50, 75, 100].map { "CLIP \($0)" })))
    g.append(DGroup(name: "\(num()) DISTORTION - TIGHT keeps the low end clean (bass)", source: "bass", tail: 1, items: ladder("dist2", [0, 30, 60, 100].map { ["DRIVE": 75, "TIGHT": $0] }, [0, 30, 60, 100].map { "TIGHT \($0)" })))
    g.append(DGroup(name: "\(num()) DISTORTION - BODY puts the weight back (saw)", source: "saw", tail: 1, items: ladder("dist2", [0, 30, 60, 100].map { ["DRIVE": 75, "TIGHT": 70, "BODY": $0] }, [0, 30, 60, 100].map { "BODY \($0) (TIGHT 70)" })))
    g.append(DGroup(name: "\(num()) DISTORTION - SYM (even harmonics) on sine", source: "sine", tail: 1, items: ladder("dist2", [0, 30, 60, 100].map { ["DRIVE": 60, "SYM": $0] }, [0, 30, 60, 100].map { "SYM \($0)" })))
    g.append(DGroup(name: "\(num()) DISTORTION - TONE (e-piano)", source: "epiano", tail: 1.5, items: ladder("dist2", [0, 25, 50, 75, 100].map { ["DRIVE": 60, "TONE": $0] }, [0, 25, 50, 75, 100].map { "TONE \($0)" })))
    // ---------- FUZZ: bias, starve, octave, cut ----------
    g.append(DGroup(name: "\(num()) FUZZ - BIAS from gated to full (saw chord)", source: "power", tail: 1, items: ladder("fuzz2", [0, 25, 50, 75, 100].map { ["GAIN": 70, "BIAS": $0] }, [0, 25, 50, 75, 100].map { "BIAS \($0)" })))
    g.append(DGroup(name: "\(num()) FUZZ - STARVE (the dying battery: sag, gate and sputter) on sustained notes", source: "saw", tail: 1, items: ladder("fuzz2", [0, 25, 50, 75, 100].map { ["GAIN": 70, "STARVE": $0] }, [0, 25, 50, 75, 100].map { "STARVE \($0)" })))
    g.append(DGroup(name: "\(num()) FUZZ - STARVE on a plucked phrase (e-piano)", source: "epiano", tail: 1.5, items: ladder("fuzz2", [0, 25, 50, 75, 100].map { ["GAIN": 70, "STARVE": $0] }, [0, 25, 50, 75, 100].map { "STARVE \($0)" })))
    g.append(DGroup(name: "\(num()) FUZZ - OCT (the octave-up face) on sine", source: "sine", tail: 1, items: ladder("fuzz2", [0, 30, 60, 100].map { ["GAIN": 60, "OCT": $0] }, [0, 30, 60, 100].map { "OCT \($0)" })))
    g.append(DGroup(name: "\(num()) FUZZ - CUT and TIGHT (bass)", source: "bass", tail: 1, items: [dry,
        DEx(file: "B CUT 0 TIGHT 0", chain: [one("fuzz2", ["GAIN": 70, "CUT": 0, "TIGHT": 0])]), DEx(file: "C CUT 40 TIGHT 30 (defaults)", chain: [one("fuzz2", ["GAIN": 70])]),
        DEx(file: "D CUT 80 TIGHT 30", chain: [one("fuzz2", ["GAIN": 70, "CUT": 80])]), DEx(file: "E CUT 40 TIGHT 80", chain: [one("fuzz2", ["GAIN": 70, "TIGHT": 80])])]))
    g.append(DGroup(name: "\(num()) FUZZ against DISTORTION at the same gain (power chord)", source: "power", tail: 1, items: [dry,
        DEx(file: "B DISTORTION DRIVE 70", chain: [one("dist2", ["DRIVE": 70])]), DEx(file: "C FUZZ GAIN 70", chain: [one("fuzz2", ["GAIN": 70])]),
        DEx(file: "D DISTORTION DRIVE 100", chain: [one("dist2", ["DRIVE": 100])]), DEx(file: "E FUZZ GAIN 100", chain: [one("fuzz2", ["GAIN": 100])]),
        DEx(file: "F FUZZ GAIN 70 STARVE 60 BIAS 30", chain: [one("fuzz2", ["GAIN": 70, "STARVE": 60, "BIAS": 30])])]))
    // ---------- BIT CRUSH: bit sweep, rate sweep, combined, dither, filter ----------
    let bitK = [95.0, 80, 65, 50, 35, 20, 8]
    g.append(DGroup(name: "\(num()) BIT CRUSH - bit depth sweep, rate untouched (saw)", source: "saw", tail: 0.5, items: ladder("crush2", bitK.map { ["BITS": $0, "RATE": 100] }, bitK.map { label("crush2", "BITS", $0) })))
    g.append(DGroup(name: "\(num()) BIT CRUSH - bit depth sweep (e-piano)", source: "epiano", tail: 1, items: ladder("crush2", bitK.map { ["BITS": $0, "RATE": 100] }, bitK.map { label("crush2", "BITS", $0) })))
    let rateK = [95.0, 85, 75, 60, 45, 30, 15]
    g.append(DGroup(name: "\(num()) BIT CRUSH - sample-rate sweep, bits untouched (saw)", source: "saw", tail: 0.5, items: ladder("crush2", rateK.map { ["BITS": 100, "RATE": $0] }, rateK.map { label("crush2", "RATE", $0) })))
    g.append(DGroup(name: "\(num()) BIT CRUSH - sample-rate sweep (drums)", source: "drums", tail: 0.5, items: ladder("crush2", rateK.map { ["BITS": 100, "RATE": $0] }, rateK.map { label("crush2", "RATE", $0) })))
    g.append(DGroup(name: "\(num()) BIT CRUSH - both together (e-piano)", source: "epiano", tail: 1, items: ladder("crush2", [[ "BITS": 80, "RATE": 85], ["BITS": 60, "RATE": 70], ["BITS": 45, "RATE": 55], ["BITS": 30, "RATE": 40], ["BITS": 15, "RATE": 22]],
                                                                                                  ["BITS 80 RATE 85", "BITS 60 RATE 70", "BITS 45 RATE 55", "BITS 30 RATE 40", "BITS 15 RATE 22"])))
    g.append(DGroup(name: "\(num()) BIT CRUSH - DITHER at low bit depth (quiet sine decay)", source: "sine", tail: 1, items: [dry,
        DEx(file: "B BITS 25 DITHER 0 (truncation noise is a grainy distortion)", chain: [one("crush2", ["BITS": 25, "RATE": 100, "DITHER": 0])]),
        DEx(file: "C BITS 25 DITHER 50", chain: [one("crush2", ["BITS": 25, "RATE": 100, "DITHER": 50])]),
        DEx(file: "D BITS 25 DITHER 100 (TPDF: the grit becomes steady hiss)", chain: [one("crush2", ["BITS": 25, "RATE": 100, "DITHER": 100])])]))
    g.append(DGroup(name: "\(num()) BIT CRUSH - FILTER (anti-alias) on a bright source (hat)", source: "hat", tail: 0.5, items: ladder("crush2", [0, 25, 50, 75, 100].map { ["BITS": 100, "RATE": 60, "FILTER": $0] }, [0, 25, 50, 75, 100].map { "FILTER \($0) (RATE 60: 0 = raw aliasing)" })))
    g.append(DGroup(name: "\(num()) BIT CRUSH - DRIVE into the quantiser (drums)", source: "drums", tail: 0.5, items: ladder("crush2", [0, 33, 60, 100].map { ["BITS": 50, "RATE": 70, "DRIVE": $0] }, [0, 33, 60, 100].map { "DRIVE \($0)" })))
    // ---------- combinations ----------
    let dl = DFx(type: "delay", mode: "tape2", over: ["MIX": 35]), rv = DFx(type: "reverb", mode: "hall2"), rvs = DFx(type: "reverb", mode: "shimmer2")
    g.append(DGroup(name: "\(num()) DISTORTION into DELAY, and the other order (saw)", source: "saw", tail: 3, items: [dry,
        DEx(file: "B DISTORTION 60 only", chain: [one("dist2", ["DRIVE": 60])]),
        DEx(file: "C DISTORTION 60 -> TAPE ECHO (the repeats are distorted copies)", chain: [one("dist2", ["DRIVE": 60]), dl]),
        DEx(file: "D TAPE ECHO -> DISTORTION 60 (the repeats pile into the clip)", chain: [dl, one("dist2", ["DRIVE": 60])]),
        DEx(file: "E TAPE SAT 75 -> TAPE ECHO", chain: [one("tapesat2", ["DRIVE": 75]), dl])]))
    g.append(DGroup(name: "\(num()) FUZZ into REVERB (power chord)", source: "power", tail: 4, items: [dry,
        DEx(file: "B FUZZ 70 only", chain: [one("fuzz2", ["GAIN": 70])]),
        DEx(file: "C FUZZ 70 -> HALL", chain: [one("fuzz2", ["GAIN": 70]), rv]),
        DEx(file: "D HALL -> FUZZ 70 (the reverb tail is what gets fuzzed)", chain: [rv, one("fuzz2", ["GAIN": 70])]),
        DEx(file: "E FUZZ 70 -> SHIMMER", chain: [one("fuzz2", ["GAIN": 70]), rvs])]))
    g.append(DGroup(name: "\(num()) BIT CRUSH into SR-1 and SR-1 beneath (drums)", source: "drums", tail: 1, items: [dry,
        DEx(file: "B BIT CRUSH BITS 45 RATE 55 only", chain: [one("crush2", ["BITS": 45, "RATE": 55])]),
        DEx(file: "C BIT CRUSH -> SR-1 0.5 (the tape warms the digital grit)", chain: [one("crush2", ["BITS": 45, "RATE": 55])], tape: 0.5),
        DEx(file: "D SR-1 0.5 -> BIT CRUSH (digital grit on a tape signal)", chain: [one("crush2", ["BITS": 45, "RATE": 55])], tape: 0.5, tapeFirst: true),
        DEx(file: "E BIT CRUSH BITS 25 RATE 35 -> SR-1 0.8", chain: [one("crush2", ["BITS": 25, "RATE": 35])], tape: 0.8)]))
    g.append(DGroup(name: "\(num()) TAPE SAT into SR-1 (full music)", source: "stem_song", tail: 1, items: [dry,
        DEx(file: "B TAPE SAT 50 only", chain: [one("tapesat2", ["DRIVE": 50])]),
        DEx(file: "C SR-1 0.4 only (the shipping tape, default drive)", tape: 0.4),
        DEx(file: "D TAPE SAT 50 -> SR-1 0.4", chain: [one("tapesat2", ["DRIVE": 50])], tape: 0.4),
        DEx(file: "E TAPE SAT 85 -> SR-1 0.4 (hard into the machine)", chain: [one("tapesat2", ["DRIVE": 85])], tape: 0.4)]))
    g.append(DGroup(name: "\(num()) QUANTA into FUZZ (the granular cloud, fuzzed)", source: "stem_gran", tail: 2, items: [dry,
        DEx(file: "B FUZZ GAIN 50", chain: [one("fuzz2", ["GAIN": 50])]), DEx(file: "C FUZZ GAIN 80", chain: [one("fuzz2", ["GAIN": 80])]),
        DEx(file: "D FUZZ GAIN 80 STARVE 55", chain: [one("fuzz2", ["GAIN": 80, "STARVE": 55])]), DEx(file: "E FUZZ 80 -> HALL", chain: [one("fuzz2", ["GAIN": 80]), rv])]))
    g.append(DGroup(name: "\(num()) SMPL into BIT CRUSH (the sampled sound, crushed)", source: "stem_smpl", tail: 1.5, items: [dry,
        DEx(file: "B BITS 60 RATE 75", chain: [one("crush2", ["BITS": 60, "RATE": 75])]), DEx(file: "C BITS 40 RATE 50", chain: [one("crush2", ["BITS": 40, "RATE": 50])]),
        DEx(file: "D BITS 40 RATE 50 -> TAPE ECHO", chain: [one("crush2", ["BITS": 40, "RATE": 50]), dl]),
        DEx(file: "E BITS 40 RATE 50 -> TAPE ECHO + SR-1 0.4 (the lo-fi sampler chain)", chain: [one("crush2", ["BITS": 40, "RATE": 50]), dl], tape: 0.4)]))
    return g
}

func runListening(_ outDir: String, _ stemDir: String, only: String? = nil) {
    var src = listenSources()
    for n in ["sub", "fm", "wave", "gran", "smpl", "song"] {
        let (l, r) = readStereo(stemDir + "/stem_\(n).wav"); if !l.isEmpty { src["stem_\(n)"] = (l, r) }
    }
    try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    var summary: [String] = []
    for grp in listeningPlan() {
        if let o = only, !grp.name.contains(o) { continue }
        guard let (sl, sr) = src[grp.source] else { print("missing source \(grp.source)"); continue }
        var rendered: [(String, [Float], [Float])] = grp.items.map { ex in let (l, r) = processChain(ex, sl, sr, tail: grp.tail); return (ex.file, l, r) }
        let refL = rendered[0].1, refR = rendered[0].2
        let target = lufs(refL, refR)
        var gains = [Double](repeating: 1, count: rendered.count)
        var lines: [String] = []
        for (i, f) in rendered.enumerated() {
            let lu = lufs(f.1, f.2)
            if i > 0 && lu > -90 && target > -90 { gains[i] = pow(10, (target - lu) / 20) }
            lines.append(String(format: "%-72@ %6.1f LUFS  gain %+5.1f dB  peak %.2f", f.0 as NSString, lu, 20 * log10(gains[i]), max(peak(f.1), peak(f.2)) * gains[i]))
        }
        var pk = 0.0; for (i, f) in rendered.enumerated() { pk = max(pk, max(peak(f.1), peak(f.2)) * gains[i]) }
        let cap = pk > 0.891 ? 0.891 / pk : 1.0
        let dir = outDir + "/" + grp.name
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for (i, f) in rendered.enumerated() {
            let g = Float(gains[i] * cap)
            writeWav24(dir + "/" + f.0 + ".wav", f.1.map { $0 * g }, f.2.map { $0 * g })
        }
        lines.append(String(format: "(folder lowered together by %.1f dB to keep every peak under -1 dBFS)", 20 * log10(cap)))
        FileManager.default.createFile(atPath: dir + "/loudness.txt", contents: lines.joined(separator: "\n").data(using: .utf8))
        summary.append(grp.name)
        print("rendered \(grp.name)")
        rendered.removeAll()
    }
    FileManager.default.createFile(atPath: outDir + "/folders.txt", contents: summary.joined(separator: "\n").data(using: .utf8))
}
