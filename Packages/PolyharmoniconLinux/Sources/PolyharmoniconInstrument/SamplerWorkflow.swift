import Foundation
import PolyharmoniconCore
import CPolyAudio

// Linux sampler workflow: one capture panel (INPUT / WEB-APP / SYSTEM / RESAMPLE → library → SMPL) and AUTO SAMPLE.
// Everything here runs on the main thread (a 25 ms timer); audio is only ever read out of bounded rings, never pulled on the render thread.

/// Where captured audio comes from, behind one small interface: the PipeWire ring or Polyharmonicon's own output tap.
protocol TakeSource: AnyObject {
    var live: Bool { get }                // delivering audio right now
    var head: Int64 { get }               // frames delivered so far (a clock the take marks are expressed in)
    var rate: Double { get }
    func read(from: Int64, to: Int64) -> CapturedClip?
}

final class PipeWireTakeSource: TakeSource {
    var live: Bool { CaptureSession.shared.state == Int(PCAP_STREAMING) }
    var head: Int64 { CaptureSession.shared.framesWritten }
    var rate: Double { CaptureSession.shared.sampleRate }
    func read(from: Int64, to: Int64) -> CapturedClip? { CaptureSession.shared.clip(from: from, to: to) }
}

final class TapTakeSource: TakeSource {
    let tap: ResampleTap; let sr: Double
    init(tap: ResampleTap, sampleRate: Double) { self.tap = tap; sr = sampleRate }
    var live: Bool { tap.tapSource >= 0 && SynthEngine.shared.isStreaming || offline }
    var offline: Bool { ProcessInfo.processInfo.environment["PH_OFFLINE"] == "1" }
    var head: Int64 { tap.head }
    var rate: Double { sr }
    func read(from: Int64, to: Int64) -> CapturedClip? {
        guard to - from > 16, let r = tap.read(from: from, count: Int(to - from)) else { return nil }
        return CapturedClip(l: r.l, r: r.r, sampleRate: sr)
    }
}

struct AutoConfig {
    static let midiOutTrigger = phTrackCount
    var trigger = 0            // 0…15 = a Polyharmonicon track (internal, deterministic) · 16 = MIDI OUT (external synth / soft-synth)
    var midiChannel = 0, midiDest = 0      // midiDest: 0 = whatever is connected to our MIDI out port (aconnect) · n = the n-th listed destination, 1-based
    var low = 36, high = 84, step = 6
    var length = 2.0, tail = 1.0, layers = 1
    var preroll = 0.15
}

final class SamplerWorkflow: SamplerWorkflowHooks {
    static let shared = SamplerWorkflow()
    // ---- capture ----
    var kind: CaptureKind = .input
    private(set) var sources: [CaptureSource] = []
    var selected = 0
    var resampleTrack = ResampleTap.masterSource          // 0…15 a track, 16 the master
    var options = AppState.CaptureOptions()
    var addAsZone = false                                  // false: REPLACE the track's sample · true: ADD A ZONE
    private(set) var armed = false
    private(set) var take: TakeSource?
    private(set) var takeStart: Int64 = -1
    private(set) var message = ""
    private(set) var lastClipped = false
    var peakL: Float = 0, peakR: Float = 0
    private var timer: Timer?
    private var actionArmed: [String: Bool] = [:]
    private var scanning = false
    // ---- auto sample ----
    var auto = AutoConfig()
    let sampler = AutoSampler()

    init() {}
    private var app: AppState { appState }

    var filteredSources: [CaptureSource] { sources.filter { $0.kind == kind } }
    var currentSource: CaptureSource? { let f = filteredSources; return f.isEmpty ? nil : f[min(selected, f.count - 1)] }
    var recording: Bool { takeStart >= 0 }
    var recordSeconds: Double { recording ? Double((take?.head ?? 0) - takeStart) / max(1, take?.rate ?? 48000) : 0 }
    var statusText: String {
        if !armed { return "OFF" }
        if kind == .resample { return "TAP LIVE" }
        return CaptureSession.shared.statusText
    }
    /// 0 off · 1 connecting · 2 live · 3 silence · 4 lost/error  (for the faceplate lamp)
    var statusCode: Int {
        if !armed { return 0 }
        if kind == .resample { return 2 }
        switch CaptureSession.shared.state {
        case Int(PCAP_STREAMING): return CaptureSession.shared.silentSeconds > 2 ? 3 : 2
        case Int(PCAP_CONNECTING): return 1
        default: return 4
        }
    }

