import Foundation
import Testing
import PoorRichardTestSupport
@testable import PoorRichardCore

@Suite struct SettingsChangeTests {
    /// November 2, 08:00: in the first morning window.
    func morning() throws -> Night {
        var night = Night()
        try night.cleanNight()
        night.go(2, 8)
        return night
    }

    @Test func settingsAreClosedOutsideTheMorningWindow() throws {
        var night = try morning()
        #expect(night.engine.canEditSettings)
        night.go(2, 9, 59)
        #expect(night.engine.canEditSettings)
        for (day, hour, minute) in [(2, 10, 0), (2, 15, 0), (2, 20, 30), (2, 22, 0), (3, 6, 45)] {
            night.go(day, hour, minute)
            #expect(!night.engine.canEditSettings)
            #expect(throws: RuleError.settingsClosed) { try night.engine.changeSettings(to: RuleSettings()) }
        }
        night.go(3, 7)
        #expect(night.engine.canEditSettings)
    }

    @Test func aStricterChangeAppliesTonight() throws {
        var night = try morning()
        var new = RuleSettings()
        new.lockTime = ClockTime(21, 0)
        new.windDownMinutes = 120
        new.interestRate = 4
        try night.engine.changeSettings(to: new)
        #expect(night.engine.tonight.lockTime == at(11, 2, 21))
        #expect(night.engine.tonight.windDownStart == at(11, 2, 19))
        #expect(night.state.settings.interestRate == 4)
        #expect(night.state.pending == nil)
    }

    @Test func aLessStrictChangeStartsOnTheNextNight() throws {
        var night = try morning()
        var new = RuleSettings()
        new.lockTime = ClockTime(22, 0)
        new.bedtime = ClockTime(23, 0)
        try night.engine.changeSettings(to: new)
        #expect(night.engine.tonight.lockTime == at(11, 2, 21, 30))
        #expect(night.engine.tonight.bedtime == at(11, 2, 22, 30))
        #expect(night.engine.newestSettings == new)
        try night.cleanNight()
        #expect(night.engine.tonight.lockTime == at(11, 3, 22))
        #expect(night.engine.tonight.bedtime == at(11, 3, 23))
        try night.cleanNight()
        #expect(night.state.settings == new)
        #expect(night.state.pending == nil)
    }

    @Test func aMixedChangeIsDividedByValue() throws {
        var night = try morning()
        var new = RuleSettings()
        new.lockTime = ClockTime(21, 0) // Stricter.
        new.wakeTime = ClockTime(6, 0) // Less strict.
        new.enabledCategories = [.chess, .space, .wisdom] // Neutral.
        new.checklist = ["Teeth"] // Not a rule.
        try night.engine.changeSettings(to: new)
        #expect(night.engine.tonight.lockTime == at(11, 2, 21))
        #expect(night.engine.tonight.wakeTime == at(11, 3, 6, 30))
        #expect(night.state.settings.enabledCategories == RuleSettings().enabledCategories)
        #expect(night.state.settings.checklist == ["Teeth"])
        night.goToMorning()
        #expect(night.engine.newestSettings == new)
        #expect(night.engine.tonight.wakeTime == at(11, 4, 6))
    }

    @Test func eachValueHasTheCorrectDirection() {
        typealias Change = (inout RuleSettings) -> Void
        let stricter: [Change] = [
            { $0.lockTime = ClockTime(21) }, { $0.bedtime = ClockTime(22) }, { $0.wakeTime = ClockTime(7) }, { $0.windDownMinutes = 100 },
            { $0.morningWindowStart = ClockTime(8) }, { $0.morningWindowEnd = ClockTime(9) }, { $0.blockMinutes = 10 },
            { $0.interestRate = 4 }, { $0.repaymentLimit = 90 }, { $0.checklist = ["Teeth"] },
        ]
        let notStricter: [Change] = [
            { $0.lockTime = ClockTime(22) }, { $0.bedtime = ClockTime(23) }, { $0.wakeTime = ClockTime(6) }, { $0.windDownMinutes = 45 },
            { $0.morningWindowStart = ClockTime(6, 45) }, { $0.morningWindowEnd = ClockTime(11) }, { $0.blockMinutes = 20 },
            { $0.interestRate = 2 }, { $0.repaymentLimit = 30 }, { $0.enabledCategories = [.chess, .space, .wisdom] },
        ]
        let old = RuleSettings()
        for change in stricter {
            var new = old; change(&new)
            #expect(old.tonight(changingTo: new) == new)
        }
        for change in notStricter {
            var new = old; change(&new)
            #expect(old.tonight(changingTo: new) == old)
        }
    }

