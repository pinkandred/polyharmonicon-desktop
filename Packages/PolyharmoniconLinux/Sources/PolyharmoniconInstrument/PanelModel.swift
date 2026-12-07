import Foundation
import PolyharmoniconCore

// Read side of the Qt front panel: one JSON snapshot describing everything the faceplate shows,
// built from the same AppState properties and helper functions the SwiftUI panel reads.

enum PanelModel {
    static func snapshot(_ s: AppState) -> [String: Any] {
        var m: [String: Any] = [:]
        let t = s.track
        m["rev"] = PHChange.revision
        m["samples"] = s.sampleLibrary.count
        m["recordingSample"] = s.recordingSample
        m["playing"] = s.playing
        m["recording"] = s.recording
        m["shift"] = s.shift
        m["mode"] = s.mode.rawValue
        m["track"] = t
        m["bpm"] = s.bpm
        m["workspace"] = s.workspaceMode.rawValue
        m["key"] = Theory.keys[s.root]
        m["scale"] = s.scale.uppercased()
        m["trackType"] = s.trackTypes[t]
        m["trackColor"] = trackHex[t]
        m["steps"] = s.seqLength[t]
        m["playhead"] = s.playCol[t]
        m["overlay"] = ["label": s.overlayLabel ?? "", "value": s.overlayValue]
        // the eight selectors of the current track page (PAGE 1 = tracks 1–8, PAGE 2 = tracks 9–16)
        m["trackPage"] = s.trackPage
        m["tracks"] = (0..<AppState.tracksPerPage).map { sel -> [String: Any] in
            let i = s.trackForSelector(sel)
            return ["type": s.trackTypes[i], "color": trackHex[i], "follow": s.follow[i] && s.trackTypes[i] == "melodic",
                    "held": s.heldTrack == i, "muted": s.muted[i], "index": i, "selected": s.track == i]
        }
        m["knobs"] = knobs(s)
        let gs = s.encoderGridState()
        m["gridTitle"] = gs.title
        m["gridAccent"] = gs.accent
        m["modes"] = editModes.map { ["name": $0.rawValue, "color": modeColorHex[$0] ?? "#735B50", "active": s.mode == $0] as [String: Any] }
        m["util"] = utilKeys(s)
        m["strip"] = strip(s)
        m["pageJump"] = pageJump(s)
        m["seq"] = seqGrid(s)
        m["pads"] = padGrid(s)
        m["display"] = display(s)
        m["octCaption"] = s.shift ? s.pageLegend : "OCT"
        m["desk"] = DeskModel.section(s)
        return m
    }

    // MARK: encoders

    static func knobs(_ s: AppState) -> [[String: Any]] {
        (0..<8).map { i in
            let r = s.knobReadout(i)
            let pid = s.encoderParamId(i)
            var d: [String: Any] = [
                "name": r.name, "readout": r.value, "value": s.encoderDisplayValue(i),
                "color": encoderHex[i], "legend": AppState.encoderShiftLegends[i],
                "active": s.activeEncoder == i, "unused": r.name == "—",
            ]
            if let pid { d["pid"] = pid; d["modulated"] = s.isModTarget(pid); d["live"] = s.moddedParam(pid, s.encoderDisplayValue(i)) }
            return d
        }
    }

    // MARK: utility keys

    static func utilKeys(_ s: AppState) -> [[String: Any]] {
        let base: [(String, String, String)] = [("menu", "MENU", "MENU"), ("up", "UP", "▲"), ("down", "DOWN", "▼"), ("enter", "ENTER", "⏎")]
        let shifted: [(String, String, String)] = [("clearLatch", "CLR LTCH", "⌫"), ("toggleStepRec", "STEP REC", "●"),
                                                    ("togglePoly", "POLY INP", "♫"), ("clearTrack", "CLR TRK", "✕")]
        let legends = ["⇧CLR LTCH", "⇧STEP REC", "⇧POLY", "⇧CLR TRK"]
        let t = s.track
        let items = s.shift ? shifted : base
        return items.enumerated().map { i, it in
            var lit = false
            switch it.0 {
            case "toggleStepRec": lit = s.stepRecordActive[t]
            case "togglePoly": lit = s.seqPolyMode[t]
            case "clearLatch": lit = s.latchedStep != nil
            default: break
            }
            return ["action": it.0, "label": it.1, "glyph": it.2, "lit": lit,
                    "legend": s.shift ? base[i].1 : legends[i]]
        }
    }

