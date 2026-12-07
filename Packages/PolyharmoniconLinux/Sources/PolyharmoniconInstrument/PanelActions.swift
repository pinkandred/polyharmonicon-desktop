import Foundation
import PolyharmoniconCore

// ============================================================
//  Panel gestures — the instrument's front-panel behavior, independent of any UI toolkit.
//  These bodies used to live inside the SwiftUI views in ContentView.swift; they were moved here
//  unchanged so the iPad UI and the Linux (Qt) UI drive the instrument through the same code.
// ============================================================

extension AppState {
    // MARK: encoder block (formerly KnobGrid.apply)

    static let encoderShiftLegends = ["⇧PAGE", "⇧DIR", "⇧SWING", "⇧SPRD", "⇧EUCLID", "⇧ROT", "⇧HOME", "⇧HUMAN"]
    static let seqDirNames = ["FWD", "REV", "PING", "RND", "WALK"]

    /// One encoder turned to `nb` (0…100). Routes by mode exactly as the on-screen knob does.
    func applyEncoder(_ i: Int, _ nb: Double) {
        let dirs = AppState.seqDirNames
        let noteZones = ["OFF", "OCTAVE", "ADJACENT", "IN-SCALE", "WILD", "CHORD"]
        let condNames = AppState.stepCondNames
        markEncoderActive(i)    // invert this encoder's display cell; overlay stays quiet
        let t = track
        if heldStep == nil && mappingLfo != nil, let pid = encoderParamId(i) {
            assignTarget(pid)
            return
        }
        if heldStep != nil { applyStepEncoder(i, nb); return }   // v9 hold-to-edit p-locks
        if mode == .ENGINE { applyEngineEncoder(i, nb); return }
        if mode == .SOUND { applySoundEncoder(i, nb); return }
        if mode == .FX { applyFxEncoder(i, nb); return }
        if mode == .MIX { applyMixEncoder(i, nb); return }
        if mode == .SCALE { applyScaleEncoder(i, nb); return }
        if mode == .PTRN { applyPtrnEncoder(i, nb); return }
        if mode != .SOUND {
            let lane = (trackTypes[t] == "drum") ? armedDrumLane : nil
            func len(_ nb: Double) { let v = Int((nb / 100 * 63).rounded()) + 1; seqLength[t] = v; showOverlay("SEQ LENGTH", "\(v) STEPS") }
            func zone(_ nb: Double) -> Int { min(5, Int(nb / 100 * 6)) }
            func cond(_ nb: Double) -> Int { min(8, Int(nb / 100 * 9)) }
            if shift {                                    // structural + generative layer
                switch i {
                case 0: let v = Int(nb / 100 * 7); seqPage[t] = v; showOverlay("VIEW PAGE", "PAGE \(v + 1)")
                case 1: let v = min(4, Int(nb / 20)); seqPlayDir[t] = v; showOverlay("PLAY DIR", dirs[v])
                case 2: seqSwing[t] = Int(nb); showOverlay("SWING", "\(Int(nb))%")
                case 3: seqSpread[t] = Int(nb); showOverlay("SPREAD", "\(Int(nb))%")
                case 4:                                   // EUCLID HITS (lane-aware)
                    let len = seqLength[t]
                    let h = min(len, Int((nb / 100 * Double(len)).rounded()))
                    applyEuclidFromEncoder(hits: h, rot: nil)
                case 5:                                   // EUCLID ROTATE
                    let len = seqLength[t]
                    let r = min(max(0, len - 1), max(0, Int((nb / 100 * Double(max(1, len - 1))).rounded())))
                    applyEuclidFromEncoder(hits: nil, rot: r)
                case 6:                                   // TETHER (DRIFT era) · mutation home period (legacy era)
                    if driftEra == 1 {
                        let n = min(GenDrift.tetherNames.count - 1, Int(nb / 100 * Double(GenDrift.tetherNames.count)))
                        driftTether[t] = n; driftRun[t] = nil
                        showOverlay("TETHER", GenDrift.tetherNames[n])
                    } else {
                        let opts = AppState.mutResetOpts
                        let v = opts[min(opts.count - 1, Int(nb / 100 * Double(opts.count)))]
                        seqMutReset[t] = v
                        showOverlay("MUT HOME", v == 0 ? "OFF" : "EVERY \(v) LOOPS")
                    }
                default:                                  // HUMAN timing probability
                    probTime[t] = Int(nb)
                    showOverlay("HUMANIZE", "\(Int(nb))%")
                }
            } else if let l = lane {                      // armed drum lane probabilities
                let nm = drumNames[l + drumSeqBank[t] * 8]
                switch i {
                case 0: len(nb)
                case 1: drumProb[t][l + drumSeqBank[t] * 8].trig = Int(nb); showOverlay("\(nm) TRIG", "\(Int(nb))%")
                case 2: drumProb[t][l + drumSeqBank[t] * 8].velocity = Int(nb); showOverlay("\(nm) VEL", "\(Int(nb))%")
                case 3: drumProb[t][l + drumSeqBank[t] * 8].octave = Int(nb); showOverlay("\(nm) OCT", "\(Int(nb))%")
                case 4: let z = zone(nb); drumProb[t][l + drumSeqBank[t] * 8].note = z; showOverlay("\(nm) NOTE", noteZones[z])
                case 5: drumProb[t][l + drumSeqBank[t] * 8].ratchet = Int(nb); showOverlay("\(nm) RATCH", "\(Int(nb))%")
                case 6: let r = cond(nb); drumProb[t][l + drumSeqBank[t] * 8].condition = r; showOverlay("\(nm) COND", condNames[r])
                default: drumProb[t][l + drumSeqBank[t] * 8].mutation = Int(nb); showOverlay("\(nm) \(driftEra == 1 ? "DRIFT" : "MUT")", "\(Int(nb))%")
                }
            } else {                                      // per-track generative macros
                switch i {
                case 0: len(nb)
                case 1: probTrig[t] = Int(nb); showOverlay("TRIG PROB", "\(Int(nb))%")
                case 2: probVelocity[t] = Int(nb); showOverlay("VEL PROB", "\(Int(nb))%")
                case 3: probOctave[t] = Int(nb); showOverlay("OCT PROB", "\(Int(nb))%")
                case 4: let z = zone(nb); probNote[t] = z; showOverlay("NOTE PROB", noteZones[z])
                case 5: probRatchet[t] = Int(nb); showOverlay("RATCHET", "\(Int(nb))%")
                case 6: let r = cond(nb); seqCondition[t] = r; showOverlay("CONDITION", condNames[r])
                default: seqMutation[t] = Int(nb); showOverlay(driftEra == 1 ? "DRIFT" : "MUTATION", "\(Int(nb))%")
                }
            }
        }
    }

