import Foundation

/// A time of day on the wall clock, in whole minutes.
public struct ClockTime: Hashable, Sendable, Codable, CustomStringConvertible {
    /// Minutes after midnight, 0 to 1439.
    public let minutes: Int

    public init(_ hour: Int, _ minute: Int = 0) {
        precondition((0..<24).contains(hour) && (0..<60).contains(minute), "not a time of day")
        minutes = hour * 60 + minute
    }

    public var hour: Int { minutes / 60 }
    public var minute: Int { minutes % 60 }

    /// Minutes after 12:00 noon. Use this to compare two times of the same night: 00:30 is later than 23:30.
    public var minutesAfterNoon: Int { (minutes + 720) % 1440 }

    public var description: String { String(format: "%02d:%02d", hour, minute) }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let parts = try container.decode(String.self).split(separator: ":").map { Int($0) }
        guard parts.count == 2, let h = parts[0], let m = parts[1], (0..<24).contains(h), (0..<60).contains(m) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "The time must have the form HH:MM.")
        }
        self.init(h, m)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// The unit for one night. It runs from 12:00 noon to 12:00 noon and has the date of the evening.
public struct SleepDay: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The sleep day that contains a moment. 00:30 on November 4 belongs to the night of November 3.
    public init(containing date: Date, in timeZone: TimeZone) {
        let parts = Calendar.gregorian(timeZone).dateComponents([.year, .month, .day, .hour], from: date)
        let today = SleepDay(year: parts.year!, month: parts.month!, day: parts.day!)
        self = parts.hour! >= 12 ? today : today.advanced(by: -1)
    }

    public func advanced(by days: Int) -> SleepDay {
        let utc = Calendar.gregorian(.gmt)
        let start = utc.date(from: DateComponents(year: year, month: month, day: day))!
        let parts = utc.dateComponents([.year, .month, .day], from: utc.date(byAdding: .day, value: days, to: start)!)
        return SleepDay(year: parts.year!, month: parts.month!, day: parts.day!)
    }

    public var next: SleepDay { advanced(by: 1) }

    /// The moment of a wall-clock time in this night. Times before noon are on the next calendar date.
    ///
    /// Daylight saving: a time that does not exist moves forward by the length of the gap.
    /// A time that occurs two times is the first one.
    public func date(at time: ClockTime, in timeZone: TimeZone) -> Date {
        moment(time, on: time.minutes < 720 ? next : self, timeZone)
    }

    /// The moment of a time in the morning after this night. Unlike `date(at:in:)`, 12:00 is the end of the sleep day.
    public func morningDate(at time: ClockTime, in timeZone: TimeZone) -> Date {
        moment(time, on: next, timeZone)
    }

    private func moment(_ time: ClockTime, on day: SleepDay, _ timeZone: TimeZone) -> Date {
        let calendar = Calendar.gregorian(timeZone)
        let noon = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 12))!
        let justBefore = calendar.startOfDay(for: noon).addingTimeInterval(-1)
        return calendar.nextDate(
            after: justBefore, matching: DateComponents(hour: time.hour, minute: time.minute, second: 0),
            matchingPolicy: .nextTimePreservingSmallerComponents, repeatedTimePolicy: .first)!
    }

    public static func < (a: SleepDay, b: SleepDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let parts = try container.decode(String.self).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "The day must have the form YYYY-MM-DD.")
        }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

extension Calendar {
    static func gregorian(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

extension Date {
    func adding(minutes: Int) -> Date { addingTimeInterval(Double(minutes) * 60) }

    /// Whole minutes since an earlier moment, rounded up.
    func minutesRoundedUp(since start: Date) -> Int {
        // Dates are floating-point values. Round to milliseconds first, so 420.0000001 seconds is 7 minutes, not 8.
        let milliseconds = (timeIntervalSince(start) * 1000).rounded()
        return Int((milliseconds / 60_000).rounded(.up))
    }
}
