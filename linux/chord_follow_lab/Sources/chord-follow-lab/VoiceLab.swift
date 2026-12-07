import Foundation
import PolyharmoniconCore
@testable import PolyharmoniconInstrument

// ---------------- voicing strategies ----------------
typealias Voicing = [Int]                        // ascending MIDI notes

/// What the instrument plays today for a chord WITHOUT SMOOTH: the plain stacked chord, sorted.
func plainVoicing(_ app: AppState, _ ref: ChordRef) -> Voicing { app.chordFreqsFor(ref, octaveShift: 0).sorted().map(midiOf) }

/// The real SMOOTH path: AppState.voiceChordRefPlayback with chordVoiceLead on, reading back lastChordFreqs.
/// (Keeps the sound path silent: engine isn't started in the lab.)
final class RealSmooth {
    let app = makeApp()
    let t = 0
    init() { app.trackTypes[t] = "chord"; app.chordVoiceLead[t] = true }
    func voice(_ ref: ChordRef) -> Voicing {
        app.voiceChordRefPlayback(ref, track: t)
        return app.lastChordFreqs.sorted().map(midiOf)
    }
}

/// PROPOSED voicing: enumerate every placement of the chord's pitch classes inside a register window, score against the
/// previous voicing with an ASSIGNMENT cost (sorted voice-to-voice), a max-leap term, a register anchor, a bass-identity
/// term and a span cap. One screen of code, no classical rules (parallels and doubling are not policed).
struct SmoothVoicer {
    var window = (lo: 40, hi: 88)                 // MIDI register window
    var wTotal = 1.0, wMaxLeap = 0.6, wRegister = 0.25, wBassRoot = 0.8, wSpan = 0.15, wBassLeap = 0.2
    var maxSpan = 17
    var rootBias = 0.3                            // first-chord / no-history preference for root position

    func candidates(pcs: [Int], rootPC: Int, center: Double) -> [Voicing] {
        var out: [Voicing] = []
        func rec(_ i: Int, _ cur: [Int]) {
            if i == pcs.count { let s = cur.sorted(); if s.last! - s.first! <= maxSpan { out.append(s) }; return }
            for m in window.lo...window.hi where mod12(m) == pcs[i] { rec(i + 1, cur + [m]) }
        }
        rec(0, [])
        _ = (rootPC, center)
        return out
    }

    func pick(pcs: [Int], rootPC: Int, prev: Voicing?, anchorCenter: Double) -> Voicing {
        let cands = candidates(pcs: pcs, rootPC: rootPC, center: anchorCenter)
        var best = cands[0], bestCost = Double.infinity
        for c in cands {
            var cost = 0.0
            let centroid = Double(c.reduce(0, +)) / Double(c.count)
            cost += wRegister * abs(centroid - anchorCenter)
            if mod12(c[0]) != rootPC { cost += wBassRoot }                 // chord identity: root in the bass is the default
            cost += wSpan * Double(max(0, (c.last! - c.first!) - 12))
            if let p = prev {
                let n = min(p.count, c.count)
                // assignment by order: lowest-to-lowest, highest-to-highest (voices keep their rank, no crossing)
                var tot = 0, mx = 0
                for i in 0..<n {
                    let a = p[p.count - 1 - i], b = c[c.count - 1 - i]       // align from the top
                    tot += abs(a - b); mx = max(mx, abs(a - b))
                }
                // extra voice (size change): measured from the bass of the shorter alignment
                cost += wTotal * Double(tot) + wMaxLeap * Double(mx)
                cost += wBassLeap * Double(abs(p[0] - c[0]))
            } else {
                // no history: prefer root position (lowest note is the root) and compact spacing
                cost += rootBias * Double(c.last! - c.first!)
                if mod12(c[0]) != rootPC { cost += 4 }
            }
            if cost < bestCost - 1e-9 { bestCost = cost; best = c }
        }
        return best
    }
}