    // MARK: sources

    /// Re-scan PipeWire (background), publish the list on the main thread.
    func refreshSources(completion: (() -> Void)? = nil) {
        guard !scanning else { return }
        scanning = true
        DispatchQueue.global(qos: .utility).async {
            let found = PWGraph.scan()
            DispatchQueue.main.async {
                self.scanning = false
                self.sources = found
                self.selected = min(self.selected, max(0, self.filteredSources.count - 1))
                PHChange.bump(); completion?()
            }
        }
    }
    func setKind(_ k: CaptureKind) {
        guard k != kind else { return }
        if armed { disarm() }
        kind = k; selected = 0; PHChange.bump()
    }

    // MARK: arm / record

    @discardableResult
    func arm() -> Bool {
        if armed { disarm() }
        message = ""
        if kind == .resample {
            let pool = SynthEngine.shared.pool
            pool.resampleTap.arm(source: resampleTrack, seconds: 60, sampleRate: SynthEngine.shared.currentSampleRate)
            take = TapTakeSource(tap: pool.resampleTap, sampleRate: SynthEngine.shared.currentSampleRate)
            armed = true
        } else {
#if os(macOS)
            message = "EXTERNAL CAPTURE UNAVAILABLE ON macOS"
            PHChange.bump()
            return false
#else
            let src = currentSource
            if kind == .app && src == nil { message = "NO APP PLAYING AUDIO"; PHChange.bump(); return false }
            if kind == .system, let s = src, s.includesSelf { message = "INCLUDES POLYHARMONICON'S OWN OUTPUT" }
            armed = CaptureSession.shared.arm(kind: kind, source: src, rate: 48000)
            take = armed ? PipeWireTakeSource() : nil
            if !armed { message = "CAPTURE FAILED" }
#endif
        }
        startTimer(); PHChange.bump()
        return armed
    }
    func disarm() {
        takeStart = -1
        if kind == .resample { SynthEngine.shared.pool.resampleTap.disarm() } else { CaptureSession.shared.disarm() }
        armed = false; take = nil; peakL = 0; peakR = 0
        stopTimerIfIdle(); PHChange.bump()
    }
    /// Begin / end a take. The take keeps 0.3 s BEFORE the press (a transient arriving as you press is not cut).
    func toggleRecord() {
        guard armed, let src = take else { message = "ARM A SOURCE FIRST"; PHChange.bump(); return }
        if recording { endTake() } else {
            guard src.live || kind == .resample else { message = "SOURCE NOT LIVE"; PHChange.bump(); return }
            takeStart = max(0, src.head - Int64(0.3 * src.rate)); lastClipped = false; message = "● RECORDING"
            PHChange.bump()
        }
    }
    private func endTake() {
        guard let src = take, takeStart >= 0 else { return }
        let from = takeStart, to = src.head
        takeStart = -1
        guard let clip = src.read(from: from, to: to) else { message = "TAKE TOO LONG · LOST"; PHChange.bump(); return }
        let t = app.track
        let name = "\(kind.label) \(app.sampleLibrary.count + 1)"
        let origin = ["input", "app", "system", "resample"][kind.rawValue]
        guard let s = app.commitCapturedAudio(left: clip.l, right: clip.r, sampleRate: clip.sampleRate, name: name, origin: origin, options: options) else {
            message = "NOTHING CAPTURED"; PHChange.bump(); return
        }
        if app.trackTypes[t] != "melodic" && app.trackTypes[t] != "chord" { app.showOverlay("CAPTURED", "NO SAMPLER TRACK"); return }
        if app.trackEngine[t] != 2 { app.setTrackEngine(t, 2) }
        app.assignSample(s.id, track: t, slot: addAsZone ? 100 : 0)
        message = String(format: "SAVED %.1fs%@", Double(s.trimmedLength) / max(1, s.sampleRate), s.rootDetected ? " · ROOT " + Theory.keys[s.rootMidi % 12] + "\(s.rootMidi / 12 - 1)" : "")
        app.showOverlay("CAPTURED", name)
        app.autosaveProject()
        PHChange.bump()
    }

