import Foundation
import PolyharmoniconCore

// Read side of the desktop faceplate ("desk"): one JSON section describing what the morphing workspace
// draws. Everything here is derived from AppState — the desktop UI owns no musical state.

let deskScaleOrder = ["Major", "Minor", "Dorian", "Phrygian", "Lydian", "Mixolydian"]
private let flatKeys = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]
private let chordFriendlyTypes: Set<String> = ["melodic", "chord", "drum", "texture"]

enum DeskModel {
    static func section(_ s: AppState) -> [String: Any] {
        var d: [String: Any] = [:]
        let t = s.track
        d["root"] = s.root
        d["scale"] = s.scale
        d["keyNames"] = flatKeys
        d["scales"] = deskScaleOrder
        d["scaleTones"] = scaleTones(s)
        d["octave"] = s.padOctave[t]
        d["activePattern"] = s.activePattern
        d["clipboard"] = s.patternClipboardFull
        d["tracks"] = (0..<AppState.trackCount).map { trackInfo(s, $0) }     // all sixteen; the faceplate shows the eight of `trackPage`
        d["trackPage"] = s.trackPage
        d["tracksPerPage"] = AppState.tracksPerPage
        d["patterns"] = (0..<16).map { patternInfo(s, $0) }
        d["seq"] = seq(s)
        d["harmony"] = harmony(s)
        d["ptrn"] = ptrn(s)
        if let pp = DeskParams.pages(s) { d["params"] = pp }
        d["fx"] = DeskParams.fx(s)
        d["mod"] = DeskParams.mod(s)
        d["mapping"] = s.mappingLfo.map { ["track": $0.track, "idx": $0.idx, "bank": $0.bank] } ?? [:]
        d["engineMain"] = engineInfo(s)
        d["perf"] = perf(s)
        d["chromatic"] = s.chromatic[t]
        d["strip"] = s.stripDisplayMode
        let sopts = s.stripModeOptions(t)
        d["stripOptions"] = sopts
        d["stripIndex"] = min(max(0, s.stripMode[t]), sopts.count - 1)
        d["humanize"] = s.probTime[t]
        d["engineSlots"] = (0..<8).map { i -> [String: Any] in
            let r = s.engineReadout(i)
            return ["name": r.name, "readout": r.value, "value": s.engineValue(i)]
        }
        let dests = s.strumDestOptions(t)
        d["strumDests"] = dests
        d["chordSet"] = ["voiceLead": s.chordVoiceLead[t], "sustain": s.chordSustain[t], "strum": s.chordStrum[t],
                         "dest": s.strumDest[t], "padSilent": s.chordPadSilent[t], "brush": s.activeMod ?? DeskState.shared.chordBrushVar ?? ""] as [String: Any]
        d["metronome"] = s.metronome
        d["projectSlot"] = s.projectSlot
        d["slotHasData"] = (0..<8).map { s.projectSlotHasData($0) }
        d["midiSync"] = s.midiSyncEnabled
        d["hasUndo"] = s.hasUndo
        d["gen"] = gen(s)
        d["master"] = ["vol": DeskState.shared.masterVol, "dim": DeskState.shared.masterDim, "mute": DeskState.shared.masterMute] as [String: Any]
        let tp = SynthEngine.shared.tape
        d["tape"] = ["on": DeskState.shared.tapeOn, "drive": DeskState.shared.tapeDrive, "speed": DeskState.shared.tapeSpeed, "rec": tp.isRecording,
                     "lastFile": tp.lastFile?.lastPathComponent ?? ""] as [String: Any]
        d["menu"] = s.menuItems.enumerated().filter { !AppState.generativeMenuNames.contains($0.element) }
            .map { i, it in ["name": it, "label": s.menuItemLabel(i)] as [String: Any] }
        return d
    }

    // MARK: generative (GENERATE · TRANSFORM · DRIFT · KEEP / RETURN / LOCK · DERIVE · dimension loops)

