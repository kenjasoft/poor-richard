import Foundation
import PoorRichardCore

/// The names and folders of the installed app. `scripts/install.sh` uses the same values.
public enum Installation {
    public static let service = "com.kenjasoft.poorrichard.daemon"
    public static let agent = "com.kenjasoft.poorrichard.agent"
    public static let daemonPlist = "/Library/LaunchDaemons/com.kenjasoft.poorrichard.daemon.plist"
    public static let folder = "/Library/Application Support/PoorRichard"
}

@objc public protocol DaemonXPC {
    /// One `DaemonRequest` in JSON. The reply is one `DaemonReply` in JSON.
    func send(_ request: Data, reply: @escaping @Sendable (Data) -> Void)
}

public struct DaemonRequest: Codable, Sendable {
    public var command: RuleCommand
    /// The app shows the lock on all displays.
    public var isLockShowing: Bool
    /// The revision of the state that the app has. The daemon sends the state only if it is different.
    public var knownRevision: Int?

    public init(command: RuleCommand, isLockShowing: Bool, knownRevision: Int?) {
        self.command = command
        self.isLockShowing = isLockShowing
        self.knownRevision = knownRevision
    }
}

public struct DaemonReply: Codable, Sendable {
    /// Changes with each new state and with each start of the daemon.
    public var revision: Int
    /// Nil if the app has this revision.
    public var state: AppState?
    public var clock: ClockSnapshot
    public var error: RuleError?
    /// The daemon cannot read its state file.
    public var isStateDamaged = false

    public init(revision: Int, state: AppState?, clock: ClockSnapshot, error: RuleError? = nil) {
        self.revision = revision
        self.state = state
        self.clock = clock
        self.error = error
    }
}

/// The trusted time at one value of the continuous clock. Both processes read the same continuous clock.
public struct ClockSnapshot: Codable, Equatable, Sendable {
    public var now: Date
    public var continuous: Double
    /// Always 1, except with the fake clock of a DEBUG build.
    public var speed = 1.0
    public var timeZone: String

    public init(now: Date, continuous: Double, speed: Double = 1, timeZone: TimeZone) {
        self.now = now
        self.continuous = continuous
        self.speed = speed
        self.timeZone = timeZone.identifier
    }

    public func now(continuous: Double) -> Date { now.addingTimeInterval((continuous - self.continuous) * speed) }
}