    // MARK: touch strip (formerly TouchStrip.touch / release)

    /// The strip's effective mode name for the selected track.
    var stripDisplayMode: String {
        if trackTypes[track] != "drum" && trackEngine[track] == 3 { return "SCRUB" }
        return stripModeName(track)
    }

    func stripTouch(_ f: CGFloat, began: Bool, lastDeg: inout Int) {
        switch stripDisplayMode {
        case "SCRUB":                                           // granular: sample start · arp: playhead
            if trackEngine[track] == 3 { granularScrub(f) }
            else { arpScrubMove(Double(1 - f)) }                // top = high notes
        case "RIDE": arpRideMove(Double(1 - f))                 // top = full intensity
        case "MORPH": wavetableMorph(f)                         // top = Osc1, bottom = Osc2
        case "SCAN":  wavetableScan(f)                          // top = end of table, notes untouched
        case "GLIDE":
            if began { lastDeg = 0; thereminStart(f) } else { thereminMove(f) }
        case "SNAP":
            if began { lastDeg = 0; thereminStartSnapped(f) } else { thereminMoveSnapped(f) }
        case "MOD":  stripModMove(Double(f))
        case "ROLL": stripRollMove(Double(f))
        default:                                                // STRUM / HOLD (chord harp)
            let deg = Int(((1 - f) * 20).rounded())
            if deg != lastDeg { lastDeg = deg; stripHarpPlay(deg) }
        }
    }

