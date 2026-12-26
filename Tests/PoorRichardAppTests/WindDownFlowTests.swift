import CoreGraphics
import Foundation
import Testing
import PoorRichardCore
@testable import PoorRichardApp

@MainActor @Suite struct WindDownFlowTests {
    private func bench(_ steps: [WindDownStep] = WindDownStep.standard) throws -> Bench {
        var settings = RuleSettings()
        settings.windDownSteps = steps
        return try Bench(settings: settings)
    }

    private func second(_ bench: Bench, _ seconds: Double = 1) {
        bench.time.now += seconds
        bench.model.update()
    }

    @Test func theRestrictionsFollowTheNight() throws {
        let bench = try bench()
        #expect(bench.restrictions.levels == [:])
        bench.go(1, 20, 30)
        #expect(bench.restrictions.levels == [.grayscale: 1, .brightness: 60])
        bench.go(1, 21, 30) // Also under the lock screen.
        #expect(bench.restrictions.levels[.grayscale] == 1)
        bench.session.isActive = false // Another user is at the Mac.
        second(bench)
        #expect(bench.restrictions.levels == [:])
        bench.session.isActive = true
        second(bench)
        #expect(bench.restrictions.levels[.grayscale] == 1)
        bench.go(2, 6, 30)
        #expect(bench.restrictions.levels == [:])
    }

    // The acceptance test of Phase 5, without the real effects.
    @Test func aCrashInTheWindDownLeavesNothingAfterARestartInTheDay() throws {
        let bench = try bench()
        bench.go(1, 21)
        #expect(!bench.restrictions.levels.isEmpty)
        bench.time.now = nov(2, 12)
        try bench.restart()
        #expect(bench.restrictions.levels == [:])
        #expect(bench.model.interruption == nil)
    }

    @Test func aChangeInTheSetupPeriodAppliesAtOnce() throws {
        let bench = try bench()
        bench.go(1, 20, 30)
        var new = bench.model.engine.newestSettings
        new.windDownSteps = [WindDownStep(.volume, minutesBefore: 60, level: 20)]
        #expect(bench.model.changeSettings(to: new) == nil)
        #expect(bench.restrictions.levels == [.volume: 20])
    }

    @Test func aPauseComesEachFiveMinutesAndEndsAfterThirtySeconds() throws {
        let bench = try bench()
        bench.go(1, 21, 14)
        #expect(bench.model.interruption == nil)
        bench.go(1, 21, 15)
        #expect(bench.model.interruption == .pause(until: nov(1, 21, 15).addingTimeInterval(30)))
        second(bench, 29)
        #expect(bench.model.interruption != nil)
        second(bench)
        #expect(bench.model.interruption == nil)
        second(bench, 200)
        #expect(bench.model.interruption == nil)
        bench.go(1, 21, 20)
        #expect(bench.model.interruption != nil)
        bench.go(1, 21, 30) // The lock closes everything.
        #expect(bench.model.interruption == nil)
        #expect(bench.lock.isShowing)
    }

    @Test func borrowedTimeDoesNotStartWithAnOldPause() throws {
        let bench = try bench()
        bench.go(1, 21, 30)
        bench.model.requestBorrow()
        second(bench, 90) // 21:31:30. The last pause was due at 21:30.
        bench.model.startSession(reason: reason)
        second(bench)
        #expect(bench.model.activeSession != nil)
        #expect(bench.model.interruption == nil)
        #expect(!bench.model.showsSaveNotice)
        bench.go(1, 21, 35)
        #expect(bench.model.interruption != nil)
        #expect(bench.model.activeSession != nil)
    }

    @Test func thePromptNeedsAnAnswer() throws {
        let bench = try bench([WindDownStep(.typedPrompt, minutesBefore: 60, level: 20), WindDownStep(.pause, minutesBefore: 60, level: 30)])
        bench.go(1, 20, 30) // Both are due. The pause is first.
        #expect(bench.model.interruption != .prompt)
        second(bench, 30)
        #expect(bench.model.interruption == .prompt)
        second(bench, 600)
        #expect(bench.model.interruption == .prompt)
        var closed = 0
        bench.model.closedInterruption = { closed += 1 }
        bench.model.answerPrompt("  no      ")
        #expect(bench.model.interruption == .prompt)
        bench.model.answerPrompt("I read the news")
        #expect(bench.model.interruption == nil)
        #expect(closed == 1)
        second(bench)
        #expect(bench.model.interruption == nil)
        bench.go(1, 20, 50)
        #expect(bench.model.interruption == .prompt)
    }

