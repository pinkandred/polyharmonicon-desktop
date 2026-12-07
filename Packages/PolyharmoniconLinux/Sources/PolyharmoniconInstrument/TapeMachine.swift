import Foundation
import CPolyAudio
import PolyharmoniconCore

// ============================================================
//  SR-1 tape machine — the stereo tape recorder the desktop faceplate shows on its right.
//  The instrument's output is sent through it: with TAPE ON the master output passes through the SR-1 tape path
//  (PolyharmoniconCore/SR1Tape.swift — a model of a professional 2-inch studio machine at 15 or 30 ips; research and
//  design in linux/TAPE_DSP_RESEARCH.md); RECORD writes the resulting stereo output to a WAV file. Both live at the
//  very end of the render callback, after the master gain (the master fader feeds the tape, as on a console), so what
//  you hear is what is recorded. TAPE OFF, once its 40 ms fade is done, leaves the audio untouched.
//
//  Real-time rules (same as the rest of the engine): nothing here allocates, blocks or takes a lock the
//  UI can hold on the render thread. Parameters arrive through PHLock.tryWithLock (last value kept when
//  the lock is busy); recorded audio leaves through a single-producer/single-consumer ring drained by a
//  writer thread.
// ============================================================

final class TapeMachine: @unchecked Sendable {
    struct Params { var on = false; var drive = 0.4; var speed = SR1TapeSpeed.ips15 }
    private let params = PHLock(Params())
    private var cached = Params()

    // ---- DSP (render thread only; everything preallocated) ----
    private let sr1 = SR1Tape()

    // ---- meters / recording hand-off ----
    let meterOut: UnsafeMutablePointer<Float>           // [L, R] peak with VU-like fall (UI reads)
    private let ringCap = 48000 * 2 * 12                // 12 s of interleaved stereo
    private let ring: UnsafeMutablePointer<Float>
    private let ringHead = UnsafeMutablePointer<Int64>.allocate(capacity: 1)   // written by render thread
    private let ringTail = UnsafeMutablePointer<Int64>.allocate(capacity: 1)   // written by writer thread
    private let recFlag = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
    private var writer: Thread?
    private let recLock = NSLock()
    private var fileHandle: FileHandle?
    private var framesWritten: Int64 = 0
    private(set) var lastFile: URL?
    private var sampleRate: Double = 48000
    private let elapsedFrames = UnsafeMutablePointer<Int64>.allocate(capacity: 1)

    init() {
        // Coefficients for the engine's start-up rate, computed here on the control thread. Should PipeWire choose
        // another rate, the render thread recomputes them once (math only, < 1 ms, no allocation).
        sr1.prepare(sampleRate: 48000)
        ring = .allocate(capacity: ringCap); ring.initialize(repeating: 0, count: ringCap)
        meterOut = .allocate(capacity: 2); meterOut.initialize(repeating: 0, count: 2)
        ringHead.initialize(to: 0); ringTail.initialize(to: 0); recFlag.initialize(to: 0); elapsedFrames.initialize(to: 0)
    }

    // MARK: control (main thread)

    func set(on: Bool? = nil, drive: Double? = nil, speed: SR1TapeSpeed? = nil) {
        params.withLock { p in
            if let on { p.on = on }
            if let drive { p.drive = max(0, min(1, drive)) }
            if let speed { p.speed = speed }
        }
    }
    var isRecording: Bool { pa_load_i32(recFlag) != 0 }
    var recordedSeconds: Double { Double(pa_load_i64(elapsedFrames)) / max(1, sampleRate) }