    static func gen(_ s: AppState) -> [String: Any] {
        let t = s.track
        var d: [String: Any] = [:]
        d["era"] = s.driftEra
        d["drift"] = s.seqMutation[t]
        d["tether"] = s.driftTether[t]
        d["tetherNames"] = GenDrift.tetherNames
        d["locks"] = s.genLock[t]
        d["role"] = s.genRoleSel[t]
        if s.isSeqTrack(t) { d["roleAuto"] = ["drums", "bass", "melody", "ambient"][s.genRole(t).rawValue] }
        d["complexity"] = s.genComplexity; d["density"] = s.genDensity; d["sync"] = s.genSync
        d["roll"] = s.generateCount
        d["pitchLoop"] = s.pitchLoop[t]; d["accentLoop"] = s.accentLoop[t]
        d["loopOptions"] = AppState.pitchLoopOptions
        d["undoDepth"] = s.undoDepth
        d["kinds"] = GenDerive.Kind.allCases.map { $0.name }
        if let l = s.deriveLink[t], l.pattern == s.activePattern {
            d["derive"] = ["src": l.src, "kind": l.kind % GenDerive.Kind.allCases.count, "phase": l.phase, "octave": l.octaveShift,
                           "name": GenDerive.Kind(rawValue: l.kind % GenDerive.Kind.allCases.count)?.name ?? ""] as [String: Any]
        }
        d["derivedBy"] = (0..<AppState.trackCount).filter { s.deriveLink[$0]?.src == t && s.deriveLink[$0]?.pattern == s.activePattern }
        if s.isSeqTrack(t) {
            // DRIFT made visible: notes the machine has ADDED (ghosts) and authored notes it has SILENCED, in the same shape the roll draws notes
            let g = s.driftGhosts(t)
            let iv = Theory.scales[s.scale] ?? Theory.scales["Minor"]!
            func note(_ r: Int, _ c: Int, authored: Bool) -> [String: Any] {
                let ci = authored ? CellInfo(vel: s.seqVel[t][r][c], oct: s.seqOct[t][r][c], gate: s.seqGate[t][r][c], semi: s.seqSemi[t][r][c], nudge: s.seqNudge[t][r][c], cond: 0)
                                  : s.cellInfo(t, r, c)
                if s.trackTypes[t] == "drum" { return ["r": r, "s": c, "vel": ci.vel, "nudge": ci.nudge] }
                let deg = absDegree(row: r, oct: ci.oct)
                let oct = Int(floor(Double(deg) / 7.0)), idx = ((deg % 7) + 7) % 7
                let st = 12 * oct + iv[idx] + ci.semi
                return ["r": r, "s": c, "deg": deg, "semi": ci.semi, "st": st, "len": max(1, ci.gate), "auto": ci.gate == 0, "vel": ci.vel, "nudge": ci.nudge,
                        "name": noteName(s, st)]
            }
            d["ghosts"] = g.added.map { note($0.row, $0.step, authored: false) }
            d["silenced"] = g.removed.map { note($0.row, $0.step, authored: true) }
        }
        return d
    }

    // MARK: harmony (SCALE workspace) — everything comes from the engine's own theory

