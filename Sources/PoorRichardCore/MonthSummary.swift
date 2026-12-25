import Foundation

/// The counts for the header of the Nights calendar. Only finished nights count.
public struct MonthSummary: Equatable, Sendable {
    public var clean = 0
    public var borrowed = 0
    public var emergency = 0
    public var lateToBed = 0
    public var noCheckIn = 0
    public var away = 0
    public var tamper = 0
    public var planned = 0

    public init(year: Int, month: Int, nights: [NightRecord]) {
        for night in nights where night.isSettled && night.day.year == year && night.day.month == month {
            let status = night.status
            if status.hasTamper { tamper += 1 }
            if status.isPlanned { planned += 1 }
            switch status.overall {
            case .away:
                away += 1
                continue // The Mac and bed results have no meaning for an away night.
            case .clean: clean += 1
            case .missed: break
            }
            switch status.mac {
            case .onTime: break
            case .borrowed: borrowed += 1
            case .emergency: emergency += 1
            }
            switch status.bed {
            case .onTime: break
            case .late: lateToBed += 1
            case .none: noCheckIn += 1
            }
        }
    }
}

/// Clean nights in a row. An away night does not end the row and does not count,
/// in the same way that it does not change the option level.
public struct CleanRow: Equatable, Sendable {
    public private(set) var current = 0
    public private(set) var best = 0

    /// - Parameter nights: records, oldest first.
    public init(nights: [NightRecord]) {
        for night in nights where night.isSettled {
            switch night.status.overall {
            case .clean: current += 1
            case .missed: current = 0
            case .away: break
            }
            best = max(best, current)
        }
    }
}
