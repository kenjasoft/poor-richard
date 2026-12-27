import Foundation
import Testing
import PoorRichardTestSupport
@testable import PoorRichardCore

@Suite struct SetupGuideTests {
    /// A new installation at noon on November 1.
    func new() -> (FakeTime, RulesEngine) {
        let time = FakeTime(now: at(11, 1, 12), timeZone: tokyo)
        return (time, RulesEngine(state: AppState(installedAt: time.now, timeZone: tokyo, needsSetup: true), time: time))
    }

    @Test func noNightStartsBeforeTheAgreement() throws {
        var (time, engine) = new()
        for day in 1...3 {
            for hour in [13, 20, 22, 23] {
                time.now = at(11, day, hour)
                engine.record(PowerEvent(time: time.now, kind: .userWake))
                engine.record(TamperEvent(time: time.now, kind: .appStopped))
                engine.advance()
                #expect(engine.phase == .open)
                #expect(engine.canEditSettings && engine.canUninstall)
                #expect(engine.lockScreenOptions == nil)
            }
        }
        #expect(engine.state.nights.isEmpty && engine.state.debt == 0 && engine.state.cards == nil)
        #expect(engine.state.powerLog.count == 1 && engine.state.tamperLog.isEmpty)
        #expect(engine.state.currentDay == nov(4)) // It is 23:00 on November 3.
    }

    @Test func theFirstNightUsesTheSettingsOfTheGuide() throws {
        var (time, engine) = new()
        time.now = at(11, 2, 21, 45) // After the standard lock time, but before the new one.
        var settings = RuleSettings()
        settings.lockTime = ClockTime(22, 30)
        settings.bedtime = ClockTime(23, 30)
        #expect(engine.firstNight(with: RuleSettings()).lockTime == at(11, 3, 21, 30))
        #expect(engine.firstNight(with: settings).lockTime == at(11, 2, 22, 30))
        try engine.finishSetup(with: settings)
        #expect(engine.phase == .windDown)
        #expect(engine.isSetupPeriod) // The user can still change the settings until the lock.
        time.now = at(11, 2, 22, 30)
        #expect(engine.phase == .windDown || engine.phase == .locked(.beforeBedtime))
        engine.advance()
        #expect(engine.phase == .locked(.beforeBedtime))
        #expect(!engine.canEditSettings)
    }

    @Test func theGuideRefusesWrongSettingsAndASecondAgreement() throws {
        var (_, engine) = new()
        var wrong = RuleSettings()
        wrong.bedtime = ClockTime(21, 0)
        #expect(throws: RuleError.invalidSettings([.bedtimeNotAfterLockTime])) { try engine.finishSetup(with: wrong) }
        #expect(engine.state.needsSetup == true)
        try engine.finishSetup(with: RuleSettings())
        #expect(throws: RuleError.notAvailableNow) { try engine.finishSetup(with: RuleSettings()) }
    }

    @Test func aStateFromAnOlderVersionNeedsNoSetup() throws {
        var text = String(decoding: try JSONEncoder().encode(AppState(installedAt: at(11, 1, 12), timeZone: tokyo, needsSetup: true)), as: UTF8.self)
        #expect(try JSONDecoder().decode(AppState.self, from: Data(text.utf8)).needsSetup == true)
        text = text.replacing(/"needsSetup":true,?/, with: "").replacing(",}", with: "}")
        #expect(try JSONDecoder().decode(AppState.self, from: Data(text.utf8)).needsSetup == nil)
    }
}
