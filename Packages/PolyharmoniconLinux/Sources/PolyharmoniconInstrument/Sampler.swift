import Foundation
import PolyharmoniconCore
#if canImport(AVFoundation) && !POLYHARMONICON_DESKTOP
import AVFoundation
#endif

// ============================================================
//  Sampler model (v3 Part B/C)
//  One loaded buffer, three playback behaviours keyed off track type:
//    drum   -> one-shot per pad
//    melodic-> varispeed across the 4ths grid
//    chord  -> varispeed + strum on the touch strip
//  Pitching is VARISPEED (B1): playback-rate ratio off the root note, tape-style
//  (pitch and length move together). Trim is NON-DESTRUCTIVE (Part C): start/end are
//  offset markers into the full buffer; the buffer is never rewritten.
// ============================================================
struct Sample: Codable, Identifiable {
    var id = UUID()
    var name: String
    var sampleRate: Double
    var buffer: [Float]            // full, untrimmed mono buffer
    var startFrame: Int = 0        // non-destructive trim in
    var endFrame: Int              // non-destructive trim out (exclusive)
    var gain: Double = 1.0         // 0..2 linear
    var rootMidi: Int = 60         // varispeed reference pitch (MIDI note the sample plays at rate 1.0)
    var fileRelativePath: String? = nil
    // ---- SMPL v2 (all optional on disk; a pre-v2 project decodes to exactly the old single mono, un-looped sample) ----
    var bufferR: [Float]? = nil    // right channel of a stereo sample (stored in its own file); nil = mono
    var fileRelativePathR: String? = nil
    var loopMode: Int = 0          // 0 off · 1 forward · 2 ping-pong
    var loopStart: Int = 0         // frames in the FULL buffer
    var loopEnd: Int = 0
    var crossfade: Int = 0         // loop cross-fade, frames
    var reverse: Bool = false
    var attackMs: Double = 1.0
    var releaseMs: Double = 5.0
    var oneShot: Bool = false      // ignore note-off
    var tuneCents: Double = 0
    var origin: String = "file"    // file · input · app · system · resample · auto
    var createdAt: Date? = nil
    var rootDetected: Bool = false // root was set by analysis, not by hand
    // zone view of this sample while it is handed to the engine (NOT persisted: the track owns the mapping)
    var zoneLowKey = 0, zoneHighKey = 127, zoneLowVel = 1, zoneHighVel = 127
    var zoneSlot = 0

    var isStereo: Bool { bufferR != nil }
    /// A referenced file that could not be read (moved / deleted): the sample stays in the library, silent, and shows as MISSING.
    var isMissing: Bool { buffer.isEmpty }
    var frameCount: Int { buffer.count }
    var trimStart: Int { max(0, min(startFrame, buffer.count)) }
    var trimEnd: Int { max(trimStart, min(endFrame, buffer.count)) }
    var trimmedLength: Int { trimEnd - trimStart }

    init(id: UUID = UUID(), name: String, sampleRate: Double, buffer: [Float],
         startFrame: Int = 0, endFrame: Int? = nil, gain: Double = 1, rootMidi: Int = 60, fileRelativePath: String? = nil,
         bufferR: [Float]? = nil, origin: String = "file") {
        self.id = id; self.name = name; self.sampleRate = sampleRate; self.buffer = buffer
        self.startFrame = startFrame; self.endFrame = endFrame ?? buffer.count
        self.gain = gain; self.rootMidi = rootMidi
        self.origin = origin; self.createdAt = Date()
        if let r = bufferR, r.count == buffer.count {
            self.bufferR = r
            self.fileRelativePathR = saveSampleToDisk(id: UUID(), buffer: r, sampleRate: sampleRate)
        }
        if let fileRelativePath {
            self.fileRelativePath = fileRelativePath
        } else {
            self.fileRelativePath = saveSampleToDisk(id: id, buffer: buffer, sampleRate: sampleRate)
        }
    }