    func stripRelease() {
        switch stripDisplayMode {
        case "GLIDE", "SNAP":  thereminStop()
        case "MOD":            stripModEnd()
        case "ROLL":           stripRollEnd()
        case "STRUM", "HOLD":  stripHarpRelease()
        case "SCRUB":          // arp scrub snaps back on-grid; granular scrub just parks
            if trackEngine[track] != 3 { arpScrubEnd() }
        case "RIDE":           arpRideEnd()
        default: break
        }
    }

    // MARK: utility keys (formerly UtilBar.handle)

    var utilCanArmSampleAssign: Bool {
        mode == .SOUND && (trackEngine[track] == 2 || trackEngine[track] == 3 || trackTypes[track] == "drum")
        && !sampleAssignMode && !sampleBrowserOpen && !menuOpen && !fxPickerOpen
    }

    func utilAction(_ action: String) {
        let t = track
        switch action {
        case "menu":
            if sampleBrowserOpen || sampleAssignMode { sampleAssignBack() }   // back out the assign flow
            else if mode == .FX { toggleFxPicker() } else { toggleMenu() }
        case "up":
            if sampleBrowserOpen { sampleBrowserMove(-1) }
            else if fxPickerOpen { fxPickerMove(-1) }
            else if menuOpen { menuMove(-1) }
        case "down":
            if sampleBrowserOpen { sampleBrowserMove(1) }
            else if fxPickerOpen { fxPickerMove(1) }
            else if menuOpen { menuMove(1) }
        case "enter":
            if sampleBrowserOpen { sampleBrowserEnter(shift: shift) }
            else if fxPickerOpen { fxPickerEnter() }
            else if menuOpen { menuEnter() }
            else if utilCanArmSampleAssign { beginSampleAssign() }   // v9 Part 3
        case "clearLatch":
            latchedStep = nil
            showOverlay("STEP LATCH", "OFF")
        case "toggleStepRec":
            stepRecordActive[t].toggle()
            showOverlay("STEP RECORD", stepRecordActive[t] ? "ON" : "OFF")
        case "togglePoly":
            seqPolyMode[t].toggle()
            showOverlay("POLY INPUT", seqPolyMode[t] ? "ON" : "OFF")
        case "clearTrack":
            clearTrack()
        default: break
        }
    }

    // MARK: track rail (formerly TrackRail's press handlers)

    /// `sel` is the position of the selector on the surface (0…7); the track it addresses depends on the current track page.
    func trackRailDown(_ sel: Int) {
        let i = trackForSelector(sel)
        if heldTrack != i { heldTrack = i; heldTrackDidCycle = false }
    }
    func trackRailUp(_ sel: Int) {
        let i = trackForSelector(sel)
        let cycled = heldTrackDidCycle
        heldTrack = nil; heldTrackDidCycle = false
        if cycled { return }
        if shift {
            if trackTypes[i] == "melodic" { toggleFollow(i) }
        } else {
            track = i
        }
    }

    // MARK: melodic pad surface (formerly MelodicPadGrid)

    func melodicPadTrigger(row: Int, col: Int) {
        if chromatic[track] {
            // 4×8: +1 semitone per column, +5 semitones (perfect 4th) per row (like a bass guitar).
            // Bottom row (row 3) = lowest, top row (row 0) = highest.
            melodicTriggerChromatic((3 - row) * 5 + col - 12)
        } else {
            // 4×8: +1 scale degree per column, +4 degrees per row — stays in key.
            melodicTriggerScale((3 - row) * 4 + col - 8)
        }
    }

    /// Label + root flag printed on a melodic pad.
    func melodicPadLegend(row: Int, col: Int) -> (label: String, isRoot: Bool) {
        if chromatic[track] {
            let semi = (3 - row) * 5 + col - 12
            let noteIdx = ((root + semi) % 12 + 12) % 12
            return (Theory.keys[noteIdx], noteIdx == root)
        }
        let iv = Theory.scales[scale] ?? Theory.scales["Minor"]!
        let deg = (3 - row) * 4 + col - 8
        let noteIdx = (root + iv[((deg % iv.count) + iv.count) % iv.count]) % 12
        let isRoot = noteIdx == root
        return (isRoot ? Theory.keys[noteIdx] : "", isRoot)
    }

