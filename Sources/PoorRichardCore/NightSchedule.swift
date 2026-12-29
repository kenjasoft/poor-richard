import Foundation

/// A later lock time and bedtime for one night, scheduled in advance.
public struct PlannedLateNight: Equatable, Sendable, Codable {
    public var day: SleepDay
    public var lockTime: ClockTime
    public var bedtime: ClockTime

    public init(day: SleepDay, lockTime: ClockTime, bedtime: ClockTime) {
        self.day = day
        self.lockTime = lockTime
        self.bedtime = bedtime
    }

    public static let maximumPerMonth = 2
    public static let minimumNotice: TimeInterval = 24 * 60 * 60
}

/// The exact moments of one night. The moments do not move after the wind-down starts,
/// so a change of the clock or the time zone cannot end a lock early.
public struct NightSchedule: Equatable, Sendable, Codable {
    public var day: SleepDay
    public var windDownStart: Date
    /// The lock time after the debt shift.
    public var lockTime: Date
    public var bedtime: Date
    public var wakeTime: Date
    public var morningWindowStart: Date
    public var morningWindowEnd: Date
    /// Minutes that debt moves the lock time and the wind-down earlier.
    public var shiftMinutes: Int
    public var isPlanned: Bool
    /// The time zone of this night, for the clock times in the statistics. Nil in a state from an older version.
    public var timeZoneID: String?

    /// On a shift night, the user cannot borrow.
    public var isShiftNight: Bool { shiftMinutes > 0 }

    public init(day: SleepDay, settings: RuleSettings, debt: Int, plan: PlannedLateNight? = nil, timeZone: TimeZone) {
        let shift = DebtRules.shift(debt: debt, limit: settings.repaymentLimit)
        let normalLock = day.date(at: plan?.lockTime ?? settings.lockTime, in: timeZone)
        self.day = day
        shiftMinutes = shift
        isPlanned = plan != nil
        timeZoneID = timeZone.identifier
        lockTime = normalLock.adding(minutes: -shift)
        windDownStart = lockTime.adding(minutes: -settings.windDownMinutes)
        // On a daylight-saving night, the clock change can put two times too near to each other or in the wrong order.
        bedtime = max(day.date(at: plan?.bedtime ?? settings.bedtime, in: timeZone),
                      normalLock.adding(minutes: RuleSettings.bedtimeAfterLockRange.lowerBound))
        wakeTime = max(day.morningDate(at: settings.wakeTime, in: timeZone), bedtime)
        morningWindowStart = max(day.morningDate(at: settings.morningWindowStart, in: timeZone), wakeTime)
        morningWindowEnd = max(day.morningDate(at: settings.morningWindowEnd, in: timeZone), morningWindowStart)
    }
}