    // MARK: touch strip

    static func strip(_ s: AppState) -> [String: Any] {
        let mode = s.stripDisplayMode
        var d: [String: Any] = ["mode": mode]
        if mode == "STRUM" || mode == "HOLD", let dst = s.strumRedirect(s.track) { d["target"] = dst }
        return d
    }

    // MARK: page-jump takeover (mode button held)

    static func pageJump(_ s: AppState) -> [String: Any] {
        guard let m = s.pageJumpMode else { return ["active": false] }
        return ["active": true, "names": s.pageJumpNames, "cur": s.pageCur, "tint": modeColorHex[m] ?? "#735B50"]
    }

    // MARK: sequencer grid (top well)

    static func seqGrid(_ s: AppState) -> [String: Any] {
        let t = s.track
        let type = s.trackTypes[t]
        let page = min(s.seqPage[t], 3)
        let pc = s.playCol[t]
        let len = s.seqLength[t]
        var rows: [[[String: Any]]] = []
        var rowColors: [String] = []
        func cell(_ on: Bool, _ si: Int, _ row: Int, cursor: Bool = false, oct: Int = 0, held: Bool, latched: Bool) -> [String: Any] {
            ["on": on, "play": pc == si, "en": si < len, "cur": cursor, "oct": oct, "held": held, "latched": latched]
        }
        switch type {
        case "chord":
            for row in 0..<8 {
                rowColors.append(trackHex[t])
                rows.append((0..<16).map { col in
                    let step = page * 16 + col
                    let ref = s.progressionHolder[step]
                    let degRow: Int? = ref.map { 7 - ((($0.degree % 7) + 7) % 7) }
                    return cell(degRow == row, step, row, held: s.heldStep?.si == step, latched: s.latchedStep?.si == step)
                })
            }
        case "texture":
            for row in 0..<8 {
                rowColors.append(trackHex[t])
                rows.append((0..<16).map { col in
                    let si = page * 16 + col
                    return cell(s.texAutoSteps[t][si] == row, si, row, held: false, latched: false)
                })
            }
        case "drum":
            for row in 0..<8 {
                rowColors.append(drumHex[row])
                let armed = s.armedDrumLane == row
                let voice = row + s.drumSeqBank[t] * 8                     // drum rows are voices; this grid shows one bank
                rows.append((0..<16).map { col in
                    let si = page * 16 + col
                    return cell(s.seqs[t][voice][si], si, row, cursor: armed,
                                held: s.heldStep == StepRef(row: voice, si: si), latched: s.latchedStep == StepRef(row: voice, si: si))
                })
            }
        default:
            for row in 0..<8 {
                rowColors.append(trackHex[t])
                rows.append((0..<16).map { col in
                    let si = page * 16 + col
                    let on = s.seqs[t][row][si]
                    let cursor = s.seqCursor[t] == si && s.seqs[t][s.lastPlayed[t]][si] == false
                    return cell(on, si, row, cursor: cursor, oct: on ? s.seqOct[t][row][si] : 0,
                                held: s.heldStep == StepRef(row: row, si: si), latched: s.latchedStep == StepRef(row: row, si: si))
                })
            }
        }
        return ["kind": type, "rows": rows, "colors": rowColors, "page": page]
    }

    // MARK: performance pads (bottom well)