// ---------------- metrics ----------------
struct VoiceMetrics {
    var total = 0.0, maxLeap = 0, commonTones = 0.0, bassMove = 0.0, rootInBass = 0.0
    var centroidDrift = 0.0, centroidRange = 0.0, crossings = 0.0, minSpan = 99, maxSpan = 0
}
func measure(_ vs: [Voicing], rootPCs: [Int]) -> VoiceMetrics {
    var m = VoiceMetrics()
    var transitions = 0.0
    for i in 1..<vs.count {
        let a = vs[i - 1], b = vs[i]
        let n = min(a.count, b.count)
        var tot = 0, mx = 0
        for k in 0..<n { let d = abs(a[a.count - 1 - k] - b[b.count - 1 - k]); tot += d; mx = max(mx, d) }
        m.total += Double(tot); m.maxLeap = max(m.maxLeap, mx)
        m.commonTones += Double(Set(a).intersection(b).count)       // same pitch retained
        m.bassMove += Double(abs(a[0] - b[0]))
        transitions += 1
    }
    for (v, r) in zip(vs, rootPCs) { if mod12(v[0]) == r { m.rootInBass += 1 }; m.minSpan = min(m.minSpan, v.last! - v.first!); m.maxSpan = max(m.maxSpan, v.last! - v.first!) }
    let cents = vs.map { Double($0.reduce(0, +)) / Double($0.count) }
    m.centroidDrift = abs(cents.last! - cents.first!)
    m.centroidRange = cents.max()! - cents.min()!
    m.total /= max(1, transitions); m.commonTones /= max(1, transitions); m.bassMove /= max(1, transitions)
    m.rootInBass /= Double(vs.count)
    return m
}
func fmtV(_ v: Voicing) -> String { v.map(noteName).joined(separator: " ") }

func runVoiceLab() {
    print("##### VOICE-LEADING LAB: plain (production, SMOOTH off) vs SMOOTH (production, real code) vs PROPOSED #####")
    print("Metrics per transition: total = sum of voice motion (semitones, voices aligned from the top), max = biggest single-voice leap,")
    print("common = pitches retained exactly, bass = bass motion, root-bass = share of chords with the root lowest, drift = centroid start→end, range = centroid max−min.\n")
    let app = makeApp()
    var agg: [String: [VoiceMetrics]] = [:]
    for fx in fixtures {
        app.scale = fx.scale
        let refs = fx.refs()
        let rootPCs = refs.map { degreePC(root: $0.root, scale: $0.scale, degree: $0.degree) }
        let pcsList = refs.map { r in Array(Set(app.chordFreqsFor(r, octaveShift: 0).map { mod12(midiOf($0)) })) }
        let plain = refs.map { plainVoicing(app, $0) }
        let real = RealSmooth(); real.app.scale = fx.scale
        let smooth = refs.map { real.voice($0) }
        let anchor = plain.map { Double($0.reduce(0, +)) / Double($0.count) }.reduce(0, +) / Double(plain.count)
        func run(_ sv: SmoothVoicer) -> [Voicing] {
            var out: [Voicing] = []
            for i in 0..<refs.count { out.append(sv.pick(pcs: pcsList[i], rootPC: rootPCs[i], prev: out.last, anchorCenter: anchor)) }
            return out
        }
        let prop = run(SmoothVoicer())
        var rooted = SmoothVoicer(); rooted.wBassRoot = 5; rooted.wBassLeap = 0.1
        let propRooted = run(rooted)
        print("--- \(fx.name)  [\(fx.language)] ---")
        for (label, vs) in [("plain   ", plain), ("SMOOTH  ", smooth), ("PROPOSED", prop), ("PROP-ROOT", propRooted)] {
            let m = measure(vs, rootPCs: rootPCs)
            agg[label.trimmingCharacters(in: .whitespaces), default: []].append(m)
            print("  \(label) \(vs.map { pad(fmtV($0), 14) }.joined(separator: "| "))")
            print("           total \(String(format: "%.1f", m.total))  max \(m.maxLeap)  common \(String(format: "%.2f", m.commonTones))  bass \(String(format: "%.1f", m.bassMove))  root-bass \(String(format: "%.0f", 100 * m.rootInBass))%  drift \(String(format: "%.1f", m.centroidDrift))  range \(String(format: "%.1f", m.centroidRange))")
        }
    }
    print("\n=== Averages over \(fixtures.count) fixtures ===")
    for k in ["plain", "SMOOTH", "PROPOSED", "PROP-ROOT"] {
        let ms = agg[k]!
        func avg(_ f: (VoiceMetrics) -> Double) -> String { String(format: "%.2f", ms.map(f).reduce(0, +) / Double(ms.count)) }
        print("  \(pad(k, 9)) total/transition \(avg { $0.total })  worst single leap \(String(format: "%.1f", ms.map { Double($0.maxLeap) }.reduce(0, +) / Double(ms.count)))  common tones \(avg { $0.commonTones })  bass move \(avg { $0.bassMove })  root-in-bass \(avg { 100 * $0.rootInBass })%  centroid range \(avg { $0.centroidRange })")
    }
}