    // Persist the buffer reference or path.
    enum CodingKeys: String, CodingKey {
        case id, name, sampleRate, bufferData, startFrame, endFrame, gain, rootMidi, fileRelativePath
        case fileRelativePathR, loopMode, loopStart, loopEnd, crossfade, reverse, attackMs, releaseMs, oneShot, tuneCents
        case origin, createdAt, rootDetected
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        sampleRate = try c.decode(Double.self, forKey: .sampleRate)
        startFrame = try c.decode(Int.self, forKey: .startFrame)
        endFrame = try c.decode(Int.self, forKey: .endFrame)
        gain = try c.decode(Double.self, forKey: .gain)
        rootMidi = try c.decodeIfPresent(Int.self, forKey: .rootMidi) ?? 60
        loopMode = try c.decodeIfPresent(Int.self, forKey: .loopMode) ?? 0
        loopStart = try c.decodeIfPresent(Int.self, forKey: .loopStart) ?? 0
        loopEnd = try c.decodeIfPresent(Int.self, forKey: .loopEnd) ?? 0
        crossfade = try c.decodeIfPresent(Int.self, forKey: .crossfade) ?? 0
        reverse = try c.decodeIfPresent(Bool.self, forKey: .reverse) ?? false
        attackMs = try c.decodeIfPresent(Double.self, forKey: .attackMs) ?? 1.0
        releaseMs = try c.decodeIfPresent(Double.self, forKey: .releaseMs) ?? 5.0
        oneShot = try c.decodeIfPresent(Bool.self, forKey: .oneShot) ?? false
        tuneCents = try c.decodeIfPresent(Double.self, forKey: .tuneCents) ?? 0
        origin = try c.decodeIfPresent(String.self, forKey: .origin) ?? "file"
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        rootDetected = try c.decodeIfPresent(Bool.self, forKey: .rootDetected) ?? false
        if let pr = try c.decodeIfPresent(String.self, forKey: .fileRelativePathR), let r = loadWavFile(relativePath: pr),
           r.count > 0 { bufferR = r; fileRelativePathR = pr }
        
        let path = try c.decodeIfPresent(String.self, forKey: .fileRelativePath)
        if let path, let decodedBuffer = loadWavFile(relativePath: path) {
            fileRelativePath = path
            buffer = decodedBuffer
        } else if let data = try? c.decode(Data.self, forKey: .bufferData) {
            // Legacy auto-extraction
            var arr = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
            _ = arr.withUnsafeMutableBytes { data.copyBytes(to: $0) }
            buffer = arr
            fileRelativePath = saveSampleToDisk(id: id, buffer: arr, sampleRate: sampleRate)
        } else {
            buffer = []
            fileRelativePath = nil
        }
    }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(sampleRate, forKey: .sampleRate)
        try c.encode(startFrame, forKey: .startFrame)
        try c.encode(endFrame, forKey: .endFrame)
        try c.encode(gain, forKey: .gain)
        try c.encode(rootMidi, forKey: .rootMidi)
        try c.encode(fileRelativePath, forKey: .fileRelativePath)
        try c.encodeIfPresent(fileRelativePathR, forKey: .fileRelativePathR)
        try c.encode(loopMode, forKey: .loopMode); try c.encode(loopStart, forKey: .loopStart)
        try c.encode(loopEnd, forKey: .loopEnd); try c.encode(crossfade, forKey: .crossfade)
        try c.encode(reverse, forKey: .reverse); try c.encode(attackMs, forKey: .attackMs)
        try c.encode(releaseMs, forKey: .releaseMs); try c.encode(oneShot, forKey: .oneShot)
        try c.encode(tuneCents, forKey: .tuneCents); try c.encode(origin, forKey: .origin)
        try c.encodeIfPresent(createdAt, forKey: .createdAt); try c.encode(rootDetected, forKey: .rootDetected)
        if fileRelativePath == nil {
            let data = buffer.withUnsafeBufferPointer { Data(buffer: $0) }
            try c.encode(data, forKey: .bufferData)
        }
    }

    /// The engine's view of this sample (trim applied; loop points made relative to the trim start). Nothing is rewritten.
    func engineSlice(slot: Int) -> SampleSlice? {
        let a = trimStart, b = trimEnd
        guard b > a, buffer.count >= b else { return nil }
        var sl = SampleSlice(slot: slot, samples: Array(buffer[a..<b]), sampleRate: sampleRate, rootMidi: rootMidi)
        if let r = bufferR, r.count >= b { sl.samplesR = Array(r[a..<b]) }
        sl.gain = Float(max(0, min(4, gain)))
        sl.tuneCents = tuneCents
        sl.reverse = reverse
        if loopMode != 0 {
            let ls = max(0, loopStart - a), le = min(b - a, loopEnd - a)
            if le - ls >= 64 { sl.loopMode = loopMode; sl.loopStart = ls; sl.loopEnd = le; sl.crossfade = crossfade }
        }
        sl.attackMs = attackMs; sl.releaseMs = releaseMs; sl.oneShot = oneShot
        sl.lowKey = zoneLowKey; sl.highKey = zoneHighKey; sl.lowVel = zoneLowVel; sl.highVel = zoneHighVel
        return sl
    }

    /// Decimated min/max peaks across the FULL buffer for waveform drawing (Part C).
    func peaks(_ bins: Int) -> [(min: Float, max: Float)] {
        guard !buffer.isEmpty, bins > 0 else { return [] }
        let per = max(1, buffer.count / bins)
        var out: [(Float, Float)] = []
        out.reserveCapacity(bins)
        var i = 0
        while i < buffer.count {
            var lo: Float = 1, hi: Float = -1
            let end = min(i + per, buffer.count)
            for j in i..<end { let s = buffer[j]; if s < lo { lo = s }; if s > hi { hi = s } }
            out.append((lo, hi))
            i = end
        }
        return out
    }
}