    @Test func anInvalidMixLeavesTonightUnchanged() {
        var old = RuleSettings()
        old.morningWindowStart = ClockTime(7)
        old.morningWindowEnd = ClockTime(8)
        var new = old
        new.lockTime = ClockTime(21)
        new.morningWindowStart = ClockTime(9)
        new.morningWindowEnd = ClockTime(10)
        #expect(new.problems.isEmpty)
        #expect(old.tonight(changingTo: new) == old) // A window from 09:00 to 08:00 is not possible.
        new.checklist = ["Teeth"]
        let tonight = old.tonight(changingTo: new)
        #expect(tonight.checklist == ["Teeth"] && tonight.lockTime == old.lockTime)
    }

    @Test func theChecklistIsAlwaysOpen() throws {
        var night = Night()
        try night.engine.changeChecklist(to: ["Setup"]) // Before the first lock.
        #expect(night.state.settings.checklist == ["Setup"])
        try night.cleanNight()
        night.go(2, 8)
        var new = night.engine.newestSettings
        new.lockTime = ClockTime(22, 0)
        try night.engine.changeSettings(to: new) // Waits for the next night.
        for (day, hour) in [(2, 9), (2, 15), (2, 21), (2, 22), (2, 23), (3, 6)] {
            night.go(day, hour)
            let before = night.state, items = ["Teeth", "Hour \(hour)"]
            try night.engine.changeChecklist(to: items)
            var expected = before // Only the checklist changes.
            expected.settings.checklist = items
            expected.pending?.settings.checklist = items
            #expect(night.state == expected)
        }
        night.goToMorning()
        #expect(night.engine.newestSettings.checklist == ["Teeth", "Hour 6"]) // The waiting change does not bring the old list back.
        #expect(night.engine.newestSettings.lockTime == ClockTime(22, 0))
    }

    @Test func anInvalidChecklistIsRefused() throws {
        var night = try morning()
        try night.engine.changeChecklist(to: ["Teeth"])
        #expect(throws: RuleError.invalidSettings([.tooManyChecklistItems])) { try night.engine.changeChecklist(to: Array(repeating: "Teeth", count: 9)) }
        #expect(throws: RuleError.invalidSettings([.emptyChecklistItem])) { try night.engine.changeChecklist(to: [" "]) }
        #expect(night.state.settings.checklist == ["Teeth"])
    }

    @Test func aSecondChangeOnTheSameMorningCannotWeakenTonight() throws {
        var night = try morning()
        var strict = RuleSettings()
        strict.lockTime = ClockTime(21, 0)
        try night.engine.changeSettings(to: strict)
        try night.engine.changeSettings(to: RuleSettings())
        #expect(night.engine.tonight.lockTime == at(11, 2, 21))
        night.goToMorning()
        #expect(night.engine.tonight.lockTime == at(11, 3, 21, 30))
    }

    @Test func invalidSettingsAreRefused() throws {
        var night = try morning()
        var bad = RuleSettings()
        bad.interestRate = 9
        #expect(throws: RuleError.invalidSettings([.interestRate])) { try night.engine.changeSettings(to: bad) }
    }
}

@Suite struct SetupTests {
    @Test func allSettingsAreOpenBeforeTheFirstLock() throws {
        var night = Night()
        #expect(night.engine.isSetupPeriod)
        var new = RuleSettings()
        new.lockTime = ClockTime(22, 0)
        new.bedtime = ClockTime(23, 0)
        try night.engine.changeSettings(to: new)
        #expect(night.engine.tonight.lockTime == at(11, 1, 22)) // Less strict, but immediate.
        // The wind-down started. A change can still move it.
        night.go(1, 21)
        #expect(night.engine.phase == .windDown)
        new.windDownMinutes = 30
        try night.engine.changeSettings(to: new)
        #expect(night.engine.phase == .open)
        #expect(night.state.nights.isEmpty)
        night.go(1, 22)
        #expect(!night.engine.isSetupPeriod)
        #expect(throws: RuleError.settingsClosed) { try night.engine.changeSettings(to: new) }
    }

    @Test func anInstallationAfterTheLockTimeStartsTomorrow() {
        var night = Night(installed: at(11, 1, 23))
        night.engine.advance()
        #expect(night.engine.phase == .open)
        #expect(night.engine.tonight.day == nov(2))
        #expect(night.state.nights.isEmpty)
    }

    @Test func aLockTimeInThePastDoesNotLockTheMacNow() throws {
        var night = Night()
        night.go(1, 20, 30)
        var new = RuleSettings()
        new.lockTime = ClockTime(20, 15)
        new.bedtime = ClockTime(21, 0)
        try night.engine.changeSettings(to: new)
        #expect(night.engine.phase == .open)
        #expect(night.engine.tonight.day == nov(2))
    }
}