    /// Offline (PH_OFFLINE) tests pull audio faster than wall time: advance the state machines once per pulled block instead of per wall-clock tick.
    func pumpOffline() { if sampler.running || armed { tick() } }

    // MARK: timer

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.025, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)
    }
    private func stopTimerIfIdle() { if !armed && !sampler.running { timer?.invalidate(); timer = nil } }
    private func tick() {
        if armed {
            if kind != .resample {
                let p = CaptureSession.shared.peaks(); peakL = max(p.0, peakL * 0.85); peakR = max(p.1, peakR * 0.85)
                let st = CaptureSession.shared.state
                if st == Int(PCAP_LOST) || st == Int(PCAP_ERROR) {
                    if recording { message = "SOURCE LOST · TAKE KEPT"; endTake() }       // keep what was heard before the source went away
                    else if message != "SOURCE LOST" { message = "SOURCE LOST"; PHChange.bump() }
                }
                if recording, CaptureSession.shared.clippedFrames > 0 { lastClipped = true }
            }
            if recording, recordSeconds >= CaptureSession.shared.maxRecordSeconds - 1, kind != .resample { message = "RING FULL · STOPPED"; endTake() }
            if recording, kind == .resample, recordSeconds >= 50 { message = "TAP FULL · STOPPED"; endTake() }
        }
        sampler.tick(app: app, workflow: self)
        if !armed && !sampler.running { stopTimerIfIdle() }
    }

    // MARK: AUTO SAMPLE

    func startAuto() { sampler.start(app: app, workflow: self, config: auto); startTimer(); PHChange.bump() }
    func cancelAuto() { sampler.cancel(app: app, keep: false) }
    func keepAuto() { sampler.cancel(app: app, keep: true) }
    func undoAuto() { sampler.undo(app: app) }

    // MARK: SamplerWorkflowHooks (encoder pages)

    private func action(_ key: String, _ nb: Double, _ fire: () -> Void) {
        if nb >= 55, actionArmed[key] ?? true { actionArmed[key] = false; fire() } else if nb <= 15 { actionArmed[key] = true }
    }
    private static let kindNames = ["INPUT", "WEB/APP", "SYSTEM", "RESAMPLE"]
    private static let autoSourceNames = (1...phTrackCount).map { "TRK \($0)" } + ["MIDI OUT"]
    private func note(_ m: Int) -> String { Theory.keys[((m % 12) + 12) % 12] + "\(m / 12 - 1)" }

    func knobName(page: String, slot i: Int) -> String {
        if page == "CAPTURE" { return ["SOURCE", kind == .resample ? "TAP" : "TARGET", "ARM", "REC", "AUTO TRIM", "NORMALIZE", "ROOT DET", "SAVE AS"][i] }
        return ["TRIGGER", "LOW NOTE", "HIGH NOTE", "STEP", "LENGTH", "TAIL", "VEL LAYERS", sampler.running ? "CANCEL" : "START"][i]
    }
    func knobReadout(page: String, slot i: Int) -> String {
        if page == "CAPTURE" {
            switch i {
            case 0: return Self.kindNames[kind.rawValue]
            case 1:
                if kind == .resample { return resampleTrack == ResampleTap.masterSource ? "MASTER" : "TRK \(resampleTrack + 1)" }
                return currentSource.map { String($0.label.prefix(14)) } ?? "NONE"
            case 2: return armed ? statusText : "OFF"
            case 3: return recording ? String(format: "● %.1fs", recordSeconds) : "TURN ▲"
            case 4: return options.autoTrim ? "ON" : "OFF"
            case 5: return options.normalize ? "ON" : "OFF"
            case 6: return options.detectRoot ? "ON" : "OFF"
            default: return addAsZone ? "NEW ZONE" : "REPLACE"
            }
        }
        switch i {
        case 0: return Self.autoSourceNames[min(AutoConfig.midiOutTrigger, auto.trigger)]
        case 1: return note(auto.low)
        case 2: return note(auto.high)
        case 3: return "\(auto.step) st"
        case 4: return String(format: "%.1fs", auto.length)
        case 5: return String(format: "%.1fs", auto.tail)
        case 6: return "\(auto.layers)"
        default: return sampler.running ? "\(sampler.done)/\(sampler.total)" : "TURN ▲"
        }
    }
    func knobValue(page: String, slot i: Int) -> Double {
        if page == "CAPTURE" {
            switch i {
            case 0: return Double(kind.rawValue) / 3 * 100
            case 1:
                if kind == .resample { return Double(resampleTrack) / Double(ResampleTap.masterSource) * 100 }
                let n = filteredSources.count; return n > 1 ? Double(min(selected, n - 1)) / Double(n - 1) * 100 : 0
            case 2: return armed ? 100 : 0
            case 4: return options.autoTrim ? 100 : 0
            case 5: return options.normalize ? 100 : 0
            case 6: return options.detectRoot ? 100 : 0
            case 7: return addAsZone ? 100 : 0
            default: return 0
            }
        }
        switch i {
        case 0: return Double(auto.trigger) / Double(AutoConfig.midiOutTrigger) * 100
        case 1: return Double(auto.low) / 127 * 100
        case 2: return Double(auto.high) / 127 * 100
        case 3: return Double(auto.step - 1) / 23 * 100
        case 4: return (auto.length - 0.1) / 9.9 * 100
        case 5: return auto.tail / 10 * 100
        case 6: return Double(auto.layers - 1) / 7 * 100
        default: return 0
        }
    }
    func knobApply(page: String, slot i: Int, value nb: Double) {
        if page == "CAPTURE" {
            switch i {
            case 0: setKind(CaptureKind(rawValue: min(3, Int(nb / 100 * 4))) ?? .input); refreshSources()
            case 1:
                if kind == .resample { resampleTrack = min(ResampleTap.masterSource, Int((nb / 100 * Double(ResampleTap.masterSource + 1)))) }
                else { let n = filteredSources.count; if n > 0 { selected = min(n - 1, Int(nb / 100 * Double(n))) } }
                PHChange.bump()
            case 2: if nb >= 55 && !armed { arm() } else if nb < 45 && armed { disarm() }
            case 3: action("cap-rec", nb) { toggleRecord() }
            case 4: options.autoTrim = nb >= 50
            case 5: options.normalize = nb >= 50
            case 6: options.detectRoot = nb >= 50
            default: addAsZone = nb >= 50
            }
        } else {
            switch i {
            case 0: auto.trigger = min(AutoConfig.midiOutTrigger, Int(nb / 100 * Double(AutoConfig.midiOutTrigger + 1)))
            case 1: auto.low = Int((nb / 100 * 127).rounded()); auto.high = max(auto.high, auto.low)
            case 2: auto.high = Int((nb / 100 * 127).rounded()); auto.low = min(auto.low, auto.high)
            case 3: auto.step = 1 + Int((nb / 100 * 23).rounded())
            case 4: auto.length = 0.1 + nb / 100 * 9.9
            case 5: auto.tail = (nb / 100 * 10 * 10).rounded() / 10
            case 6: auto.layers = 1 + Int((nb / 100 * 7).rounded())
            default: action("auto-go", nb) { sampler.running ? cancelAuto() : startAuto() }
            }
            auto.length = (auto.length * 10).rounded() / 10
        }
        PHChange.bump()
    }
    func knobReset(page: String, slot i: Int) {
        if page == "CAPTURE" { return }
        let d = AutoConfig()
        switch i { case 0: auto.trigger = d.trigger; case 1: auto.low = d.low; case 2: auto.high = d.high; case 3: auto.step = d.step
        case 4: auto.length = d.length; case 5: auto.tail = d.tail; case 6: auto.layers = d.layers; default: break }
        PHChange.bump()
    }

    // MARK: snapshot for the faceplate

    func snapshot() -> [String: Any] {
        var d: [String: Any] = [:]
        d["kind"] = kind.rawValue
        d["kinds"] = Self.kindNames
        d["sources"] = filteredSources.map { ["label": $0.label, "detail": $0.detail, "serial": $0.serial, "self": $0.includesSelf] as [String: Any] }
        d["selected"] = min(selected, max(0, filteredSources.count - 1))
        d["armed"] = armed; d["recording"] = recording; d["seconds"] = recordSeconds
        d["status"] = statusText; d["statusCode"] = statusCode; d["message"] = message
        d["resampleTrack"] = resampleTrack
        d["opts"] = ["trim": options.autoTrim, "norm": options.normalize, "root": options.detectRoot, "zone": addAsZone] as [String: Any]
        d["auto"] = ["trigger": auto.trigger, "low": auto.low, "high": auto.high, "step": auto.step, "length": auto.length, "tail": auto.tail,
                     "layers": auto.layers, "channel": auto.midiChannel, "dest": auto.midiDest,
                     "dests": (0..<MIDIEngine.shared.destinationCount).map { MIDIEngine.shared.destinationName($0) },
                     "running": sampler.running, "done": sampler.done, "total": sampler.total, "status": sampler.status,
                     "canUndo": sampler.canUndo, "notes": ZoneMapping.sampledNotes(low: auto.low, high: auto.high, step: auto.step)] as [String: Any]
        return d
    }
}

