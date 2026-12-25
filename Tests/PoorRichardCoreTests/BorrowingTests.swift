import Foundation
import Testing
import PoorRichardTestSupport
@testable import PoorRichardCore

@Suite struct BorrowingTests {
    // Plan 3.3: the examples with 3x interest.
    @Test(arguments: [(7.0, 7, 21), (2.0, 5, 15), (15.0, 15, 45)])
    func chargeExamples(used: Double, charged: Int, debt: Int) throws {
        var night = Night()
        night.go(1, 21, 30)
        try night.borrow(minutes: used == 15 ? nil : used)
        #expect(night.record(1).borrowBlocks[0].minutesCharged == charged)
        #expect(night.state.debt == debt)
    }

    @Test(arguments: [(0.0, 5), (299.0, 5), (300.0, 5), (300.5, 6), (420.0, 7), (420.0000001, 7), (421.0, 8)])
    func chargeRoundsUp(seconds: Double, minutes: Int) {
        let start = at(11, 1, 21, 31)
        #expect(BorrowRules.chargedMinutes(from: start, to: start.addingTimeInterval(seconds)) == minutes)
    }

    @Test func theWaitGetsLonger() throws {
        var night = Night()
        night.go(1, 21, 30)
        for expected in [60.0, 120, 180, 180] {
            let end = try night.engine.requestBorrow()
            #expect(end.timeIntervalSince(night.time.now) == expected)
            night.time.now = end
            _ = try night.engine.startBorrow(reason: reason)
            try night.engine.endBorrow()
        }
    }

    @Test func aBlockNeedsTheFullWaitAndAReason() throws {
        var night = Night()
        night.go(1, 21, 30)
        #expect(throws: RuleError.notAvailableNow) { try night.engine.startBorrow(reason: reason) }
        let end = try night.engine.requestBorrow()
        night.time.now = end.addingTimeInterval(-1)
        #expect(throws: RuleError.waitNotFinished(until: end)) { try night.engine.startBorrow(reason: reason) }
        night.time.now = end
        #expect(throws: RuleError.reasonTooShort) { try night.engine.startBorrow(reason: "  too short          ") }
        _ = try night.engine.startBorrow(reason: reason)
        #expect(night.engine.phase == .borrowing(until: end.adding(minutes: 15)))
    }

    @Test func aCancelledWaitDoesNotCount() throws {
        var night = Night()
        night.go(1, 21, 30)
        _ = try night.engine.requestBorrow()
        night.engine.cancelWait()
        night.time.advance(minutes: 5)
        #expect(throws: RuleError.notAvailableNow) { try night.engine.startBorrow(reason: reason) }
    }

    @Test func theLockComesBackAfterABlock() throws {
        var night = Night()
        night.go(1, 21, 30)
        try night.borrow()
        #expect(night.record(1).borrowBlocks[0].endType == .blockEnd)
        #expect(night.engine.phase == .locked(.beforeBedtime))
    }

    @Test func aBlockStopsAtBedtime() throws {
        var night = Night()
        night.go(1, 22, 21)
        try night.borrow() // 22:22 to 22:30
        let block = night.record(1).borrowBlocks[0]
        #expect(block.end == at(11, 1, 22, 30))
        #expect(block.endType == .bedtime)
        #expect(block.minutesCharged == 8)
        #expect(night.engine.phase == .locked(.afterBedtime))
        #expect(throws: RuleError.notAvailableNow) { try night.engine.requestBorrow() }
    }

    @Test func aWaitThatEndsAtBedtimeIsRefused() {
        var night = Night()
        night.go(1, 22, 29)
        #expect(throws: RuleError.notEnoughTimeBeforeBedtime) { try night.engine.requestBorrow() }
    }

    @Test func anAbnormalEndChargesTheFullBlock() throws {
        var night = Night()
        night.go(1, 21, 30)
        night.time.now = try night.engine.requestBorrow()
        _ = try night.engine.startBorrow(reason: reason)
        // A crash after 3 minutes. The state on disk is from the block start.
        var restarted = RulesEngine(state: night.state, time: night.time)
        night.time.advance(minutes: 3)
        restarted.recoverAfterInterruption()
        #expect(restarted.state.nights[0].borrowBlocks[0].endType == .abnormal)
        #expect(restarted.state.debt == 45)
        #expect(restarted.phase == .locked(.beforeBedtime))
    }

    @Test func aRestartWithoutAnOpenBlockChangesNothing() {
        var night = Night()
        night.go(1, 21, 45)
        let before = night.state
        night.engine.recoverAfterInterruption()
        #expect(night.state == before)
    }

    @Test func borrowingIsClosedOutsideTheLock() {
        var night = Night()
        #expect(throws: RuleError.notAvailableNow) { try night.engine.requestBorrow() }
        night.go(1, 21)
        #expect(night.engine.phase == .windDown)
        #expect(throws: RuleError.notAvailableNow) { try night.engine.requestBorrow() }
    }
}

@Suite struct DebtTests {
    /// Lock times of the nights that follow, each with an on-time check-in.
    func locks(after night: inout Night, count: Int) throws -> [(lock: Date, canBorrow: Bool)] {
        try (0..<count).map { _ in
            let lock = night.engine.tonight.lockTime
            night.go(to: lock)
            let canBorrow = night.engine.lockScreenOptions!.canBorrow
            try night.cleanNight()
            return (lock, canBorrow)
        }
    }

