import CoreGraphics
import Foundation
import Testing
import PoorRichardCore
@testable import PoorRichardApp

@MainActor @Suite struct AppLimitTests {
    private func bench(_ steps: [WindDownStep], _ selected: [String] = ["game"]) throws -> Bench {
        var settings = RuleSettings()
        settings.windDownSteps = steps
        settings.limitedApps = selected
        return try Bench(settings: settings)
    }

    /// Runs the app second by second.
    private func pass(_ bench: Bench, _ seconds: Int) {
        for _ in 0..<seconds {
            bench.time.now += 1
            bench.model.update()
        }
    }

    // The acceptance test of Phase 6, without the real effects. The names of the events are from the example night in the plan.
    @Test func theExampleNight() throws {
        let bench = try Bench()
        let model = bench.model!
        var plan: NetworkPlan { model.engine.networkPlan }
        bench.go(1, 20, 29)
        #expect(model.phase == .open)
        #expect(bench.restrictions.levels.isEmpty)
        bench.go(1, 20, 30)
        #expect(model.phase == .windDown)
        #expect(bench.restrictions.levels == [.grayscale: 1, .brightness: 60])
        #expect(plan.isEmpty)
        bench.go(1, 20, 45)
        #expect(plan.speed == 2 && plan.blockedHosts.contains("www.netflix.com") && !plan.blockedHosts.contains("reddit.com"))
        bench.apps.use("mail")
        #expect(bench.apps.running.map(\.id) == ["mail"])
        bench.go(1, 21)
        #expect(bench.restrictions.levels[.scrollSpeed] == 50)
        bench.apps.use("safari")
        #expect(bench.apps.running.map(\.id) == ["mail"])
        #expect(model.appLimits.waits.map(\.end) == [nov(1, 21).addingTimeInterval(30)])
        pass(bench, 30)
        #expect(bench.apps.running.map(\.id) == ["mail", "safari"])
        bench.go(1, 21, 15)
        #expect(model.showsSaveNotice && model.interruption != nil)
        bench.go(1, 21, 20)
        #expect(model.interruption != nil)
        bench.go(1, 21, 30)
        #expect(bench.lock.isShowing)
        #expect(model.engine.borrowWaitSeconds != nil)
        #expect(plan.speed == 2) // Also during the lock.
        bench.go(1, 22, 30)
        #expect(model.engine.borrowWaitSeconds == nil)
        bench.go(2, 6, 30)
        #expect(!bench.lock.isShowing && model.morningPanel != nil)
        #expect(bench.restrictions.levels.isEmpty && plan.isEmpty)
        bench.go(2, 7)
        #expect(model.canEditSettings)
        #expect(bench.apps.running.map(\.id) == ["mail", "safari"])
    }

    // MARK: Launch delay

    @Test func anAppOpensAfterTheWait() throws {
        let bench = try bench([WindDownStep(.launchDelay, minutesBefore: 60, level: 20)])
        var changes = 0
        bench.model.appLimits.onChange = { changes += 1 }
        bench.apps.use("mail")
        #expect(bench.apps.log == []) // In the day, nothing happens.
        bench.go(1, 20, 30)
        bench.apps.use("safari")
        #expect(bench.apps.log == ["stop safari"])
        #expect(changes == 1)
        pass(bench, 10)
        bench.apps.use("safari") // A second click does not start the wait again.
        #expect(bench.model.appLimits.waits.count == 1)
        pass(bench, 10)
        #expect(bench.apps.log == ["stop safari", "stop safari", "open safari"])
        #expect(bench.apps.front?.id == "safari")
        #expect(bench.model.appLimits.waits.isEmpty)
        bench.apps.use("mail") // It was open before.
        #expect(bench.apps.front?.id == "mail")
        bench.apps.quit(bench.apps.running.last!)
        bench.apps.use("safari") // A new start has a new wait.
        #expect(bench.model.appLimits.waits.count == 1)
        bench.model.appLimits.cancelWait("safari")
        pass(bench, 30)
        #expect(!bench.apps.running.contains { $0.id == "safari" })
    }

    @Test func aWaitEndsAtWakeTime() throws {
        let bench = try bench([WindDownStep(.launchDelay, minutesBefore: 60, level: 120)])
        bench.go(2, 6, 29)
        bench.apps.use("safari")
        bench.go(2, 6, 30)
        #expect(bench.apps.log == ["stop safari", "open safari"])
        #expect(bench.model.appLimits.waits.isEmpty)
    }

    // MARK: Block