    /// Start writing the stereo output to a new WAV file under <data>/tape/. Returns the file URL.
    @discardableResult
    func startRecording(sampleRate sr: Double) -> URL? {
        recLock.lock(); defer { recLock.unlock() }
        guard !isRecording else { return lastFile }
        sampleRate = sr
        let dir = polyharmoniconDataDirectory().appendingPathComponent("tape")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        let url = dir.appendingPathComponent("tape-\(f.string(from: Date())).wav")
        guard FileManager.default.createFile(atPath: url.path, contents: nil), let fh = try? FileHandle(forWritingTo: url) else { return nil }
        fh.write(Self.header(sampleRate: sr, dataBytes: 0))
        fileHandle = fh; framesWritten = 0; lastFile = url
        pa_store_i64(ringTail, pa_load_i64(ringHead))          // drop anything left over
        pa_store_i64(elapsedFrames, 0)
        pa_store_i32(recFlag, 1)
        let t = Thread { [weak self] in self?.writerLoop() }
        t.name = "polyharmonicon-tape-writer"; t.qualityOfService = .utility
        writer = t; t.start()
        return url
    }

    /// Stop recording and finalize the file (blocks briefly on the calling — never the render — thread).
    @discardableResult
    func stopRecording() -> URL? {
        pa_store_i32(recFlag, 0)
        recLock.lock(); defer { recLock.unlock() }
        // the writer notices the flag, drains what is left and exits; wait for it
        while writer != nil && !(writer?.isFinished ?? true) { Thread.sleep(forTimeInterval: 0.005) }
        writer = nil
        guard let fh = fileHandle else { return lastFile }
        let bytes = framesWritten * 8
        try? fh.seek(toOffset: 0)
        fh.write(Self.header(sampleRate: sampleRate, dataBytes: UInt32(truncatingIfNeeded: bytes)))
        try? fh.close(); fileHandle = nil
        return lastFile
    }

    private func writerLoop() {
        var chunk = [Float](repeating: 0, count: 16384)
        while true {
            let recording = pa_load_i32(recFlag) != 0
            let head = pa_load_i64(ringHead), tail = pa_load_i64(ringTail)
            var avail = Int(head - tail)
            if avail > ringCap { avail = ringCap; pa_store_i64(ringTail, head - Int64(ringCap)) }      // overrun: skip ahead
            if avail >= 2 {
                let n = min(avail, chunk.count) & ~1
                let start = Int((pa_load_i64(ringTail)) % Int64(ringCap))
                for i in 0..<n { chunk[i] = ring[(start + i) % ringCap] }
                pa_store_i64(ringTail, pa_load_i64(ringTail) + Int64(n))
                let data = chunk.withUnsafeBufferPointer { Data(buffer: UnsafeBufferPointer(start: $0.baseAddress, count: n)) }
                fileHandle?.write(data)
                framesWritten += Int64(n / 2)
            } else if !recording { break } else { Thread.sleep(forTimeInterval: 0.02) }
        }
    }

    static func header(sampleRate: Double, dataBytes: UInt32) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 &+ dataBytes)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16)
        u16(3); u16(2); u32(UInt32(sampleRate)); u32(UInt32(sampleRate) * 8); u16(8); u16(32)      // IEEE float 32-bit stereo
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        return d
    }

    // MARK: render thread

    /// Process one block in place. Call once per block from the render callback, after the master gain.
    func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, frames n: Int, sampleRate sr: Double) {
        if let p = params.tryWithLock({ $0 }) { cached = p }
        sr1.process(l, r, frames: n, sampleRate: sr, on: cached.on, drive: cached.drive, speed: cached.speed)
        // meters (post-tape, post-master: what leaves the box)
        var pl: Float = 0, pr: Float = 0
        for i in 0..<n { pl = max(pl, abs(l[i])); pr = max(pr, abs(r[i])) }
        meterOut[0] = max(pl, meterOut[0] * 0.982); meterOut[1] = max(pr, meterOut[1] * 0.982)
        // recording
        if pa_load_i32(recFlag) != 0 {
            var head = pa_load_i64(ringHead)
            for i in 0..<n {
                ring[Int(head % Int64(ringCap))] = l[i]; ring[Int((head + 1) % Int64(ringCap))] = r[i]; head += 2
            }
            pa_store_i64(ringHead, head)
            pa_store_i64(elapsedFrames, pa_load_i64(elapsedFrames) + Int64(n))
        }
    }
}