    static func harmony(_ s: AppState) -> [String: Any] {
        let iv = Theory.scales[s.scale] ?? Theory.scales["Minor"]!
        let minorish = minorLikeScales.contains(s.scale)
        let funcs = minorish ? ["T", "S", "T", "S", "D", "S", "D"] : ["T", "S", "T", "S", "D", "T", "D"]
        var d: [String: Any] = [:]
        d["degrees"] = (0..<7).map { deg -> [String: Any] in
            func ref(_ v: String?) -> ChordRef { ChordRef(root: s.root, scale: s.scale, degree: deg, variation: v, label: roman(s.scale, deg)) }
            func notes(_ v: String?) -> [String] {
                var ds = [deg, deg + 2, deg + 4]
                if v == "7th" { ds.append(deg + 6) } else if v == "add9" { ds.append(deg + 8) }
                return ds.map { flatKeys[(s.root + 12 * 4 + iv[(($0 % 7) + 7) % 7]) % 12] }
            }
            return ["deg": deg, "roman": roman(s.scale, deg), "func": funcs[deg], "triad": chordName(ref(nil)), "seventh": chordName(ref("7th")),
                    "ninth": chordName(ref("add9")), "notes": notes(nil), "notes7": notes("7th"), "tone": iv[deg]]
        }
        d["related"] = AppState.relatedScales(s.scale).map { r -> [String: Any] in
            let root = (s.root + r.rootOffset) % 12
            return ["root": root, "scale": r.scale, "name": "\(flatKeys[root]) \(r.scale)"]
        }
        d["scaleIntervals"] = deskScaleOrder.map { name in ["name": name, "intervals": Theory.scales[name] ?? [], "mode": Theory.scaleNames[name] ?? name.uppercased()] as [String: Any] }
        return d
    }

    // MARK: pattern chain (PTRN workspace)

    static func ptrn(_ s: AppState) -> [String: Any] {
        ["chain": s.songChain, "playingIndex": s.chainPlayingIndex, "queue": s.isQueueRecording, "bouncing": s.isBouncing,
         "bounce": s.bounceProgress, "clip": s.patternClipboardFull, "cursor": s.chainCursor, "hasUndo": s.hasUndo]
    }

    // MARK: engine