/// One MULTI-SAMPLE zone: a library sample mapped to a key range and a velocity range of a melodic track.
/// Ranges are inclusive; `rootMidi` (nil = the sample's own root) is where the sample plays at its recorded pitch.
struct SampleZone: Codable, Equatable, Identifiable {
    var id = UUID()
    var sampleId: UUID
    var lowKey = 0, highKey = 127
    var lowVel = 1, highVel = 127
    var rootMidi: Int? = nil
    var tuneCents = 0.0
}

#if canImport(AVFoundation) && !POLYHARMONICON_DESKTOP
// ============================================================
//  On-device recording (B2 — the one genuinely new subsystem; the hot spot).
//  Unified with SynthEngine.shared.engine to run on the same engine and audio session.
//  Uses a persistent tap and flag-based state to guarantee zero routing latency.
// ============================================================
final class SampleRecorder {
    static let shared = SampleRecorder()
    private var captured: [Float] = []
    private var captureSR: Double = 44100
    private(set) var isRecording = false
    private let lock = NSLock()
    private var isTapped = false

    private func setupTapIfNeeded() {
        guard !isTapped else { return }
        let mainEngine = SynthEngine.shared.engine
        let input = mainEngine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        self.captureSR = fmt.sampleRate
        
        input.installTap(onBus: 0, bufferSize: 4096, format: fmt) { [weak self] buf, _ in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            guard self.isRecording else { return }
            
            guard let ch = buf.floatChannelData else { return }
            let n = Int(buf.frameLength), chs = Int(buf.format.channelCount)
            var mono = [Float](repeating: 0, count: n)
            for c in 0..<chs {
                let p = ch[c]
                for i in 0..<n { mono[i] += p[i] }
            }
            if chs > 1 {
                let inv = 1 / Float(chs)
                for i in 0..<n { mono[i] *= inv }
            }
            self.captured.append(contentsOf: mono)
        }
        isTapped = true
    }

    /// Request mic permission if needed and start recording instantly via the unified engine tap.
    func start(completion: @escaping (Bool) -> Void) {
        let permission = AVAudioApplication.shared.recordPermission
        
        if permission == .granted {
            setupTapIfNeeded()
            lock.lock()
            captured.removeAll(keepingCapacity: true)
            captured.reserveCapacity(44100 * 10)
            isRecording = true
            lock.unlock()
            completion(true)
        } else if permission == .denied {
            completion(false)
        } else {
            AVAudioApplication.requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { completion(false); return }
                    if granted {
                        self.setupTapIfNeeded()
                        self.lock.lock()
                        self.captured.removeAll(keepingCapacity: true)
                        self.captured.reserveCapacity(44100 * 10)
                        self.isRecording = true
                        self.lock.unlock()
                        completion(true)
                    } else {
                        completion(false)
                    }
                }
            }
        }
    }

    /// Stop recording and return the captured Sample instantly. Keep the tap warm.
    func stop(name: String) -> Sample? {
        lock.lock()
        guard isRecording else {
            lock.unlock()
            return nil
        }
        isRecording = false
        let capturedData = self.captured
        let rate = self.captureSR
        self.captured.removeAll(keepingCapacity: true)
        lock.unlock()
        
        guard !capturedData.isEmpty else { return nil }
        return Sample(name: name, sampleRate: rate, buffer: capturedData)
    }
}