// MARK: - AUTO SAMPLE

/// Plays a range of notes into a recorder, one note × velocity layer at a time, and turns the takes into a mapped multisample.
/// Nothing touches the project until every take is in (or the user chooses KEEP): a cancelled or failed session leaves the library and
/// the track exactly as they were. Memory is bounded (takes are trimmed as they arrive; the session is refused above `maxBytes`).
final class AutoSampler {
    struct Take { var note: Int, layer: Int, l: [Float], r: [Float], sr: Double, peak: Float }
    static let maxBytes = 480_000_000

    private(set) var running = false
    private(set) var done = 0, total = 0
    private(set) var status = "IDLE"
    private(set) var takes: [Take] = []
    private var plan: [(note: Int, layer: Int)] = []
    private var cfg = AutoConfig()
    private var source: TakeSource?
    private var internalTrack = -1
    private var target = 0
    private var phase = 0                   // 0 begin · 1 holding · 2 tail · 3 collect
    private var mark: Int64 = 0, offAt: Int64 = 0, endAt: Int64 = 0
    private var gate = 0
    private var clipped = 0
    private var heldMidi: (note: Int, ch: Int, dest: Int)?
    private var undoState: (zones: [SampleZone], slot0: UUID?, engine: Int)?
    var canUndo: Bool { undoState != nil }

