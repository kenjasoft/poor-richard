import Foundation
import Testing
import PoorRichardTestSupport
@testable import PoorRichardCore

@Suite struct CheckInTests {
    @Test(arguments: [
        (at(11, 1, 21, 30), BedResult.onTime), (at(11, 1, 22, 30), .onTime), (at(11, 1, 22, 30, 1), .late(minutes: 1)),
        (at(11, 1, 23, 10), .late(minutes: 40)), (at(11, 2, 6, 29), .late(minutes: 479)),
    ])
    func classification(time: Date, expected: BedResult) throws {
        var night = Night()
        night.go(to: time)
        try night.engine.checkIn(checkedItems: ["Teeth"])
        #expect(night.record(1).status.bed == expected)
        #expect(night.record(1).checkIn == CheckIn(time: time, checkedItems: ["Teeth"]))
        #expect(night.engine.phase == .locked(.checkedIn))
        night.goToMorning()
        #expect(night.record(1).status.overall == (expected == .onTime ? .clean : .missed))
        #expect(night.state.debt == 0) // Plan, section 0, rule 11: a late check-in has no debt.
    }

    @Test func noCheckInHasNoDebt() {
        var night = Night()
        night.missedNight()
        #expect(night.record(1).status.bed == .none)
        #expect(night.record(1).status.overall == .missed)
        #expect(night.state.debt == 0)
    }

    @Test func thereIsOneCheckInPerNight() throws {
        var night = Night()
        night.go(1, 22)
        try night.engine.checkIn()
        #expect(throws: RuleError.alreadyCheckedIn) { try night.engine.checkIn() }
        #expect(night.engine.lockScreenOptions?.canBorrow == false)
        #expect(throws: RuleError.notAvailableNow) { try night.engine.requestBorrow() }
    }

    @Test func theCheckInIsClosedInTheDayAndTheWindDown() {
        var night = Night()
        #expect(throws: RuleError.notAvailableNow) { try night.engine.checkIn() }
        night.go(1, 20, 30)
        #expect(throws: RuleError.notAvailableNow) { try night.engine.checkIn() }
    }

    @Test func goingToBedEarlyLocksImmediately() throws {
        var night = Night()
        #expect(throws: RuleError.notAvailableNow) { try night.engine.goToBedEarly() }
        night.go(1, 20, 30)
        try night.engine.goToBedEarly()
        #expect(night.engine.phase == .locked(.early))
        #expect(night.engine.lockScreenOptions == LockScreenOptions(canCheckIn: true, isCheckInLate: false, canBorrow: false, canUseEmergency: false))
        try night.engine.checkIn()
        // The Mac sleeps before the lock time. The night is not an away night, because the user was there.
        night.engine.record(PowerEvent(time: at(11, 1, 20, 35), kind: .sleep))
        night.goToMorning()
        #expect(night.record(1).status.overall == .clean)
    }

    @Test func goingToBedDuringABlockEndsTheBlock() throws {
        var night = Night()
        night.go(1, 21, 30)
        night.time.now = try night.engine.requestBorrow()
        _ = try night.engine.startBorrow(reason: reason)
        night.time.advance(minutes: 6)
        try night.engine.checkIn()
        #expect(night.record(1).borrowBlocks[0].minutesCharged == 6)
        #expect(night.state.debt == 18)
        #expect(night.engine.phase == .locked(.checkedIn))
        #expect(night.record(1).status.bed == .onTime)
    }

    @Test func goingToBedDuringAnEmergencySessionEndsTheSession() throws {
        var night = Night()
        night.go(1, 23)
        night.time.now = try night.engine.requestEmergency()
        _ = try night.engine.startEmergency(reason: reason)
        night.time.advance(minutes: 2)
        try night.engine.checkIn()
        #expect(night.engine.phase == .locked(.checkedIn))
        #expect(night.record(1).emergency?.end == night.time.now)
    }

    @Test func wakesAfterTheCheckInAreInformationOnly() throws {
        var night = Night()
        night.go(1, 22)
        night.engine.record(PowerEvent(time: at(11, 1, 21, 40), kind: .userWake)) // Before the check-in.
        try night.engine.checkIn()
        night.engine.record(PowerEvent(time: at(11, 1, 22, 5), kind: .sleep))
        night.engine.record(PowerEvent(time: at(11, 1, 23, 40), kind: .userWake))
        night.engine.record(PowerEvent(time: at(11, 2, 3), kind: .unattendedWake)) // A notification.
        night.engine.record(PowerEvent(time: at(11, 2, 6, 45), kind: .userWake)) // After wake time.
        night.goToMorning()
        #expect(night.record(1).wakesAfterCheckIn == [at(11, 1, 23, 40)])
        #expect(night.record(1).status.overall == .clean)
    }

    @Test func theMacUnlocksAtWakeTime() {
        var night = Night()
        night.go(2, 6, 29)
        #expect(night.engine.phase == .locked(.afterBedtime))
        night.go(2, 6, 30)
        #expect(night.engine.phase == .open)
        #expect(night.engine.lockScreenOptions == nil)
    }
}

@Suite struct AwayTests {
    func status(_ events: [PowerEvent]) -> NightStatus {
        var night = Night()
        for event in events { // As the daemon does: record the event, then follow the clock.
            night.time.now = event.time
            night.engine.record(event)
            night.engine.advance()
        }
        if night.state.openNight != nil || night.state.nights.isEmpty { night.goToMorning() }
        return night.record(1).status
    }

