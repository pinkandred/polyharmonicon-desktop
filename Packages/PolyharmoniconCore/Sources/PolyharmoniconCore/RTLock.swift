import Foundation
import PHAtomics

/// Mutex-protected state with a non-blocking entry point for the audio render thread.
///
/// Control threads (UI, sequencer) use `withLock`. The render thread must never wait on a
/// control thread, so it uses `tryWithLock`, which gives up after a handful of spins and
/// returns nil; the caller then keeps last block's copy (snapshots) or retries next block
/// (queues). The critical sections on the control side are a few array operations long, so
/// contention is rare and, when it happens, costs one block of latency instead of a dropout.
public final class PHLock<State> {
    private let mutex: UnsafeMutablePointer<pthread_mutex_t>
    private var state: State

    public init(_ initial: State) {
        mutex = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)
        pthread_mutex_init(mutex, nil)
        state = initial
    }
    deinit {
        pthread_mutex_destroy(mutex)
        mutex.deallocate()
    }

    /// Blocking access — control threads only.
    @discardableResult
    public func withLock<R>(_ body: (inout State) throws -> R) rethrows -> R {
        pthread_mutex_lock(mutex)
        defer { pthread_mutex_unlock(mutex) }
        return try body(&state)
    }

    /// Non-blocking access — safe on the render thread. Returns nil if the lock is held.
    @inline(__always)
    public func tryWithLock<R>(_ body: (inout State) -> R) -> R? {
        var spins = 0
        while pthread_mutex_trylock(mutex) != 0 {
            spins += 1
            if spins >= 24 { return nil }
        }
        defer { pthread_mutex_unlock(mutex) }
        return body(&state)
    }
}

extension PHLock where State: RangeReplaceableCollection {
    /// Render-thread drain: swap the queue out (the next control-thread append reallocates,
    /// off the audio thread). nil = lock contended, nothing consumed — try again next block.
    @inline(__always)
    public func tryTake() -> State? {
        tryWithLock { s -> State in
            if s.isEmpty { return State() }
            let r = s; s = State(); return r
        }
    }
}

/// 64-bit cell with acquire/release semantics (the render clock): one writer, any readers,
/// never a lock and never a torn value.
public final class PHClock {
    private let cell: UnsafeMutablePointer<Int64>
    public init(_ initial: Int64 = 0) {
        cell = UnsafeMutablePointer<Int64>.allocate(capacity: 1)
        cell.initialize(to: initial)
    }
    deinit { cell.deallocate() }
    public var value: Int64 {
        get { ph_load_i64(cell) }
        set { ph_store_i64(cell, newValue) }
    }
}