    func melodicTriggerScale(_ degree: Int) {
        let t = track
        let f = noteFreqFollow(t, degree, padOctave[t])
        let (p1, p2) = resolveSynth(t)
        playPitched(track: t, freq: f, level: 0.8, p1: p1, p2: p2)
        melodicPlace(t, degree)
    }

    func melodicTriggerChromatic(_ semi: Int) {
        let t = track
        let f = Theory.freqChromatic(root: root, semitone: semi, octaveShift: padOctave[t])
        let (p1, p2) = resolveSynth(t)
        playPitched(track: t, freq: f, level: 0.8, p1: p1, p2: p2)
        // Nearest scale degree for the grid + the leftover as the step's accidental, so the exact
        // chromatic note is what gets recorded / placed.
        let deg = nearestDegree(semitoneFromRoot: semi)
        let iv = Theory.scales[scale] ?? Theory.scales["Minor"]!
        let degSemi = 12 * Int(floor(Double(deg) / Double(iv.count))) + iv[((deg % iv.count) + iv.count) % iv.count]
        melodicPlace(t, deg, semi: max(-2, min(2, semi - degSemi)))
    }

    /// Decompose a scale degree into seq pitch-row (0–6 → rows 7–1) + absolute octave, so a placed
    /// step reproduces the exact pitch — including the octave the pad was played in.
    func melodicPlace(_ t: Int, _ degree: Int, semi: Int = 0) {
        let idx = ((degree % 7) + 7) % 7
        let row = 7 - idx
        let oct = Int(floor(Double(degree) / 7.0)) + padOctave[t]
        if heldStep != nil || latchedStep != nil {
            programNoteFromPad(pitchRow: row, oct: oct, semi: semi)
        } else if stepRecordActive[t] {
            recordStepInputMel(pitchRow: row, oct: oct)
        } else {
            setLastPlayed(t, row, oct)
            recordActiveNote(track: t, pitchIndex: row, oct: oct, semi: semi)
        }
    }

    // MARK: drum performance surface (formerly DrumPadGrid / SampleSlotPad)

    func perfFxPadDown(_ col: Int) {
        let t = track
        if shift {
            // SHIFT+tap latches the FX on until tapped again
            if activePerfFx == col && activePerfFxTrack == t && perfFxLatched {
                stopPerfFx()
            } else {
                startPerfFx(col)
                perfFxLatched = true
            }
        } else {
            startPerfFx(col)
            perfFxLatched = false
        }
    }
    func perfFxPadUp() { if !perfFxLatched { stopPerfFx() } }

    func fillPadDown(_ col: Int) {
        let t = track
        if shift {
            // SHIFT+tap latches the fill on until tapped again
            if activeFill == col && activeFillTrack == t && fillLatched {
                stopFill()
            } else {
                startFill(col)
                fillLatched = true
            }
        } else {
            startFill(col)
            fillLatched = false
        }
    }
    func fillPadUp() { if !fillLatched { stopFill() } }

    func sampleSlotPadTap(track: Int, slot: Int) {
        selectDrumPad(track: track, pad: slot)
        if sampleAssignMode {
            padTappedForAssign(slot: slot)
        } else if shift {
            openSampleBrowser(track: track, slot: slot)
        } else {
            playDrum(slot, track)          // sample or synth pad: one path (mute, FX, grid)
            if heldStep != nil {
                programDrumFromPad(lane: slot)
            } else {
                setLastPlayed(track, slot)
                recordActiveNote(track: track, pitchIndex: slot)
            }
        }
    }

    // MARK: chord performance surface (formerly ChordGrid.scaleRow closures)

