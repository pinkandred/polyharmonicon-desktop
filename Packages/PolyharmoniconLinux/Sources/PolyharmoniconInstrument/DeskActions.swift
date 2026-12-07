import Foundation
import PolyharmoniconCore

// Write side of the desktop faceplate. Every action calls the same AppState paths the iPad panel and
// the classic Qt panel use; nothing here re-implements musical behavior.

/// Desktop-only UI state that is not part of a project (brushes, view choices, tape machine).
final class DeskState: @unchecked Sendable {
    nonisolated(unsafe) static let shared = DeskState()
    var chordBrushVar: String? = nil
    var masterVol = 0.6
    var masterDim = false
    var masterMute = false
    // Tape machine (SR-1). The speed is a machine setting, not part of a project: it is remembered across launches in
    // <data>/tape.json (a missing or unreadable file means 15 ips). ON and DRIVE start fresh, as before.
    var tapeOn = false
    var tapeDrive = 0.4
    var tapeSpeed = 15

    static var tapeSettingsURL: URL { polyharmoniconDataDirectory().appendingPathComponent("tape.json") }
    /// Read the remembered tape speed and hand it to the engine (launch, main thread).
    func loadTapeSettings() {
        if let d = try? Data(contentsOf: Self.tapeSettingsURL),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let v = o["speed"] as? Int, v == 15 || v == 30 {
            tapeSpeed = v
        }
        SynthEngine.shared.tape.set(speed: tapeSpeed == 30 ? .ips30 : .ips15)
    }
    func saveTapeSettings() {
        if let d = try? JSONSerialization.data(withJSONObject: ["speed": tapeSpeed]) { try? d.write(to: Self.tapeSettingsURL, options: .atomic) }
    }
}

