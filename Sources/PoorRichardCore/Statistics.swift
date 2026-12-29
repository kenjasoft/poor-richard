import Foundation

/// The numbers and trends of the finished nights in one period, for the Statistics view.
public struct Statistics: Equatable, Sendable {
    public enum Period: String, CaseIterable, Sendable {
        case fourWeeks, twelveWeeks, year, all

        /// The first day of the period that ends with `last`. Nil means: no limit.
        func start(endingWith last: SleepDay) -> SleepDay? {
            switch self {
            case .fourWeeks: last.advanced(by: -27)
            case .twelveWeeks: last.advanced(by: -83)
            case .year: last.advanced(by: -364)
            case .all: nil
            }
        }
    }

    /// The results of a group of nights. An away night does not count, in the same way as in the calendar.
    public struct Totals: Equatable, Sendable {
        /// All nights except the away nights.
        public var nights = 0
        public var clean = 0
        /// The charged minutes, as in the calendar. An emergency unlock is not part of them.
        public var borrowedMinutes = 0
        public var borrowedNights = 0
        public var emergencies = 0
        /// The check-ins. An answer in the morning has no time, so it is not here.
        public var checkIns: [CheckInPoint] = []

        /// 0 to 1.
        public var cleanShare: Double? { nights == 0 ? nil : Double(clean) / Double(nights) }
        /// Minutes after 12:00 noon.
        public var averageCheckIn: Double? { average(checkIns.map(\.minutesAfterNoon)) }
        /// Minutes after bedtime. A negative number is before bedtime.
        public var averageLateness: Double? { average(checkIns.map { $0.minutesAfterNoon - $0.bedtime }) }
        public var averageBedtime: Double? { average(checkIns.map(\.bedtime)) }

        private func average(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }

        init(_ records: [NightRecord], timeZone: TimeZone) {
            for night in records {
                let status = night.status
                guard !status.isAway else { continue }
                nights += 1
                if status.overall == .clean { clean += 1 }
                if night.emergency != nil { emergencies += 1 }
                if !night.borrowBlocks.isEmpty {
                    borrowedNights += 1
                    borrowedMinutes += night.borrowBlocks.reduce(0) { $0 + ($1.minutesCharged ?? 0) }
                }
                if let checkIn = night.checkIn {
                    let zone = night.schedule.timeZoneID.flatMap(TimeZone.init(identifier:)) ?? timeZone
                    checkIns.append(CheckInPoint(day: night.day, minutesAfterNoon: checkIn.time.minutesAfterNoon(in: zone),
                                                 bedtime: night.schedule.bedtime.minutesAfterNoon(in: zone), isLate: status.bed != .onTime))
                }
            }
        }
    }

    /// One check-in. Both times are minutes after 12:00 noon on the wall clock of that night.
    public struct CheckInPoint: Equatable, Sendable {
        public var day: SleepDay
        public var minutesAfterNoon: Double
        public var bedtime: Double
        public var isLate: Bool
    }

    /// One week or one month in the charts.
    public struct Step: Equatable, Sendable {
        public var first: SleepDay
        public var last: SleepDay
        public var totals: Totals
    }

    /// A reason that the user typed for a borrow block or an emergency unlock.
    public struct Reason: Equatable, Sendable {
        public var day: SleepDay
        public var time: Date
        public var text: String
        /// Nil for an emergency unlock.
        public var minutes: Int?
    }

    public var totals: Totals
    /// The period before this one, with the same length. Nil if the app did not run during all of it, because the sums are then not comparable.
    public var before: Totals?
    /// Oldest first, without a gap. The steps are weeks for a short time, and calendar months for a long time.
    public var steps: [Step]
    public var isMonthly: Bool
    /// Newest first.
    public var reasons: [Reason]

    static let longestWeeklySpan = 84

    /// - Parameters:
    ///   - nights: records, oldest first.
    ///   - timeZone: for nights from an older version, which did not save their time zone.
    /// - Returns: nil if no night of the period is finished.
    public init?(nights: [NightRecord], period: Period, timeZone: TimeZone) {
        let finished = nights.filter(\.isSettled)
        guard let last = finished.last?.day else { return nil }
        let start = period.start(endingWith: last)
        let records = finished.filter { night in start.map { night.day >= $0 } ?? true }
        let first = records[0].day

        totals = Totals(records, timeZone: timeZone)
        before = start.flatMap { start in
            guard let earlier = period.start(endingWith: start.advanced(by: -1)), finished[0].day <= earlier else { return nil }
            let old = Totals(finished.filter { $0.day >= earlier && $0.day < start }, timeZone: timeZone)
            return old.nights > 0 ? old : nil
        }

        isMonthly = first.advanced(by: Self.longestWeeklySpan) <= last
        var ranges: [(SleepDay, SleepDay)] = []
        if isMonthly {
            var month = MonthGrid(containing: first)
            while month.days[0] <= last {
                ranges.append((max(first, month.days[0]), min(last, month.days.last!)))
                month = month.moved(by: 1)
            }
        } else { // Each week ends on the same weekday as the last night, so the newest week is always complete.
            var end = last
            while end >= first {
                ranges.insert((max(first, end.advanced(by: -6)), end), at: 0)
                end = end.advanced(by: -7)
            }
        }
        steps = ranges.map { range in Step(first: range.0, last: range.1, totals: Totals(records.filter { $0.day >= range.0 && $0.day <= range.1 }, timeZone: timeZone)) }

        reasons = records.flatMap { night in
            night.borrowBlocks.map { Reason(day: night.day, time: $0.start, text: $0.reason, minutes: $0.minutesCharged ?? 0) }
                + (night.emergency.map { [Reason(day: night.day, time: $0.start, text: $0.reason, minutes: nil)] } ?? [])
        }.reversed()
    }
}

extension Date {
    func minutesAfterNoon(in timeZone: TimeZone) -> Double {
        let parts = Calendar.gregorian(timeZone).dateComponents([.hour, .minute, .second], from: self)
        return Double(ClockTime(parts.hour!, parts.minute!).minutesAfterNoon) + Double(parts.second!) / 60
    }
}