    private func fail(_ app: AppState, _ why: String) {
        status = why; running = false; releaseHeld(app)
        app.showOverlay("AUTO SAMPLE", why); PHChange.bump()
    }
    private func releaseHeld(_ app: AppState) {
        if gate != 0 { app.padGateEnd(gate); gate = 0 }
        if let h = heldMidi { MIDIEngine.shared.noteOff(note: h.note, channel: h.ch, dest: h.dest); MIDIEngine.shared.allNotesOff(channel: h.ch, dest: h.dest); heldMidi = nil }
        if internalTrack >= 0 { SynthEngine.shared.pool.resampleTap.disarm() }
    }

    func start(app: AppState, workflow: SamplerWorkflow, config: AutoConfig) {
        guard !running else { return }
        cfg = config; takes = []; done = 0; clipped = 0; phase = 0; gate = 0
        target = app.track
        guard app.trackTypes[target] == "melodic" else { status = "SELECT A MELODIC TRACK"; PHChange.bump(); return }
        let notes = ZoneMapping.sampledNotes(low: cfg.low, high: cfg.high, step: cfg.step)
        plan = notes.flatMap { n in (0..<max(1, cfg.layers)).map { (note: n, layer: $0) } }
        total = plan.count
        let sr = SynthEngine.shared.currentSampleRate
        let bytes = ZoneMapping.sessionSeconds(notes: notes.count, layers: cfg.layers, noteLength: cfg.length, tail: cfg.tail, preroll: cfg.preroll) * sr * 8
        if bytes > Double(Self.maxBytes) { status = "TOO LONG · LESS NOTES OR SHORTER"; PHChange.bump(); return }
        if cfg.trigger < AutoConfig.midiOutTrigger {                          // internal: another Polyharmonicon track, tapped post-FX
            guard cfg.trigger != target else { status = "SOURCE = TARGET TRACK"; PHChange.bump(); return }
            guard !app.playing else { status = "STOP THE TRANSPORT FIRST"; PHChange.bump(); return }
            internalTrack = cfg.trigger
            SynthEngine.shared.pool.resampleTap.arm(source: internalTrack, seconds: 60, sampleRate: sr)
            source = TapTakeSource(tap: SynthEngine.shared.pool.resampleTap, sampleRate: sr)
        } else {
            internalTrack = -1
            guard workflow.armed, workflow.kind != .resample, CaptureSession.shared.state == Int(PCAP_STREAMING) else {
                status = "ARM A LIVE SOURCE ON CAPTURE"; PHChange.bump(); return }
            source = workflow.take
        }
        undoState = nil
        running = true; status = "RUNNING"; PHChange.bump()
    }

