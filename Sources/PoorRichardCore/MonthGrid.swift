import Foundation

/// The days of one month in rows of 7, for the Nights calendar.
public struct MonthGrid: Equatable, Sendable {
    public var year: Int
    public var month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public init(containing day: SleepDay) { self.init(year: day.year, month: day.month) }

    public func moved(by months: Int) -> MonthGrid {
        let index = year * 12 + month - 1 + months
        return MonthGrid(year: index / 12, month: index % 12 + 1)
    }

    public var days: [SleepDay] {
        let first = SleepDay(year: year, month: month, day: 1)
        return (0..<31).map(first.advanced(by:)).filter { $0.month == month }
    }

    /// - Parameter firstWeekday: 1 = Sunday, 2 = Monday, as in `Calendar.firstWeekday`.
    /// - Returns: rows of exactly 7 cells. A cell outside the month is nil.
    public func weeks(firstWeekday: Int) -> [[SleepDay?]] {
        let empty = (days[0].weekday - firstWeekday + 7) % 7
        var cells: [SleepDay?] = Array(repeating: nil, count: empty) + days
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }
}

extension SleepDay {
    /// 1 = Sunday, 7 = Saturday.
    public var weekday: Int {
        let utc = Calendar.gregorian(.gmt)
        return utc.component(.weekday, from: utc.date(from: DateComponents(year: year, month: month, day: day))!)
    }
}

/// The one mark for each night in the menu bar popover.
public enum NightMark: Equatable, Sendable {
    case clean
    /// Missed because of Mac use: borrowed time, an emergency unlock, or a tamper event.
    case missedByMac
    /// Missed only because of a late or missing check-in.
    case missedByBed
    case away

    public init(_ status: NightStatus) {
        switch status.overall {
        case .away: self = .away
        case .clean: self = .clean
        case .missed: self = status.mac != .onTime || status.hasTamper ? .missedByMac : .missedByBed
        }
    }
}