    static func padGrid(_ s: AppState) -> [String: Any] {
        let t = s.track
        let tc = trackHex[t]
        var rows: [[[String: Any]]] = []
        let kind = s.trackTypes[t]
        func pad(_ label: String = "", color: String, level: Double = 0, emphasized: Bool = false, dim: Bool = false,
                 sub: String = "", act: [Any] = []) -> [String: Any] {
            ["label": label, "color": color, "level": level, "emph": emphasized, "dim": dim, "sub": sub, "act": act]
        }
        switch kind {
        case "drum":
            let hex = "#C78080", fillHex = "#9BA35F"
            rows.append((0..<8).map { c in
                pad(color: hex, level: s.activePerfFx == c && s.activePerfFxTrack == t ? 0.72 : 0,
                    emphasized: s.activePerfFx == c && s.activePerfFxTrack == t, act: ["perfFx", c])
            })
            rows.append((0..<8).map { c in
                pad(color: fillHex, level: s.activeFill == c && s.activeFillTrack == t ? 0.72 : 0,
                    emphasized: s.activeFill == c && s.activeFillTrack == t, act: ["fill", c])
            })
            rows.append((0..<8).map { c in
                let on = s.drumFxTarget[t][c]
                return pad("FX · FILL", color: drumHex[c], level: on ? 0.48 : 0, emphasized: on, act: ["drumTarget", c])
            })
            rows.append((0..<8).map { c in
                let loaded = s.sampleFor(s.trackSampleIds[t][c]) != nil
                let sel = s.selectedSamplePad[t] == c
                return pad(color: drumHex[c], level: sel ? 0.42 : (loaded ? 0.18 : 0), emphasized: sel, act: ["drumSlot", c])
            })
        case "chord":
            let base = min(s.seqPage[t], 2)
            let mods: [(String, String, String)] = [("7th", "7th", "#9BA35F"), ("sus4", "sus4", "#9BA35F"), ("add9", "add9", "#28656A"), ("INV", "Inv1", "#C78080")]
            for dr in 0..<4 {
                let r = base + (3 - dr)
                let rc = chordRowHex[min(r, 7)]
                var row: [[String: Any]] = []
                let locked = s.effectiveLockedRow(r)
                for c in 0..<7 {
                    if let ls = locked {
                        let R = (0..<7).map { romanNumeral(scale: ls.scale, degree: $0) }
                        let hl = s.chordAnchorRow == r && s.chordAnchorDegree == c
                        row.append(pad(R[c], color: rc, level: 0.20, emphasized: hl, act: ["chord", r, c]))
                    } else if r == s.suggestionZone && c < s.suggestionRow.count {
                        let sug = s.suggestionRow[c]
                        row.append(pad(sug.label, color: rc, level: 0, dim: true, sub: s.bestFitHomeLabel(sug), act: ["chord", r, c]))
                    } else {
                        row.append(pad(color: rc, dim: true))
                    }
                }
                let md = mods[dr]
                row.append(pad(md.0, color: md.2, level: s.activeMod == md.1 ? 0.72 : 0, emphasized: s.activeMod == md.1, act: ["mod", md.1]))
                rows.append(row)
            }
        case "texture":
            let color = trackHex[t]
            for r in 0..<4 {
                rows.append((0..<8).map { c in
                    if r == 3 {
                        let selected = s.texturePreset[t] == c
                        let playing = selected && s.texturePlaying[t]
                        return pad(color: AppState.texturePresetColors[c], level: playing ? 0.84 : (selected ? 0.42 : 0.18),
                                   emphasized: playing || selected, act: ["texPreset", c])
                    }
                    let y = Double(3 - r) / 3.0
                    let curCol = Int((s.granScrub[t] * 7).rounded())
                    let curRow = max(0, min(2, 3 - Int((s.granDensity[t] / 100 * 3).rounded())))
                    let active = c == curCol && r == curRow
                    return pad(color: color, level: active ? 0.55 + 0.35 * y : 0.06 + 0.08 * y, emphasized: active,
                               act: ["texXY", Double(c) / 7.0, y])
                })
            }
        default:
            let chrom = s.chromatic[t]
            let color = chrom ? "#28656A" : tc
            for r in 0..<4 {
                rows.append((0..<8).map { c in
                    let lg = s.melodicPadLegend(row: r, col: c)
                    return pad(lg.label, color: color, emphasized: lg.isRoot, sub: lg.isRoot ? "root" : "", act: ["mel", r, c])
                })
            }
        }
        return ["kind": kind, "rows": rows]
    }