    func cancel(app: AppState, keep: Bool) {
        guard running else { return }
        releaseHeld(app); running = false
        if keep, !takes.isEmpty { commit(app, partial: true) }
        else { takes = []; status = "CANCELLED · NOTHING SAVED"; app.showOverlay("AUTO SAMPLE", "CANCELLED") }
        PHChange.bump()
    }

    func tick(app: AppState, workflow: SamplerWorkflow) {
        guard running, let src = source else { return }
        if cfg.trigger == AutoConfig.midiOutTrigger, !src.live { fail(app, "SOURCE LOST · TAKES KEPT: KEEP OR CANCEL"); running = false; PHChange.bump(); return }
        let sr = src.rate
        switch phase {
        case 0:
            guard done < plan.count else { finish(app); return }
            let p = plan[done]
            let vel = ZoneMapping.layerVelocity(p.layer, of: max(1, cfg.layers))
            if cfg.trigger < AutoConfig.midiOutTrigger {
                let now = SynthEngine.shared.sampleTime()
                let t0 = now + Int64(0.12 * sr)
                mark = t0
                offAt = t0 + Int64(cfg.length * sr); endAt = offAt + Int64(cfg.tail * sr)
                let (p1, p2) = app.resolveSynth(internalTrack)
                let f = 440 * pow(2.0, Double(p.note - 69) / 12)
                let g = app.padGateBegin(); gate = g
                app.withSchedule(t0) { app.padGate(g) { app.playPitched(track: internalTrack, freq: f, level: Double(vel) / 127, p1: p1, p2: p2) } }
                SynthEngine.shared.noteOff(gateId: g, atSample: offAt)
                gate = 0                                   // the engine releases it at offAt
                phase = 3
            } else {
                mark = src.head
                MIDIEngine.shared.noteOn(note: p.note, velocity: vel, channel: cfg.midiChannel, dest: cfg.midiDest)
                heldMidi = (p.note, cfg.midiChannel, cfg.midiDest)
                offAt = mark + Int64(cfg.length * sr); endAt = offAt + Int64((cfg.tail + 0.1) * sr)
                phase = 1
            }
            status = "NOTE \(p.note) · LAYER \(p.layer + 1)"
        case 1:
            if src.head >= offAt, let h = heldMidi { MIDIEngine.shared.noteOff(note: h.note, channel: h.ch, dest: h.dest); heldMidi = nil; phase = 3 }
        default:
            guard src.head >= endAt + 256 else { return }
            let from = max(0, mark - Int64(cfg.preroll * sr))
            guard let clip = src.read(from: from, to: endAt) else { fail(app, "CAPTURE RING LAPPED"); return }
            let p = plan[done]
            let peak = max(SampleAnalysis.peak(clip.l), SampleAnalysis.peak(clip.r))
            if SampleAnalysis.clippedFraction(clip.l) > 0 { clipped += 1 }
            if done == 0 && peak < 1e-3 { fail(app, "NO AUDIO FROM THE SOURCE · NOTHING SAVED"); takes = []; return }
            if peak >= 1e-3 {
                let mono = zip(clip.l, clip.r).map { max(abs($0), abs($1)) }
                let tr = SampleAnalysis.trimSilence(mono, sampleRate: clip.sampleRate, thresholdDB: -55, prerollMs: 4, tailMs: 40)
                if tr.end - tr.start > 64 {
                    takes.append(Take(note: p.note, layer: p.layer, l: Array(clip.l[tr.start..<tr.end]), r: Array(clip.r[tr.start..<tr.end]), sr: clip.sampleRate, peak: peak))
                }
            }
            done += 1; phase = 0; PHChange.bump()
        }
    }

