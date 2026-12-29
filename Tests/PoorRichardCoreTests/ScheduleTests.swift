import Foundation
import Testing
import PoorRichardTestSupport
@testable import PoorRichardCore

@Suite struct SleepDayTests {
    @Test func noonStartsTheNextSleepDay() {
        #expect(SleepDay(containing: at(11, 3, 11, 59, 59), in: tokyo) == nov(2))
        #expect(SleepDay(containing: at(11, 3, 12), in: tokyo) == nov(3))
        #expect(SleepDay(containing: at(11, 4, 0, 30), in: tokyo) == nov(3))
    }

    @Test func timesAfterMidnightAreOnTheNextDate() {
        #expect(nov(3).date(at: ClockTime(23, 30), in: tokyo) == at(11, 3, 23, 30))
        #expect(nov(3).date(at: ClockTime(0, 30), in: tokyo) == at(11, 4, 0, 30))
        #expect(nov(3).morningDate(at: ClockTime(12, 0), in: tokyo) == at(11, 4, 12))
    }

    @Test func dayMathCrossesMonthsAndYears() {
        #expect(nov(30).next == SleepDay(year: 2026, month: 12, day: 1))
        #expect(SleepDay(year: 2026, month: 12, day: 31).next == SleepDay(year: 2027, month: 1, day: 1))
        #expect(SleepDay(year: 2028, month: 3, day: 1).advanced(by: -1) == SleepDay(year: 2028, month: 2, day: 29))
    }

    @Test func codingUsesReadableText() throws {
        let data = try JSONEncoder().encode([nov(3)])
        #expect(String(decoding: data, as: UTF8.self) == #"["2026-11-03"]"#)
        #expect(try JSONDecoder().decode([SleepDay].self, from: data) == [nov(3)])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([ClockTime].self, from: Data(#"["25:00"]"#.utf8)) }
    }
}

@Suite struct ScheduleTests {
    @Test func defaultNight() {
        let night = NightSchedule(day: nov(3), settings: RuleSettings(), debt: 0, timeZone: tokyo)
        #expect(night.windDownStart == at(11, 3, 20, 30))
        #expect(night.lockTime == at(11, 3, 21, 30))
        #expect(night.bedtime == at(11, 3, 22, 30))
        #expect(night.wakeTime == at(11, 4, 6, 30))
        #expect(night.morningWindowStart == at(11, 4, 7))
        #expect(night.morningWindowEnd == at(11, 4, 10))
        #expect(!night.isShiftNight)
    }

    @Test func debtMovesTheLockAndTheWindDownButNotBedtime() {
        let night = NightSchedule(day: nov(3), settings: RuleSettings(), debt: 90, timeZone: tokyo)
        #expect(night.shiftMinutes == 60)
        #expect(night.windDownStart == at(11, 3, 19, 30))
        #expect(night.lockTime == at(11, 3, 20, 30))
        #expect(night.bedtime == at(11, 3, 22, 30))
        #expect(night.wakeTime == at(11, 4, 6, 30))
        #expect(night.isShiftNight)
    }

    @Test func lockTimeAndBedtimeAfterMidnight() {
        var settings = RuleSettings()
        settings.lockTime = ClockTime(0, 15)
        settings.bedtime = ClockTime(1, 0)
        settings.wakeTime = ClockTime(8, 0)
        settings.morningWindowStart = ClockTime(8, 0)
        #expect(settings.problems.isEmpty)
        let night = NightSchedule(day: nov(3), settings: settings, debt: 30, timeZone: tokyo)
        #expect(night.windDownStart == at(11, 3, 22, 45))
        #expect(night.lockTime == at(11, 3, 23, 45)) // The shift crosses midnight.
        #expect(night.bedtime == at(11, 4, 1))
        #expect(night.wakeTime == at(11, 4, 8))
    }

    // New York: the clock goes from 02:00 to 03:00 on March 8, 2026, and from 02:00 to 01:00 on November 1, 2026.
    @Test func springForwardMakesTheNightShorter() {
        let night = NightSchedule(day: SleepDay(year: 2026, month: 3, day: 7), settings: RuleSettings(), debt: 0, timeZone: newYork)
        #expect(night.lockTime == at(3, 7, 21, 30, zone: newYork))
        #expect(night.wakeTime == at(3, 8, 6, 30, zone: newYork))
        #expect(night.wakeTime.timeIntervalSince(night.lockTime) == 8 * 3600)
    }

    @Test func fallBackMakesTheNightLonger() {
        let night = NightSchedule(day: SleepDay(year: 2026, month: 10, day: 31), settings: RuleSettings(), debt: 0, timeZone: newYork)
        #expect(night.wakeTime.timeIntervalSince(night.lockTime) == 10 * 3600)
    }

