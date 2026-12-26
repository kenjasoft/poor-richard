import Foundation
import PoorRichardCore

/// All sentences that contain times or results. The style is short, calm, and direct.
public struct Phrases {
    public var timeZone: TimeZone
    public var locale = Locale.autoupdatingCurrent

    public init(timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) {
        self.timeZone = timeZone
        self.locale = locale
    }

    public func clock(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    public func date(_ date: Date) -> String {
        var style = Date.FormatStyle(locale: locale).weekday(.wide).month(.wide).day()
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// Hours and minutes until a moment, rounded up. Example: "0:42".
    public func countdown(from now: Date, to end: Date) -> String {
        let minutes = max(0, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    func minutes(_ count: Int) -> String { count == 1 ? "1 minute" : "\(count) minutes" }

    /// The one sentence on the lock screen.
    public func lockSentence(stage: LockStage, night: NightRecord, now: Date) -> String {
        let bedtime = clock(night.schedule.bedtime)
        switch stage {
        case .early, .beforeBedtime, .beforeBedtimeOnShiftNight: return "Bedtime is \(bedtime)."
        case .afterBedtime: return now > night.schedule.bedtime ? "Bedtime was \(bedtime). A check-in now is late." : "Bedtime is now."
        case .checkedIn: return "Good night. Checked in at \(clock(night.checkIn?.time ?? now))."
        }
    }

    public func checkInResult(_ night: NightRecord) -> String {
        if night.status.isAway { return "The Mac was off or asleep." }
        guard let checkIn = night.checkIn else { return "No check-in" }
        switch night.status.bed {
        case .late(let late): return "Checked in \(clock(checkIn.time)) — \(minutes(late)) late"
        default: return "In bed by \(clock(checkIn.time)) — on time"
        }
    }

    public func wakes(_ night: NightRecord) -> String? {
        let times = night.wakesAfterCheckIn.map(clock)
        guard !times.isEmpty else { return nil }
        return "Mac woken at \(times.formatted(.list(type: .and).locale(locale)))"
    }

    public func problem(_ problem: RuleSettings.Problem) -> String {
        switch problem {
        case .windDownLength: "The wind-down must be 30 to 240 minutes."
        case .bedtimeNotAfterLockTime: "Bedtime must be 15 minutes to 3 hours after lock time."
        case .wakeTimeNotAfterBedtime: "Wake time must be after bedtime."
        case .wakeTimeAfterNoon: "Wake time must be before noon."
        case .morningWindowBeforeWakeTime: "The morning window must start at wake time or later."
        case .morningWindowEmptyOrAfterNoon: "The morning window must end after its start, and not after noon."
        case .blockLength: "A block must be 5 to 30 minutes."
        case .interestRate: "The interest rate must be 2 to 5."
        case .repaymentLimit: "The repayment limit must be 30 to 120 minutes."
        case .nightStartsBeforeNoon: "This lock time is too early. With a debt shift, the wind-down would start before noon."
        case .tooManyChecklistItems: "The checklist can have 8 items at most."
        case .emptyChecklistItem: "A checklist item cannot be empty."
        case .tooFewCategories: "At least 3 categories must stay on."
        }
    }
}
