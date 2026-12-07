import Foundation
import CPolyAudio
import PolyharmoniconCore

// C ABI for the Qt/QML front panel (header: linux/polyharmonicon_bridge.h).
// The panel owns no musical state. It reads the instrument's own state (AppState, the same class
// the iPad UI binds to) as JSON and sends user gestures back as named actions.

nonisolated(unsafe) var appState: AppState!

private func cstr(_ s: String) -> UnsafeMutablePointer<CChar>? { strdup(s) }

@_cdecl("ph_free") public func ph_free(_ p: UnsafeMutablePointer<CChar>?) { free(p) }

/// Create the instrument, start audio, restore the last working project.
@_cdecl("ph_init") public func ph_init() -> Int32 {
    guard appState == nil else { return 0 }
    appState = AppState()
    appState.samplerWorkflow = SamplerWorkflow.shared
    DeskState.shared.loadTapeSettings()
    SynthEngine.shared.start()
    appState.restoreProjectAtLaunch()
    appState.pushGains(); appState.pushFX(); appState.pushMorph()
    return 0
}
@_cdecl("ph_shutdown") public func ph_shutdown() {
    appState?.autosaveProject()
    SynthEngine.shared.stopAudio()
}

/// Run pending main-queue work (sequencer timer, async loads). Call from the UI event loop.
@_cdecl("ph_pump") public func ph_pump() {
    RunLoop.main.run(mode: .default, before: Date())
}
/// Increases whenever any published instrument state changes.
@_cdecl("ph_revision") public func ph_revision() -> Int64 { PHChange.revision }

@_cdecl("ph_audio_streaming") public func ph_audio_streaming() -> Int32 { SynthEngine.shared.isStreaming ? 1 : 0 }
@_cdecl("ph_audio_error") public func ph_audio_error() -> UnsafeMutablePointer<CChar>? {
    SynthEngine.shared.lastError.flatMap { cstr($0) }
}
/// Offline pull (PH_OFFLINE=1): interleaved stereo into `out` (frames × 2).
@_cdecl("ph_render") public func ph_render(_ out: UnsafeMutablePointer<Float>, _ frames: Int32) {
    SamplerWorkflow.shared.pumpOffline()          // AUTO SAMPLE / capture timing follows the render clock when audio is pulled by hand
    var l = [Float](repeating: 0, count: Int(frames)), r = [Float](repeating: 0, count: Int(frames))
    l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
        SynthEngine.shared.renderOffline(lp.baseAddress!, rp.baseAddress!, frames: Int(frames))
    } }
    for i in 0..<Int(frames) { out[i * 2] = l[i]; out[i * 2 + 1] = r[i] }
}

/// Level meters (their own channel so the UI can poll them ~25×/s without rebuilding the whole snapshot).
@_cdecl("ph_meters") public func ph_meters() -> UnsafeMutablePointer<CChar>? {
    let pool = SynthEngine.shared.pool, tape = SynthEngine.shared.tape
    var a: [Double] = (0..<phLegacyTrackCount).map { Double(pool.meterTracks[$0]) }
    a.append(Double(tape.meterOut[0])); a.append(Double(tape.meterOut[1])); a.append(tape.recordedSeconds)
    let w = SamplerWorkflow.shared                              // [11…14] capture peaks, recording seconds, auto progress
    a.append(Double(w.peakL)); a.append(Double(w.peakR)); a.append(w.recordSeconds)
    a.append(w.sampler.total > 0 ? Double(w.sampler.done) / Double(w.sampler.total) : 0)
    // [15…22] the meters of tracks 9–16, appended so every index above stays where the faceplate expects it
    for t in phLegacyTrackCount..<phTrackCount { a.append(Double(pool.meterTracks[t])) }
    let s = "[" + a.map { String(format: "%.4f", $0.isFinite ? $0 : 0) }.joined(separator: ",") + "]"
    return cstr(s)
}

// MARK: - snapshot