    // MARK: display (the screen)

    static func display(_ s: AppState) -> [String: Any] {
        let t = s.track
        var d: [String: Any] = [:]
        d["tags"] = statusTags(s)
        var zone: [String: Any] = [:]
        if s.menuOpen {
            zone["kind"] = "menu"
            zone["items"] = s.menuItems.enumerated().map { i, it in ["label": s.menuItemLabel(i), "sel": i == s.menuCursor] as [String: Any] }
        } else if s.sampleBrowserOpen {
            zone["kind"] = "browser"
            let isSub = s.sampleBrowserSubmenu == "documents"
            zone["title"] = isSub ? "◆ DISK IMPORT (DOCUMENTS)" : "◆ SAMPLE BROWSER"
            if let tgt = s.sampleAssignTarget, s.trackTypes[tgt.track] == "drum" { zone["pad"] = tgt.slot + 1 }
            var items: [[String: Any]] = []
            if isSub {
                items = s.documentFiles.enumerated().map { i, f in ["label": f.lastPathComponent, "desc": "", "sel": i == s.sampleBrowserCursor] }
            } else {
                for (i, it) in s.sampleBrowserItems().enumerated() {
                    var label = "", desc = ""
                    switch it {
                    case .diskImport: label = "＋ DISK IMPORT (DOCUMENTS)"
                    case .importFile: label = "＋ IMPORT VIA SYSTEM DIALOG"
                    case .recordMic: label = s.recordingSample ? "■ STOP RECORDING" : "● RECORD NEW SAMPLE"
                    case .unassign: label = "✕ UNASSIGN PAD SLOT"
                    case .sample(let smp):
                        let assigned = s.sampleAssignTarget.map { s.trackSampleIds[$0.track][$0.slot] == smp.id } ?? false
                        label = "\(assigned ? "✓ " : "")\(smp.name.prefix(18))"
                        desc = String(format: "%.2fs", Double(smp.frameCount) / max(1, smp.sampleRate))
                    }
                    items.append(["label": label, "desc": desc, "sel": i == s.sampleBrowserCursor])
                }
            }
            zone["items"] = items
            zone["empty"] = isSub && s.documentFiles.isEmpty
        } else if s.fxPickerOpen {
            zone["kind"] = "fxpicker"
            zone["title"] = "FX SLOT \(s.selectedFxSlot + 1) — SELECT EFFECT"
            zone["items"] = fxTypes.enumerated().map { i, ty in ["label": ty.label, "sel": i == s.fxPickerCursor] as [String: Any] }
        } else if s.heldStep != nil || s.latchedStep != nil {
            zone["kind"] = "step"
            zone["title"] = s.heldStep == nil ? "STEP LATCH" : "P-LOCK"
            zone["text"] = s.stepBanner()
            zone["hint"] = s.heldStep == nil ? "DOUBLE TAP STEP TO RELEASE" : "HOLD STEP · TURN ENCODERS"
        } else if s.mode == .PTRN {
            zone["kind"] = "ptrn"
            zone["patterns"] = (0..<16).map { ["active": s.activePattern == $0, "has": s.patternHasData($0)] as [String: Any] }
            zone["chain"] = s.songChain.map { $0 + 1 }
            zone["chainPlaying"] = s.chainPlayingIndex
            zone["chainView"] = s.ptrnChainView
            zone["queue"] = s.isQueueRecording
            zone["bouncing"] = s.isBouncing
            zone["bounce"] = s.bounceProgress
            zone["clip"] = s.patternClipboardFull
        } else if s.mode == .ENGINE {
            // Same choices the two ENGINE encoders make; the list only makes them discoverable.
            zone["kind"] = "engine"
            zone["types"] = AppState.engineTypeOrder.enumerated().map { i, n in
                ["label": n.uppercased(), "sel": s.trackTypes[t] == n, "value": (Double(i) + 0.5) / Double(AppState.engineTypeOrder.count) * 100] as [String: Any] }
            if s.trackTypes[t] == "melodic" {
                let order = AppState.melodicEngineOrder
                zone["engines"] = order.enumerated().map { i, e in
                    ["label": AppState.engineLabel(e), "sel": s.trackEngine[t] == e, "value": (Double(i) + 0.5) / Double(order.count) * 100] as [String: Any] }
            }
        } else if s.mode == .MIX {
            zone["kind"] = "mix"
            zone["strips"] = (0..<8).map { i -> [String: Any] in
                ["vol": s.vol[i], "pan": s.pan[i], "muted": s.muted[i], "solo": s.soloed[i], "color": trackHex[i]]
            }
        } else if s.mode == .SOUND {
            zone["kind"] = "sound"
            let engine = s.trackEngine[t]
            let isDrum = s.trackTypes[t] == "drum"
            let hasSample = s.trackHasSample(t)
            zone["label"] = soundLabel(s, engine)
            zone["page"] = s.currentPageLabel
            zone["isDrum"] = isDrum
            zone["engine"] = engine
            if isDrum && engine != 2 && !hasSample {
                zone["pads"] = (0..<16).map { ["name": drumNames[$0], "sel": s.selectedSamplePad[t] == $0] as [String: Any] }
            } else if isDrum {
                zone["pads"] = (0..<8).map { ["name": "\($0 + 1)", "sel": s.selectedSamplePad[t] == $0,
                                            "filled": s.trackSampleIds[t][$0] != nil] as [String: Any] }
            }
            if !isDrum && engine != 2 && engine != 3 && engine != 4 && engine != 5 {
                let raw = RealtimeScope.shared.getSamples()
                let n = 160, step = max(1, raw.count / n)
                zone["scope"] = stride(from: 0, to: raw.count - step + 1, by: step).prefix(n).map { Double(raw[$0]) }
                let o = s.tracks[t].osc1
                zone["adsr"] = [o.attack, o.decay, o.sustain, o.release]
            }
            if engine == 4 {
                let fp = s.fmParams[t]
                zone["fm"] = ["ratio": FMRatioTable.label(knob0to100: fp.ratio), "depth": String(format: "%.1f", fp.depth / 100 * 12),
                              "carrier": Int(fp.carrierLevel), "mod": Int(fp.modLevel),
                              "amp": [fp.attack, fp.decay, fp.sustain, fp.release],
                              "modenv": [fp.modAttack, fp.modDecay, fp.modSustain, fp.modRelease]] as [String: Any]
                zone["scope"] = { () -> [Double] in
                    let raw = RealtimeScope.shared.getSamples(); let step = max(1, raw.count / 160)
                    return stride(from: 0, to: raw.count - step + 1, by: step).prefix(160).map { Double(raw[$0]) } }()
            }
            if engine == 2 || engine == 3 || (isDrum && hasSample) {
                var b: [[String: Any]] = []
                let slot = s.editingSlot(t)
                b.append(["id": "load", "label": s.trackSampleIds[t][slot] != nil ? "REPLACE" : "LOAD"])
                b.append(["id": "rec", "label": s.recordingSample ? "■ STOP" : "● REC"])
                if s.editingSample(t) != nil { b.append(["id": "aud", "label": "▶ AUD"]) }
                if s.editingSample(t) != nil || (!isDrum && hasSample) { b.append(["id": "clear", "label": "✕ CLEAR"]) }
                zone["buttons"] = b
                if let smp = s.editingSample(t) {
                    let raw = smp.buffer; let bins = 200
                    let per = max(1, raw.count / bins)
                    zone["wave"] = (0..<bins).map { i -> Double in
                        var m: Float = 0; let a = i * per, e = min(raw.count, a + per)
                        if a < e { for k in a..<e { m = max(m, abs(raw[k])) } }; return Double(m) }
                    zone["trim"] = [Double(smp.trimStart) / Double(max(1, raw.count)), Double(smp.trimEnd) / Double(max(1, raw.count))]
                }
            }
        } else if s.mode == .FX {
            zone["kind"] = "fx"
            let sl = s.selectedFxSlot
            let slot = s.fxChains[t][sl]
            zone["slot"] = sl + 1
            zone["type"] = slot.type
            zone["mode"] = fxMode(slot.type, slot.mode)?.label ?? ""
            zone["chain"] = (0..<6).map { i -> [String: Any] in
                let c = s.fxChains[t][i]
                return ["type": c.type == "none" ? "—" : (fxType(c.type)?.label ?? c.type), "sel": i == sl]
            }
        } else {
            zone["kind"] = "info"
            zone["lines"] = [["STEPS", "\(s.seqLength[t])"]]
            if s.trackTypes.contains("chord"), let ref = s.activeChordRef {
                zone["chord"] = "\(ref.label.uppercased()) · \(Theory.keys[ref.root]) \(ref.scale.prefix(3).uppercased())"
            }
        }
        d["zone"] = zone
        d["importing"] = s.importing
        return d
    }

