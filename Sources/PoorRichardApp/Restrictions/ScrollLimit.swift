import ApplicationServices
import PoorRichardCore
import os

/// Makes scrolling slower. It needs the Accessibility permission. macOS removes the event tap when the app ends, also after a crash.
@MainActor final class ScrollLimit: RestrictionDriver {
    /// The tap has its own thread. On the main thread, each short delay of the app would stop scrolling in all apps.
    private final class Tap: Sendable {
        struct State { var factor = 1.0; var scaler = ScrollScaler(); var port: CFMachPort?; var loop: CFRunLoop? }
        let state = OSAllocatedUnfairLock(uncheckedState: State())

        /// Returns false without the permission.
        func start() -> Bool {
            let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                         eventsOfInterest: 1 << CGEventType.scrollWheel.rawValue, callback: { _, type, event, context in
                let tap = Unmanaged<Tap>.fromOpaque(context!).takeUnretainedValue()
                tap.state.withLockUnchecked { state in
                    if type == .scrollWheel {
                        state.scaler.scale(event, by: state.factor)
                    } else if let port = state.port { // macOS switches a slow tap off.
                        CGEvent.tapEnable(tap: port, enable: true)
                    }
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
            guard let port else { return false }
            nonisolated(unsafe) let source = CFMachPortCreateRunLoopSource(nil, port, 0)
            state.withLockUnchecked { $0.port = port }
            let thread = Thread { [self] in
                let loop = CFRunLoopGetCurrent()
                CFRunLoopAddSource(loop, source, .commonModes)
                state.withLockUnchecked { $0.loop = loop }
                CFRunLoopRun()
            }
            thread.qualityOfService = .userInteractive
            thread.start()
            return true
        }

        func stop() {
            state.withLockUnchecked { state in
                if let port = state.port { CFMachPortInvalidate(port) }
                if let loop = state.loop { CFRunLoopStop(loop) }
                (state.port, state.loop) = (nil, nil)
            }
        }

        var isWorking: Bool { state.withLockUnchecked { $0.port.map(CFMachPortIsValid) ?? false } }
    }

    private var tap: Tap?

    var isAvailable: Bool { AXIsProcessTrusted() }

    func apply(level: Int) {
        if let tap, !tap.isWorking || !isAvailable { // The user removed the permission.
            tap.stop()
            self.tap = nil
        }
        if tap == nil {
            guard isAvailable else { return }
            let new = Tap()
            guard new.start() else { return }
            tap = new
            appLog.info("scroll speed \(level)%")
        }
        tap?.state.withLockUnchecked { $0.factor = Double(level) / 100 }
    }

    func revert() {
        guard let tap else { return }
        tap.stop()
        self.tap = nil
        appLog.info("scroll speed normal")
    }
}

/// Changes the distance of scroll events.
struct ScrollScaler {
    private static let whole: [CGEventField] = [.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2]
    private static let exact: [CGEventField] = [.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2]
    /// The parts that the whole numbers lose. Without them, one step of a mouse wheel is always 0.
    private var rest = [Double](repeating: 0, count: whole.count)

    mutating func scale(_ event: CGEvent, by factor: Double) {
        // Read everything first: macOS calculates the other values again after a change of the line values.
        let oldWhole = Self.whole.map { Double(event.getIntegerValueField($0)) }, oldExact = Self.exact.map { event.getDoubleValueField($0) }
        for (i, field) in Self.whole.enumerated() {
            if oldWhole[i] * rest[i] < 0 { rest[i] = 0 } // The user changed the direction.
            let wanted = oldWhole[i] * factor + rest[i], new = wanted.rounded(.towardZero)
            rest[i] = wanted - new
            event.setIntegerValueField(field, value: Int64(new))
        }
        for (i, field) in Self.exact.enumerated() { event.setDoubleValueField(field, value: oldExact[i] * factor) }
    }
}
