import Foundation
import CPolyAudio

// Linux-only sampler capture (PipeWire). The shared core knows nothing about it: it only ever receives finished stereo buffers.
// Sources: INPUT (a capture device), APP (one application's playback stream: browser tab audio, a media player, a soft-synth…),
// SYSTEM (a sink's monitor: everything that device plays), RESAMPLE (Polyharmonicon's own output tap, see ResampleTap).
// This captures the audio the user is already playing on their own machine. It does not download anything, touch DRM, or read any
// stream URL: it hears what PipeWire is routing to the speakers, exactly as `pw-record` would.

enum CaptureKind: Int, CaseIterable { case input = 0, app = 1, system = 2, resample = 3
    var label: String { ["INPUT", "WEB/APP", "SYSTEM", "RESAMPLE"][rawValue] }
}

struct CaptureSource: Identifiable, Equatable {
    var kind: CaptureKind
    var serial: String          // PipeWire object.serial (stable for the life of the node)
    var nodeName: String        // node.name (stable across restarts for devices; per-launch for streams)
    var label: String           // what the user reads
    var detail: String = ""
    var includesSelf = false    // SYSTEM only: Polyharmonicon itself is playing into this sink right now
    var id: String { "\(kind.rawValue):\(serial)" }
}

enum PWGraph {
    /// One `pw-dump` snapshot. Off the render thread by construction (a separate process + JSON parse): call it from a background queue.
    static func snapshot() -> [[String: Any]] {
#if os(macOS)
        // Native external capture is unavailable in this first port; internal RESAMPLE is shared.
        return []
#else
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env"); p.arguments = ["pw-dump"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
#endif
    }

    static func sources(from dump: [[String: Any]], ownPID: Int32 = getpid()) -> [CaptureSource] {
        var out: [CaptureSource] = []
        var ownNodes = Set<Int>()
        var nodeProps: [Int: [String: Any]] = [:]
        for o in dump where (o["type"] as? String) == "PipeWire:Interface:Node" {
            guard let id = o["id"] as? Int, let info = o["info"] as? [String: Any], let props = info["props"] as? [String: Any] else { continue }
            nodeProps[id] = props
            if let pid = props["application.process.id"] as? Int, Int32(pid) == ownPID { ownNodes.insert(id) }
            else if (props["application.name"] as? String) == "Polyharmonicon" { ownNodes.insert(id) }
        }
        // links: sink id -> set of source node ids feeding it
        var feeding: [Int: Set<Int>] = [:]
        for o in dump where (o["type"] as? String) == "PipeWire:Interface:Link" {
            guard let info = o["info"] as? [String: Any],
                  let a = info["output-node-id"] as? Int, let b = info["input-node-id"] as? Int else { continue }
            feeding[b, default: []].insert(a)
        }
        for (id, p) in nodeProps.sorted(by: { $0.key < $1.key }) {
            let cls = p["media.class"] as? String ?? ""
            let serial = String(describing: p["object.serial"] ?? "")
            let name = p["node.name"] as? String ?? ""
            let desc = (p["node.description"] as? String) ?? (p["node.nick"] as? String) ?? name
            if serial.isEmpty || serial == "nil" { continue }
            switch cls {
            case "Audio/Source":
                if (p["device.class"] as? String) == "monitor" { continue }
                out.append(CaptureSource(kind: .input, serial: serial, nodeName: name, label: desc.uppercased()))
            case "Audio/Sink":
                let own = !(feeding[id] ?? []).isDisjoint(with: ownNodes)
                out.append(CaptureSource(kind: .system, serial: serial, nodeName: name, label: desc.uppercased(),
                                         detail: own ? "INCLUDES POLYHARMONICON" : "", includesSelf: own))
            case "Stream/Output/Audio":
                if ownNodes.contains(id) { continue }                       // never offer ourselves as an "app"
                let app = (p["application.name"] as? String) ?? (p["application.process.binary"] as? String) ?? "APP"
                let media = (p["media.name"] as? String) ?? ""
                out.append(CaptureSource(kind: .app, serial: serial, nodeName: name,
                                         label: (media.isEmpty ? app : "\(app) · \(media)").uppercased(), detail: app.uppercased()))
            default: break
            }
        }
        return out
    }
    static func scan() -> [CaptureSource] { sources(from: snapshot()) }
    static func exists(serial: String) -> Bool {
        snapshot().contains { ($0["info"] as? [String: Any])?["props"].flatMap { ($0 as? [String: Any])?["object.serial"] }.map { String(describing: $0) } == serial }
    }
}

