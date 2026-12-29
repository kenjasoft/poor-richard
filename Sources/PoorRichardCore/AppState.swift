import Foundation

/// Everything that the rules save. From Phase 4, only the root daemon can write it.
public struct AppState: Equatable, Sendable, Codable {
    public static let currentVersion = 1

    public var version = currentVersion
    /// The settings for tonight.
    public internal(set) var settings: RuleSettings
    /// Settings that start on a later night.
    public internal(set) var pending: PendingSettings?
    public internal(set) var debt = 0
    /// All nights since installation, oldest first.
    public internal(set) var nights: [NightRecord] = []
    /// The night that is open now, or the next night.
    public internal(set) var currentDay: SleepDay
    /// The first managed night. Before its lock time, all settings are open.
    public internal(set) var firstDay: SleepDay
    /// The user did not agree to the rules in the setup guide yet, so no night starts. Nil after the guide.
    public internal(set) var needsSetup: Bool?
    public internal(set) var plans: [PlannedLateNight] = []
    public internal(set) var pendingWait: PendingWait?
    public internal(set) var reward = RewardState()
    /// The reward state before the last night, while the user can still say that they were in bed on time. Nil if there is no question.
    var rewardBeforeAnswer: RewardState?
    /// The cards for the morning after the current night.
    public internal(set) var cards: CardPlan?
    /// The night whose morning contained the uninstall request.
    public internal(set) var uninstallRequest: SleepDay?
    /// Events that do not belong to a finished night yet.
    var powerLog: [PowerEvent] = []
    var tamperLog: [TamperEvent] = []

    /// - Parameter continuesTonight: a night that is open now also counts. Without this, the first night is the next one whose lock time is in the future.
    public init(settings: RuleSettings = RuleSettings(), installedAt now: Date, timeZone: TimeZone, needsSetup: Bool = false, continuesTonight: Bool = false) {
        self.settings = settings
        self.needsSetup = needsSetup ? true : nil
        let today = SleepDay(containing: now, in: timeZone)
        let isOpen = continuesTonight && now < NightSchedule(day: today, settings: settings, debt: 0, timeZone: timeZone).wakeTime
        let first = isOpen ? today : Self.firstNight(after: now, settings: settings, timeZone: timeZone)
        firstDay = first
        currentDay = first
    }

    /// The first night whose lock time is still in the future.
    static func firstNight(after now: Date, settings: RuleSettings, timeZone: TimeZone) -> SleepDay {
        var day = SleepDay(containing: now, in: timeZone)
        while NightSchedule(day: day, settings: settings, debt: 0, timeZone: timeZone).lockTime <= now { day = day.next }
        return day
    }

    public func night(_ day: SleepDay) -> NightRecord? { nights.last { $0.day == day } }

    /// The record of the current night. It exists from the start of the wind-down until wake time.
    public var openNight: NightRecord? { nights.last.flatMap { $0.isSettled ? nil : $0 } }

    /// The newest night that is over.
    public var lastSettledNight: NightRecord? { nights.last { $0.isSettled } }
}

/// The wait that comes before a borrow block or an emergency unlock.
public struct PendingWait: Equatable, Sendable, Codable {
    public enum Kind: String, Sendable, Codable { case borrow, emergency }
    public var kind: Kind
    public var start: Date
    public var end: Date
}
