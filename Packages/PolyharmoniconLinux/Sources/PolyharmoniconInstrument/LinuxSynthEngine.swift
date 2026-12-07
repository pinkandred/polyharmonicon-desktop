import Foundation
import CPolyAudio
import PolyharmoniconCore

/// Linux audio host: PipeWire output driving the shared VoicePool. Same surface as the iOS
/// AVAudioEngine-based `SynthEngine`, so AppState.swift runs unchanged.
public final class SynthEngine: SynthEngineBase {
    public static let shared = SynthEngine()

    private var started = false
    private var garbageTimer: Timer?
    private let master = PHLock<Float>(pow(0.6, 3))          // same cubic taper as the iPad monitor mixer
    private var masterCached: Float = pow(0.6, 3)
    private let ceiling = Float(pow(10.0, -0.3 / 20.0))      // −0.3 dBFS post-limiter ceiling
    private var scratchL = [Float](repeating: 0, count: 8192)
    private var scratchR = [Float](repeating: 0, count: 8192)
    public private(set) var lastError: String?
    /// The SR-1 tape machine at the end of the output (see TapeMachine.swift).
    let tape = TapeMachine()

    // Bounce capture (see beginCapture)
    private let captureLock = PHLock(CaptureState())
    private struct CaptureState {
        var active = false
        var samples: [Float] = []          // interleaved stereo
        var url: URL?
        var lastLoud: Double = 0
    }

    public override init() {
        super.init()
        pool.extras = PortableExtras()
    }