    /// Tap on a discovery-chord cell (rows of the climb window, columns 0–6).
    func chordCellPress(row r: Int, col c: Int) {
        if let ls = effectiveLockedRow(r) {
            _ = ls
            // SHIFT-tap row 0 = full reset of the climb (Phase 5); SHIFT-tap the topmost
            // locked row = step back one level (unlock just that row).
            if r == 0 && shift { resetChordClimb() }
            else if shift && isTopLockedRow(r) { unlockTopRow() }
            else {
                auditionLockedChord(row: r, degree: c)
                if heldStep != nil, let ref = selectedDiscoveryChord {
                    programChordFromPad(ref: ref)
                }
            }
        } else if r == suggestionZone && c < suggestionRow.count {
            if heldStep != nil {
                auditionSuggestion(c)
                if let ref = selectedDiscoveryChord {
                    programChordFromPad(ref: ref)
                }
            } else if shift {
                commitSuggestion(c)
            } else {
                auditionSuggestion(c)
            }
        }
    }

    // MARK: gates — a pad press owns one gate id so a whole chord releases together

    func padGateBegin() -> Int { nextGateId() }
    func padGate(_ gid: Int, _ body: () -> Void) { withGate(gid, body) }
    func padGateEnd(_ gid: Int) { if gid != 0 { releaseGate(gid) } }
}

// MARK: - Desktop sequencer editing (chord roll)
// The desktop workspace edits chords as events with a duration. These are the model-level
// edits behind those gestures; they use the same per-track progression the chord pads and the
// sequencer already play (ChordRef.hold = gate length in steps).

extension AppState {
    private func chordProgressionForEdit(_ t: Int) -> [ChordRef?] {
        var p = chordTrackProgression[t] ?? []
        if p.count < 64 { p += Array(repeating: nil, count: 64 - p.count) }
        return p
    }

    func deskChordSet(step: Int, degree: Int, hold: Int, variation: String?) {
        let t = track
        guard trackTypes[t] == "chord", step >= 0, step < 64 else { return }
        touchAuthored(t)
        var p = chordProgressionForEdit(t)
        let ref = ChordRef(root: root, scale: scale, degree: degree, variation: variation,
                           label: degree < 7 ? romanNumeral(scale: scale, degree: degree) : "",
                           hold: max(0, hold))
        p[step] = ref
        chordTrackProgression[t] = p
        selectedDiscoveryChord = ref
    }

    func deskChordLen(step: Int, hold: Int) {
        let t = track
        guard trackTypes[t] == "chord", step >= 0, step < 64 else { return }
        var p = chordProgressionForEdit(t)
        guard p[step] != nil else { return }
        p[step]?.hold = max(1, min(max(1, seqLength[t]) - step, hold))
        chordTrackProgression[t] = p
    }

    func deskChordClear(step: Int) {
        let t = track
        guard trackTypes[t] == "chord", step >= 0, step < 64 else { return }
        var p = chordProgressionForEdit(t)
        p[step] = nil
        chordTrackProgression[t] = p
    }

    func deskChordMove(from: Int, to: Int, degree: Int) {
        let t = track
        guard trackTypes[t] == "chord", from >= 0, from < 64, to >= 0, to < 64 else { return }
        var p = chordProgressionForEdit(t)
        guard var ref = p[from] else { return }
        ref.degree = degree
        ref.label = romanNumeral(scale: ref.scale, degree: degree)
        p[from] = nil
        p[to] = ref
        chordTrackProgression[t] = p
    }
}

// MARK: - Desktop sequencer editing (melodic roll, drum grid)
// Notes on the desktop roll are events with a duration and a micro-timing. They are stored exactly as the
// sequencer already plays them: a lit cell (row = scale degree within an octave, seqOct = octave), an
// accidental in seqSemi, a gate length in steps in seqGate, and a late-push in seqNudge.

extension AppState {
    /// Sequencer cell for an absolute scale degree (degree 0 = root of the base octave, 7 = root an octave up).
    func rollCell(deg: Int) -> (row: Int, oct: Int) {
        let idx = ((deg % 7) + 7) % 7
        return (7 - idx, Int(floor(Double(deg) / 7.0)))
    }

