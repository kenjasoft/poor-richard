import Testing
@testable import PoorRichardCore

@Suite struct MonthGridTests {
    @Test func weekdays() {
        #expect(nov(1).weekday == 1) // November 1, 2026 is a Sunday.
        #expect(nov(7).weekday == 7)
    }

    @Test func aMonthThatStartsOnTheFirstWeekday() {
        let weeks = MonthGrid(year: 2026, month: 11).weeks(firstWeekday: 1)
        #expect(weeks.count == 5)
        #expect(weeks[0][0] == nov(1))
        #expect(weeks[4] == [nov(29), nov(30), nil, nil, nil, nil, nil])
    }

    @Test func aMondayStart() {
        let weeks = MonthGrid(year: 2026, month: 11).weeks(firstWeekday: 2)
        #expect(weeks.count == 6)
        #expect(weeks[0] == [nil, nil, nil, nil, nil, nil, nov(1)])
        #expect(weeks.allSatisfy { $0.count == 7 })
    }

    @Test func monthLengthsAndMoves() {
        #expect(MonthGrid(year: 2028, month: 2).days.count == 29)
        #expect(MonthGrid(year: 2026, month: 2).weeks(firstWeekday: 1).count == 4)
        #expect(MonthGrid(year: 2026, month: 12).moved(by: 1) == MonthGrid(year: 2027, month: 1))
        #expect(MonthGrid(year: 2026, month: 1).moved(by: -1) == MonthGrid(year: 2025, month: 12))
        #expect(MonthGrid(year: 2026, month: 11).moved(by: -23) == MonthGrid(year: 2024, month: 12))
    }
}