@Suite struct PlannedLateNightTests {
    func plan(_ day: Int, _ lock: ClockTime = ClockTime(23, 30), _ bed: ClockTime = ClockTime(0, 30)) -> PlannedLateNight {
        PlannedLateNight(day: nov(day), lockTime: lock, bedtime: bed)
    }

    func morning() throws -> Night {
        var night = Night()
        try night.cleanNight()
        return night
    }

    @Test func aPlannedNightUsesItsOwnTimes() throws {
        var night = try morning()
        try night.engine.planLateNight(plan(3))
        try night.cleanNight()
        #expect(night.engine.tonight.windDownStart == at(11, 3, 22, 30))
        #expect(night.engine.tonight.lockTime == at(11, 3, 23, 30))
        #expect(night.engine.tonight.bedtime == at(11, 4, 0, 30))
        night.go(4, 0, 20)
        try night.engine.checkIn()
        night.goToMorning()
        #expect(night.record(3).status.isPlanned)
        #expect(night.record(3).status.overall == .clean)
        #expect(night.record(3).reward != nil)
        #expect(night.engine.tonight.lockTime == at(11, 4, 21, 30))
    }

    @Test func theLimits() throws {
        var night = try morning()
        #expect(throws: RuleError.planNeedsMoreNotice) { try night.engine.planLateNight(plan(2)) }
        #expect(throws: RuleError.planNotLater) { try night.engine.planLateNight(plan(5, ClockTime(21), ClockTime(23))) }
        #expect(throws: RuleError.planNotLater) { try night.engine.planLateNight(plan(5, ClockTime(22), ClockTime(22, 30))) }
        #expect(throws: RuleError.planInvalid) { try night.engine.planLateNight(plan(5, ClockTime(23), ClockTime(3))) }
        try night.engine.planLateNight(plan(5))
        #expect(throws: RuleError.planExists) { try night.engine.planLateNight(plan(5)) }
        try night.engine.planLateNight(plan(6))
        #expect(throws: RuleError.planLimitReached) { try night.engine.planLateNight(plan(7)) }
        try night.engine.planLateNight(PlannedLateNight(day: SleepDay(year: 2026, month: 12, day: 1), lockTime: ClockTime(23, 30), bedtime: ClockTime(0, 30)))
        try night.engine.cancelPlan(for: nov(6))
        try night.engine.planLateNight(plan(7))
        night.go(2, 11)
        #expect(throws: RuleError.settingsClosed) { try night.engine.cancelPlan(for: nov(7)) }
    }

    @Test func aUsedPlanCountsForTheMonth() throws {
        var night = try morning()
        try night.engine.planLateNight(plan(3))
        try night.engine.planLateNight(plan(4))
        for _ in 0..<3 { try night.cleanNight() }
        #expect(throws: RuleError.notAvailableNow) { try night.engine.cancelPlan(for: nov(3)) }
        #expect(throws: RuleError.planLimitReached) { try night.engine.planLateNight(plan(20)) }
    }

    @Test func debtBlocksAPlanAndShiftsAnExistingPlan() throws {
        var night = try morning()
        try night.engine.planLateNight(plan(3))
        night.go(2, 21, 30)
        try night.borrow(minutes: 10)
        night.goToMorning()
        #expect(throws: RuleError.planNeedsZeroDebt) { try night.engine.planLateNight(plan(6)) }
        #expect(night.engine.tonight.lockTime == at(11, 3, 23))
        #expect(night.engine.tonight.isShiftNight)
    }
}

@Suite struct UninstallTests {
    @Test func itCompletesInTheNextMorningWindow() throws {
        var night = Night()
        try night.cleanNight()
        try night.engine.requestUninstall()
        #expect(!night.engine.canUninstall)
        night.go(2, 15)
        #expect(!night.engine.canUninstall)
        night.go(3, 6, 45)
        #expect(!night.engine.canUninstall)
        night.go(3, 7)
        #expect(night.engine.canUninstall)
        night.engine.cancelUninstall()
        #expect(!night.engine.canUninstall)
    }

    @Test func itIsImmediateInTheSetupPeriodAndClosedAtNight() throws {
        var night = Night()
        try night.engine.requestUninstall()
        #expect(night.engine.canUninstall)
        night.engine.cancelUninstall()
        night.go(1, 22)
        #expect(throws: RuleError.settingsClosed) { try night.engine.requestUninstall() }
    }
}