// ---- file import (B2: AVAudioFile, the easy half — build first) ----
enum SampleLoader {
    static func load(url: URL) -> Sample? {
        let needsStop = url.startAccessingSecurityScopedResource()
        defer { if needsStop { url.stopAccessingSecurityScopedResource() } }
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let fmt = file.processingFormat
        let n = AVAudioFrameCount(file.length)
        guard n > 0, let pcm = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n),
              (try? file.read(into: pcm)) != nil, let fd = pcm.floatChannelData else { return nil }
        let chs = Int(fmt.channelCount), frames = Int(pcm.frameLength)
        var mono = [Float](repeating: 0, count: frames)
        for c in 0..<chs { let p = fd[c]; for i in 0..<frames { mono[i] += p[i] } }
        if chs > 1 { let inv = 1 / Float(chs); for i in 0..<frames { mono[i] *= inv } }
        let name = url.deletingPathExtension().lastPathComponent
        return Sample(name: name, sampleRate: fmt.sampleRate, buffer: mono)
    }

    static func loadAsync(url: URL, completion: @escaping (Sample?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let sample = load(url: url)
            DispatchQueue.main.async {
                completion(sample)
            }
        }
    }
}

// ---- filesystem helpers for WAV file storage ----
func getSamplesDirectory() -> URL {
    let paths = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
    let samplesDir = paths[0].appendingPathComponent("Samples")
    try? FileManager.default.createDirectory(at: samplesDir, withIntermediateDirectories: true)
    return samplesDir
}

func saveSampleToDisk(id: UUID, buffer: [Float], sampleRate: Double) -> String? {
    let filename = "\(id.uuidString).wav"
    let url = getSamplesDirectory().appendingPathComponent(filename)
    if writeWavFile(buffer: buffer, sampleRate: sampleRate, to: url) {
        return "Samples/\(filename)"
    }
    return nil
}

func writeWavFile(buffer: [Float], sampleRate: Double, to url: URL) -> Bool {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
    do {
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(buffer.count))!
        pcmBuffer.frameLength = AVAudioFrameCount(buffer.count)
        for i in 0..<buffer.count {
            pcmBuffer.floatChannelData?[0][i] = buffer[i]
        }
        try file.write(from: pcmBuffer)
        return true
    } catch {
        print("Error writing WAV file: \(error)")
        return false
    }
}

func loadWavFile(relativePath: String) -> [Float]? {
    let paths = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
    let url = paths[0].appendingPathComponent(relativePath)
    guard let file = try? AVAudioFile(forReading: url) else { return nil }
    let fmt = file.processingFormat
    let n = AVAudioFrameCount(file.length)
    guard n > 0, let pcm = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n),
          (try? file.read(into: pcm)) != nil, let fd = pcm.floatChannelData else { return nil }
    let chs = Int(fmt.channelCount), frames = Int(pcm.frameLength)
    var mono = [Float](repeating: 0, count: frames)
    for c in 0..<chs { let p = fd[c]; for i in 0..<frames { mono[i] += p[i] } }
    if chs > 1 { let inv = 1 / Float(chs); for i in 0..<frames { mono[i] *= inv } }
    return mono
}
#endif

// ============================================================
//  SMPL v2 control layer (platform-neutral; the Linux build adds capture / AUTO SAMPLE through `SamplerWorkflowHooks`)
//  Pages: SAMPLE (start end gain root · loop mode, points, xfade) · VOICE (attack release tune reverse one-shot vel-fade read)
//         MULTI (zone · key range · root · velocity range · add · auto-map) · CAPTURE · AUTO (hooks)
// ============================================================

/// What the Linux front end provides for the two workflow pages. Nil on platforms without PipeWire capture.
protocol SamplerWorkflowHooks: AnyObject {
    func knobName(page: String, slot: Int) -> String
    func knobReadout(page: String, slot: Int) -> String
    func knobValue(page: String, slot: Int) -> Double
    func knobApply(page: String, slot: Int, value: Double)
    func knobReset(page: String, slot: Int)
}