    static func soundLabel(_ s: AppState, _ engine: Int) -> String {
        let t = s.track
        let isDrum = s.trackTypes[t] == "drum"
        if engine == 3 { return s.isTexture(t) ? "TEXTURE" : "GRANULAR" }
        if engine == 4 { return "LOST FM" }
        if engine == 5 { return "MIDI OUT" }
        if engine == 6 && !isDrum { return "DRONE" }
        if engine == 2 || (isDrum && s.trackHasSample(t)) { return isDrum ? "KIT" : "SAMPLE" }
        if isDrum { return "DRUM" }
        return engine == 1 ? "WAVETABLE" : "SCOPE"
    }

    /// The always-present status strip (same chips, same conditions as the iPad display).
    static func statusTags(_ s: AppState) -> [[String: Any]] {
        let t = s.track
        var out: [[String: Any]] = []
        func tag(_ text: String, _ kind: String) { out.append(["text": text, "kind": kind]) }
        tag("TRK \(t + 1)", "track")
        tag(s.trackTypes[t].uppercased(), "dim")
        if s.trackTypes[t] == "melodic" && s.chromatic[t] { tag("CHROM", "chrom") }
        if s.follow[t] { tag("FOL:" + AppState.followModeName(s.followMode[t]), "track") }
        if s.seqPolyMode[t] { tag("POLY", "accent") }
        if s.stepRecordActive[t] { tag("S-REC", "warn") }
        if s.trackTypes[t] == "drum" {
            if let l = s.armedDrumLane { tag(drumNames[l + s.drumSeqBank[t] * 8].uppercased(), "track") } else { tag("MACRO", "dim") }
        }
        if s.dicePeriod > 0 { tag("DICE \(s.dicePeriod)LP", "accent") }
        if s.driftEra == 0, s.seqMutReset[t] > 0 { tag("MUT⌂\(s.seqMutReset[t])", "dim") }
        if s.driftEra == 1, s.seqMutation[t] > 0 { tag("DRIFT \(s.seqMutation[t])", "accent") }
        if s.genLock[t] != 0 { tag("LOCK " + (s.genLock[t] & 1 != 0 ? "P" : "") + (s.genLock[t] & 2 != 0 ? "R" : "") + (s.genLock[t] & 4 != 0 ? "V" : ""), "warn") }
        if s.pitchLoop[t] > 0 { tag("P-LOOP \(s.pitchLoop[t])", "accent") }
        if s.accentLoop[t] > 0 { tag("A-LOOP \(s.accentLoop[t])", "accent") }
        if let l = s.deriveLink[t], l.pattern == s.activePattern { tag("↳T\(l.src + 1) \(GenDerive.Kind(rawValue: l.kind % 6)?.name ?? "")", "track") }
        if s.probTime[t] > 0 { tag("HUM \(s.probTime[t])", "dim") }
        if s.seqSwing[t] > 0 { tag("SWG \(s.seqSwing[t])", "dim") }
        if s.midiInputEnabled && MIDIEngine.shared.sourceCount > 0 { tag("MIDI \(MIDIEngine.shared.sourceCount)", "dim") }
        return out
    }
}
