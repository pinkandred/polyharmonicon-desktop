import Foundation
import PolyharmoniconCore

// Stand-ins for the Apple frameworks AppState.swift expects, so the very same instrument logic
// compiles and runs on Linux. Nothing here changes behavior; it only supplies missing types.

// MARK: - Combine-lite (ObservableObject / @Published)

/// Bumped on every published change. The Qt front panel polls it to know when to re-read state.
public enum PHChange {
    public static let counter = PHClock(0)
    public static func bump() { counter.value = counter.value &+ 1 }
    public static var revision: Int64 { counter.value }
}

public final class ObservableObjectPublisher {
    public init() {}
    public func send() { PHChange.bump() }
}

public protocol ObservableObject: AnyObject {}
private let sharedPublisher = ObservableObjectPublisher()
extension ObservableObject {
    public var objectWillChange: ObservableObjectPublisher { sharedPublisher }
}

@propertyWrapper
public struct Published<Value> {
    private var value: Value
    public init(wrappedValue: Value) { value = wrappedValue }
    public var wrappedValue: Value {
        get { value }
        set { value = newValue; PHChange.bump() }
    }
}

// MARK: - Time

/// Monotonic seconds (QuartzCore's CACurrentMediaTime).
public func CACurrentMediaTime() -> Double {
    var ts = timespec()
    clock_gettime(CLOCK_MONOTONIC, &ts)
    return Double(ts.tv_sec) + Double(ts.tv_nsec) * 1e-9
}

/// Host time on Linux is CLOCK_MONOTONIC nanoseconds (the unit iOS calls mach ticks).
public func monotonicNanos() -> UInt64 {
    var ts = timespec()
    clock_gettime(CLOCK_MONOTONIC, &ts)
    return UInt64(ts.tv_sec) * 1_000_000_000 + UInt64(ts.tv_nsec)
}
