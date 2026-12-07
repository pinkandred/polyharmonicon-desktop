import Foundation
import PolyharmoniconCore

// Parameter access for the desktop ENGINE / SOUND / FX workspaces.
//
// The instrument's sound parameters live behind the hardware's eight encoders: each mode has pages, each
// page eight slots, and AppState.knobReadout / encoderDisplayValue / applyEncoder read and write them.
// The desktop shows many pages at once, so it *peeks*: it points the encoder surface at (mode, page), reads
// or writes through the very same functions, and puts the surface back exactly as it was. Nothing about the
// parameters is re-implemented — including MAP (LFO target assignment), which lives inside applyEncoder.

extension AppState {
    /// Run `body` with the encoder surface pointed at (mode, page); restore it afterwards (and keep the
    /// change counter untouched, so peeking never makes the panel think something changed).
    func deskPeek<T>(mode m: Mode, page pIn: Int, _ body: () -> T) -> T {
        let om = mode, op = page, ofx = selectedFxSlot, ofb = fxBank, rev = PHChange.revision
        let opicker = fxPickerOpen           // leaving FX closes the picker; a peek must not
        // FX pages: 0…5 slots, 6…11 FX LFOs, 12…17 the second encoder bank (B) of slots 1…6 (delay-family slots have up to 12 parameters)
        var p = pIn
        var bank = 0
        if m == .FX && p >= 12 { bank = 1; p -= 12 }
        if mode != m { mode = m }
        page = p
        if m == .FX { selectedFxSlot = min(5, p); fxBank = bank }
        let r = body()
        if mode != om { mode = om }
        page = op; selectedFxSlot = ofx; fxBank = ofb
        if fxPickerOpen != opicker { fxPickerOpen = opicker }
        PHChange.counter.value = rev
        return r
    }

    func deskKnobs(mode m: Mode, page p: Int) -> [[String: Any]] {
        deskPeek(mode: m, page: p) {
            (0..<8).map { i -> [String: Any] in
                let r = knobReadout(i)
                var d: [String: Any] = ["name": r.name, "readout": r.value, "value": encoderDisplayValue(i), "unused": r.name == "—"]
                if let pid = encoderParamId(i) { d["pid"] = pid; d["mod"] = isModTarget(pid) }
                return d
            }
        }
    }

    func deskSetKnob(mode m: Mode, page p: Int, slot i: Int, value v: Double) {
        deskPeek(mode: m, page: p) { applyEncoder(i, max(0, min(100, v))) }
    }
    func deskResetKnob(mode m: Mode, page p: Int, slot i: Int) {
        deskPeek(mode: m, page: p) { resetEncoderToDefault(i) }
    }
}

/// MULTI-TAP's pattern as the engine will place it (event time in steps, level 0…1, side −1/+1), for the faceplate graphic.
func multiTapViz(_ c: FXSlotConfig) -> [[String: Any]] {
    guard c.type == "delay", c.mode == "multitap2" else { return [] }
    let p = c.params
    let pat = DLMap.patternIndex(p["PATTERN"] ?? 0)
    let ev = DLPatterns.events(pat)
    let n = min(min(DLMap.tapCount(p["TAPS"] ?? 28), DLPatterns.maxTaps(pat)), ev.t.count)
    let d = ((p["SHAPE"] ?? 65) - 50) / 50
    let poly = pat == 4 || pat == 5
    return (0..<n).map { i -> [String: Any] in
        let x = n > 1 ? Double(i) / Double(n - 1) : 0
        let g = d >= 0 ? exp(-d * 2.6 * x) : exp(-(-d) * 2.6 * (1 - x))
        let side = poly ? (ev.v[i] == 0 ? -1.0 : 1.0) : (i % 2 == 0 ? -1.0 : 1.0)
        return ["t": ev.t[i], "g": g, "s": side * (p["WIDTH"] ?? 60) / 100]
    }
}

enum DeskParams {
    /// The MOD rack exposes the supported modulation generators without manufacturing DSP-only source types.
    static func mod(_ s: AppState) -> [[String: Any]] {
        let t = s.track
        return (0..<9).map { slot -> [String: Any] in
            let synth = slot < 3
            let available = synth ? s.soundPageNames.contains("LFO\(slot + 1)") : true
            let idx = synth ? slot : slot - 3
            let bank = synth ? "synth" : "fx"
            let lfo = available ? (synth ? s.synthLFOs[t][idx] : s.fxLFOs[t][idx]) : LFOConfig()
            let page = available ? (synth ? (s.soundPageNames.firstIndex(of: "LFO\(idx + 1)") ?? 0) : 6 + idx) : 0
            let knobs = available ? s.deskKnobs(mode: synth ? .SOUND : .FX, page: page) : []
            return ["available": available, "type": available ? "LFO" : "EMPTY", "bank": bank, "idx": idx,
                    "page": page, "knobs": knobs, "on": lfo.enabled, "target": lfo.targetId, "wave": lfo.waveform,
                    "armed": available && (s.mappingLfo.map { $0.track == t && $0.idx == idx && $0.bank == bank } ?? false)]
        }
    }
    /// All pages of the current SOUND / FX group for the selected track: [{name, knobs}].
    static func pages(_ s: AppState) -> [String: Any]? {
        switch s.mode {
        case .SOUND:
            let names = s.soundPageNames
            return ["mode": "SOUND", "pages": names.enumerated().map { i, n in ["name": n, "knobs": s.deskKnobs(mode: .SOUND, page: i)] as [String: Any] }]
        case .FX:
            return ["mode": "FX", "pages": (0..<18).map { i in
                ["name": i < 6 ? "SLOT \(i + 1)" : (i < 12 ? "LFO \(i - 5)" : "SLOT \(i - 11) B"), "knobs": s.deskKnobs(mode: .FX, page: i)] as [String: Any] }]
        default: return nil
        }
    }

    /// FX chain overview for the selected track (order, types, modes, sync) + the effect catalogue.
    static func fx(_ s: AppState) -> [String: Any] {
        let t = s.track
        var d: [String: Any] = [:]
        d["slots"] = (0..<6).map { i -> [String: Any] in
            let c = s.fxChains[t][i]
            return ["type": c.type, "label": fxType(c.type)?.label ?? "—", "mode": c.mode, "modeLabel": fxMode(c.type, c.mode)?.label ?? "",
                    "params": fxParams(c.type, c.mode), "values": fxParams(c.type, c.mode).map { c.params[$0] ?? 0 },
                    "on": !c.bypass, "tone": c.tone, "synced": c.synced, "hasB": s.fxHasBankB(c), "family": s.fxFamilyMode(c), "viz": multiTapViz(c)]
        }
        d["catalogue"] = fxTypes.map { ty -> [String: Any] in
            ["id": ty.id, "label": ty.label, "modes": ty.modes.map { ["id": $0.id, "label": $0.label, "params": $0.params] as [String: Any] }]
        }
        d["selected"] = s.selectedFxSlot
        d["lfos"] = (0..<6).map { i -> [String: Any] in
            let l = s.fxLFOs[t][i]
            return ["rate": l.rate, "depth": l.depth, "wave": l.waveform, "synced": l.synced, "target": l.targetId,
                    "armed": s.mappingLfo.map { $0.bank == "fx" && $0.track == t && $0.idx == i } ?? false]
        }
        return d
    }
}