    /// Everything the ENGINE workspace needs besides the parameter pages: type/engine choices, the live scope,
    /// the sample waveform and its trim, granular playback position.
    static func engineInfo(_ s: AppState) -> [String: Any] {
        let t = s.track
        var d: [String: Any] = [:]
        d["types"] = AppState.engineTypeOrder
        d["type"] = s.trackTypes[t]
        d["engines"] = AppState.melodicEngineOrder.map { ["id": $0, "label": AppState.engineLabel($0)] as [String: Any] }
        d["engine"] = s.trackEngine[t]
        d["isTexture"] = s.isTexture(t)
        d["hasSample"] = s.trackHasSample(t)
        d["samplerTriggers"] = (0..<AppState.trackCount).map { SynthEngine.shared.samplerTriggerCount(track: $0) }   // diagnostics: routing tests assert a non-SMPL track stays at 0
        let raw = s.mode == .SOUND ? RealtimeScope.shared.getSamples() : []
        let n = 200, step = max(1, raw.count / n)
        d["scope"] = raw.isEmpty ? [] : stride(from: 0, to: raw.count - step + 1, by: step).prefix(n).map { Double(raw[$0]) }
        if s.mode == .SOUND, let smp = s.editingSample(t) {
            let buf = smp.buffer, bins = 240, per = max(1, buf.count / bins)
            d["wave"] = (0..<bins).map { i -> Double in
                var m: Float = 0; let a = i * per, e = min(buf.count, a + per)
                if a < e { for k in a..<e { m = max(m, abs(buf[k])) }; }; return Double(m) }
            d["trim"] = [Double(smp.trimStart) / Double(max(1, buf.count)), Double(smp.trimEnd) / Double(max(1, buf.count))]
            d["sampleName"] = smp.name
            d["sampleSeconds"] = Double(smp.frameCount) / max(1, smp.sampleRate)
        }
        d["granPos"] = s.granScrub[t]
        if s.mode == .SOUND {
            s.loadSoundPresetsIfNeeded()
            d["presets"] = ["names": s.soundPresets.map { $0.name }, "cursor": s.presetCursor] as [String: Any]
        }
        if s.trackEngine[t] == 4 {
            let idx = Int(((s.fmParams[t].algo ?? 0) / 100 * 7).rounded())
            let r = FMAlgo.routing(idx)
            d["fmAlgo"] = ["name": r.name, "masks": r.masks, "fb": r.fbOp, "x": r.xMask, "y": r.yMask, "index": idx]
        }
        if s.trackEngine[t] == 1, s.mode == .SOUND {
            func frames(_ osc: Int) -> [[Double]] {
                guard let w = s.wavetable(s.oscWavetable[t][osc]) else { return [] }
                return w.frames.map { f in let step = max(1, f.count / 96); return stride(from: 0, to: f.count, by: step).prefix(96).map { Double(f[$0]) } }
            }
            d["wt"] = [frames(0), frames(1)]
        }
        d["granDensity"] = s.granDensity[t]
        d["granVoice"] = s.granQuanta(t) ? 1 : 0
        d["quanta"] = ["dens": s.qDens[t], "grain": s.qGrain[t], "spray": s.qSpray[t], "chaos": s.qChaos[t], "shift": s.qShift[t], "time": s.qTime[t]] as [String: Any]
        d["samples"] = s.sampleLibrary.map { ["name": $0.name, "id": $0.id.uuidString] as [String: Any] }
        if s.samplerPagesActive(t) {
            // SMPL v2: loop markers, zones, capture + AUTO SAMPLE state for the faceplate
            var sm: [String: Any] = ["native": true, "legacy": s.samplerLegacy[t], "velFade": s.samplerVelFade[t], "selectedZone": s.selectedZone[t]]
            if let smp = s.editingSample(t) {
                let n = Double(max(1, smp.frameCount))
                sm["loop"] = [smp.loopMode, Double(smp.loopStart) / n, Double(smp.loopEnd) / n, Double(smp.crossfade) / n]
                sm["info"] = ["root": smp.rootMidi, "tune": smp.tuneCents, "gain": smp.gain, "stereo": smp.isStereo, "origin": smp.origin, "rootDetected": smp.rootDetected,
                              "missing": smp.isMissing, "reverse": smp.reverse, "oneShot": smp.oneShot, "attack": smp.attackMs, "release": smp.releaseMs,
                              "frames": smp.frameCount, "rate": smp.sampleRate, "start": smp.startFrame, "end": smp.endFrame] as [String: Any]
            }
            sm["libCount"] = s.sampleLibrary.count
            sm["zones"] = s.trackZones[t].map { z -> [String: Any] in
                let smp = s.sampleFor(z.sampleId)
                return ["name": smp?.name ?? "MISSING", "lowKey": z.lowKey, "highKey": z.highKey, "lowVel": z.lowVel, "highVel": z.highVel,
                        "root": z.rootMidi ?? smp?.rootMidi ?? 60, "tune": z.tuneCents, "missing": smp?.isMissing ?? true]
            }
            sm["workflow"] = SamplerWorkflow.shared.snapshot()
            d["smpl"] = sm
        }
        return d
    }

    // MARK: tracks

    static func engineName(_ s: AppState, _ t: Int) -> String {
        switch s.trackTypes[t] {
        case "drum": return s.trackHasSample(t) ? "KIT" : "DRUM"
        case "chord": return AppState.engineLabel(s.trackEngine[t])
        case "texture": return "TEXTURE"
        default: return AppState.engineLabel(s.trackEngine[t])
        }
    }

    static func trackInfo(_ s: AppState, _ t: Int) -> [String: Any] {
        let type = s.trackTypes[t]
        let nice: String
        switch type {
        case "drum": nice = "DRUMS"
        case "chord": nice = "CHORDS"
        case "texture": nice = "TEXTURE"
        default: nice = "MELODY"
        }
        return ["type": type, "name": nice, "engine": engineName(s, t), "muted": s.muted[t], "solo": s.soloed[t],
                "vol": s.vol[t], "pan": s.pan[t], "follow": s.follow[t] && type == "melodic",
                "followMode": s.follow[t] ? AppState.followModeName(s.followMode[t]) : "OFF",
                "fx": s.fxChains[t].map { $0.type }, "len": s.seqLength[t], "playCol": s.playCol[t]]
    }

