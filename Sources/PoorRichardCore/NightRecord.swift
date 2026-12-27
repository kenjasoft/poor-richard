import Foundation

public struct BorrowBlock: Equatable, Sendable, Codable {
    public enum EndType: String, Sendable, Codable {
        case endedByUser, blockEnd, bedtime
        /// A crash or a power loss. The app charges the full block.
        case abnormal
    }

    public var start: Date
    /// The end of the block, or bedtime if bedtime is first.
    public var scheduledEnd: Date
    public var reason: String
    public var end: Date?
    public var endType: EndType?
    public var minutesCharged: Int?
}

public struct EmergencyUnlock: Equatable, Sendable, Codable {
    public var start: Date
    public var scheduledEnd: Date
    public var reason: String
    public var end: Date?
}

public struct CheckIn: Equatable, Sendable, Codable {
    public var time: Date
    /// The checklist items that the user checked.
    public var checkedItems: [String]
}

public struct PowerEvent: Equatable, Sendable, Codable {
    public enum Kind: String, Sendable, Codable {
        case sleep, shutdown
        /// A person woke or started the Mac.
        case userWake, boot
        /// The Mac woke or started with no person: maintenance, a notification, a timer.
        case unattendedWake
    }

    public var time: Date
    public var kind: Kind

    public init(time: Date, kind: Kind) {
        self.time = time
        self.kind = kind
    }

    var isUserActivity: Bool { kind == .userWake || kind == .boot }
}

public struct TamperEvent: Equatable, Sendable, Codable {
    public enum Kind: String, Sendable, Codable {
        case daemonStopped, appStopped, clockChanged, timeZoneChanged, filesDeleted
    }

    public var time: Date
    public var kind: Kind

    public init(time: Date, kind: Kind) {
        self.time = time
        self.kind = kind
    }
}

/// Everything that happened in one night. The status is computed from this record and never stored.
public struct NightRecord: Equatable, Sendable, Codable {
    public var schedule: NightSchedule
    public var borrowBlocks: [BorrowBlock] = []
    public var emergency: EmergencyUnlock?
    /// The time of "Going to bed early". The Mac locks at this time, before the lock time.
    public var earlyLock: Date?
    public var checkIn: CheckIn?
    /// The answer to "Were you in bed by bedtime?" on the next morning. Only for a night without a check-in.
    public var morningAnswer: Bool?
    /// The last event before the wind-down, and all events until wake time.
    public var powerEvents: [PowerEvent] = []
    public var tamperEvents: [TamperEvent] = []
    /// The rules did not run during this night. This occurs when the Mac is off,
    /// or when a trip to another time zone skips the night.
    public var isUnobserved = false
    /// True after wake time, when the debt and the reward are final.
    public var isSettled = false
    public var reward: RewardOffer?
    /// The cards for this morning. Only after a clean night, or if the answer in the morning can make it clean.
    public var cards: PreparedCards?
    public var cardID: String?
    public var bonusCardID: String?

    public init(schedule: NightSchedule) { self.schedule = schedule }

    public var day: SleepDay { schedule.day }

    var openBlockIndex: Int? { borrowBlocks.lastIndex { $0.end == nil } }

    /// Times when a person woke the Mac after the check-in. Information only, with no penalty.
    public var wakesAfterCheckIn: [Date] {
        guard let checkIn else { return [] }
        return powerEvents.filter { $0.isUserActivity && $0.time > checkIn.time && $0.time < schedule.wakeTime }.map(\.time)
    }
}
