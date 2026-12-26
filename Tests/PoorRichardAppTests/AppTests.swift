import Foundation
import Testing
import PoorRichardCore
import PoorRichardStore
import PoorRichardTestSupport
@testable import PoorRichardApp

let tokyo = TimeZone(identifier: "Asia/Tokyo")!

func nov(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = tokyo
    return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

final class MemoryStore: StateStore, @unchecked Sendable {
    var state: AppState?
    var saves = 0
    func load() throws -> AppState? { state }
    func save(_ state: AppState) throws { self.state = state; saves += 1 }
}

final class MemoryUserStore: UserDataStore, @unchecked Sendable {
    var data = UserData()
    func load() -> UserData { data }
    func save(_ data: UserData) throws { self.data = data }
}

@MainActor final class FakeLock: LockPresenting {
    var isShowing = false
    func show() { isShowing = true }
    func hide() { isShowing = false }
}

@MainActor final class FakeDisplays: DisplaySleeping {
    var sleeps = 0
    func sleepDisplays() { sleeps += 1 }
}

@MainActor final class FakeSession: SessionReading { var isUserPresent = true }

/// The app without windows. It starts on November 1, 2026, at noon.
@MainActor final class Bench {
    let time = FakeTime(now: nov(1, 12), timeZone: tokyo)
    let store = MemoryStore(), userStore = MemoryUserStore()
    let lock = FakeLock(), displays = FakeDisplays(), session = FakeSession()
    var model: AppModel!

    init(settings: RuleSettings = RuleSettings()) throws {
        store.state = AppState(settings: settings, installedAt: time.now, timeZone: tokyo)
        try restart()
    }

    /// Simulates a crash and a new start: only the stores survive.
    func restart() throws {
        lock.isShowing = false
        model = try AppModel(time: time, store: store, userStore: userStore, displays: displays, session: session, pause: { _ in })
        model.lock = lock
        model.update()
    }

    func go(_ day: Int, _ hour: Int, _ minute: Int = 0) {
        time.now = nov(day, hour, minute)
        model.update()
    }

    /// Lets the "Good night" task finish.
    func settle() async { for _ in 0..<20 { await Task.yield() } }
}

@MainActor @Suite struct NightFlowTests {
    // The acceptance test of Phase 2.
    @Test func aFullNight() async throws {
        var settings = RuleSettings()
        settings.checklist = ["Teeth", "Alarm set"]
        let bench = try Bench(settings: settings)
        #expect(!bench.lock.isShowing)
        bench.go(1, 20, 30)
        #expect(bench.model.phase == .windDown)
        #expect(!bench.lock.isShowing)

        bench.go(1, 21, 30)
        #expect(bench.lock.isShowing)
        bench.model.lockPanel = .note
        bench.model.note = "Call the dentist"
        bench.model.lockPanel = .none

        bench.go(1, 22, 4)
        bench.model.openCheckIn()
        #expect(bench.model.lockPanel == .checkIn)
        bench.model.confirmCheckIn(checkedItems: ["Teeth"])
        #expect(bench.model.lockPanel == .goodNight)
        await bench.settle()
        #expect(bench.displays.sleeps == 1)
        #expect(bench.model.lockPanel == .none)
        #expect(bench.lock.isShowing)

        bench.go(1, 23, 40)
        bench.model.record(.userWake)
        bench.go(2, 6, 29)
        #expect(bench.lock.isShowing)
        bench.session.isUserPresent = false
        bench.go(2, 6, 30)
        #expect(!bench.lock.isShowing)
        #expect(bench.model.morningPanel == nil) // The user is not at the Mac yet.

        bench.session.isUserPresent = true
        bench.go(2, 7, 15)
        let night = try #require(bench.model.morningPanel)
        #expect(bench.model.userData.noteBook.text(for: night.day) == "Call the dentist")
        #expect(night.checkIn?.checkedItems == ["Teeth"])
        let text = Phrases(timeZone: tokyo, locale: Locale(identifier: "en_GB"))
        #expect(text.checkInResult(night) == "In bed by 22:04 — on time")
        #expect(text.wakes(night) == "Mac woken at 23:40")
        bench.model.closeMorningPanel()
        #expect(bench.model.morningPanel == nil)
        bench.go(2, 7, 16)
        #expect(bench.model.morningPanel == nil)
        try bench.restart() // The panel shows one time, also after a restart.
        #expect(bench.model.morningPanel == nil)
    }

    @Test func aLateCheckInAndNoCheckIn() throws {
        let text = Phrases(timeZone: tokyo, locale: Locale(identifier: "en_GB"))
        let bench = try Bench()
        bench.go(1, 23, 10)
        bench.model.openCheckIn()
        bench.model.confirmCheckIn(checkedItems: [])
        bench.go(2, 8)
        #expect(text.checkInResult(try #require(bench.model.morningPanel)) == "Checked in 23:10 — 40 minutes late")
        bench.model.closeMorningPanel()
        bench.go(2, 22)
        bench.go(3, 8)
        #expect(text.checkInResult(try #require(bench.model.morningPanel)) == "No check-in")
        #expect(bench.model.engine.state.debt == 0)
    }

    @Test func goingToBedEarly() throws {
        let bench = try Bench()
        bench.model.goToBedEarly() // In the day, this has no effect.
        #expect(!bench.lock.isShowing)
        bench.go(1, 20, 30)
        bench.model.goToBedEarly()
        #expect(bench.lock.isShowing)
        #expect(bench.model.lockPanel == .checkIn)
        bench.model.confirmCheckIn(checkedItems: [])
        #expect(bench.model.phase == .locked(.checkedIn))
    }

    @Test func theLockSurvivesARestart() throws {
        let bench = try Bench()
        bench.go(1, 21, 45)
        bench.model.note = "Half a note"
        bench.model.update()
        try bench.restart()
        #expect(bench.lock.isShowing)
        #expect(bench.model.note == "Half a note")
        bench.model.openCheckIn()
        bench.model.confirmCheckIn(checkedItems: [])
        try bench.restart()
        #expect(bench.model.phase == .locked(.checkedIn))
    }

    @Test func wakeTimeClosesAnOpenPanel() throws {
        let bench = try Bench()
        bench.go(2, 6, 29)
        bench.model.openCheckIn()
        bench.go(2, 6, 30)
        #expect(bench.model.lockPanel == .none)
        #expect(!bench.lock.isShowing)
    }

    @Test func theNoteIsClosedInTheDayAndSavedOnlyWhenItChanges() throws {
        let bench = try Bench()
        bench.model.note = "Too early"
        #expect(bench.model.note.isEmpty)
        bench.go(1, 20, 30)
        let saves = bench.store.saves
        bench.go(1, 20, 31)
        bench.go(1, 20, 32)
        #expect(bench.store.saves == saves) // No disk write each second.
    }

    @Test func aDamagedStateStopsTheApp() {
        struct Damaged: StateStore {
            func load() throws -> AppState? { throw StateStoreError.damaged }
            func save(_ state: AppState) throws {}
        }
        #expect(throws: StateStoreError.damaged) {
            try AppModel(time: FakeTime(now: nov(1, 12), timeZone: tokyo), store: Damaged(), userStore: MemoryUserStore(),
                         displays: FakeDisplays(), session: FakeSession())
        }
    }
}