    // MARK: patterns (miniature: tracks × 16 steps)

    static func patternInfo(_ s: AppState, _ i: Int) -> [String: Any] {
        let live = i == s.activePattern
        let seqs = live ? s.seqs : s.patterns[i]
        let chords = live ? s.chordTrackProgression : s.patternChords[i]
        var mini: [String] = []
        for t in 0..<AppState.trackCount {
            var row = ""
            for c in 0..<16 {
                var on = false
                if s.trackTypes[t] == "chord" {
                    on = (chords?[t]?[c]) != nil
                } else if let seqs {
                    for r in 0..<seqs[t].count where seqs[t][r][c] { on = true; break }
                }
                row.append(on ? "1" : "0")
            }
            mini.append(row)
        }
        return ["active": live, "has": s.patternHasData(i), "mini": mini]
    }

    // MARK: scale

    static func scaleTones(_ s: AppState) -> [Int] {
        let iv = Theory.scales[s.scale] ?? Theory.scales["Minor"]!
        return iv.map { ($0 + s.root) % 12 }
    }

    // MARK: sequencer views

    /// Absolute scale degree of a melodic step: rows 7…0 are degrees 0…7 of the octave in `seqOct`.
    static func absDegree(row: Int, oct: Int) -> Int { (7 - row) + 7 * oct }

    static func seq(_ s: AppState) -> [String: Any] {
        let t = s.track
        let type = s.trackTypes[t]
        var d: [String: Any] = ["kind": type, "len": s.seqLength[t], "playCol": s.playCol[t], "page": s.seqPage[t]]
        let iv = Theory.scales[s.scale] ?? Theory.scales["Minor"]!
        d["intervals"] = iv
        switch type {
        case "chord":
            var chords: [[String: Any]] = []
            let prog = s.progressionHolder
            var c = 0
            while c < 64 {
                if let ref = prog[c] {
                    // A chord holds for its `hold` steps, or until the next chord / loop end (stabs are 1 step).
                    var len = max(1, ref.hold)
                    let cap = max(1, s.seqLength[t]) - c
                    len = min(len, cap)
                    var next = c + 1
                    while next < c + len, next < 64 { if prog[next] != nil { break }; next += 1 }
                    len = next - c
                    chords.append(["s": c, "len": len, "name": chordName(ref), "deg": ref.degree, "var": ref.variation ?? "",
                                   "hold": ref.hold])
                }
                c += 1
            }
            d["chords"] = chords
        case "drum":
            var notes: [[String: Any]] = []
            for r in 0..<AppState.laneRows {
                for c in 0..<min(64, s.seqLength[t]) where s.seqs[t][r][c] {
                    notes.append(["r": r, "s": c, "vel": s.seqVel[t][r][c], "nudge": s.seqNudge[t][r][c],
                                  "cond": s.seqStepCond[t][r][c], "pin": s.isPinned(t, r, c)])
                }
            }
            d["hits"] = notes
            d["lanes"] = (0..<AppState.laneRows).map { i -> [String: Any] in
                let smp = s.sampleFor(s.trackSampleIds[t][i])
                let p = s.drumProb[t][i]
                return ["name": smp?.name ?? drumNames[i], "drop": p.trig, "ratchet": p.ratchet, "vel": p.velocity]
            }
        case "texture":
            d["auto"] = (0..<min(64, s.seqLength[t])).map { s.texAutoSteps[t][$0] }
        default:
            var notes: [[String: Any]] = []
            for r in 0..<8 {
                for c in 0..<min(64, s.seqLength[t]) where s.seqs[t][r][c] {
                    let deg = absDegree(row: r, oct: s.seqOct[t][r][c])
                    let semi = s.seqSemi[t][r][c]
                    let oct = Int(floor(Double(deg) / 7.0)), idx = ((deg % 7) + 7) % 7
                    let st = 12 * oct + iv[idx] + semi                    // semitones above the scale root
                    let gate = s.seqGate[t][r][c]
                    notes.append(["r": r, "s": c, "deg": deg, "semi": semi, "st": st, "len": max(1, gate), "auto": gate == 0,
                                  "vel": s.seqVel[t][r][c], "nudge": s.seqNudge[t][r][c], "cond": s.seqStepCond[t][r][c], "pin": s.isPinned(t, r, c),
                                  "name": noteName(s, st)])
                }
            }
            d["notes"] = notes
        }
        return d
    }