    @Test func asleepFromBeforeTheLockUntilTheMorning() {
        #expect(status([.init(time: at(11, 1, 21), kind: .sleep), .init(time: at(11, 2, 7), kind: .userWake)]).overall == .away)
    }

    @Test func offSinceTheAfternoon() {
        #expect(status([.init(time: at(11, 1, 14), kind: .shutdown), .init(time: at(11, 2, 7), kind: .boot)]).overall == .away)
    }

    @Test func aWakeWithNoPersonDoesNotCount() {
        #expect(status([.init(time: at(11, 1, 21), kind: .sleep), .init(time: at(11, 1, 21, 20), kind: .unattendedWake),
                        .init(time: at(11, 2, 2), kind: .unattendedWake)]).overall == .away)
    }

    @Test func aWakeAtNightIsANormalNight() {
        let result = status([.init(time: at(11, 1, 21), kind: .sleep), .init(time: at(11, 1, 23), kind: .userWake)])
        #expect(result.overall == .missed)
        #expect(result.bed == .none)
    }

    @Test func aStartAtNightIsANormalNight() {
        #expect(status([.init(time: at(11, 1, 21), kind: .shutdown), .init(time: at(11, 2, 1), kind: .boot)]).overall == .missed)
    }

    @Test func sleepAfterTheLockIsNotAway() {
        #expect(status([.init(time: at(11, 1, 21, 31), kind: .sleep)]).overall == .missed)
        #expect(status([.init(time: at(11, 1, 21), kind: .sleep), .init(time: at(11, 1, 21, 15), kind: .userWake)]).overall == .missed)
    }

    @Test func theUserCanCheckInLateAfterAWake() throws {
        var night = Night()
        night.engine.record(PowerEvent(time: at(11, 1, 21), kind: .sleep))
        night.engine.record(PowerEvent(time: at(11, 1, 23), kind: .userWake))
        night.go(1, 23)
        try night.engine.checkIn()
        night.goToMorning()
        #expect(night.record(1).status.bed == .late(minutes: 30))
        #expect(!night.record(1).status.isAway)
    }
}

@Suite struct TamperTests {
    @Test func aTamperEventMakesACleanNightMissedWithNoDebt() throws {
        var night = Night()
        night.go(1, 22)
        try night.engine.checkIn()
        night.engine.record(TamperEvent(time: at(11, 1, 22, 10), kind: .clockChanged))
        night.goToMorning()
        #expect(night.record(1).status.mac == .onTime)
        #expect(night.record(1).status.bed == .onTime)
        #expect(night.record(1).status.hasTamper)
        #expect(night.record(1).status.overall == .missed)
        #expect(night.state.debt == 0)
    }

    @Test func anEventInTheDayHasNoEffect() throws {
        var night = Night()
        night.engine.record(TamperEvent(time: at(11, 1, 15), kind: .clockChanged))
        try night.cleanNight()
        #expect(night.record(1).status.overall == .clean)
    }

    @Test func aStoppedDaemonDoesNotGiveAnAwayNight() {
        var night = Night()
        night.time.now = at(11, 2, 8)
        night.engine.record(TamperEvent(time: at(11, 1, 19, 0), kind: .daemonStopped)) // Before the wind-down: no effect.
        night.engine.record(TamperEvent(time: at(11, 1, 21), kind: .daemonStopped))
        night.engine.advance()
        #expect(night.record(1).tamperEvents.count == 1)
        #expect(night.record(1).status.overall == .missed)
    }
}

@Suite struct CalendarTests {
    @Test func monthSummaryAndRows() throws {
        var night = Night(installed: at(10, 31, 12))
        try night.cleanNight() // October 31. It counts for the row, not for the month.
        try night.cleanNight() // November 1
        night.awayNight() // 2: does not end the row
        try night.cleanNight() // 3
        night.go(4, 21, 30)
        try night.borrow(minutes: 5)
        try night.engine.checkIn()
        night.goToMorning()
        night.go(5, 23) // Late, on a shift night.
        try night.engine.checkIn()
        night.goToMorning()
        night.missedNight() // 6
        try night.cleanNight() // 7
        night.go(8, 22) // Not finished, so it does not count.
        try night.engine.checkIn()

        let summary = MonthSummary(year: 2026, month: 11, nights: night.state.nights)
        #expect(summary.clean == 3)
        #expect(summary.borrowed == 1)
        #expect(summary.lateToBed == 1)
        #expect(summary.noCheckIn == 1)
        #expect(summary.away == 1)
        #expect(summary.emergency == 0)
        #expect(MonthSummary(year: 2026, month: 10, nights: night.state.nights).clean == 1)
        #expect(CleanRow(nights: night.state.nights).current == 1)
        #expect(CleanRow(nights: night.state.nights).best == 3)
        #expect(CleanRow(nights: []).best == 0)
    }
}

@Suite struct NoteBookTests {
    @Test func oneNotePerNight() {
        var book = NoteBook()
        book.setText("First", for: nov(1))
        book.setText("Second", for: nov(2))
        book.setText("First, changed", for: nov(1))
        #expect(book.notes.map(\.text) == ["First, changed", "Second"])
        book.setText("  \n", for: nov(1))
        #expect(book.text(for: nov(1)) == nil)
        book.setText(String(repeating: "é", count: 1_200), for: nov(3))
        #expect(book.text(for: nov(3))?.count == 1_000)
    }
}
