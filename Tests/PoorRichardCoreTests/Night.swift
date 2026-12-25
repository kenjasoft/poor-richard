import Foundation
import PoorRichardTestSupport
@testable import PoorRichardCore

let tokyo = TimeZone(identifier: "Asia/Tokyo")!
let newYork = TimeZone(identifier: "America/New_York")!
let reason = "I must finish the tax form"

func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0, zone: TimeZone = tokyo) -> Date {
    Calendar.gregorian(zone).date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second))!
}

func nov(_ day: Int) -> SleepDay { SleepDay(year: 2026, month: 11, day: day) }

/// Runs nights with the fake clock. The installation is at noon on November 1, 2026, with the default times.
struct Night {
    let time: FakeTime
    var engine: RulesEngine

    init(settings: RuleSettings = RuleSettings(), zone: TimeZone = tokyo, installed: Date? = nil, seed: UInt64 = 1) {
        let start = installed ?? at(11, 1, 12, zone: zone)
        time = FakeTime(now: start, timeZone: zone)
        engine = RulesEngine(state: AppState(settings: settings, installedAt: start, timeZone: zone), time: time, random: SeededRandom(seed: seed))
    }

    var state: AppState { engine.state }

    /// Moves the clock and lets the engine follow it.
    mutating func go(to date: Date) {
        precondition(date >= time.now, "the clock must not go back")
        time.now = date
        engine.advance()
    }

    mutating func go(_ day: Int, _ hour: Int, _ minute: Int = 0) { go(to: at(11, day, hour, minute, zone: time.timeZone)) }

    /// Waits, then borrows. If `minutes` is nil, the block runs to its end.
    mutating func borrow(minutes: Double? = nil) throws {
        time.now = try engine.requestBorrow()
        let block = try engine.startBorrow(reason: reason)
        if let minutes {
            time.advance(minutes: minutes)
            try engine.endBorrow()
        } else {
            go(to: block.scheduledEnd)
        }
    }

    /// A clean night: check-in at lock time + 5 minutes, then the morning at 07:00.
    mutating func cleanNight() throws {
        go(to: engine.tonight.lockTime.adding(minutes: 5))
        try engine.checkIn()
        goToMorning()
    }

    /// A night with no check-in.
    mutating func missedNight() {
        go(to: engine.tonight.lockTime)
        goToMorning()
    }

    /// The Mac sleeps from one hour before the wind-down until the morning.
    mutating func awayNight() {
        let tonight = engine.tonight
        engine.record(PowerEvent(time: tonight.windDownStart.adding(minutes: -60), kind: .sleep))
        engine.record(PowerEvent(time: tonight.morningWindowStart, kind: .userWake))
        goToMorning()
    }

    mutating func goToMorning() { go(to: engine.tonight.morningWindowStart) }

    func record(_ day: Int) -> NightRecord { state.night(nov(day))! }
}
