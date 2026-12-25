#if DEBUG
import Foundation
import PoorRichardCore
import Synchronization

/// A clock that moves only when the test or the DEBUG menu moves it.
public final class FakeTime: TimeSource {
    private let storage: Mutex<(now: Date, timeZone: TimeZone)>

    public init(now: Date, timeZone: TimeZone) { storage = Mutex((now, timeZone)) }

    public var now: Date {
        get { storage.withLock { $0.now } }
        set { storage.withLock { $0.now = newValue } }
    }

    public var timeZone: TimeZone {
        get { storage.withLock { $0.timeZone } }
        set { storage.withLock { $0.timeZone = newValue } }
    }

    public func advance(minutes: Double) { storage.withLock { $0.now += minutes * 60 } }
}

/// Repeatable random numbers (SplitMix64).
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
#endif