extension AppState {
    /// A melodic sampler page (not drums, not the granular SAMPLE page) on a build whose sampler is the portable SMPL engine.
    func samplerPagesActive(_ t: Int) -> Bool {
        trackTypes[t] != "drum" && trackEngine[t] == 2 && SynthEngine.shared.samplerIsNative
    }
    private var samplerPageName: String? {
        guard mode == .SOUND, samplerPagesActive(track) else { return nil }
        let p = soundPage()
        return ["SAMPLE", "VOICE", "MULTI", "CAPTURE", "AUTO"].contains(p) ? p : nil
    }
    // exponential time mapping for ATTACK / RELEASE knobs
    static func smpTimeMs(_ nb: Double, max m: Double) -> Double { m * pow(nb / 100, 3) }
    static func smpTimeKnob(_ ms: Double, max m: Double) -> Double { 100 * pow(max(0, min(1, ms / m)), 1.0 / 3.0) }
    private static let loopNames = ["OFF", "FWD", "PING"]

    func samplerValue(_ i: Int) -> Double? {
        guard let pg = samplerPageName else { return nil }
        let t = track
        if pg == "CAPTURE" || pg == "AUTO" { return samplerWorkflow?.knobValue(page: pg, slot: i) ?? 0 }
        let s = editingSample(t)
        let n = Double(max(1, s?.frameCount ?? 1))
        switch pg {
        case "SAMPLE":
            guard let s else { return 0 }
            switch i {
            case 0: return Double(s.startFrame) / n * 100
            case 1: return Double(s.endFrame) / n * 100
            case 2: return min(100, s.gain / 2 * 100)
            case 3: return Double(s.rootMidi - 24) / 72 * 100
            case 4: return Double(s.loopMode) * 50
            case 5: return Double(s.loopStart) / n * 100
            case 6: return Double(s.loopEnd) / n * 100
            default: return min(100, Double(s.crossfade) / max(1, 0.5 * s.sampleRate) * 100)
            }
        case "VOICE":
            guard let s else { return 0 }
            switch i {
            case 0: return AppState.smpTimeKnob(s.attackMs, max: 2000)
            case 1: return AppState.smpTimeKnob(s.releaseMs, max: 8000)
            case 2: return 50 + s.tuneCents / 2
            case 3: return s.reverse ? 100 : 0
            case 4: return s.oneShot ? 100 : 0
            case 5: return Double(samplerVelFade[t]) / 32 * 100
            case 6: return samplerLegacy[t] ? 100 : 0
            default: return 0
            }
        default: // MULTI
            let zs = trackZones[t]
            let z = zs.isEmpty ? nil : zs[min(selectedZone[t], zs.count - 1)]
            switch i {
            case 0: return zs.count > 1 ? Double(min(selectedZone[t], zs.count - 1)) / Double(zs.count - 1) * 100 : 0
            case 1: return Double(z?.lowKey ?? 0) / 127 * 100
            case 2: return Double(z?.highKey ?? 127) / 127 * 100
            case 3: return Double((z?.rootMidi ?? s?.rootMidi ?? 60) - 24) / 72 * 100
            case 4: return Double((z?.lowVel ?? 1) - 1) / 126 * 100
            case 5: return Double((z?.highVel ?? 127) - 1) / 126 * 100
            default: return 0
            }
        }
    }

