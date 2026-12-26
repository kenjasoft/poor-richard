#if DEBUG
import Foundation
import PoorRichardCore
import Synchronization

/// A clock for DEBUG builds. It starts at any moment and can run faster than real time.
/// Example: with speed 300, a night of 10 hours takes 2 minutes.
public final class ScaledTime: TimeSource {
    private struct State {
        var base: Date
        var realBase: Date
        var speed: Double
        var now: Date { base + Date().timeIntervalSince(realBase) * speed }
    }

    private let state: Mutex<State>

    public init(start: Date, speed: Double) { state = Mutex(State(base: start, realBase: Date(), speed: speed)) }

    public var now: Date { state.withLock { $0.now } }
    public var timeZone: TimeZone { .autoupdatingCurrent }

    public func jump(to date: Date) {
        state.withLock {
            $0.base = date
            $0.realBase = Date()
        }
    }
}
#endif
