import Foundation

public final class RealtimeScope {
    public static let shared = RealtimeScope()
    private let lock = PHLock([Float](repeating: 0, count: 2048))
    
    public func write(samples: [Float], count: Int) {
        // Render thread: never wait. If the UI holds the lock this block's scope slice is dropped.
        _ = lock.tryWithLock { buffer in
            guard count > 0 else { return }
            if count >= buffer.count {
                for i in 0..<buffer.count {
                    buffer[i] = samples[count - buffer.count + i]
                }
            } else {
                buffer.removeFirst(count)
                buffer.append(contentsOf: samples[0..<count])
            }
        }
    }
    
    public func getSamples() -> [Float] {
        // Materialize the UI snapshot on the UI thread. Returning the lock's Array storage
        // made the next render-thread write observe a shared buffer and perform an ~8 KB COW.
        lock.withLock { Array($0) }
    }
}
