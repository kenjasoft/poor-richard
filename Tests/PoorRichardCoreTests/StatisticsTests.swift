import Foundation
import Testing
import PoorRichardTestSupport
@testable import PoorRichardCore

@Suite struct StatisticsTests {
    func statistics(_ night: Night, _ period: Statistics.Period = .all) throws -> Statistics {
        try #require(Statistics(nights: night.state.nights, period: period, timeZone: night.time.timeZone))
    }

    @Test func withoutAFinishedNightThereAreNoStatistics() {
        var night = Night()
        #expect(Statistics(nights: night.state.nights, period: .all, timeZone: tokyo) == nil)
        night.go(1, 21, 30) // The first night is still open.
        #expect(Statistics(nights: night.state.nights, period: .all, timeZone: tokyo) == nil)
    }

    /// Clean at 22:00, borrowed 12 + 5 minutes and clean bed at 22:20, late at 23:10, away, "yes" in the morning, emergency.
    func mixedWeek() throws -> Night {
        var night = Night()
        night.go(1, 22); try night.engine.checkIn(); night.goToMorning()
        night.go(2, 21, 30); try night.borrow(minutes: 12); try night.borrow(minutes: 2)
        night.go(2, 22, 20); try night.engine.checkIn(); night.goToMorning()
        night.go(3, 23, 10); try night.engine.checkIn(); night.goToMorning()
        night.awayNight()
        night.missedNight(); try night.engine.answerMorningQuestion(true)
        night.go(6, 23)
        night.time.now = try night.engine.requestEmergency()
        _ = try night.engine.startEmergency(reason: "The server of my client is down")
        night.goToMorning()
        return night
    }

    @Test func theTotals() throws {
        let night = try mixedWeek()
        let totals = try statistics(night).totals
        #expect(totals.nights == 5) // The away night does not count.
        #expect(totals.clean == 2)
        #expect(totals.cleanShare == 0.4)
        #expect(totals.borrowedMinutes == 17)
        #expect(totals.borrowedNights == 1)
        #expect(totals.emergencies == 1)
        #expect(totals.checkIns.map(\.day) == [nov(1), nov(2), nov(3)]) // The answer in the morning has no time.
        #expect(totals.checkIns.map(\.isLate) == [false, false, true])
        #expect(totals.averageCheckIn == 630) // 22:00, 22:20, and 23:10 give 22:30.
        #expect(totals.averageLateness == 0)
        // The calendar must show the same numbers.
        let month = MonthSummary(year: 2026, month: 11, nights: night.state.nights)
        #expect((totals.clean, totals.borrowedNights, totals.emergencies) == (month.clean, month.borrowed, month.emergency))
    }

    @Test func theReasonsAreNewestFirst() throws {
        let reasons = try statistics(try mixedWeek()).reasons
        #expect(reasons.map(\.day) == [nov(6), nov(2), nov(2)])
        #expect(reasons.map(\.minutes) == [nil, 5, 12])
        #expect(reasons[0].text == "The server of my client is down")
    }

    @Test func onlyAwayNightsGiveNoAverages() throws {
        var night = Night()
        night.awayNight()
        let totals = try statistics(night).totals
        #expect(totals.nights == 0 && totals.cleanShare == nil && totals.averageCheckIn == nil && totals.averageLateness == nil)
    }

    @Test func aCheckInAfterMidnightIsLaterThanOneBeforeIt() throws {
        var settings = RuleSettings()
        settings.lockTime = ClockTime(23, 30)
        settings.bedtime = ClockTime(0, 30)
        var night = Night(settings: settings)
        night.go(1, 23, 50); try night.engine.checkIn(); night.goToMorning()
        night.go(3, 0, 10); try night.engine.checkIn(); night.goToMorning()
        let totals = try statistics(night).totals
        #expect(totals.averageCheckIn == 720) // Midnight, and not noon.
        #expect(totals.averageLateness == -30)
    }

    /// After a trip, the times of the old nights stay the wall-clock times of those nights.
    @Test func eachNightKeepsItsTimeZone() throws {
        var night = Night(zone: newYork)
        night.go(1, 22); try night.engine.checkIn(); night.goToMorning()
        var nights = night.state.nights
        #expect(try #require(Statistics(nights: nights, period: .all, timeZone: tokyo)).totals.averageCheckIn == 600)
        nights[0].schedule.timeZoneID = nil // From an older version: the zone of now is the only one that the app knows.
        #expect(try #require(Statistics(nights: nights, period: .all, timeZone: newYork)).totals.averageCheckIn == 600)
    }

    @Test func aStateFromAnOlderVersionHasNoTimeZone() throws {
        var night = Night()
        try night.cleanNight()
        let data = try JSONEncoder().encode(night.state)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains(#""timeZoneID":"Asia\/Tokyo""#))
        let old = text.replacing(#/"timeZoneID":"[^"]*",?/#, with: "").replacing(",}", with: "}")
        #expect(!old.contains("timeZoneID"))
        let state = try JSONDecoder().decode(AppState.self, from: Data(old.utf8))
        #expect(state.nights[0].schedule.timeZoneID == nil)
        #expect(state.nights[0].schedule.bedtime == night.state.nights[0].schedule.bedtime)
    }

    /// Clean nights from November 1.
    func cleanNights(_ count: Int) throws -> Night {
        var night = Night()
        for _ in 0..<count { try night.cleanNight() }
        return night
    }

    @Test func thePeriodsAndTheWeeks() throws {
        let night = try cleanNights(60)
        let last = nov(1).advanced(by: 59)
        let four = try statistics(night, .fourWeeks)
        #expect(four.totals.nights == 28)
        #expect(!four.isMonthly)
        #expect(four.steps.map(\.totals.nights) == [7, 7, 7, 7])
        #expect(four.steps.last?.last == last)
        #expect(four.before?.nights == 28)
        let twelve = try statistics(night, .twelveWeeks)
        #expect(twelve.totals.nights == 60)
        #expect(twelve.before == nil) // The app did not run in the 12 weeks before.
        #expect(twelve.steps.map(\.totals.nights) == [4, 7, 7, 7, 7, 7, 7, 7, 7])
        #expect(twelve.steps[0].first == nov(1))
        #expect(try statistics(night, .all).before == nil)
    }

    @Test func aComparisonNeedsTheCompletePeriodBefore() throws {
        #expect(try statistics(try cleanNights(55), .fourWeeks).before == nil)
        #expect(try statistics(try cleanNights(56), .fourWeeks).before?.nights == 28)
    }

    @Test func aLongTimeHasMonths() throws {
        #expect(try !statistics(try cleanNights(84)).isMonthly)
        let night = try cleanNights(400)
        let all = try statistics(night), year = try statistics(night, .year)
        #expect(all.isMonthly && year.isMonthly)
        #expect(year.totals.nights == 365)
        #expect(all.steps.prefix(3).map(\.totals.nights) == [30, 31, 31])
        #expect(all.steps.map(\.totals.nights).reduce(0, +) == 400)
        for (a, b) in zip(all.steps, all.steps.dropFirst()) { #expect(a.last.next == b.first) }
        #expect(all.steps.last?.last == night.state.nights.last { $0.isSettled }?.day)
    }
}