    static func noteName(_ s: AppState, _ semisAboveRoot: Int) -> String {
        let pc = (((s.root + semisAboveRoot) % 12) + 12) % 12
        return flatKeys[pc]
    }

    // MARK: chord naming (from the actual intervals the engine voices)

    static func chordName(_ ref: ChordRef) -> String {
        let iv = Theory.scales[ref.scale] ?? Theory.scales["Minor"]!
        func semi(_ deg: Int) -> Int { 12 * Int(floor(Double(deg) / 7.0)) + iv[((deg % 7) + 7) % 7] }
        let r = semi(ref.degree)
        let third = semi(ref.degree + 2) - r, fifth = semi(ref.degree + 4) - r
        var q = ""
        var ext = ""
        switch ref.variation {
        case "sus4": q = "sus4"
        case "7th":
            let sev = semi(ref.degree + 6) - r
            switch (third, fifth, sev) {
            case (4, 7, 10): q = "7"
            case (3, 7, 10): q = "m7"
            case (3, 6, 10): q = "m7♭5"
            case (4, 7, 11): q = "maj7"
            case (3, 7, 11): q = "m(maj7)"
            case (3, 6, 9): q = "dim7"
            default: q = "7"
            }
        case "maj7": q = third == 3 ? "m(maj7)" : "maj7"
        case "add9": q = (third == 3 ? "m" : "") + "add9"
        default:
            switch (third, fifth) {
            case (4, 7): q = ""
            case (3, 7): q = "m"
            case (3, 6): q = "dim"
            case (4, 8): q = "aug"
            default: q = ""
            }
        }
        if ref.variation == "Inv1" { ext = " /1" } else if ref.variation == "Inv2" { ext = " /2" }
        return flatKeys[(ref.root + r) % 12] + q + ext
    }

    // MARK: performance surfaces