    @Test func theSavePromptShowsOneTime() throws {
        let bench = try bench()
        bench.go(1, 21, 15)
        #expect(bench.model.showsSaveNotice)
        bench.model.closeSaveNotice()
        second(bench)
        #expect(!bench.model.showsSaveNotice)
        bench.go(2, 21, 15)
        #expect(bench.model.showsSaveNotice)
        bench.go(2, 21, 30)
        #expect(!bench.model.showsSaveNotice)
    }

    @Test func nothingShowsWhileTheUserIsAway() throws {
        let bench = try bench()
        bench.session.isUserPresent = false
        bench.go(1, 21, 18)
        #expect(bench.model.interruption == nil)
        #expect(!bench.model.showsSaveNotice)
        bench.session.isUserPresent = true
        second(bench)
        #expect(bench.model.interruption != nil)
        #expect(bench.model.showsSaveNotice)
    }

    @Test func texts() {
        let text = Phrases(timeZone: tokyo, locale: Locale(identifier: "en_GB"))
        #expect(text.start(WindDownStep(.grayscale, minutesBefore: 60), lockTime: ClockTime(21, 30)) == "Starts at 20:30")
        #expect(text.start(WindDownStep(.grayscale, minutesBefore: 60), lockTime: ClockTime(0, 15)) == "Starts at 23:15")
        #expect(text.timeLeft(now: nov(1, 21, 15), lockTime: nov(1, 21, 30), session: nil) == "The Mac locks in 15 minutes.")
        #expect(text.level(0, of: .volume) == "Mute")
        #expect(text.level(Restriction.lowestRate, of: .refreshRate) == "Lowest rate")
    }
}

@MainActor @Suite struct RestrictionTests {
    @Test func theRefreshRate() {
        let rates = [120.0, 60, 59.94, 50, 48, 47.95]
        func target(_ current: Double, _ level: Int, _ isOurs: Bool = false, _ list: [Double]? = nil) -> Double? {
            RefreshRateLimit.target(rates: list ?? rates, current: current, level: level, isOurs: isOurs)
        }
        #expect(target(120, 60) == 60)
        #expect(target(60, 60) == nil)
        #expect(target(59.94, 60) == nil)
        #expect(target(50, 60) == nil) // The user selected a lower rate.
        #expect(target(47.95, 60, true) == 60) // A milder step after "Lowest rate".
        #expect(target(120, Restriction.lowestRate) == 47.95)
        #expect(target(48, Restriction.lowestRate) == nil)
        #expect(target(60, Restriction.lowestRate, false, [60]) == nil)
        #expect(target(0, Restriction.lowestRate, false, [0]) == nil)
        #expect(target(144, 60, false, [144, 75]) == nil) // No rate of 60 Hz or less.
    }

    @Test func theTint() {
        let ramp: [CGGammaValue] = [0, 0.5, 1]
        let table = DisplayTint.Table(red: ramp, green: ramp, blue: ramp)
        #expect(DisplayTint.tinted(table, brightness: nil, warmth: nil) == table)
        #expect(DisplayTint.tinted(table, brightness: 50, warmth: nil).red == [0, 0.25, 0.5])
        let warm = DisplayTint.tinted(table, brightness: nil, warmth: 100)
        #expect(warm.red == ramp)
        #expect(warm.blue.last! < warm.green.last!)
        #expect(!warm.isSame(as: table))
        #expect(DisplayTint.tinted(table, brightness: 99, warmth: nil).isSame(as: table))
    }

    @Test func theBackupStaysAfterACrashAndIsDeletedAfterTheRevert() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "restrictions.json")
        let first = RestrictionBackup(file: file)
        first.values.colorFilter = .init(isOn: true, type: 2)
        first.values.volumes["Speaker"] = .init(original: 0.8, limited: 0.5)
        let second = RestrictionBackup(file: file)
        #expect(second.values == first.values)
        second.values.colorFilter = nil
        second.values.volumes = [:]
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}