    /// The exact (degree, accidental) that plays `semitone` semitones above the scale root (chromatic entry).
    func rollDegree(semitone: Int) -> (deg: Int, semi: Int) {
        let iv = Theory.scales[scale] ?? Theory.scales["Minor"]!
        let deg = nearestDegree(semitoneFromRoot: semitone)
        let base = 12 * Int(floor(Double(deg) / Double(iv.count))) + iv[((deg % iv.count) + iv.count) % iv.count]
        return (deg, max(-2, min(2, semitone - base)))
    }

    private func rollClearCell(_ t: Int, _ row: Int, _ si: Int) {
        seqs[t][row][si] = false
        seqOct[t][row][si] = 0
        seqVel[t][row][si] = 0.7
        seqGate[t][row][si] = 0
        seqNudge[t][row][si] = 0
        seqStepCond[t][row][si] = 0
        seqSemi[t][row][si] = 0
    }

    /// Create or move a melodic note. `from` = the cell it moves from (its velocity/length/nudge/condition travel with it).
    func rollNoteSet(from: (row: Int, step: Int)? = nil, step: Int, deg: Int, semi: Int,
                     len: Int? = nil, nudge: Int? = nil, vel: Double? = nil) {
        let t = track
        guard trackTypes[t] == "melodic", step >= 0, step < 64 else { return }
        let dest = rollCell(deg: deg)
        captureUndoSnapshotIfIdle()
        touchAuthored(t)
        var v = vel ?? 0.7, g = len ?? 0, n = nudge ?? 0, c = 0
        if let f = from, f.row >= 0, f.row < AppState.laneRows, f.step >= 0, f.step < 64, seqs[t][f.row][f.step] {
            v = vel ?? seqVel[t][f.row][f.step]
            g = len ?? seqGate[t][f.row][f.step]
            n = nudge ?? seqNudge[t][f.row][f.step]
            c = seqStepCond[t][f.row][f.step]
            if !(f.row == dest.row && f.step == step) { rollClearCell(t, f.row, f.step) }
        }
        seqs[t][dest.row][step] = true
        seqOct[t][dest.row][step] = dest.oct
        seqSemi[t][dest.row][step] = semi
        seqVel[t][dest.row][step] = max(0.02, min(1, v))
        seqGate[t][dest.row][step] = max(0, min(64, g))
        seqNudge[t][dest.row][step] = max(0, min(99 * AppState.nudgeUnit + 9, n))
        seqStepCond[t][dest.row][step] = c
        lastPlayed[t] = dest.row; lastPlayedOct[t] = dest.oct
    }

    func rollNoteClear(row: Int, step: Int) {
        let t = track
        guard trackTypes[t] == "melodic", row >= 0, row < AppState.laneRows, step >= 0, step < 64 else { return }
        captureUndoSnapshotIfIdle(); touchAuthored(t)
        rollClearCell(t, row, step)
    }

    /// Set one detail of a lit step: "len" (steps, 0 = AUTO), "nudge" (AppState.nudgeUnit per %), "vel" (0…1), "cond" (0…9).
    func rollNoteDetail(row: Int, step: Int, key: String, value: Double) {
        let t = track
        guard row >= 0, row < AppState.laneRows, step >= 0, step < 64, seqs[t][row][step] else { return }
        switch key {
        case "len": seqGate[t][row][step] = max(0, min(64, Int(value.rounded())))
        case "nudge": seqNudge[t][row][step] = max(0, min(99 * AppState.nudgeUnit + 9, Int(value.rounded())))
        case "vel": seqVel[t][row][step] = max(0.02, min(1, value))
        case "cond": seqStepCond[t][row][step] = max(0, min(9, Int(value.rounded())))
        default: break
        }
        touchAuthored(t)
    }