    @Test(arguments: [(ClockTime(1, 45), ClockTime(2, 15)), (ClockTime(2, 30), ClockTime(3, 15)), (ClockTime(2, 10), ClockTime(2, 40))])
    func timesInTheMissingHourStayInOrder(lock: ClockTime, bed: ClockTime) {
        var settings = RuleSettings()
        settings.lockTime = lock
        settings.bedtime = bed
        let night = NightSchedule(day: SleepDay(year: 2026, month: 3, day: 7), settings: settings, debt: 0, timeZone: newYork)
        #expect(night.bedtime.timeIntervalSince(night.lockTime) >= 15 * 60)
        #expect(night.wakeTime > night.bedtime)
    }

    @Test func aRepeatedTimeIsTheFirstOne() {
        var settings = RuleSettings()
        settings.lockTime = ClockTime(1, 30)
        settings.bedtime = ClockTime(2, 30)
        let night = NightSchedule(day: SleepDay(year: 2026, month: 10, day: 31), settings: settings, debt: 0, timeZone: newYork)
        #expect(night.lockTime == at(11, 1, 0, zone: newYork).adding(minutes: 90))
    }

    @Test func aTimeZoneChangeAfterTheWindDownStartsDoesNotMoveTheNight() throws {
        var night = Night()
        night.go(1, 20, 31)
        let before = night.engine.tonight
        night.time.timeZone = TimeZone(identifier: "Pacific/Honolulu")!
        night.engine.advance()
        #expect(night.engine.tonight == before)
        night.go(to: before.lockTime)
        #expect(night.engine.phase == .locked(.beforeBedtime))
        // The next night follows the new time zone.
        night.go(to: before.wakeTime)
        #expect(night.engine.tonight.lockTime == at(11, 2, 21, 30, zone: night.time.timeZone))
    }

    @Test func aTimeZoneChangeInTheDayMovesTonight() {
        var night = Night()
        night.time.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        night.engine.advance()
        #expect(night.engine.tonight.lockTime == at(11, 1, 21, 30, zone: night.time.timeZone))
    }

    @Test func aFlightThatSkipsANightIsNotAMissedNight() throws {
        var night = Night(zone: TimeZone(identifier: "America/Los_Angeles")!, installed: at(11, 1, 12, zone: TimeZone(identifier: "America/Los_Angeles")!))
        try night.cleanNight() // November 2, 07:00 in Los Angeles = November 3, 00:00 in Tokyo.
        night.time.timeZone = tokyo
        night.go(3, 8)
        #expect(night.record(2).status.overall == .away)
        #expect(night.state.currentDay == nov(3))
    }
}

@Suite struct SettingsValidationTests {
    @Test func theDefaultsAreValid() { #expect(RuleSettings().problems.isEmpty) }

    @Test func eachLimitIsChecked() {
        func problems(_ change: (inout RuleSettings) -> Void) -> [RuleSettings.Problem] {
            var s = RuleSettings(); change(&s); return s.problems
        }
        #expect(problems { $0.windDownMinutes = 29 } == [.windDownLength])
        #expect(problems { $0.bedtime = ClockTime(21, 44) } == [.bedtimeNotAfterLockTime])
        #expect(problems { $0.bedtime = ClockTime(0, 31) } == [.bedtimeNotAfterLockTime])
        #expect(problems { $0.bedtime = ClockTime(0, 30) } == [])
        #expect(problems { $0.wakeTime = ClockTime(12, 30) }.contains(.wakeTimeAfterNoon))
        #expect(problems { $0.lockTime = ClockTime(5); $0.bedtime = ClockTime(6, 45) } == [.wakeTimeNotAfterBedtime])
        #expect(problems { $0.morningWindowStart = ClockTime(6, 29) } == [.morningWindowBeforeWakeTime])
        #expect(problems { $0.morningWindowEnd = ClockTime(12, 1) } == [.morningWindowEmptyOrAfterNoon])
        #expect(problems { $0.morningWindowEnd = ClockTime(7) } == [.morningWindowEmptyOrAfterNoon])
        #expect(problems { $0.blockMinutes = 31 } == [.blockLength])
        #expect(problems { $0.interestRate = 1 } == [.interestRate])
        #expect(problems { $0.repaymentLimit = 121 } == [.repaymentLimit])
        #expect(problems { $0.lockTime = ClockTime(13, 59); $0.bedtime = ClockTime(15) } == [.nightStartsBeforeNoon])
        #expect(problems { $0.checklist = Array(repeating: "Teeth", count: 9) } == [.tooManyChecklistItems])
        #expect(problems { $0.checklist = [" "] } == [.emptyChecklistItem])
        #expect(problems { $0.enabledCategories = [.chess, .space] } == [.tooFewCategories])
    }
}
