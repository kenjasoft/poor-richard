import Foundation
import IOKit
import IOKit.pwr_mgt
import OSLog
import PoorRichardCore

/// The facts about one wake. `isUser` holds the rule from the feasibility tests.
struct WakeFacts: Equatable {
    var wakeType: String
    var wakeReason: String
    /// Seconds since the last real input. This value does not count time in sleep.
    var idleSeconds: Double
    /// Seconds since the wake. This value also does not count time in sleep.
    var awakeSeconds: Double

    /// A notification or a timer also turns the display on, so a full wake is not proof of a person.
    /// The key that wakes the Mac does not reset the idle time, so the idle time alone is not sufficient.
    var isUser: Bool {
        wakeType == "HID Activity" || wakeReason.contains("lid") || idleSeconds < awakeSeconds
    }
}

/// The facts about a wake of only the displays. After a check-in, the Mac can stay awake with dark displays for hours.
struct DisplayWakeFacts: Equatable {
    var idleSeconds: Double
    /// How long the displays were off.
    var darkSeconds: Double
    /// Seconds since the last wake of the Mac, or since the last user wake. Infinity if there was none.
    var secondsSinceWake: Double

    /// One minute of tolerance: a touch of the mouse directly after the check-in is not a wake.
    var isLong: Bool { darkSeconds >= 60 && secondsSinceWake > 10 }
    var isUser: Bool { idleSeconds < 5 && isLong }
}

private let powerLog = Logger(subsystem: "com.kenjasoft.poorrichard", category: "power")

/// Reports sleep and wake. It separates a wake by a person from a wake by the system.
@MainActor public final class PowerMonitor {
    public enum Source: Sendable {
        /// Sleep and wake of the Mac. The daemon reports these if it is installed.
        case mac
        /// A wake of only the displays. Only the app can see it.
        case displays
    }

    private let report: @MainActor (PowerEvent.Kind, Source) -> Void
    private var port: io_connect_t = 0
    private var notificationPort: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var wakeUptime: Double?
    private var lastWake: Double?
    private var darkSince: Double?

    private var wakeSource = Source.mac

    public init(report: @escaping @MainActor (PowerEvent.Kind, Source) -> Void) { self.report = report }

    // Values of the C macros kIOMessageCanSystemSleep, kIOMessageSystemWillSleep, and kIOMessageSystemHasPoweredOn.
    private static let canSleep: UInt32 = 0xE000_0270
    private static let willSleep: UInt32 = 0xE000_0280
    private static let hasPoweredOn: UInt32 = 0xE000_0300

    /// - Parameter afterBoot: the Mac started now. A person is there only after the first real input,
    ///   because an update of macOS can also restart the Mac at night.
    public func start(afterBoot: Bool = false) {
        if afterBoot { wakeUptime = Self.uptime }
        let context = Unmanaged.passUnretained(self).toOpaque()
        port = IORegisterForSystemPower(context, &notificationPort, { context, _, message, argument in
            // The port uses the main queue, so this callback always runs on the main actor.
            let argument = Int(bitPattern: argument)
            let monitor = Int(bitPattern: context)
            MainActor.assumeIsolated {
                Unmanaged<PowerMonitor>.fromOpaque(UnsafeRawPointer(bitPattern: monitor)!).takeUnretainedValue()
                    .handle(message, argument)
            }
        }, &notifier)
        guard port != 0, let notificationPort else { return powerLog.error("power events are not available") }
        IONotificationPortSetDispatchQueue(notificationPort, .main)
    }

    private func handle(_ message: UInt32, _ argument: Int) {
        switch message {
        case Self.canSleep:
            IOAllowPowerChange(port, argument)
        case Self.willSleep:
            wakeUptime = nil
            darkSince = nil // The displays wake before `hasPoweredOn` arrives. Do not count that wake two times.
            report(.sleep, .mac)
            IOAllowPowerChange(port, argument) // Without this answer, the Mac waits 30 seconds before it sleeps.
        case Self.hasPoweredOn:
            let facts = facts(awakeSeconds: 0)
            powerLog.info("wake: type \(facts.wakeType, privacy: .public), reason \(facts.wakeReason, privacy: .public)")
            wakeUptime = facts.isUser ? nil : Self.uptime
            lastWake = Self.uptime
            wakeSource = .mac
            report(facts.isUser ? .userWake : .unattendedWake, .mac)
        default: break
        }
    }

    /// Call this each second. After a wake by the system, the first real input means that a person is there.
    public func checkForUser() {
        guard let start = wakeUptime else { return }
        var facts = facts(awakeSeconds: Self.uptime - start)
        facts.wakeType = "" // The type changes after the wake. It has a meaning only at the wake.
        facts.wakeReason = ""
        guard facts.isUser else { return }
        wakeUptime = nil
        lastWake = Self.uptime
        report(.userWake, wakeSource)
    }

    public func displaysSlept() { darkSince = Self.uptime }

    public func displaysWoke() {
        guard let start = darkSince else { return }
        darkSince = nil
        guard wakeUptime == nil else { return } // `checkForUser` decides about this wake.
        let facts = DisplayWakeFacts(idleSeconds: facts(awakeSeconds: 0).idleSeconds, darkSeconds: Self.uptime - start,
                                     secondsSinceWake: lastWake.map { Self.uptime - $0 } ?? .infinity)
        powerLog.info("display wake: idle \(facts.idleSeconds), dark \(facts.darkSeconds), user \(facts.isUser)")
        guard facts.isUser else {
            // The input that wakes the displays can arrive later than this event. `checkForUser` waits for it.
            if facts.isLong {
                wakeUptime = Self.uptime
                wakeSource = .displays
            }
            return
        }
        lastWake = Self.uptime
        report(.userWake, .displays)
    }

    private func facts(awakeSeconds: Double) -> WakeFacts {
        WakeFacts(wakeType: property("IOPMrootDomain", "Wake Type") as? String ?? "",
                  wakeReason: property("IOPMrootDomain", "Wake Reason") as? String ?? "",
                  idleSeconds: (property("IOHIDSystem", "HIDIdleTime") as? NSNumber).map { $0.doubleValue / 1e9 } ?? .infinity,
                  awakeSeconds: awakeSeconds)
    }

    private func property(_ service: String, _ key: String) -> Any? {
        let object = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(service))
        defer { IOObjectRelease(object) }
        return IORegistryEntryCreateCFProperty(object, key as CFString, nil, 0)?.takeRetainedValue()
    }

    private static var uptime: Double { MachClock.uptime }
}