    func samplerReadout(_ i: Int) -> (name: String, value: String)? {
        guard let pg = samplerPageName else { return nil }
        let t = track
        if pg == "CAPTURE" || pg == "AUTO" {
            guard let w = samplerWorkflow else { return ("—", "") }
            return (w.knobName(page: pg, slot: i), w.knobReadout(page: pg, slot: i))
        }
        func pct(_ v: Double) -> String { "\(Int(v.rounded()))%" }
        func note(_ m: Int) -> String { Theory.keys[((m % 12) + 12) % 12] + "\(m / 12 - 1)" }
        let s = editingSample(t)
        switch pg {
        case "SAMPLE":
            guard let s else { return (i == 0 ? "SAMPLE" : "—", i == 0 ? "NONE" : "") }
            let n = Double(max(1, s.frameCount))
            switch i {
            case 0: return ("START", pct(Double(s.startFrame) / n * 100))
            case 1: return ("END", pct(Double(s.endFrame) / n * 100))
            case 2: return ("GAIN", pct(min(100, s.gain / 2 * 100)))
            case 3: return ("ROOT", note(s.rootMidi))
            case 4: return ("LOOP", AppState.loopNames[min(2, max(0, s.loopMode))])
            case 5: return ("LP START", s.loopMode == 0 ? "—" : pct(Double(s.loopStart) / n * 100))
            case 6: return ("LP END", s.loopMode == 0 ? "—" : pct(Double(s.loopEnd) / n * 100))
            default: return ("XFADE", s.loopMode == 1 ? "\(Int((Double(s.crossfade) / max(1, s.sampleRate) * 1000).rounded()))ms" : "—")
            }
        case "VOICE":
            guard let s else { return (i == 0 ? "VOICE" : "—", i == 0 ? "NO SAMPLE" : "") }
            switch i {
            case 0: return ("ATTACK", "\(Int(s.attackMs.rounded()))ms")
            case 1: return ("RELEASE", "\(Int(s.releaseMs.rounded()))ms")
            case 2: return ("TUNE", String(format: "%+d¢", Int(s.tuneCents.rounded())))
            case 3: return ("REVERSE", s.reverse ? "ON" : "OFF")
            case 4: return ("ONE-SHOT", s.oneShot ? "ON" : "OFF")
            case 5: return ("VEL FADE", samplerVelFade[t] == 0 ? "OFF" : "\(samplerVelFade[t])")
            case 6: return ("READ", samplerLegacy[t] ? "LEGACY" : "SINC")
            default: return ("—", "")
            }
        default:
            let zs = trackZones[t]
            let zi = min(selectedZone[t], max(0, zs.count - 1))
            let z = zs.isEmpty ? nil : zs[zi]
            switch i {
            case 0: return ("ZONE", zs.isEmpty ? (s == nil ? "NONE" : "1/1 · ALL") : "\(zi + 1)/\(zs.count)")
            case 1: return ("LOW KEY", note(z?.lowKey ?? 0))
            case 2: return ("HIGH KEY", note(z?.highKey ?? 127))
            case 3: return ("ROOT", note(z?.rootMidi ?? s?.rootMidi ?? 60))
            case 4: return ("LOW VEL", "\(z?.lowVel ?? 1)")
            case 5: return ("HIGH VEL", "\(z?.highVel ?? 127)")
            case 6: return ("ADD", "TURN ▲")
            default: return ("AUTO MAP", "TURN ▲")
            }
        }
    }

    /// Returns true if the encoder was handled here.
    func samplerApply(_ i: Int, _ nb: Double) -> Bool {
        guard let pg = samplerPageName else { return false }
        let t = track
        if pg == "CAPTURE" || pg == "AUTO" { samplerWorkflow?.knobApply(page: pg, slot: i, value: nb); return true }
        switch pg {
        case "SAMPLE":
            if i < 4 { applyLegacySampleKnob(t, i, nb); return true }
            updateEditingSample(t) { s in
                switch i {
                case 4:
                    let m = nb < 33 ? 0 : (nb < 67 ? 1 : 2)
                    if m != s.loopMode { s.loopMode = m; if m != 0 { Self.ensureLoopRegion(&s) } }
                case 5:
                    Self.ensureLoopRegion(&s)
                    s.loopStart = max(s.trimStart, min(Int(nb / 100 * Double(s.frameCount)), s.loopEnd - 64))
                case 6:
                    Self.ensureLoopRegion(&s)
                    s.loopEnd = min(s.trimEnd, max(Int(nb / 100 * Double(s.frameCount)), s.loopStart + 64))
                default:
                    s.crossfade = min(max(0, (s.loopEnd - s.loopStart) / 2), Int(nb / 100 * 0.5 * s.sampleRate))
                }
            }
            showOverlay(["START", "END", "GAIN", "ROOT", "LOOP", "LP START", "LP END", "XFADE"][i], samplerReadout(i)?.value ?? "")
        case "VOICE":
            switch i {
            case 5: samplerVelFade[t] = Int((nb / 100 * 32).rounded()); reloadSampleForTrack(track: t)
            case 6: samplerLegacy[t] = nb >= 50; reloadSampleForTrack(track: t)
            case 0, 1, 2, 3, 4:
                updateEditingSample(t) { s in
                    switch i {
                    case 0: s.attackMs = AppState.smpTimeMs(nb, max: 2000)
                    case 1: s.releaseMs = AppState.smpTimeMs(nb, max: 8000)
                    case 2: s.tuneCents = (nb - 50) * 2
                    case 3: s.reverse = nb >= 50
                    default: s.oneShot = nb >= 50
                    }
                }
            default: return true
            }
            if i < 7 { showOverlay(["ATTACK", "RELEASE", "TUNE", "REVERSE", "ONE-SHOT", "VEL FADE", "READ"][i], samplerReadout(i)?.value ?? "") }
        default:
            switch i {
            case 0:
                let n = trackZones[t].count
                if n > 1 { selectedZone[t] = min(n - 1, Int(nb / 100 * Double(n))) }
            case 1, 2, 3, 4, 5:
                guard ensureZones(t) else { break }
                let zi = min(selectedZone[t], trackZones[t].count - 1)
                switch i {
                case 1: trackZones[t][zi].lowKey = min(trackZones[t][zi].highKey, Int((nb / 100 * 127).rounded()))
                case 2: trackZones[t][zi].highKey = max(trackZones[t][zi].lowKey, Int((nb / 100 * 127).rounded()))
                case 3: trackZones[t][zi].rootMidi = 24 + Int((nb / 100 * 72).rounded())
                case 4: trackZones[t][zi].lowVel = min(trackZones[t][zi].highVel, 1 + Int((nb / 100 * 126).rounded()))
                default: trackZones[t][zi].highVel = max(trackZones[t][zi].lowVel, 1 + Int((nb / 100 * 126).rounded()))
                }
                reloadSampleForTrack(track: t)
            case 6:                                                 // action encoder: fires once past the top, re-arms near the bottom
                libAction(i, nb) { openSampleBrowser(track: t, slot: 100) }
            default:
                libAction(i, nb) { autoMapZones(track: t); showOverlay("AUTO MAP", "\(trackZones[t].count) ZONES") }
            }
            if i < 6 { showOverlay(["ZONE", "LOW KEY", "HIGH KEY", "ROOT", "LOW VEL", "HIGH VEL"][i], samplerReadout(i)?.value ?? "") }
        }
        return true
    }