/// JSON snapshot of everything the faceplate shows. Free with ph_free.
@_cdecl("ph_state") public func ph_state() -> UnsafeMutablePointer<CChar>? {
    guard appState != nil else { return nil }
    let d = PanelModel.snapshot(appState)
    guard let data = try? JSONSerialization.data(withJSONObject: d), let str = String(data: data, encoding: .utf8) else { return nil }
    return cstr(str)
}

// MARK: - actions

typealias Action = ([Any]) -> Any?
func num(_ a: [Any], _ i: Int) -> Double { (a.count > i ? (a[i] as? NSNumber)?.doubleValue : nil) ?? 0 }
func int(_ a: [Any], _ i: Int) -> Int { Int(num(a, i)) }
func str(_ a: [Any], _ i: Int) -> String { (a.count > i ? a[i] as? String : nil) ?? "" }
func bool(_ a: [Any], _ i: Int) -> Bool { (a.count > i ? (a[i] as? NSNumber)?.boolValue : nil) ?? false }

/// Gate ids of pads currently held, keyed by their position (a chord's notes release together).
nonisolated(unsafe) var padGates: [String: Int] = [:]
nonisolated(unsafe) private var stripLastDeg = -1
nonisolated(unsafe) private var stripActiveTrack = -1

private func modeFor(_ name: String) -> Mode? { Mode(rawValue: name) }