    private func finish(_ app: AppState) {
        running = false; releaseHeld(app)
        guard !takes.isEmpty else { status = "NO AUDIO · NOTHING SAVED"; PHChange.bump(); return }
        commit(app, partial: false)
    }

    /// Build the samples + zones in one go (main thread). Relative dynamics between takes are kept: ONE gain for the whole set.
    private func commit(_ app: AppState, partial: Bool) {
        let t = target
        let top = takes.map { $0.peak }.max() ?? 1
        let g = Double(min(4, 0.891 / max(top, 1e-4)))                       // loudest take at −1 dBFS, the others stay proportionally lower
        undoState = (app.trackZones[t], app.trackSampleIds[t][0], app.trackEngine[t])
        let layers = max(1, cfg.layers)
        let ranges = ZoneMapping.keyRanges(roots: takes.map { $0.note })
        let vel = ZoneMapping.velocityLayers(layers)
        var zones: [SampleZone] = []
        func nm(_ m: Int) -> String { Theory.keys[m % 12] + "\(m / 12 - 1)" }
        for (i, tk) in takes.enumerated() {
            let stereo = !zip(tk.l, tk.r).allSatisfy { abs($0 - $1) < 1e-6 }
            var s = Sample(name: "AUTO \(nm(tk.note))\(layers > 1 ? " v\(tk.layer + 1)" : "")", sampleRate: tk.sr, buffer: tk.l, bufferR: stereo ? tk.r : nil, origin: "auto")
            s.rootMidi = tk.note; s.gain = g; s.releaseMs = 120
            app.sampleLibrary.append(s)
            var z = SampleZone(sampleId: s.id)
            z.rootMidi = tk.note; z.lowKey = ranges[i].low; z.highKey = ranges[i].high
            z.lowVel = vel[min(vel.count - 1, tk.layer)].low; z.highVel = vel[min(vel.count - 1, tk.layer)].high
            zones.append(z)
        }
        if app.trackEngine[t] != 2 { app.setTrackEngine(t, 2) }
        app.trackZones[t] = zones; app.trackSampleIds[t][0] = zones[0].sampleId; app.selectedZone[t] = 0
        app.reloadSampleForTrack(track: t)
        app.autosaveProject()
        status = "\(partial ? "PARTIAL · " : "")\(zones.count) ZONES\(clipped > 0 ? " · \(clipped) CLIPPED" : "")"
        app.showOverlay("AUTO SAMPLE", status)
        takes = []; PHChange.bump()
    }

    func undo(app: AppState) {
        guard let u = undoState else { return }
        let t = target
        app.trackZones[t] = u.zones; app.trackSampleIds[t][0] = u.slot0
        if app.trackEngine[t] != u.engine { app.setTrackEngine(t, u.engine) }
        app.reloadSampleForTrack(track: t)
        undoState = nil; status = "UNDONE · SAMPLES KEPT IN LIBRARY"
        app.autosaveProject(); PHChange.bump()
    }
}