    // Plan 3.4, example 1.
    @Test func twoFullBlocks() throws {
        var night = Night()
        night.go(1, 21, 30)
        try night.borrow()
        try night.borrow()
        #expect(night.state.debt == 90)
        night.goToMorning()
        let next = try locks(after: &night, count: 3)
        #expect(next.map(\.lock) == [at(11, 2, 20, 30), at(11, 3, 21), at(11, 4, 21, 30)])
        #expect(next.map(\.canBorrow) == [false, false, true])
        #expect(night.state.debt == 0)
    }

    // Plan 3.4, example 2. The waits use time too, so this test makes the hour longer.
    @Test func sixtyMinutesInTotal() throws {
        var settings = RuleSettings()
        settings.bedtime = ClockTime(23, 30)
        var night = Night(settings: settings)
        night.go(1, 21, 30)
        for _ in 0..<4 { try night.borrow() }
        #expect(night.state.debt == 180)
        night.goToMorning()
        let next = try locks(after: &night, count: 4)
        #expect(next.map(\.lock) == [at(11, 2, 20, 30), at(11, 3, 20, 30), at(11, 4, 20, 30), at(11, 5, 21, 30)])
    }

    // Plan 3.4, example 3.
    @Test func sevenMinutes() throws {
        var night = Night()
        night.go(1, 21, 30)
        try night.borrow(minutes: 7)
        #expect(night.state.debt == 21)
        night.goToMorning()
        let next = try locks(after: &night, count: 1)
        #expect(next[0].lock == at(11, 2, 21, 9))
        #expect(!next[0].canBorrow)
    }

    @Test func awayNightsCollectDebt() throws {
        var night = Night()
        night.go(1, 21, 30)
        try night.borrow()
        try night.borrow()
        night.goToMorning()
        night.awayNight()
        #expect(night.record(2).status.overall == .away)
        #expect(night.state.debt == 30)
    }

    @Test func aWeekWithTheMacOffCollectsDebtForEachNight() throws {
        var night = Night()
        night.go(1, 21, 30)
        for _ in 0..<2 { try night.borrow() }
        night.go(2, 8)
        night.engine.record(PowerEvent(time: night.time.now, kind: .shutdown))
        night.time.now = at(11, 9, 9)
        night.engine.record(PowerEvent(time: night.time.now, kind: .boot))
        night.engine.advance()
        #expect(night.state.debt == 0)
        #expect(night.state.nights.map(\.day) == (1...8).map(nov))
        #expect((2...8).allSatisfy { night.record($0).status.overall == .away })
        #expect(night.engine.tonight.day == nov(9))
    }

    @Test func theInterestRateAndLimitAreSettings() throws {
        var settings = RuleSettings()
        settings.interestRate = 5
        settings.repaymentLimit = 30
        settings.blockMinutes = 10
        var night = Night(settings: settings)
        night.go(1, 21, 30)
        try night.borrow()
        #expect(night.state.debt == 50)
        night.goToMorning()
        #expect(night.engine.tonight.shiftMinutes == 30)
    }
}

@Suite struct EmergencyTests {
    @Test func costAndLimit() throws {
        var night = Night()
        night.go(1, 21, 45)
        #expect(throws: RuleError.notAvailableNow) { try night.engine.requestEmergency() } // The user can borrow, so no emergency.
        night.go(1, 23)
        let end = try night.engine.requestEmergency()
        #expect(end == at(11, 1, 23, 10))
        #expect(throws: RuleError.waitNotFinished(until: end)) { try night.engine.startEmergency(reason: reason) }
        night.time.now = end
        let session = try night.engine.startEmergency(reason: reason)
        #expect(session.scheduledEnd == at(11, 1, 23, 25))
        #expect(night.engine.phase == .emergencySession(until: session.scheduledEnd))
        #expect(night.state.debt == 180)
        night.go(1, 23, 25)
        #expect(night.engine.phase == .locked(.afterBedtime))
        #expect(throws: RuleError.emergencyAlreadyUsed) { try night.engine.requestEmergency() }
        #expect(night.engine.lockScreenOptions?.canUseEmergency == false)
        // The check-in is still possible, and the night stays missed.
        try night.engine.checkIn()
        night.goToMorning()
        #expect(night.record(1).status.mac == .emergency)
        #expect(night.record(1).status.bed == .late(minutes: 55))
        #expect(night.record(1).status.overall == .missed)
    }

    @Test func itIsAvailableOnAShiftNightAndAfterTheCheckIn() throws {
        var night = Night()
        night.go(1, 21, 30)
        try night.borrow(minutes: 7)
        night.goToMorning()
        night.go(2, 21, 10)
        #expect(night.engine.phase == .locked(.beforeBedtimeOnShiftNight))
        #expect(night.engine.lockScreenOptions == LockScreenOptions(canCheckIn: true, isCheckInLate: false, canBorrow: false, canUseEmergency: true))
        try night.engine.checkIn()
        #expect(night.engine.lockScreenOptions == LockScreenOptions(canCheckIn: false, isCheckInLate: false, canBorrow: false, canUseEmergency: true))
        night.time.now = try night.engine.requestEmergency()
        _ = try night.engine.startEmergency(reason: reason)
        night.goToMorning()
        #expect(night.state.debt == 180) // 21 + 180 - 21
        #expect(night.record(2).status.overall == .missed)
    }

    @Test func aSessionStopsAtWakeTime() throws {
        var night = Night()
        night.go(2, 6, 12)
        night.time.now = try night.engine.requestEmergency()
        #expect(try night.engine.startEmergency(reason: reason).scheduledEnd == at(11, 2, 6, 30))
    }
}