/// A stereo clip taken out of the capture ring.
struct CapturedClip {
    var l: [Float], r: [Float]
    var sampleRate: Double
    var isMono: Bool { l.count == r.count && zip(l, r).allSatisfy { abs($0 - $1) < 1e-6 } }
}

/// One PipeWire capture session at a time (the sampler has one capture panel). All methods are called from the main / control side.
final class CaptureSession {
    static let shared = CaptureSession()
    private(set) var source: CaptureSource?
    private(set) var armed = false
    private(set) var recordStart: Int64 = -1
    private let ringSeconds: Int32 = 120

    var state: Int { Int(pcap_state()) }
    var sampleRate: Double { Double(pcap_rate()) }
    var framesWritten: Int64 { pcap_written() }
    var silentSeconds: Double { Double(pcap_silent_frames()) / max(1, sampleRate) }
    var clippedFrames: Int64 { pcap_clipped_frames() }
    var recording: Bool { recordStart >= 0 }
    var recordedSeconds: Double { recording ? Double(framesWritten - recordStart) / max(1, sampleRate) : 0 }
    var maxRecordSeconds: Double { Double(ringSeconds) - 4 }
    var statusText: String {
        switch state {
        case Int(PCAP_IDLE): return armed ? "STOPPED" : "OFF"
        case Int(PCAP_CONNECTING): return "CONNECTING"
        case Int(PCAP_STREAMING): return silentSeconds > 2 ? "SILENCE" : "LIVE"
        case Int(PCAP_LOST): return "SOURCE LOST"
        default: return "ERROR " + (String(cString: pcap_error()))
        }
    }
    func peaks() -> (Float, Float) { var l: Float = 0, r: Float = 0; pcap_take_peaks(&l, &r); return (l, r) }

    /// Open the stream on `src` (nil source with .input = the default input; nil with .system = the default sink's monitor).
    @discardableResult
    func arm(kind: CaptureKind, source src: CaptureSource?, rate: Int = 48000) -> Bool {
        disarm()
        let target: String? = src?.serial
        let rc = pcap_start(Int32(min(kind.rawValue, 2)), target, Int32(rate), ringSeconds)
        armed = rc == 0; source = src
        return armed
    }
    func disarm() {
        if armed || state != Int(PCAP_IDLE) { pcap_stop() }
        armed = false; recordStart = -1
    }
    /// Begin a take. `preroll` seconds BEFORE now are kept so a transient that arrives just as the user presses REC is not lost.
    func beginTake(preroll: Double = 0.3) {
        guard armed else { return }
        recordStart = max(0, framesWritten - Int64(preroll * sampleRate))
    }
    func cancelTake() { recordStart = -1 }
    /// End the take and return its audio (nil if nothing usable was captured or the ring has been lapped).
    func endTake() -> CapturedClip? {
        guard armed, recordStart >= 0 else { return nil }
        let from = recordStart, to = framesWritten
        recordStart = -1
        return clip(from: from, to: to)
    }
    /// Absolute-frame range out of the ring.
    func clip(from: Int64, to: Int64) -> CapturedClip? {
        let n = Int(to - from)
        guard n > 16 else { return nil }
        var buf = [Float](repeating: 0, count: n * 2)
        let got = buf.withUnsafeMutableBufferPointer { pcap_read($0.baseAddress, from, Int32(n)) }
        guard got == Int32(n) else { return nil }
        var l = [Float](repeating: 0, count: n), r = l
        for i in 0..<n { l[i] = buf[2 * i]; r[i] = buf[2 * i + 1] }
        return CapturedClip(l: l, r: r, sampleRate: sampleRate)
    }
}