let deskActions: [String: Action] = {
    var t: [String: Action] = [:]
    let A = { appState! }

    // ---- shell ----
    t["deskTrack"] = { a in A().track = max(0, min(AppState.trackCount - 1, int(a, 0))); return nil }     // an absolute track 0…15 (selecting one on the other page flips the page)
    t["deskTrackPage"] = { a in                                                                    // PAGE: [] = the other bank, [n] = bank n (0 = tracks 1–8, 1 = tracks 9–16)
        let s = A()
        if a.isEmpty { s.toggleTrackPage() } else { s.setTrackPage(int(a, 0)) }
        return nil
    }
    t["deskScale"] = { a in
        let s = A()
        s.root = max(0, min(11, int(a, 0)))
        let name = str(a, 1)
        if Theory.scales[name] != nil { s.scale = name }
        return nil
    }
    t["deskOctave"] = { a in
        let s = A(), tr = s.track
        if s.trackTypes[tr] == "melodic" || s.trackTypes[tr] == "chord" { s.adjustOctave(tr, int(a, 0) > 0 ? 1 : -1) }
        return nil
    }
    t["deskChromatic"] = { _ in let s = A(); s.chromatic[s.track].toggle(); return nil }
    t["deskMode"] = { a in
        // ENGINE and SOUND workspaces both drive the SOUND encoder group (engine choice goes through applyEngineEncoder).
        let s = A()
        let name = str(a, 0)
        let m: Mode = name == "ENGINE" ? .SOUND : (Mode(rawValue: name) ?? .none)
        if s.mode != m { s.mode = m }
        return nil
    }
    t["deskPattern"] = { a in
        let s = A(), i = max(0, min(15, int(a, 0)))
        if s.isQueueRecording { s.queuePattern(i) } else { s.selectPattern(i) }
        return nil
    }
    t["deskPatternOp"] = { a in
        let s = A()
        switch str(a, 0) {
        case "copy": s.copyPattern()
        case "paste": s.pastePattern()
        case "duplicate":                       // copy this pattern into the next slot and move there
            s.copyPattern()
            s.selectPattern((s.activePattern + 1) % 16)
            s.pastePattern()
        case "mutate": s.mutateNow(track: s.track)
        case "undo": s.undo()
        default: break
        }
        return nil
    }

    // ---- project / settings (the same menu items the iPad utility bar walks through) ----
    t["deskMenu"] = { a in
        let s = A(), name = str(a, 0)
        if let i = s.menuItems.firstIndex(where: { $0 == name || $0.hasPrefix(name) }) {
            s.menuCursor = i
            s.menuEnter()
            s.menuOpen = false
        }
        return nil
    }
    t["deskSlot"] = { a in A().projectSlot = max(0, min(7, int(a, 0))); return nil }
    t["deskSave"] = { _ in _ = A().saveProject(); return nil }
    t["deskLoad"] = { _ in _ = A().loadProject(); return nil }

    // ---- engine group (track type / engine / strip mode / chord behaviour): the hardware ENGINE encoders ----
    t["deskEngineSlot"] = { a in A().applyEngineEncoder(int(a, 0), num(a, 1)); return nil }
    t["deskStripMode"] = { a in
        let s = A(), n = s.stripModeOptions(s.track).count
        if n > 1 { s.applyEngineEncoder(4, (Double(max(0, min(n - 1, int(a, 0)))) + 0.5) / Double(n) * 100) }
        return nil
    }
    t["deskHumanize"] = { a in let s = A(); s.probTime[s.track] = max(0, min(100, int(a, 0))); return nil }

    // ---- generative: GENERATE · TRANSFORM · DRIFT · KEEP / RETURN / LOCK · DERIVE (the same functions the panel's menu walks) ----
    t["deskGen"] = { a in
        let s = A()
        switch str(a, 0) {
        case "generate": s.generateTrack()
        case "chaos": s.chaosTrack()
        case "mutate": s.mutateNow(track: s.track)
        case "keep": s.keepTrack()
        case "return": s.returnHome()
        case "rotateR": s.transformTrack(.rotate(1))
        case "rotateL": s.transformTrack(.rotate(-1))
        case "reverse": s.transformTrack(.reverse)
        case "invert": s.transformTrack(.invert)
        case "thin": s.transformTrack(.thin)
        case "fill": s.transformTrack(.fill)
        case "semiUp": s.transformTrack(.transpose(1))
        case "semiDown": s.transformTrack(.transpose(-1))
        case "octUp": s.transformTrack(.transpose(12))
        case "octDown": s.transformTrack(.transpose(-12))
        case "derive": s.deriveVoice(kind: a.count > 1 ? int(a, 1) : nil)
        case "deriveNudge": s.deriveNudge(int(a, 1) >= 0 ? 1 : -1)
        case "deriveOctave": s.setDeriveOctave(int(a, 1))               // the derived voice's own register, −3 … +3
        case "bassFromKick": s.bassFromKick()
        case "leaveRoom": s.leaveRoom()
        case "answerRests": s.answerRests()
        case "undo": s.undo()
        case "pin": s.togglePin(row: int(a, 1), step: int(a, 2))
        default: break
        }
        return nil
    }
    t["deskGenSet"] = { a in
        let s = A(), tr = s.track
        switch str(a, 0) {
        case "drift": s.seqMutation[tr] = max(0, min(100, int(a, 1)))
        case "tether": s.driftTether[tr] = max(0, min(5, int(a, 1))); s.driftRun[tr] = nil
        case "lock": s.toggleLock(1 << max(0, min(2, int(a, 1))))
        case "role": s.genRoleSel[tr] = max(0, min(2, int(a, 1)))
        case "complexity": s.genComplexity = max(0, min(100, int(a, 1)))
        case "density": s.genDensity = max(0, min(100, int(a, 1)))
        case "sync": s.genSync = max(0, min(100, int(a, 1)))
        case "pitchLoop": s.setPitchLoop(int(a, 1))
        case "accentLoop": s.setAccentLoop(int(a, 1))
        case "era": s.driftEra = int(a, 1) == 0 ? 0 : 1; s.resetGenerativeRun(keepLoops: true); s.legacyHome = [:]
        default: break
        }
        return nil
    }

    // ---- master section (the output level ahead of the tape machine) ----
    let applyMaster = {
        let d = DeskState.shared
        let v = d.masterMute ? 0 : d.masterVol * (d.masterDim ? pow(0.25, 1.0 / 3.0) : 1)      // DIM = −12 dB on the cubic taper
        SynthEngine.shared.setMasterVolume(v)
        PHChange.bump()
    }
    t["deskMaster"] = { a in DeskState.shared.masterVol = max(0, min(1, num(a, 0))); applyMaster(); return nil }
    t["deskMasterDim"] = { a in DeskState.shared.masterDim = bool(a, 0); applyMaster(); return nil }
    t["deskMasterMute"] = { a in DeskState.shared.masterMute = bool(a, 0); applyMaster(); return nil }

    // ---- parameter pages (ENGINE / SOUND / FX): same encoder surface the hardware uses, addressed by page ----
    func modeOf(_ n: String) -> Mode { n == "FX" ? .FX : .SOUND }
    t["deskKnob"] = { a in A().deskSetKnob(mode: modeOf(str(a, 0)), page: int(a, 1), slot: int(a, 2), value: num(a, 3)); return nil }
    t["deskKnobReset"] = { a in A().deskResetKnob(mode: modeOf(str(a, 0)), page: int(a, 1), slot: int(a, 2)); return nil }
    t["deskPresetCursor"] = { a in
        let s = A(); s.loadSoundPresetsIfNeeded()
        if !s.soundPresets.isEmpty { s.presetCursor = max(0, min(s.soundPresets.count - 1, int(a, 0))) }
        return nil
    }
    // LOAD / SAVE / DELETE of the SOUND ▸ LIB page: the same one-shot encoder actions the hardware uses (twist up, then re-arm)
    t["deskPreset"] = { a in
        let s = A(); s.loadSoundPresetsIfNeeded()
        guard let libPage = s.soundPageNames.firstIndex(of: "LIB") else { return nil }
        let slot = ["load": 1, "save": 2, "delete": 3][str(a, 0)] ?? -1
        guard slot > 0 else { return nil }
        s.deskPeek(mode: .SOUND, page: libPage) {
            let sh = s.shift
            if slot == 3 { s.shift = true }
            s.applyEncoder(slot, 0); s.applyEncoder(slot, 100); s.applyEncoder(slot, 0)
            s.shift = sh
        }
        return nil
    }
    t["deskFxType"] = { a in
        let s = A(); let slot = max(0, min(5, int(a, 0)))
        s.changeFxType(slot, str(a, 1)); s.selectedFxSlot = slot
        return nil
    }
    t["deskFxMode"] = { a in let s = A(); s.setFxModeIndex(max(0, min(5, int(a, 0))), max(0, int(a, 1))); return nil }
    t["deskFxSelect"] = { a in A().selectedFxSlot = max(0, min(5, int(a, 0))); return nil }
    t["deskFxPower"] = { a in A().toggleFxBypass(max(0, min(5, int(a, 0)))); return nil }
    t["deskLfoPower"] = { a in A().toggleLfoEnabled(str(a, 0), max(0, min(5, int(a, 1)))); return nil }
    t["deskFxSync"] = { a in A().toggleFxSync(max(0, min(5, int(a, 0)))); return nil }
    t["deskMap"] = { a in A().setMappingLfo(int(a, 0), int(a, 1), str(a, 2)); return nil }

    // ---- pattern chain (a groovebox's answer to a song: an ordered list of patterns, not a timeline) ----
    t["deskChain"] = { a in
        let s = A()
        switch str(a, 0) {
        case "append": s.chainAppend(max(0, min(15, int(a, 1))))
        case "insert": s.chainInsertStep(after: int(a, 1))
        case "delete": s.chainDeleteStep(int(a, 1))
        case "set": s.chainSetStep(int(a, 1), pattern: int(a, 2))
        case "clear": s.clearChain()
        case "queue": s.toggleQueueRecording()
        case "bounce": if !s.isBouncing { s.startBounce() }
        case "capture": s.captureTrackLoop()
        case "cursor": s.chainCursor = max(0, min(max(0, s.songChain.count - 1), int(a, 1)))
        default: break
        }
        return nil
    }
    t["deskPatternClear"] = { _ in
        // CLEAR PATTERN (all tracks) — the same menu action the hardware offers
        let s = A(); if let i = s.menuItems.firstIndex(of: "CLEAR PATTERN (ALL TRACKS)") { s.menuCursor = i; s.menuEnter(); s.menuOpen = false }
        return nil
    }

    // ---- mixer ----
    t["deskMute"] = { a in A().toggleMuteMix(max(0, min(AppState.trackCount - 1, int(a, 0)))); return nil }
    // FOLLOW (melodic tracks): OFF → SNAP → LINE → TRANSPOSE → OFF, same cycle as SHIFT + the track key
    t["deskFollow"] = { a in let s = A(), t = max(0, min(AppState.trackCount - 1, int(a, 0))); if s.trackTypes[t] == "melodic" { s.toggleFollow(t) }; return nil }
    t["deskSolo"] = { a in A().toggleSolo(max(0, min(AppState.trackCount - 1, int(a, 0)))); return nil }
    t["deskVol"] = { a in A().setVol(max(0, min(AppState.trackCount - 1, int(a, 0))), num(a, 1)); return nil }
    t["deskPan"] = { a in A().setPan(max(0, min(AppState.trackCount - 1, int(a, 0))), num(a, 1)); return nil }

    // ---- chord pads / chord sequencer ----
    t["deskChordDown"] = { a in
        let s = A()
        let deg = int(a, 0), v = str(a, 1)
        let ref = ChordRef(root: s.root, scale: s.scale, degree: deg, variation: v.isEmpty ? nil : v,
                           label: DeskModel.roman(s.scale, deg))
        DeskState.shared.chordBrushVar = v.isEmpty ? nil : v
        s.selectedDiscoveryChord = ref
        s.chordAnchorDegree = deg
        let key = "dchord-\(deg)-\(v)"
        let g = s.padGateBegin(); padGates[key] = g
        s.padGate(g) { s.voiceChordRef(ref, track: s.track) }
        return nil
    }
    t["deskChordUp"] = { a in
        let s = A()
        let key = "dchord-\(int(a, 0))-\(str(a, 1))"
        if let g = padGates.removeValue(forKey: key) { s.padGateEnd(g) }
        return nil
    }
    t["deskChordSet"] = { a in A().deskChordSet(step: int(a, 0), degree: int(a, 1), hold: int(a, 2), variation: A().activeMod ?? DeskState.shared.chordBrushVar); return nil }
    t["deskChordLen"] = { a in A().deskChordLen(step: int(a, 0), hold: int(a, 1)); return nil }
    t["deskChordVar"] = { a in A().deskChordVariation(step: int(a, 0), variation: str(a, 1)); return nil }
    t["deskChordBrush"] = { a in
        let v = str(a, 0)
        DeskState.shared.chordBrushVar = v.isEmpty ? nil : v
        A().activeMod = ["7th", "sus4", "add9", "Inv1"].contains(v) ? v : nil   // the pads' modifier column mirrors the brush
        PHChange.bump(); return nil
    }
    t["deskChordClear"] = { a in A().deskChordClear(step: int(a, 0)); return nil }
    t["deskChordMove"] = { a in A().deskChordMove(from: int(a, 0), to: int(a, 1), degree: int(a, 2)); return nil }
    // ---- melodic roll / drum grid / chord roll editing ----
    // args: fromRow, fromStep (−1 = new note), step, deg, semi, len (−1 = keep/auto), nudge (−1 = keep/0), vel (−1 = keep/default)
    t["deskNoteSet"] = { a in
        let fr = int(a, 0), fs = int(a, 1)
        A().rollNoteSet(from: fr >= 0 && fs >= 0 ? (fr, fs) : nil, step: int(a, 2), deg: int(a, 3), semi: int(a, 4),
                        len: num(a, 5) >= 0 ? int(a, 5) : nil, nudge: num(a, 6) >= 0 ? int(a, 6) : nil, vel: num(a, 7) >= 0 ? num(a, 7) : nil)
        return nil
    }
    // chromatic entry: same but the pitch is semitones above the scale root
    t["deskNoteSetSemitone"] = { a in
        let s = A(); let r = s.rollDegree(semitone: int(a, 3))
        let fr = int(a, 0), fs = int(a, 1)
        s.rollNoteSet(from: fr >= 0 && fs >= 0 ? (fr, fs) : nil, step: int(a, 2), deg: r.deg, semi: r.semi,
                      len: num(a, 4) >= 0 ? int(a, 4) : nil, nudge: num(a, 5) >= 0 ? int(a, 5) : nil, vel: num(a, 6) >= 0 ? num(a, 6) : nil)
        return nil
    }
    t["deskNoteClear"] = { a in A().rollNoteClear(row: int(a, 0), step: int(a, 1)); return nil }
    t["deskNoteDetail"] = { a in A().rollNoteDetail(row: int(a, 0), step: int(a, 1), key: str(a, 2), value: num(a, 3)); return nil }
    t["deskAuditionDown"] = { a in
        let s = A()
        var deg = int(a, 0), semi = int(a, 1)
        if bool(a, 2) { let r = s.rollDegree(semitone: int(a, 0)); deg = r.deg; semi = r.semi }     // arg 2 = chromatic (semitones)
        if let old = padGates.removeValue(forKey: "aud") { s.padGateEnd(old) }
        let g = s.padGateBegin(); padGates["aud"] = g
        s.padGate(g) { s.rollAudition(deg: deg, semi: semi) }
        return nil
    }
    t["deskAuditionUp"] = { _ in
        if let g = padGates.removeValue(forKey: "aud") { A().padGateEnd(g) }
        return nil
    }
    t["deskDrumSet"] = { a in A().deskDrumSet(lane: int(a, 0), step: int(a, 1), on: bool(a, 2)); return nil }
    t["deskDrumDetail"] = { a in A().deskDrumDetail(lane: int(a, 0), step: int(a, 1), key: str(a, 2), value: num(a, 3)); return nil }
    t["deskDrumLaneClear"] = { a in A().deskDrumLaneClear(lane: int(a, 0)); return nil }
    t["deskDrumLaneProb"] = { a in A().deskDrumLaneProb(lane: int(a, 0), key: str(a, 1), value: int(a, 2)); return nil }
    t["drumAudition"] = { a in let s = A(); s.playDrum(max(0, min(15, int(a, 0))), s.track, 0.8); return nil }
    t["deskPadParam"] = { a in
        let s = A(), pad = max(0, min(15, int(a, 0))), key = str(a, 1), v = num(a, 2)
        s.selectDrumPad(track: s.track, pad: pad)
        if ["pitch", "decay", "punch", "noise"].contains(key) { s.setDrumParam(track: s.track, pad: pad, key: key, value: v) }
        else {
            s.updateEditingSample(s.track) { smp in
                switch key {
                case "start": smp.startFrame = max(0, min(Int(v / 100 * Double(smp.frameCount)), smp.endFrame - 1))
                case "end": smp.endFrame = max(smp.startFrame + 1, min(Int(v / 100 * Double(smp.frameCount)), smp.frameCount))
                case "gain": smp.gain = v / 100 * 2
                default: break
                }
            }
        }
        return nil
    }
    t["deskQuantize"] = { a in A().deskQuantize(strength: num(a, 0)); return nil }
    t["deskGranScrub"] = { a in A().granularScrub(CGFloat(num(a, 0))); return nil }
    t["deskTexXY"] = { a in let s = A(); s.texturePerformXY(s.track, x: num(a, 0), y: num(a, 1)); return nil }
    t["deskTexPreset"] = { a in let s = A(); s.texturePresetTap(s.track, max(0, min(7, int(a, 0)))); return nil }
    t["deskTexAuto"] = { a in let s = A(); s.texAutoSet(s.track, step: int(a, 0), row: int(a, 1)); return nil }
    t["deskPage"] = { a in let s = A(); s.seqPage[s.track] = max(0, min(3, int(a, 0))); return nil }
    t["deskSeqLen"] = { a in let s = A(); s.seqLength[s.track] = max(1, min(64, int(a, 0))); return nil }

    // ---- tape machine (SR-1): tape emulation on the output, and RECORD of the resulting stereo output ----
    t["deskTape"] = { a in
        DeskState.shared.tapeOn = bool(a, 0)
        SynthEngine.shared.tape.set(on: DeskState.shared.tapeOn)
        PHChange.bump(); return nil
    }
    t["deskTapeDrive"] = { a in
        DeskState.shared.tapeDrive = max(0, min(1, num(a, 0)))
        SynthEngine.shared.tape.set(drive: DeskState.shared.tapeDrive)
        PHChange.bump(); return nil
    }
    t["deskTapeSpeed"] = { a in
        let v = int(a, 0) == 30 ? 30 : 15
        let d = DeskState.shared
        if d.tapeSpeed != v { d.tapeSpeed = v; d.saveTapeSettings() }
        SynthEngine.shared.tape.set(speed: v == 30 ? .ips30 : .ips15)
        PHChange.bump(); return nil
    }
    t["deskTapeTransport"] = { a in
        let d = DeskState.shared, tape = SynthEngine.shared.tape
        switch str(a, 0) {
        case "play": d.tapeOn.toggle(); tape.set(on: d.tapeOn)                 // PLAY runs the machine: the tape is in the circuit
        case "stop": tape.stopRecording()
        case "rec":
            if tape.isRecording { tape.stopRecording() } else { tape.startRecording(sampleRate: SynthEngine.shared.currentSampleRate) }
        default: break
        }
        PHChange.bump()
        return nil
    }
    // ---- SMPL v2: loop / zones / capture / AUTO SAMPLE (every gesture the faceplate and the tests make goes through here) ----
    t["smp"] = { a in
        let s = A(), w = SamplerWorkflow.shared, tr = s.track
        switch str(a, 0) {
        case "capKind": w.setKind(CaptureKind(rawValue: max(0, min(3, int(a, 1)))) ?? .input); w.refreshSources()
        case "capSource": w.selected = max(0, int(a, 1))
        case "capRefresh": w.refreshSources()
        case "capArm": _ = w.arm()
        case "capDisarm": w.disarm()
        case "capRec": w.toggleRecord()
        case "capTap": w.resampleTrack = max(0, min(ResampleTap.masterSource, int(a, 1)))
        case "capOpt":
            let v = bool(a, 2)
            switch str(a, 1) { case "trim": w.options.autoTrim = v; case "norm": w.options.normalize = v; case "root": w.options.detectRoot = v; case "zone": w.addAsZone = v; default: break }
        case "autoSet":
            let v = num(a, 2)
            switch str(a, 1) {
            case "trigger": w.auto.trigger = max(0, min(AutoConfig.midiOutTrigger, Int(v)))
            case "low": w.auto.low = max(0, min(127, Int(v)))
            case "high": w.auto.high = max(0, min(127, Int(v)))
            case "step": w.auto.step = max(1, min(24, Int(v)))
            case "length": w.auto.length = max(0.1, min(10, v))
            case "tail": w.auto.tail = max(0, min(10, v))
            case "layers": w.auto.layers = max(1, min(8, Int(v)))
            case "channel": w.auto.midiChannel = max(0, min(15, Int(v)))
            case "dest": w.auto.midiDest = max(0, min(32, Int(v)))
            default: break
            }
        case "autoStart": w.startAuto()
        case "autoCancel": w.cancelAuto()
        case "autoKeep": w.keepAuto()
        case "autoUndo": w.undoAuto()
        case "zoneSelect": s.selectedZone[tr] = max(0, min(max(0, s.trackZones[tr].count - 1), int(a, 1)))
        case "zoneRemove": s.removeZone(track: tr, index: int(a, 1))
        case "zoneAutoMap": s.ensureZones(tr); s.autoMapZones(track: tr)
        case "zoneAdd": s.openSampleBrowser(track: tr, slot: 100)
        case "zoneAddSample":                                           // by library index
            let i = int(a, 1); if s.sampleLibrary.indices.contains(i) { s.addZone(track: tr, sampleId: s.sampleLibrary[i].id) }
        case "zoneSet":
            let zi = int(a, 1), v = num(a, 3)
            guard s.ensureZones(tr), s.trackZones[tr].indices.contains(zi) else { break }
            switch str(a, 2) {
            case "lowKey": s.trackZones[tr][zi].lowKey = max(0, min(127, Int(v)))
            case "highKey": s.trackZones[tr][zi].highKey = max(0, min(127, Int(v)))
            case "lowVel": s.trackZones[tr][zi].lowVel = max(1, min(127, Int(v)))
            case "highVel": s.trackZones[tr][zi].highVel = max(1, min(127, Int(v)))
            case "root": s.trackZones[tr][zi].rootMidi = max(0, min(127, Int(v)))
            case "tune": s.trackZones[tr][zi].tuneCents = max(-100, min(100, v))
            default: break
            }
            s.reloadSampleForTrack(track: tr)
        case "sample":                                                   // direct edit of the focused sample (frames or flags)
            let v = num(a, 2)
            s.updateEditingSample(tr) { sm in
                switch str(a, 1) {
                case "start": sm.startFrame = max(0, min(Int(v), sm.endFrame - 1))
                case "end": sm.endFrame = max(sm.startFrame + 1, min(Int(v), sm.frameCount))
                case "loopMode": sm.loopMode = max(0, min(2, Int(v))); if sm.loopMode != 0 { AppState.ensureLoopRegion(&sm) }
                case "loopStart": sm.loopStart = max(0, Int(v))
                case "loopEnd": sm.loopEnd = min(sm.frameCount, Int(v))
                case "crossfade": sm.crossfade = max(0, Int(v))
                case "reverse": sm.reverse = v != 0
                case "oneShot": sm.oneShot = v != 0
                case "root": sm.rootMidi = max(0, min(127, Int(v)))
                case "tune": sm.tuneCents = max(-100, min(100, v))
                case "gain": sm.gain = max(0, min(4, v))
                case "attack": sm.attackMs = max(0, min(2000, v))
                case "release": sm.releaseMs = max(0, min(8000, v))
                default: break
                }
            }
        case "autoTrim":                                                 // re-run silence trim / onset / root detection on the focused sample (non-destructive)
            if let sm = s.editingSample(tr) {
                let mono = sm.bufferR.map { r in zip(sm.buffer, r).map { max(abs($0), abs($1)) } } ?? sm.buffer
                let r = SampleAnalysis.trimSilence(mono, sampleRate: sm.sampleRate)
                let root = SampleAnalysis.detectRoot(Array(sm.buffer[r.start..<max(r.start, r.end)]), sampleRate: sm.sampleRate)
                s.updateEditingSample(tr) { x in
                    if r.end - r.start > 16 { x.startFrame = r.start; x.endFrame = r.end }
                    x.gain = min(4, SampleAnalysis.normalizeGain(Array(mono[x.trimStart..<x.trimEnd]), targetDB: -1))
                    if let root { x.rootMidi = root.midi; x.tuneCents = -root.cents.rounded(); x.rootDetected = true }
                }
            }
        case "closeBrowser": s.exitSampleAssign()
        case "play":                                                     // [track, note, velocity 0…1, hold seconds, delay seconds]: any track, sample-accurate (tests, listening renders)
            let trk = max(0, min(AppState.trackCount - 1, int(a, 1))), nt = int(a, 2), vel = num(a, 3) > 0 ? num(a, 3) : 0.8, hold = max(0.02, num(a, 4)), delay = max(0, num(a, 5))
            let sr = SynthEngine.shared.currentSampleRate
            let t0 = SynthEngine.shared.sampleTime() + Int64((0.02 + delay) * sr)
            let (p1, p2) = s.resolveSynth(trk)
            let g = s.padGateBegin()
            s.withSchedule(t0) { s.padGate(g) { s.playPitched(track: trk, freq: 440 * pow(2.0, Double(nt - 69) / 12), level: vel, p1: p1, p2: p2) } }
            SynthEngine.shared.noteOff(gateId: g, atSample: t0 + Int64(hold * sr))
        case "legacy": s.samplerLegacy[tr] = bool(a, 1); s.reloadSampleForTrack(track: tr)
        case "velFade": s.samplerVelFade[tr] = max(0, min(32, int(a, 1))); s.reloadSampleForTrack(track: tr)
        case "audition":
            let note = int(a, 1), vel = num(a, 2) > 0 ? num(a, 2) : 0.8
            SynthEngine.shared.samplerNoteOn(track: tr, note: note, velocity: vel, level: vel, gateId: 0, drum: false)
        default: break
        }
        PHChange.bump(); return nil
    }
    return t
}()