    /// Start (idempotent) the PipeWire stream and put the pool on its sample rate.
    public func start() {
        guard !started else { return }
        started = true
        pool.sampleRate = 48000
        currentSampleRate = 48000
        // PH_OFFLINE=1: no audio device — the host pulls audio itself with ph_render (tests, CI).
        if ProcessInfo.processInfo.environment["PH_OFFLINE"] != nil { return }
        let rc = pa_start({ user, out, frames in
            guard let user, let out else { return }
            Unmanaged<SynthEngine>.fromOpaque(user).takeUnretainedValue().renderCallback(out, Int(frames))
        }, Unmanaged.passUnretained(self).toOpaque(), 48000, 256)
        if rc != 0 { lastError = pa_last_error().map { String(cString: $0) } ?? "PipeWire start failed (\(rc))" }
        let sr = Double(pa_sample_rate())
        if sr > 1000, abs(sr - 48000) > 1 { pool.sampleRate = sr; currentSampleRate = sr }
        let gc = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.collectGarbage() }
        RunLoop.main.add(gc, forMode: .common)
        garbageTimer = gc
    }
    public func stopAudio() { pa_stop(); started = false; garbageTimer?.invalidate() }
    public var isStreaming: Bool { pa_streaming() != 0 }

    // MARK: render (PipeWire real-time thread)

    private func renderCallback(_ out: UnsafeMutablePointer<Float>, _ frames: Int) {
        if let g = master.tryWithLock({ $0 }) { masterCached = g }
        let gain = masterCached * ceiling
        let host = monotonicNanos()
        var done = 0
        scratchL.withUnsafeMutableBufferPointer { lp in
            scratchR.withUnsafeMutableBufferPointer { rp in
                while done < frames {
                    let n = min(frames - done, 8192)
                    pool.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: n, callbackHostTime: host)
                    for i in 0..<n { lp[i] *= gain; rp[i] *= gain }
                    tape.process(lp.baseAddress!, rp.baseAddress!, frames: n, sampleRate: pool.sampleRate)   // TAPE + meters + RECORD
                    for i in 0..<n {
                        out[(done + i) * 2] = lp[i]
                        out[(done + i) * 2 + 1] = rp[i]
                    }
                    done += n
                }
            }
        }
        // Bounce capture: taken with try so the render thread never waits on the UI.
        _ = captureLock.tryWithLock { st in
            guard st.active else { return }
            var peak: Float = 0
            for i in 0..<(frames * 2) { let v = out[i]; st.samples.append(v); peak = max(peak, abs(v)) }
            if peak > 0.000316 { st.lastLoud = CACurrentMediaTime() }
        }
    }

    // MARK: things the iPad does with AVAudioSession, kept as no-ops or trivial equivalents

    public func resumeIfPaused() {}
    public func pauseForBackground() {}
    public func ensureRunning() {}
    /// PH_OFFLINE pull: the pool at unity gain, followed by the same tape stage the live callback uses.
    func renderOffline(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, frames: Int) {
        pool.render(left: l, right: r, frames: frames)
        tape.process(l, r, frames: frames, sampleRate: pool.sampleRate)
    }
    public func setMasterVolume(_ v: Double) {
        let l = max(0, min(1, v))
        master.withLock { $0 = Float(pow(l, 3)) }
    }

    // MARK: host time (CLOCK_MONOTONIC nanoseconds)

    public func hostTime(forSample s: Int64) -> UInt64 {
        let a = pool.clockAnchor()
        guard a.host != 0 else { return 0 }
        let dt = Double(s - a.sample) / currentSampleRate
        let h = dt >= 0 ? a.host &+ UInt64(dt * 1e9) : a.host &- UInt64(-dt * 1e9)
        return h > monotonicNanos() ? h : 0
    }
    public func sample(forHostTime h: UInt64) -> Double {
        var a = pool.clockAnchor()
        if a.host == 0 { a = (pool.sampleTime(), monotonicNanos()) }
        let dt = h >= a.host ? Double(h - a.host) / 1e9 : -Double(a.host - h) / 1e9
        return Double(a.sample) + dt * currentSampleRate
    }

    // MARK: sampler bridge (Sample → engine slices)

    func reloadSamplesForTrack(track: Int, slots: [Int], samples: [Sample], isDrum: Bool) {
        var slices: [SampleSlice] = []
        for i in 0..<min(slots.count, samples.count) {
            let sample = samples[i]
            let trimStart = max(0, min(sample.trimStart, sample.buffer.count))
            let trimEnd = max(trimStart, min(sample.trimEnd, sample.buffer.count))
            guard trimEnd > trimStart, let sl = sample.engineSlice(slot: slots[i]) else { continue }
            slices.append(sl)
        }
        reloadSamplesForTrack(track: track, slices: slices, isDrum: isDrum)
    }

    // MARK: bounce capture (used by BOUNCE: records the master output to a WAV)

    public var captureQuietSeconds: Double {
        CACurrentMediaTime() - captureLock.withLock { $0.lastLoud }
    }
    @discardableResult
    public func beginCapture(to url: URL) -> Bool {
        start()
        captureLock.withLock { $0 = CaptureState(active: true, samples: [], url: url, lastLoud: CACurrentMediaTime()) }
        return true
    }
    @discardableResult
    public func endCapture() -> Bool {
        let st = captureLock.withLock { s -> CaptureState in let c = s; s = CaptureState(); return c }
        guard let url = st.url else { return false }
        return writeStereoWav24(st.samples, sampleRate: currentSampleRate, to: url)
    }
}

/// 24-bit stereo PCM WAV (the same format the iPad bounce produces).
func writeStereoWav24(_ interleaved: [Float], sampleRate: Double, to url: URL) -> Bool {
    var d = Data()
    func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
    let dataBytes = UInt32(interleaved.count * 3)
    d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes)
    d.append(contentsOf: Array("WAVE".utf8))
    d.append(contentsOf: Array("fmt ".utf8)); u32(16)
    u16(1); u16(2); u32(UInt32(sampleRate)); u32(UInt32(sampleRate) * 6); u16(6); u16(24)
    d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
    var body = [UInt8](); body.reserveCapacity(interleaved.count * 3)
    for f in interleaved {
        let v = Int32(max(-1, min(1, f)) * 8388607)
        body.append(UInt8(truncatingIfNeeded: v)); body.append(UInt8(truncatingIfNeeded: v >> 8)); body.append(UInt8(truncatingIfNeeded: v >> 16))
    }
    d.append(contentsOf: body)
    do { try d.write(to: url, options: .atomic); return true } catch { return false }
}