@MainActor @Suite struct SettingsFlowTests {
    @Test func aChangeInTheDayAppliesNow() throws {
        let bench = try Bench()
        bench.go(2, 12)
        var new = RuleSettings()
        new.lockTime = ClockTime(22, 0)
        #expect(bench.model.changeSettings(to: new).isEmpty)
        #expect(bench.model.engine.tonight.lockTime == nov(2, 22))
        #expect(bench.store.state?.settings == new)
    }

    @Test func aNewLockTimeInThePastDoesNotLockTheMacNow() throws {
        let bench = try Bench()
        bench.go(2, 17)
        var new = RuleSettings()
        new.lockTime = ClockTime(16, 0)
        new.bedtime = ClockTime(17, 0)
        #expect(bench.model.changeSettings(to: new).isEmpty)
        #expect(!bench.lock.isShowing)
        #expect(bench.model.engine.tonight.lockTime == nov(2, 21, 30))
        bench.go(3, 12)
        #expect(bench.model.engine.tonight.lockTime == nov(3, 16))
    }

    @Test func problemsAreReturnedAndNothingChanges() throws {
        let bench = try Bench()
        var bad = RuleSettings()
        bad.bedtime = ClockTime(21, 0)
        #expect(bench.model.changeSettings(to: bad) == [.bedtimeNotAfterLockTime])
        #expect(bench.model.engine.newestSettings == RuleSettings())
    }
}