    private func applyLegacySampleKnob(_ t: Int, _ i: Int, _ nb: Double) {
        updateEditingSample(t) { s in
            switch i {
            case 0: s.startFrame = max(0, min(Int(nb / 100 * Double(s.frameCount)), s.endFrame - 1))
            case 1: s.endFrame = max(s.startFrame + 1, min(Int(nb / 100 * Double(s.frameCount)), s.frameCount))
            case 2: s.gain = nb / 100 * 2
            default: s.rootMidi = 24 + Int((nb / 100 * 72).rounded())
            }
        }
        showOverlay(["START", "END", "GAIN", "ROOT"][i], "\(Int(nb))%")
    }

    func samplerReset(_ i: Int) -> Bool {
        guard let pg = samplerPageName else { return false }
        let t = track
        if pg == "CAPTURE" || pg == "AUTO" { samplerWorkflow?.knobReset(page: pg, slot: i); return true }
        switch pg {
        case "SAMPLE":
            let d: [Double] = [0, 100, 50, 50, 0, 25, 95, 0]
            applySoundEncoder(i, d[i])
        case "VOICE":
            let d: [Double] = [AppState.smpTimeKnob(1, max: 2000), AppState.smpTimeKnob(5, max: 8000), 50, 0, 0, 0, 0, 0]
            if i < 7 { applySoundEncoder(i, d[i]) }
        default:
            if i == 1 { applySoundEncoder(1, 0) } else if i == 2 { applySoundEncoder(2, 100) }
            else if i == 4 { applySoundEncoder(4, 0) } else if i == 5 { applySoundEncoder(5, 100) }
            else if i == 3, let z = trackZones[t].isEmpty ? nil : trackZones[t][min(selectedZone[t], trackZones[t].count - 1)] {
                let zi = min(selectedZone[t], trackZones[t].count - 1); trackZones[t][zi].rootMidi = nil; _ = z; reloadSampleForTrack(track: t)
            }
        }
        return true
    }

    /// Default loop region for a sample that has none: the middle of the trimmed region.
    static func ensureLoopRegion(_ s: inout Sample) {
        if s.loopEnd - s.loopStart >= 64, s.loopStart >= s.trimStart, s.loopEnd <= s.trimEnd { return }
        let span = s.trimEnd - s.trimStart
        s.loopStart = s.trimStart + span * 25 / 100
        s.loopEnd = s.trimEnd - span * 5 / 100
        if s.loopEnd - s.loopStart < 64 { s.loopStart = s.trimStart; s.loopEnd = s.trimEnd }
    }

    // MARK: zones