    /// Drum grid: one lane (voice 0…15) at one step.
    func deskDrumSet(lane: Int, step: Int, on: Bool) {
        let t = track
        guard trackTypes[t] == "drum", lane >= 0, lane < AppState.laneRows, step >= 0, step < 64 else { return }
        captureUndoSnapshotIfIdle(); touchAuthored(t)
        if on && !seqs[t][lane][step] { seqVel[t][lane][step] = 0.7; seqNudge[t][lane][step] = 0; seqStepCond[t][lane][step] = 0 }
        seqs[t][lane][step] = on
    }

    func deskDrumDetail(lane: Int, step: Int, key: String, value: Double) {
        let t = track
        guard trackTypes[t] == "drum", lane >= 0, lane < AppState.laneRows, step >= 0, step < 64, seqs[t][lane][step] else { return }
        switch key {
        case "vel": seqVel[t][lane][step] = max(0.02, min(1, value))
        case "nudge": seqNudge[t][lane][step] = max(0, min(99 * AppState.nudgeUnit + 9, Int(value.rounded())))
        case "cond": seqStepCond[t][lane][step] = max(0, min(9, Int(value.rounded())))
        default: break
        }
        touchAuthored(t)
    }

    func deskDrumLaneClear(lane: Int) {
        let t = track
        guard trackTypes[t] == "drum", lane >= 0, lane < AppState.laneRows else { return }
        captureUndoSnapshotIfIdle(); touchAuthored(t)
        for s in 0..<64 { seqs[t][lane][s] = false }
    }

    /// Lane-level generative settings (voice 0…15): trigger-drop %, ratchet %.
    func deskDrumLaneProb(lane: Int, key: String, value: Int) {
        let t = track
        guard trackTypes[t] == "drum", lane >= 0, lane < AppState.laneRows else { return }
        let v = max(0, min(100, value))
        switch key {
        case "drop": drumProb[t][lane].trig = v
        case "ratchet": drumProb[t][lane].ratchet = v
        case "vel": drumProb[t][lane].velocity = v
        default: break
        }
    }

    /// One undo snapshot per burst of edits (dragging a note must not stack a hundred snapshots).
    func captureUndoSnapshotIfIdle() {
        if Date().timeIntervalSince(lastDeskEdit) > 1.0 { captureUndoSnapshot() }
        lastDeskEdit = Date()
    }

    /// Sound one roll pitch (audition while choosing). Returns nothing; release with the gate the caller holds.
    func rollAudition(deg: Int, semi: Int) {
        let t = track
        let c = rollCell(deg: deg)
        let (p1, p2) = resolveSynth(t)
        let f = noteFreqFollow(t, 7 - c.row, c.oct) * (semi != 0 ? pow(2.0, Double(semi) / 12.0) : 1)
        playPitched(track: t, freq: f, level: 0.8, p1: p1, p2: p2)
    }
}

extension AppState {
    /// QUANTIZE: pull every micro-timed hit on the selected track toward its grid step by `strength` (0…1).
    /// Undoable. (Steps are on-grid by construction; the only off-grid timing is the per-hit push.)
    func deskQuantize(strength: Double) {
        let t = track
        guard trackTypes[t] == "melodic" || trackTypes[t] == "drum", strength > 0 else { return }
        captureUndoSnapshot(); touchAuthored(t)
        let keep = 1 - max(0, min(1, strength))
        for r in 0..<AppState.laneRows { for s in 0..<64 where seqs[t][r][s] && seqNudge[t][r][s] > 0 {
            seqNudge[t][r][s] = Int((Double(seqNudge[t][r][s]) * keep).rounded())
        } }
        showOverlay("QUANTIZE", "\(Int(strength * 100))%")
    }
}

extension AppState {
    /// Change the variation (triad / 7th / sus4 / add9 / inversions …) of the chord at `step` on the selected chord track.
    func deskChordVariation(step: Int, variation: String?) {
        let t = track
        guard trackTypes[t] == "chord", step >= 0, step < 64, var p = chordTrackProgression[t], p.count > step, var ref = p[step] else { return }
        ref.variation = (variation?.isEmpty ?? true) ? nil : variation
        p[step] = ref
        chordTrackProgression[t] = p
        selectedDiscoveryChord = ref
        voiceChordRef(ref, track: t)              // hear the change
    }
}