    @Test func aBlockedAppDoesNotOpen() throws {
        let bench = try bench([WindDownStep(.blockApps, minutesBefore: 60), WindDownStep(.launchDelay, minutesBefore: 60, level: 10)], ["game", "chat"])
        bench.apps.use("game")
        bench.go(1, 20, 30)
        #expect(bench.apps.running.map(\.id) == ["game"]) // An open app stays open.
        bench.apps.use("chat")
        #expect(bench.apps.running.map(\.id) == ["game"])
        #expect(bench.model.appLimits.notice == .blocked("Chat"))
        #expect(bench.model.appLimits.waits.isEmpty)
        pass(bench, 10)
        #expect(bench.model.appLimits.notice == nil)
        bench.go(2, 6, 30)
        bench.apps.use("chat")
        #expect(bench.apps.running.count == 2)
    }

    @Test func aBlockThatStartsDuringTheWait() throws {
        let bench = try bench([WindDownStep(.launchDelay, minutesBefore: 60, level: 120), WindDownStep(.blockApps, minutesBefore: 55)])
        bench.go(1, 20, 34)
        bench.apps.use("game")
        pass(bench, 120)
        #expect(bench.model.appLimits.notice == .blocked("Game"))
        #expect(bench.apps.running.isEmpty)
    }

    // MARK: Session limit

    @Test func aSelectedAppQuitsAfterItsMinutes() throws {
        let bench = try bench([WindDownStep(.sessionLimit, minutesBefore: 60, level: 5)])
        bench.apps.use("game")
        bench.go(1, 20, 30)
        pass(bench, 180)
        bench.apps.use("mail") // The time in the background does not count.
        pass(bench, 300)
        #expect(bench.model.appLimits.notice == nil)
        bench.apps.use("game")
        bench.session.isUserPresent = false
        pass(bench, 300) // The display is off.
        bench.session.isUserPresent = true
        pass(bench, 59)
        #expect(bench.model.appLimits.notice == nil)
        pass(bench, 2)
        #expect(bench.model.appLimits.notice == .closing(["Game"], bench.time.now.addingTimeInterval(59)) || bench.model.appLimits.notice == .closing(["Game"], bench.time.now.addingTimeInterval(60)))
        #expect(bench.apps.log == [])
        pass(bench, 60)
        #expect(bench.apps.log == ["quit game"])
        #expect(bench.model.appLimits.notice == .timeUsed("Game"))
        bench.apps.use("game")
        #expect(bench.apps.running.map(\.id) == ["mail"])

        try bench.restart() // A restart of Poor Richard does not give new minutes.
        bench.apps.use("game")
        #expect(bench.apps.running.map(\.id) == ["mail"])
        bench.go(2, 20, 30) // The next night does.
        bench.apps.use("game")
        #expect(bench.apps.running.map(\.id) == ["mail", "game"])
    }

    @Test func anAppWithASaveDialogGetsTime() throws {
        let bench = try bench([WindDownStep(.sessionLimit, minutesBefore: 60, level: 5)])
        bench.apps.stubborn = ["game"]
        bench.apps.use("game")
        bench.go(1, 20, 30)
        pass(bench, 330)
        #expect(bench.apps.log == ["quit game"])
        pass(bench, 40)
        #expect(bench.apps.log == ["quit game", "quit game"])
    }

    @Test func aLongSleepDoesNotUseTheMinutes() throws {
        let bench = try bench([WindDownStep(.sessionLimit, minutesBefore: 60, level: 30)])
        bench.apps.use("game")
        bench.go(1, 20, 30)
        bench.go(1, 21, 10)
        #expect(bench.apps.log == [])
    }

    // MARK: Quit with a warning

    @Test func selectedAppsQuitFiveMinutesAfterTheWarning() throws {
        let bench = try bench([WindDownStep(.quitApps, minutesBefore: 30)], ["game", "chat"])
        for app in ["game", "chat", "mail"] { bench.apps.use(app) }
        bench.apps.stubborn = ["chat"]
        bench.go(1, 21)
        #expect(bench.model.appLimits.notice == .closing(["Game", "Chat"], nov(1, 21, 5)))
        bench.model.appLimits.closeNotice() // "OK" does not stop it.
        pass(bench, 299)
        #expect(bench.apps.log == [])
        pass(bench, 1)
        #expect(bench.apps.log == ["quit game", "quit chat"])
        #expect(bench.apps.running.map(\.id) == ["chat", "mail"])
        pass(bench, 60)
        #expect(bench.model.appLimits.notice == .closing(["Chat"], nov(1, 21, 11))) // A new warning, because it is still open.
    }

