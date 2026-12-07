import Foundation
import CPolyAudio

// Sample-file storage without AVFoundation: 32-bit float mono WAV, plus 16/24-bit PCM import.
// Files live under $XDG_DATA_HOME/polyharmonicon (default ~/.local/share/polyharmonicon).

public func polyharmoniconDataDirectory() -> URL {
    let env = ProcessInfo.processInfo.environment
#if os(macOS)
    let defaultBase = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
#else
    let defaultBase = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
#endif
    let base = env["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        ?? defaultBase
    let dir = base.appendingPathComponent("polyharmonicon")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func getSamplesDirectory() -> URL {
    let dir = polyharmoniconDataDirectory().appendingPathComponent("Samples")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func saveSampleToDisk(id: UUID, buffer: [Float], sampleRate: Double) -> String? {
    let filename = "\(id.uuidString).wav"
    let url = getSamplesDirectory().appendingPathComponent(filename)
    return writeWavFile(buffer: buffer, sampleRate: sampleRate, to: url) ? "Samples/\(filename)" : nil
}

func writeWavFile(buffer: [Float], sampleRate: Double, to url: URL) -> Bool {
    var d = Data()
    func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
    let dataBytes = UInt32(buffer.count * 4)
    d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes)
    d.append(contentsOf: Array("WAVE".utf8))
    d.append(contentsOf: Array("fmt ".utf8)); u32(16)
    u16(3); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate) * 4); u16(4); u16(32)   // IEEE float, mono
    d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
    buffer.withUnsafeBufferPointer { d.append(UnsafeBufferPointer(start: UnsafeRawPointer($0.baseAddress!).assumingMemoryBound(to: UInt8.self), count: buffer.count * 4)) }
    do { try d.write(to: url, options: .atomic); return true } catch { return false }
}

/// Minimal RIFF/WAVE reader: PCM 8/16/24/32-bit and IEEE float 32; channels are averaged to mono.
func readWav(_ data: Data) -> (samples: [Float], sampleRate: Double)? {
    guard let w = readWavChannels(data) else { return nil }
    if w.channels.count == 1 { return (w.channels[0], w.sampleRate) }
    let n = w.channels[0].count
    var out = [Float](repeating: 0, count: n)
    for c in w.channels { for i in 0..<n { out[i] += c[i] } }
    let k = 1 / Float(w.channels.count)
    for i in 0..<n { out[i] *= k }
    return (out, w.sampleRate)
}

/// Same reader, channels kept apart (non-finite values from damaged files become 0).
func readWavChannels(_ data: Data) -> (channels: [[Float]], sampleRate: Double)? {
    let b = [UInt8](data)
    guard b.count > 44, String(decoding: b[0..<4], as: UTF8.self) == "RIFF", String(decoding: b[8..<12], as: UTF8.self) == "WAVE" else { return nil }
    func le16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
    func le32(_ o: Int) -> Int { le16(o) | le16(o + 2) << 16 }
    var pos = 12
    var fmtTag = 1, channels = 1, rate = 44100, bits = 16
    var dataStart = -1, dataLen = 0
    while pos + 8 <= b.count {
        let id = String(decoding: b[pos..<pos + 4], as: UTF8.self)
        let len = le32(pos + 4)
        if id == "fmt " {
            fmtTag = le16(pos + 8); channels = max(1, le16(pos + 10)); rate = le32(pos + 12); bits = le16(pos + 22)
            if fmtTag == 0xFFFE, len >= 26 { fmtTag = le16(pos + 8 + 24) }   // WAVE_FORMAT_EXTENSIBLE
        } else if id == "data" {
            dataStart = pos + 8; dataLen = min(len, b.count - dataStart); break
        }
        pos += 8 + len + (len & 1)
    }
    guard dataStart >= 0 else { return nil }
    let bytes = bits / 8
    guard bytes > 0 else { return nil }
    let frames = dataLen / (bytes * channels)
    var chans = [[Float]](repeating: [Float](repeating: 0, count: frames), count: channels)
    for f in 0..<frames {
        for c in 0..<channels {
            let o = dataStart + (f * channels + c) * bytes
            var v: Float
            switch (fmtTag, bits) {
            case (3, 32): v = Float(bitPattern: UInt32(le32(o)))
            case (1, 8): v = (Float(b[o]) - 128) / 128
            case (1, 16): v = Float(Int16(truncatingIfNeeded: le16(o))) / 32768
            case (1, 24):
                var x = Int32(b[o]) | Int32(b[o + 1]) << 8 | Int32(b[o + 2]) << 16
                if x & 0x800000 != 0 { x |= ~0xFFFFFF }
                v = Float(x) / 8388608
            case (1, 32): v = Float(Int32(truncatingIfNeeded: le32(o))) / 2147483648
            default: return nil
            }
            chans[c][f] = v.isFinite ? v : 0
        }
    }
    return (chans, Double(rate))
}

func loadWavFile(relativePath: String) -> [Float]? {
    let url = polyharmoniconDataDirectory().appendingPathComponent(relativePath)
    guard let d = try? Data(contentsOf: url), let w = readWav(d) else { return nil }
    return w.samples
}

/// Same surface as the iOS importer (WAV only here).
enum SampleLoader {
    static func load(url: URL) -> Sample? {
        guard let d = try? Data(contentsOf: url), let w = readWavChannels(d), !w.channels[0].isEmpty else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        if w.channels.count >= 2 {                                   // stereo files stay stereo (first two channels)
            return Sample(name: name, sampleRate: w.sampleRate, buffer: w.channels[0], bufferR: w.channels[1], origin: "file")
        }
        return Sample(name: name, sampleRate: w.sampleRate, buffer: w.channels[0], origin: "file")
    }
    static func loadAsync(url: URL, completion: @escaping (Sample?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let s = load(url: url)
            DispatchQueue.main.async { completion(s) }
        }
    }
}

/// Live sampling (the old REC button): the default input through the same bounded stereo capture ring as the CAPTURE page. A mono microphone
/// (both channels identical) is stored mono. Same surface as the iPad's AVAudioEngine input-tap recorder.
final class SampleRecorder {
    static let shared = SampleRecorder()
    private(set) var isRecording = false

    func start(completion: @escaping (Bool) -> Void) {
        guard !CaptureSession.shared.armed else { completion(false); return }       // the CAPTURE page owns the stream right now
        let ok = CaptureSession.shared.arm(kind: .input, source: nil)
        if ok { CaptureSession.shared.beginTake(preroll: 0.1) }
        isRecording = ok
        completion(ok)
    }

    func stop(name: String) -> Sample? {
        guard isRecording else { return nil }
        isRecording = false
        let clip = CaptureSession.shared.endTake()
        CaptureSession.shared.disarm()
        guard let c = clip, !c.l.isEmpty else { return nil }
        return Sample(name: name, sampleRate: c.sampleRate > 1000 ? c.sampleRate : 48000, buffer: c.l, bufferR: c.isMono ? nil : c.r, origin: "input")
    }
}
