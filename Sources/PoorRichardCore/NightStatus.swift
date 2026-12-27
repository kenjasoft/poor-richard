import Foundation

public enum MacResult: Equatable, Sendable {
    case onTime
    case borrowed(minutes: Int)
    case emergency
}

public enum BedResult: Equatable, Sendable {
    case onTime
    /// Nil minutes: the user said it in the morning, so nobody knows the time.
    case late(minutes: Int?)
    case none
}

public enum OverallStatus: Equatable, Sendable {
    case clean, missed, away
}

public struct NightStatus: Equatable, Sendable {
    public var mac: MacResult
    public var bed: BedResult
    public var hasTamper: Bool
    public var isPlanned: Bool
    public var isAway: Bool

    public var overall: OverallStatus {
        if isAway { return .away }
        return mac == .onTime && bed == .onTime && !hasTamper ? .clean : .missed
    }
}

extension NightRecord {
    /// The result of the night. Before wake time, the result can still change.
    public var status: NightStatus {
        let mac: MacResult
        if emergency != nil {
            mac = .emergency
        } else if borrowBlocks.isEmpty {
            mac = .onTime
        } else {
            mac = .borrowed(minutes: borrowBlocks.reduce(0) { $0 + ($1.minutesCharged ?? 0) })
        }
        return NightStatus(mac: mac, bed: bedResult, hasTamper: !tamperEvents.isEmpty, isPlanned: schedule.isPlanned, isAway: isAway)
    }

    private var bedResult: BedResult {
        guard let checkIn else { return morningAnswer.map { $0 ? .onTime : .late(minutes: nil) } ?? .none }
        let late = checkIn.time.minutesRoundedUp(since: schedule.bedtime)
        return late > 0 ? .late(minutes: late) : .onTime
    }

    /// The app asks in the morning, also after an away night: the user can close the Mac early and go to bed on time.
    /// After a tamper event, "yes" would change an away night into a missed night, so there is no question.
    var needsMorningAnswer: Bool { checkIn == nil && morningAnswer == nil && (isAway ? tamperEvents.isEmpty : !isUnobserved) }

    /// The Mac was off or asleep at lock time, and no person woke it before wake time. The night does not count,
    /// but the user can say in the morning that they were in bed on time.
    private var isAway: Bool {
        // A person who used the lock screen was there. Example: an early check-in, then the Mac sleeps before lock time.
        guard checkIn == nil, morningAnswer != true, earlyLock == nil, borrowBlocks.isEmpty, emergency == nil else { return false }
        if isUnobserved && tamperEvents.isEmpty { return true }
        let atLock = powerEvents.last { $0.time <= schedule.lockTime && $0.kind != .unattendedWake }
        guard atLock?.kind == .sleep || atLock?.kind == .shutdown else { return false }
        return !powerEvents.contains { $0.isUserActivity && $0.time > schedule.lockTime && $0.time < schedule.wakeTime }
    }
}