let baseActions: [String: Action] = {
    var t: [String: Action] = [:]
    // ---- transport ----
    t["play"] = { _ in appState.play(); return nil }
    t["stop"] = { _ in appState.stop(); return nil }
    t["togglePlay"] = { _ in appState.togglePlay(); return nil }
    t["toggleArm"] = { _ in appState.toggleArm(); return nil }
    t["toggleRecord"] = { _ in appState.toggleRecord(); return nil }
    t["playKey"] = { _ in if appState.shift { appState.tapTempo() } else { appState.togglePlay() }; return nil }
    t["setBPM"] = { a in appState.setBPM(int(a, 0)); return nil }
    // ---- keys ----
    t["shift"] = { a in appState.shift = bool(a, 0); return nil }
    t["modeDown"] = { a in if let m = modeFor(str(a, 0)) { appState.modeButtonDown(m) }; return nil }
    t["modeUp"] = { a in if let m = modeFor(str(a, 0)) { appState.modeButtonUp(m) }; return nil }
    t["util"] = { a in appState.utilAction(str(a, 0)); return nil }
    t["workspace"] = { a in if let w = WorkspaceMode(rawValue: str(a, 0)) { appState.workspaceMode = w }; return nil }
    t["octave"] = { a in appState.octaveButton(int(a, 0)); return nil }
    t["trackDown"] = { a in appState.trackRailDown(int(a, 0)); return nil }
    t["trackUp"] = { a in appState.trackRailUp(int(a, 0)); return nil }
    t["jumpPage"] = { a in appState.jumpToPage(int(a, 0)); return nil }
    // ---- encoders ----
    t["encoder"] = { a in appState.applyEncoder(int(a, 0), num(a, 1)); return nil }
    t["encoderReset"] = { a in appState.markEncoderActive(int(a, 0)); appState.resetEncoderToDefault(int(a, 0)); return nil }
    t["encoderLong"] = { a in if appState.mode == .FX { appState.fxKnobLongPress(int(a, 0)) }; return nil }
    t["master"] = { a in SynthEngine.shared.setMasterVolume(num(a, 0)); appState.showOverlay("VOLUME", "\(Int((num(a, 0) * 100).rounded()))%"); return nil }
    t["tempoDrag"] = { a in let b = int(a, 0); appState.setBPM(b); appState.showOverlay("TEMPO", "\(b) BPM"); return nil }
    // ---- sequencer grid ----
    t["stepDown"] = { a in appState.stepPressDown(int(a, 0), int(a, 1)); return nil }
    t["stepUp"] = { a in appState.stepPressUp(int(a, 0), int(a, 1)); return nil }
    t["texAuto"] = { a in appState.texAutoSet(appState.track, step: int(a, 1), row: int(a, 0)); return nil }
    // ---- performance pads: `pad` carries the descriptor emitted in the snapshot (["mel", r, c] …) ----
    t["padDown"] = { a in
        let act = (a.first as? [Any]) ?? a
        let key = act.map { "\($0)" }.joined(separator: "-")
        switch str(act, 0) {
        case "mel":
            let g = appState.padGateBegin(); padGates[key] = g
            appState.padGate(g) { appState.melodicPadTrigger(row: int(act, 1), col: int(act, 2)) }
        case "chord":
            let g = appState.padGateBegin(); padGates[key] = g
            appState.padGate(g) { appState.chordCellPress(row: int(act, 1), col: int(act, 2)) }
        case "mod": appState.toggleMod(str(act, 1))
        case "perfFx": appState.perfFxPadDown(int(act, 1))
        case "fill": appState.fillPadDown(int(act, 1))
        case "drumTarget": appState.toggleDrumFxTarget(track: appState.track, slot: int(act, 1))
        case "drumSlot": appState.sampleSlotPadTap(track: appState.track, slot: int(act, 1))
        case "texPreset": appState.texturePresetTap(appState.track, int(act, 1))
        case "texXY": appState.texturePerformXY(appState.track, x: num(act, 1), y: num(act, 2))
        default: break
        }
        return nil
    }
    t["padUp"] = { a in
        let act = (a.first as? [Any]) ?? a
        let key = act.map { "\($0)" }.joined(separator: "-")
        switch str(act, 0) {
        case "mel", "chord": if let g = padGates.removeValue(forKey: key) { appState.padGateEnd(g) }
        case "perfFx": appState.perfFxPadUp()
        case "fill": appState.fillPadUp()
        default: break
        }
        return nil
    }
    // ---- touch strip ----
    t["stripTouch"] = { a in
        let f = CGFloat(num(a, 0)); let began = bool(a, 1)
        if began { stripActiveTrack = appState.track }
        guard appState.track == stripActiveTrack else { return nil }
#if os(macOS)
        let previousDegree = stripLastDeg
#endif
        appState.stripTouch(f, began: began, lastDeg: &stripLastDeg)
#if os(macOS)
        // Observe the existing harp decision after it fires. No extra crossings or notes:
        // this ephemeral reply only drives the macOS glass's localized filament flare.
        if stripLastDeg != previousDegree,
           appState.stripDisplayMode == "STRUM" || appState.stripDisplayMode == "HOLD" {
            return ["strumDegree": stripLastDeg]
        }
#endif
        return nil
    }
    t["stripEnd"] = { _ in
        if appState.track == stripActiveTrack { appState.stripRelease() }
        stripLastDeg = -1; stripActiveTrack = -1
        return nil
    }
    // ---- display lists ----
    t["menuCursor"] = { a in appState.menuCursor = int(a, 0); return nil }
    t["browserPick"] = { a in appState.sampleBrowserCursor = int(a, 0); appState.sampleBrowserEnter(); return nil }
    t["fxPickerCursor"] = { a in appState.fxPickerCursor = int(a, 0); return nil }
    t["fxSlot"] = { a in appState.selectedFxSlot = max(0, min(5, int(a, 0))); return nil }
    t["importFile"] = { a in
        let tgt = appState.sampleAssignTarget.map { (track: $0.track, slot: $0.slot) } ?? appState.importTarget   // a LOAD press that has not gone through the browser yet targets its own slot
        appState.importing = false
        appState.importSample(url: URL(fileURLWithPath: str(a, 0)), track: tgt.track, slot: tgt.slot)
        return nil
    }
    t["sampleRecord"] = { _ in appState.toggleSampleRecord(track: appState.track, slot: appState.selectedSamplePad[appState.track]); return nil }
    t["drumPad"] = { a in appState.selectDrumPad(track: appState.track, pad: int(a, 0)); appState.playDrum(int(a, 0), appState.track); return nil }
    t["soundBtn"] = { a in
        let tr = appState.track, slot = appState.editingSlot(tr)
        switch str(a, 0) {
        case "load": appState.openSampleBrowser(track: tr, slot: slot)
        case "rec": appState.toggleSampleRecord(track: tr, slot: slot)
        case "clear": appState.clearSample(track: tr)
        case "aud":
            if appState.trackTypes[tr] == "drum" { appState.triggerSampleDrum(track: tr, slot: slot) }
            else if let smp = appState.editingSample(tr) {
                let f = 440.0 * pow(2.0, Double(smp.rootMidi - 69) / 12.0)
                if appState.trackEngine[tr] == 2 { appState.triggerSamplePitched(track: tr, freq: f) }       // SMPL auditions through the sampler
                else if appState.trackEngine[tr] == 3 {                                                       // GRAN auditions through its own grainer, never the sampler
                    let (p1, p2) = appState.resolveSynth(tr)
                    appState.playPitched(track: tr, freq: f, level: 0.8, p1: p1, p2: p2)
                }
            }
        default: break
        }
        return nil
    }
    t["midiClockOut"] = { a in appState.midiClockOutEnabled = bool(a, 0); return nil }
    t["importCancel"] = { _ in appState.importing = false; return nil }
    // ---- pattern bank ----
    t["pattern"] = { a in
        let i = int(a, 0)
        if appState.isQueueRecording { appState.queuePattern(i) } else { appState.selectPattern(i) }
        return nil
    }
    t["ptrn"] = { a in
        switch str(a, 0) {
        case "chainToggle": appState.ptrnChainView.toggle()
        case "queue": appState.toggleQueueRecording()
        case "bounce": if !appState.isBouncing { appState.startBounce() }
        case "cap": appState.captureTrackLoop()
        case "copy": appState.copyPattern()
        case "paste": appState.pastePattern()
        case "save": appState.saveProject()
        case "load": appState.loadProject()
        case "chainAppend": appState.chainAppend(appState.activePattern)
        case "chainClear": appState.clearChain()
        default: break
        }
        return nil
    }
    // A ready-made groove so a fresh install makes sound (smoke tests and the demo button).
    t["demo"] = { _ in
        for t in 0..<phLegacyTrackCount where appState.trackTypes[t] != "drum" && t >= 4 { appState.setTrackType(t, "drum") }
        for c in stride(from: 0, to: 16, by: 4) { appState.seqs[4][0][c] = true }
        for c in [4, 12] { appState.seqs[4][1][c] = true }
        for c in stride(from: 2, to: 16, by: 4) { appState.seqs[4][2][c] = true }
        for c in [0, 3, 6, 8, 10, 13] { appState.seqs[0][2][c] = true }
        for c in [0, 8] { appState.seqs[1][4][c] = true }
        for tr in [0, 1, 4] { appState.seqLength[tr] = 16 }
        return nil
    }
    return t
}()

/// Invoke a named instrument action with a JSON array of arguments. Returns a JSON value or NULL.
@_cdecl("ph_call") public func ph_call(_ name: UnsafePointer<CChar>, _ argsJSON: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    let n = String(cString: name)
    var args: [Any] = []
    if let argsJSON, let d = String(cString: argsJSON).data(using: .utf8),
       let a = try? JSONSerialization.jsonObject(with: d) as? [Any] { args = a }
    guard let act = baseActions[n] ?? deskActions[n] else { return cstr("{\"error\":\"unknown action \(n)\"}") }
    guard let r = act(args) else { return nil }
    if let d = try? JSONSerialization.data(withJSONObject: ["v": r]), let s = String(data: d, encoding: .utf8) { return cstr(s) }
    return nil
}
