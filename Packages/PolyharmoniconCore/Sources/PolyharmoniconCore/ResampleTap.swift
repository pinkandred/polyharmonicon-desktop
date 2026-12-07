import Foundation
import PHAtomics

/// Lock-free stereo tap on the render output (one track post-FX/post-gain, or the master before the metronome), indexed by the
/// render clock. The control thread arms it (allocation happens there), the render thread only writes; reads copy out a clock range.
/// This is the source for "RESAMPLE": sampling another Polyharmonicon track, and the deterministic AUTO SAMPLE source in tests.
public final class ResampleTap {
    public static let masterSource = phTrackCount
    private let source: UnsafeMutablePointer<Int32>        // -1 off, 0…15 track, 16 master
    private let written: UnsafeMutablePointer<Int64>       // render-clock index one past the last frame written (−1 = nothing yet)
    private var ring: UnsafeMutablePointer<Float>?
    private(set) var capacity = 0                          // frames
    public init() {
        source = .allocate(capacity: 1); source.initialize(to: -1)
        written = .allocate(capacity: 1); written.initialize(to: -1)
    }
    deinit { ring?.deallocate(); source.deallocate(); written.deallocate() }

    /// Control thread. Allocates the ring (bounded: `seconds` × rate × 2 × 4 bytes) and starts tapping `src`.
    public func arm(source src: Int, seconds: Double, sampleRate: Double) {
        let want = max(4096, Int(seconds * sampleRate))
        if ring == nil || capacity != want {
            ph_store_i32(source, -1)                       // render thread stops writing before the old ring is freed
            usleep(30_000)                                  // > one render block at any sane buffer size
            ring?.deallocate()
            ring = .allocate(capacity: want * 2); ring!.initialize(repeating: 0, count: want * 2)
            capacity = want
        }
        ph_store_i64(written, -1)
        ph_store_i32(source, Int32(src))
    }
    public func disarm() { ph_store_i32(source, -1) }
    public var tapSource: Int { Int(ph_load_i32(source)) }
    public var bytes: Int { capacity * 8 }
    /// Render clock index one past the newest frame (−1 if nothing was written since `arm`).
    public var head: Int64 { ph_load_i64(written) }

    /// Render thread: write `n` frames starting at render-clock index `at`.
    @inline(__always) func write(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, n: Int, at: Int64) {
        guard let ring, capacity > 0 else { return }
        for i in 0..<n {
            let p = Int((at + Int64(i)) % Int64(capacity)) * 2
            ring[p] = l[i]; ring[p + 1] = r[i]
        }
        ph_store_i64(written, at + Int64(n))
    }
    /// Render thread, track sources that are already two arrays.
    @inline(__always) func write(l: UnsafePointer<Float>, r: UnsafePointer<Float>, gain: Float, n: Int, at: Int64) {
        guard let ring, capacity > 0 else { return }
        for i in 0..<n {
            let p = Int((at + Int64(i)) % Int64(capacity)) * 2
            ring[p] = l[i] * gain; ring[p + 1] = r[i] * gain
        }
        ph_store_i64(written, at + Int64(n))
    }

    /// Copy `count` frames starting at render-clock index `from` (nil if they are not all in the ring any more, or not written yet).
    public func read(from: Int64, count: Int) -> (l: [Float], r: [Float])? {
        guard let ring, count > 0, count <= capacity else { return nil }
        let h = head
        guard h >= 0, from >= 0, from + Int64(count) <= h, h - from <= Int64(capacity) else { return nil }
        var l = [Float](repeating: 0, count: count), r = l
        for i in 0..<count { let p = Int((from + Int64(i)) % Int64(capacity)) * 2; l[i] = ring[p]; r[i] = ring[p + 1] }
        return head - from <= Int64(capacity) ? (l, r) : nil       // the writer lapped us while copying
    }
}