    /// Put an existing single sample into the zone list (whole keyboard) so its ranges can be edited.
    @discardableResult
    func ensureZones(_ t: Int) -> Bool {
        guard trackTypes[t] != "drum" else { return false }
        if !trackZones[t].isEmpty { return true }
        guard let id = trackSampleIds[t][0] else { return false }
        trackZones[t] = [SampleZone(sampleId: id)]
        selectedZone[t] = 0
        return true
    }
    /// Add a library sample as a new zone; all key ranges are then re-derived from the roots (velocity layers stay as set).
    func addZone(track t: Int, sampleId id: UUID) {
        guard trackTypes[t] != "drum", sampleFor(id) != nil else { return }
        ensureZones(t)
        var z = SampleZone(sampleId: id)
        z.rootMidi = nil
        trackZones[t].append(z)
        if trackZones[t].count > 64 { trackZones[t].removeLast(); showOverlay("ZONES", "MAX 64"); return }
        selectedZone[t] = trackZones[t].count - 1
        if trackSampleIds[t][0] == nil { trackSampleIds[t][0] = trackZones[t][0].sampleId }
        autoMapZones(track: t)
    }
    func removeZone(track t: Int, index zi: Int) {
        guard trackZones[t].indices.contains(zi) else { return }
        trackZones[t].remove(at: zi)
        selectedZone[t] = max(0, min(selectedZone[t], trackZones[t].count - 1))
        if trackZones[t].count == 1 { /* a single zone stays a zone: ranges are the user's */ }
        trackSampleIds[t][0] = trackZones[t].first?.sampleId       // slot 0 mirrors zone 0 (nil once the last zone is gone)
        reloadSampleForTrack(track: t)
        if trackEngine[t] == 3 { pushGranularBuffer(t); pushGranular() }
    }
    /// Contiguous key ranges from the roots (nearest root wins, ties go to the lower one), velocity ranges untouched.
    func autoMapZones(track t: Int) {
        let roots = trackZones[t].map { $0.rootMidi ?? sampleFor($0.sampleId)?.rootMidi ?? 60 }
        let r = ZoneMapping.keyRanges(roots: roots)
        for i in trackZones[t].indices { trackZones[t][i].lowKey = r[i].low; trackZones[t][i].highKey = r[i].high }
        reloadSampleForTrack(track: t)
    }
    /// Library sample → (track, slot). Slot ≥ 100 means "a new MULTI-SAMPLE zone".
    func assignSample(_ id: UUID, track t: Int, slot: Int, reload: Bool = true) {
        if slot >= 100 { addZone(track: t, sampleId: id); return }
        trackSampleIds[t][slot] = id
        if slot == 0, trackTypes[t] != "drum", !trackZones[t].isEmpty {
            trackZones[t][0].sampleId = id                       // replacing the first sample of a multisample keeps its mapping
        }
        if reload { reloadSampleForTrack(track: t) }
    }

    // MARK: capture finish (shared: the audio arrives as a finished buffer; where it came from is the platform's business)

    struct CaptureOptions {
        var autoTrim = true, normalize = true, detectRoot = true
        var prerollMs = 3.0
    }
    /// Turn captured stereo audio into a library sample: the FULL buffer is kept (non-destructive), start/end markers carry the auto trim, gain carries the
    /// normalisation, the root is set when the pitch is clear. Returns the new sample (already in the library, not yet assigned).
    @discardableResult
    func commitCapturedAudio(left: [Float], right: [Float]?, sampleRate sr: Double, name: String, origin: String,
                             options o: CaptureOptions = CaptureOptions()) -> Sample? {
        guard left.count > 16 else { return nil }
        var mono = right != nil && right!.count == left.count && !zip(left, right!).allSatisfy({ abs($0 - $1) < 1e-6 }) ? false : true
        if right == nil { mono = true }
        var s = Sample(name: name, sampleRate: sr, buffer: left, bufferR: mono ? nil : right, origin: origin)
        let peakBuf = mono ? left : zip(left, right!).map { max(abs($0), abs($1)) }
        if o.autoTrim {
            let r = SampleAnalysis.trimSilence(peakBuf, sampleRate: sr, prerollMs: o.prerollMs)
            if r.end - r.start > 16 { s.startFrame = r.start; s.endFrame = r.end }
        }
        if o.normalize { s.gain = min(4, SampleAnalysis.normalizeGain(Array(peakBuf[s.startFrame..<s.endFrame]), targetDB: -1)) }
        if o.detectRoot, let r = SampleAnalysis.detectRoot(Array(left[s.startFrame..<s.endFrame]), sampleRate: sr) {
            s.rootMidi = r.midi; s.tuneCents = -r.cents.rounded(); s.rootDetected = true
        }
        sampleLibrary.append(s)
        return s
    }
}