@Suite struct WakeFactsTests {
    // The values are from the feasibility tests.
    @Test func aKeyWakeAndALidWakeAreFromAUser() {
        #expect(WakeFacts(wakeType: "HID Activity", wakeReason: "smc.sysState.Wake trackpadkeyboard", idleSeconds: 9.4, awakeSeconds: 0).isUser)
        #expect(WakeFacts(wakeType: "UserActivity Assertion", wakeReason: "smc.sysState.Wake lid", idleSeconds: 900, awakeSeconds: 0).isUser)
    }

    @Test func aTimerWakeIsNotFromAUserUntilThereIsInput() {
        #expect(!WakeFacts(wakeType: "UserActivity Assertion", wakeReason: "rtc", idleSeconds: 31.7, awakeSeconds: 0).isUser)
        #expect(!WakeFacts(wakeType: "", wakeReason: "", idleSeconds: 36.7, awakeSeconds: 5).isUser)
        #expect(WakeFacts(wakeType: "", wakeReason: "", idleSeconds: 0.2, awakeSeconds: 5).isUser)
    }
}

@Suite struct DisplayWakeFactsTests {
    @Test func onlyRealInputAfterAMinuteOfDarknessCounts() {
        #expect(DisplayWakeFacts(idleSeconds: 0.3, darkSeconds: 600, secondsSinceWake: .infinity).isUser)
        #expect(!DisplayWakeFacts(idleSeconds: 605, darkSeconds: 600, secondsSinceWake: .infinity).isUser) // A notification.
        #expect(!DisplayWakeFacts(idleSeconds: 0.3, darkSeconds: 8, secondsSinceWake: .infinity).isUser) // Directly after the check-in.
        #expect(!DisplayWakeFacts(idleSeconds: 0.3, darkSeconds: 600, secondsSinceWake: 1).isUser) // The Mac wake is already recorded.
    }
}

@Suite struct PhrasesTests {
    let text = Phrases(timeZone: tokyo, locale: Locale(identifier: "en_GB"))

    @Test func countdownRoundsUp() {
        #expect(text.countdown(from: nov(1, 20, 48), to: nov(1, 21, 30)) == "0:42")
        #expect(text.countdown(from: nov(1, 20, 48).addingTimeInterval(1), to: nov(1, 21, 30)) == "0:42")
        #expect(text.countdown(from: nov(1, 12), to: nov(1, 21, 30)) == "9:30")
        #expect(text.countdown(from: nov(1, 22), to: nov(1, 21, 30)) == "0:00")
    }
}

@Suite struct EscapeHatchTests {
    /// All DEBUG-only code must be inside `#if DEBUG`. `make release` also checks the finished binary.
    @Test func theEscapeHatchIsNotInReleaseBuilds() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(files.count > 20)
        var uses = 0
        for file in files {
            var conditions: [Bool] = [] // True for each `#if DEBUG` branch around the current line.
            for (number, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                let code = line.trimmingCharacters(in: .whitespaces)
                if code.hasPrefix("#if") { conditions.append(code == "#if DEBUG") }
                else if code.hasPrefix("#else") { conditions[conditions.count - 1] = false }
                else if code.hasPrefix("#endif") { conditions.removeLast() }
                else if !code.hasPrefix("//"), ["EscapeHatch", "poorrichard-unlock", "ScaledTime", "FakeTime", "DebugControls", "DebugOptions"].contains(where: code.contains) {
                    uses += 1
                    #expect(conditions.contains(true), "\(file.lastPathComponent):\(number + 1) uses DEBUG code in a release build")
                }
            }
        }
        #expect(uses > 5)
    }
}