    @Test func noWarningWithoutAnOpenApp() throws {
        let bench = try bench([WindDownStep(.quitApps, minutesBefore: 30)])
        bench.apps.use("mail")
        bench.go(1, 21, 10)
        #expect(bench.model.appLimits.notice == nil)
        bench.apps.use("game")
        pass(bench, 1)
        #expect(bench.model.appLimits.notice != nil)
    }

    // MARK: One app at a time

    @Test func otherAppsHide() throws {
        let bench = try bench([WindDownStep(.singleApp, minutesBefore: 30)])
        for app in ["mail", "safari", "game"] { bench.apps.use(app) }
        #expect(bench.apps.log == [])
        bench.go(1, 21)
        #expect(bench.apps.log == ["hide mail", "hide safari"])
        bench.apps.log = []
        pass(bench, 5)
        #expect(bench.apps.log == [])
        bench.apps.use("mail")
        #expect(bench.apps.log == ["hide safari", "hide game"])
        bench.apps.log = []
        bench.go(2, 6, 30)
        #expect(Set(bench.apps.log) == ["unhide safari", "unhide game"])
    }

    @Test func hiddenAppsComeBackAfterAnEndAndAfterACrash() throws {
        let bench = try bench([WindDownStep(.singleApp, minutesBefore: 30)])
        for app in ["mail", "safari", "game"] { bench.apps.use(app) }
        bench.apps.hidden = ["mail"] // The user hid this one.
        bench.go(1, 21)
        #expect(bench.apps.hidden == ["mail", "safari"])
        bench.model.revert()
        #expect(bench.apps.hidden == ["mail"])
        pass(bench, 1)
        bench.apps.use("game")
        #expect(bench.apps.hidden == ["mail", "safari"])
        pass(bench, 1) // The save.
        bench.time.now = nov(2, 12)
        try bench.restart()
        #expect(bench.apps.hidden == ["mail"])
        #expect(bench.userStore.data.hiddenApps == nil)
    }

    @Test func appsThatMustStay() {
        #expect(!WorkspaceApps.canLimit("com.apple.finder", path: "/System/Library/CoreServices/Finder.app"))
        #expect(!WorkspaceApps.canLimit("com.apple.archiveutility", path: "/System/Library/CoreServices/Applications/Archive Utility.app"))
        #expect(!WorkspaceApps.canLimit("com.apple.FaceTime", path: "/System/Applications/FaceTime.app"))
        #expect(WorkspaceApps.canLimit("com.apple.Safari", path: "/Applications/Safari.app"))
        #expect(WorkspaceApps.canLimit("com.apple.Chess", path: "/System/Applications/Chess.app"))
    }

    @Test func texts() {
        let text = Phrases(timeZone: tokyo, locale: Locale(identifier: "en_GB"))
        #expect(text.title(.closing(["Mail", "Chess"], nov(1, 21, 5))) == "2 apps quit soon")
        #expect(text.detail(.closing(["Mail", "Chess"], nov(1, 21, 5)), now: nov(1, 21, 1), wakeTime: nov(2, 6, 30)) == "Mail, Chess. Save your work in the next 4:00.")
        #expect(text.detail(.blocked("Chess"), now: nov(1, 21), wakeTime: nov(2, 6, 30)) == "You can open it again at \(text.clock(nov(2, 6, 30))).")
    }
}

@Suite struct ScrollTests {
    private func event(_ lines: Int32) throws -> CGEvent {
        try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0))
    }

    @Test func theDistanceIsSmaller() throws {
        var scaler = ScrollScaler()
        let event = try event(10)
        let points = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), exact = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        scaler.scale(event, by: 0.5)
        #expect(event.getIntegerValueField(.scrollWheelEventDeltaAxis1) == 5)
        #expect(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == points / 2)
        #expect(abs(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) - exact / 2) < 0.01)
    }

    @Test func singleStepsOfAWheelAreNotLost() throws {
        var scaler = ScrollScaler()
        let total = try (0..<10).reduce(Int64(0)) { sum, _ in
            let event = try event(-1)
            scaler.scale(event, by: 0.3)
            return sum + event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        }
        #expect(total == -3 || total == -2) // Rounding can keep the last part for the next step.
        let back = try event(1)
        scaler.scale(back, by: 1)
        #expect(back.getIntegerValueField(.scrollWheelEventDeltaAxis1) == 1) // No rest from the other direction.
    }
}