    static func perf(_ s: AppState) -> [String: Any] {
        let t = s.track
        let type = s.trackTypes[t]
        var d: [String: Any] = ["kind": type]
        switch type {
        case "chord":
            // The original discovery climb (ContentView.ChordGrid): a 4-row window (bottom row = seqPage, 0…2) onto the
            // climb. Cols 0–6 = locked-row chords or the suggestion row; col 7 = one modifier per row.
            let mods: [(String, String, String)] = [("7th", "7th", "7TH"), ("sus4", "sus4", "SUS4"), ("add9", "add9", "ADD9"), ("Inv1", "Inv1", "INV")]
            let base = min(s.seqPage[t], 2)
            var rows: [[String: Any]] = []
            for dr in 0..<4 {
                let r = base + (3 - dr)
                var cells: [[String: Any]] = []
                let locked = s.effectiveLockedRow(r)
                for c in 0..<7 {
                    if let ls = locked {
                        let R = (0..<7).map { romanNumeral(scale: ls.scale, degree: $0) }
                        let ref = ChordRef(root: ls.root, scale: ls.scale, degree: c, variation: s.activeMod, label: R[c])
                        cells.append(["kind": "locked", "label": R[c], "name": chordName(ref), "hl": s.chordAnchorRow == r && s.chordAnchorDegree == c])
                    } else if r == s.suggestionZone && c < s.suggestionRow.count {
                        let sug = s.suggestionRow[c]
                        cells.append(["kind": "sug", "label": sug.label, "sub": s.bestFitHomeLabel(sug)])
                    } else {
                        cells.append(["kind": "empty"])
                    }
                }
                let m = mods[dr]
                cells.append(["kind": "mod", "label": m.2, "id": m.1, "on": s.activeMod == m.1])
                rows.append(["r": r, "cells": cells])
            }
            d["rows"] = rows
            d["window"] = base
            d["shift"] = s.shift
            d["activeMod"] = s.activeMod ?? ""
            d["activeChord"] = s.selectedDiscoveryChord.map { chordName($0) } ?? ""
        case "drum":
            d["pads"] = (0..<16).map { i -> [String: Any] in
                let smp = s.sampleFor(s.trackSampleIds[t][i])
                let name = smp?.name ?? drumNames[i]
                return ["name": name, "slot": i, "loaded": smp != nil, "sel": s.selectedSamplePad[t] == i]
            }
            // Settings of the selected pad: a synth voice (pitch / decay / punch / noise) or a sample (start / end / gain).
            let pad = min(15, max(0, s.selectedSamplePad[t]))
            if let smp = s.sampleFor(s.trackSampleIds[t][pad]) {
                let n = Double(max(1, smp.frameCount))
                d["settings"] = [["key": "start", "label": "START", "value": Double(smp.startFrame) / n * 100, "def": 0, "readout": "\(Int(Double(smp.startFrame) / n * 100))%"],
                                 ["key": "end", "label": "END", "value": Double(smp.endFrame) / n * 100, "def": 100, "readout": "\(Int(Double(smp.endFrame) / n * 100))%"],
                                 ["key": "gain", "label": "GAIN", "value": smp.gain / 2 * 100, "def": 50, "readout": String(format: "%.2f×", smp.gain)]]
            } else {
                let r = s.drumParams[t][pad]
                d["settings"] = [["key": "pitch", "label": "PITCH", "value": r.pitch, "def": 50, "readout": "\(Int(r.pitch))"],
                                 ["key": "decay", "label": "DECAY", "value": r.decay, "def": 50, "readout": "\(Int(r.decay))"],
                                 ["key": "punch", "label": "PUNCH", "value": r.punch, "def": 50, "readout": "\(Int(r.punch))"],
                                 ["key": "noise", "label": "NOISE", "value": r.noise, "def": 50, "readout": "\(Int(r.noise))"]]
            }
        case "texture":
            d["preset"] = s.texturePreset[t]
            d["playing"] = s.texturePlaying[t]
            d["x"] = s.granScrub[t]
            d["y"] = s.granDensity[t] / 100
            d["hasSource"] = (s.granSource[t] > 0 && s.granSource[t] - 1 != t) || s.sampleFor(s.trackSampleIds[t][0]) != nil
        default:
            let chrom = s.chromatic[t]
            let iv = Theory.scales[s.scale] ?? Theory.scales["Minor"]!
            d["rows"] = (0..<4).map { r in
                (0..<8).map { c -> [String: Any] in
                    if chrom {
                        let semi = (3 - r) * 5 + c - 12
                        let idx = ((s.root + semi) % 12 + 12) % 12
                        let inScale = iv.contains((((semi % 12) + 12) % 12))
                        return ["name": flatKeys[idx], "root": idx == s.root, "in": inScale, "r": r, "c": c]
                    }
                    let deg = (3 - r) * 4 + c - 8
                    let idx = (s.root + iv[((deg % iv.count) + iv.count) % iv.count]) % 12
                    return ["name": flatKeys[idx], "root": idx == s.root, "in": true, "r": r, "c": c]
                }
            }
        }
        return d
    }

    static func roman(_ scale: String, _ degree: Int) -> String {
        let R = (0..<7).map { romanNumeral(scale: scale, degree: $0) }
        return R[((degree % 7) + 7) % 7]
    }
}
