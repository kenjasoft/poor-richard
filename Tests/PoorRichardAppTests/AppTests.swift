import Foundation
import Testing
import PoorRichardContent
import PoorRichardCore
import PoorRichardStore
import PoorRichardSystem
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

@MainActor final class FakeMedia: MediaPausing {
    var pauses = 0
    func pause() { pauses += 1 }
}

@MainActor final class FakeSession: SessionReading { var isUserPresent = true, isActive = true }

@MainActor final class FakeRestrictions: RestrictionApplying {
    var levels: [Restriction: Int] = [:]
    func update(_ levels: [Restriction: Int]) { self.levels = levels }
    func isAvailable(_ restriction: Restriction) -> Bool { true }
}

@MainActor final class FakeApps: AppControlling {
    var onLaunch: (AppInfo) -> Void = { _ in }
    var onActivate: (AppInfo) -> Void = { _ in }
    var running: [AppInfo] = []
    var front: AppInfo?
    var log: [String] = []
    /// Apps that show a save dialog and stay open.
    var stubborn: Set<String> = []
    private var lastPID: pid_t = 100

    /// The user opens an app, or selects it if it is already open.
    func use(_ id: String) {
        if let app = running.first(where: { $0.id == id }) {
            front = app
            onActivate(app)
        } else {
            lastPID += 1
            let app = AppInfo(id: id, name: id.capitalized, pid: lastPID)
            running.append(app)
            front = app
            onLaunch(app)
            if running.contains(app) { onActivate(app) }
        }
    }

    private func remove(_ app: AppInfo) {
        running.removeAll { $0 == app }
        if front == app { front = nil }
    }

    func quit(_ app: AppInfo) { log.append("quit \(app.id)"); if !stubborn.contains(app.id) { remove(app) } }
    func quitNewApp(_ app: AppInfo) { log.append("stop \(app.id)"); remove(app) }
    func open(_ id: String) { log.append("open \(id)"); use(id) }
    var hidden: Set<String> = []
    func hide(_ app: AppInfo) -> Bool { log.append("hide \(app.id)"); return hidden.insert(app.id).inserted }
    func unhide(_ app: AppInfo) { log.append("unhide \(app.id)"); hidden.remove(app.id) }
}

extension FakeWeb: ContentLoading {
    public func data(from url: URL) async throws -> Data {
        guard let data = try answer(url) else { throw ContentError.status(404) }
        return data
    }
}

@MainActor final class FakeWallpaper: WallpaperChanging {
    var picture: URL?
    func update(_ picture: URL?) { self.picture = picture }
}

/// The app without windows. It starts on November 1, 2026, at noon.
@MainActor final class Bench {
    let time = FakeTime(now: nov(1, 12), timeZone: tokyo)
    let store = MemoryStore(), userStore = MemoryUserStore()
    let lock = FakeLock(), displays = FakeDisplays(), session = FakeSession(), restrictions = FakeRestrictions(), apps = FakeApps()
    let web = FakeWeb(), wallpaper = FakeWallpaper(), media = FakeMedia()
    let cards = FileManager.default.temporaryDirectory.appending(path: "bench-\(UUID())")
    static let content = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Content").standardizedFileURL
    var model: AppModel!

    init(settings: RuleSettings = RuleSettings(), needsSetup: Bool = false) throws {
        store.state = AppState(settings: settings, installedAt: time.now, timeZone: tokyo, needsSetup: needsSetup)
        try restart()
    }

    /// Simulates a crash and a new start: only the stores survive.
    func restart() throws {
        lock.isShowing = false
        model = try AppModel(time: time, store: store, userStore: userStore, displays: displays, session: session, apps: apps,
                             deck: CardDeck(content: Self.content, loader: web, folder: cards), pause: { _ in })
        model.lock = lock
        model.wallpaper = wallpaper
        model.media = media
        model.restrictions = restrictions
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
        #expect(text.wakes(night) == "The Mac was used again at 23:40")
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
        #expect(text.checkInResult(try #require(bench.model.morningPanel)) == "Went to bed at 23:10 — 40 minutes late")
        bench.model.closeMorningPanel()
        bench.go(2, 22)
        bench.go(3, 8)
        #expect(text.checkInResult(try #require(bench.model.morningPanel)) == "You did not confirm that you went to bed")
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

    @Test func aPanelThatStaysOpenDoesNotHideTheNextNight() throws {
        let bench = try Bench()
        bench.go(1, 21, 30)
        bench.go(2, 8)
        #expect(bench.model.morningPanel?.day.day == 1)
        bench.go(2, 20, 30)
        #expect(bench.model.morningPanel == nil)
        bench.go(3, 8)
        #expect(bench.model.morningPanel?.day.day == 2)
    }

    @Test func aDamagedStateStopsTheApp() {
        struct Damaged: StateStore {
            func load() throws -> AppState? { throw StateStoreError.damaged }
            func save(_ state: AppState) throws {}
        }
        #expect(throws: StateStoreError.damaged) {
            try AppModel(time: FakeTime(now: nov(1, 12), timeZone: tokyo), store: Damaged(), userStore: MemoryUserStore(),
                         displays: FakeDisplays(), session: FakeSession(), apps: FakeApps(), deck: CardDeck(content: nil, loader: FakeWeb(), folder: FileManager.default.temporaryDirectory))
        }
    }
}

let reason = "I must finish the tax form"

@MainActor @Suite struct BorrowFlowTests {
    /// Waits, gives the reason, and starts the session.
    private func open(_ bench: Bench) throws {
        let wait = try #require(bench.model.pendingWait)
        bench.time.now = wait.end
        bench.model.update()
        bench.model.startSession(reason: reason)
        #expect(bench.model.activeSession != nil)
        #expect(!bench.lock.isShowing)
        #expect(bench.model.lockPanel == .none)
    }

    private func advance(_ bench: Bench, minutes: Double) {
        bench.time.now += minutes * 60
        bench.model.update()
    }

    @Test func aBlockFromTheRequestToTheLock() throws {
        let bench = try Bench()
        bench.go(1, 21, 30)
        bench.model.requestBorrow()
        #expect(bench.model.lockPanel == .borrow)
        bench.model.startSession(reason: reason) // The wait is not over.
        #expect(bench.model.activeSession == nil)
        #expect(bench.model.lockPanel == .borrow)
        bench.go(1, 21, 31)
        bench.model.startSession(reason: "Because")
        #expect(bench.model.activeSession == nil)
        try open(bench)
        #expect(bench.store.state?.openNight?.borrowBlocks.count == 1) // The start is on the disk immediately.
        advance(bench, minutes: 14.9)
        #expect(!bench.lock.isShowing)
        advance(bench, minutes: 0.1)
        #expect(bench.lock.isShowing)
        #expect(bench.model.engine.state.debt == 45)
    }

    @Test(arguments: [(7.0, 21), (2.0, 15)]) func endNowChargesTheUsedMinutes(used: Double, debt: Int) throws {
        let bench = try Bench()
        bench.go(1, 21, 30)
        bench.model.requestBorrow()
        try open(bench)
        advance(bench, minutes: used)
        bench.model.endSession()
        #expect(bench.lock.isShowing)
        #expect(bench.model.engine.state.debt == debt)
    }

    @Test func goingToBedEndsTheBlockAndOpensTheCheckIn() throws {
        let bench = try Bench()
        bench.go(1, 21, 30)
        bench.model.requestBorrow()
        try open(bench)
        advance(bench, minutes: 6)
        bench.model.endSessionAndGoToBed()
        #expect(bench.lock.isShowing)
        #expect(bench.model.lockPanel == .checkIn)
        #expect(bench.model.engine.state.debt == 18)
        bench.model.confirmCheckIn(checkedItems: [])
        #expect(bench.model.phase == .locked(.checkedIn))
    }

    @Test func cancelCostsNothing() throws {
        let bench = try Bench()
        bench.go(1, 21, 30)
        bench.model.requestBorrow()
        bench.model.cancelWait()
        #expect(bench.model.lockPanel == .none)
        #expect(bench.model.pendingWait == nil)
        #expect(bench.model.engine.state.debt == 0)
        #expect(bench.model.engine.borrowWaitSeconds == 60) // The next wait is still the first one.
    }

    @Test func bedtimeClosesTheReasonField() throws {
        let bench = try Bench()
        bench.go(1, 22, 28)
        bench.model.requestBorrow()
        bench.go(1, 22, 29)
        #expect(bench.model.lockPanel == .borrow)
        bench.go(1, 22, 30)
        #expect(bench.model.lockPanel == .none)
        #expect(bench.model.pendingWait == nil)
        #expect(bench.model.engine.borrowWaitSeconds == nil)
        bench.model.requestBorrow()
        #expect(bench.model.lockPanel == .none)
    }

    @Test func theBorrowLinkGoesAwayWhenTheWaitCannotEndBeforeBedtime() throws {
        let bench = try Bench()
        bench.go(1, 22, 29)
        #expect(bench.model.engine.borrowWaitSeconds == nil)
    }

    @Test func aRestartDuringTheWaitKeepsTheWait() throws {
        let bench = try Bench()
        bench.go(1, 21, 30)
        bench.model.requestBorrow()
        try bench.restart()
        #expect(bench.model.lockPanel == .borrow)
        try open(bench)
    }

    @Test func aRestartDuringABlockChargesTheFullBlock() throws {
        let bench = try Bench()
        bench.go(1, 21, 30)
        bench.model.requestBorrow()
        try open(bench)
        advance(bench, minutes: 1)
        try bench.restart()
        #expect(bench.lock.isShowing)
        #expect(bench.model.engine.state.debt == 45)
    }

    @Test func anEmergencyAfterTheCheckIn() throws {
        let bench = try Bench()
        bench.go(1, 21, 30)
        bench.model.requestEmergency() // Not on a normal night before bedtime.
        #expect(bench.model.lockPanel == .none)
        bench.model.openCheckIn()
        bench.model.confirmCheckIn(checkedItems: [])
        bench.go(1, 23)
        bench.model.requestEmergency()
        #expect(bench.model.lockPanel == .emergency)
        try open(bench)
        #expect(bench.model.activeSession?.isEmergency == true)
        #expect(bench.model.engine.state.debt == 180)
        advance(bench, minutes: 15)
        #expect(bench.lock.isShowing)
        #expect(bench.model.engine.lockScreenOptions?.canUseEmergency == false)
    }
}

@MainActor @Suite struct WeekTests {
    // The acceptance test of Phase 3. The night dates are November 1 to 7, 2026.
    @Test func aWeek() throws {
        let bench = try Bench()
        let model = bench.model!
        let text = Phrases(timeZone: tokyo, locale: Locale(identifier: "en_GB"))
        func checkIn(_ day: Int, _ hour: Int, _ minute: Int) {
            bench.go(day, hour, minute)
            model.openCheckIn()
            model.confirmCheckIn(checkedItems: [])
        }
        func borrow(minutes: Int?) {
            model.requestBorrow()
            bench.time.now = model.pendingWait!.end
            model.startSession(reason: reason)
            bench.time.now += Double(minutes ?? 15) * 60
            if minutes != nil { model.endSession() } else { model.update() }
        }
        func status(_ day: Int) -> NightStatus? { model.engine.state.night(SleepDay(year: 2026, month: 11, day: day))?.status }

        checkIn(1, 22, 5) // Night 1: clean.
        bench.go(2, 8)
        #expect(text.ledger(model.morningPanel!, debt: 0, tonight: model.engine.tonight) == "The Mac locks at 21:30 tonight.")
        model.closeMorningPanel()

        bench.go(2, 21, 30) // Night 2: two full blocks.
        borrow(minutes: nil)
        borrow(minutes: nil)
        #expect(model.engine.state.debt == 90)
        checkIn(2, 22, 20)
        bench.go(3, 8)
        #expect(text.ledger(model.morningPanel!, debt: model.engine.state.debt, tonight: model.engine.tonight)
            == "You borrowed 30 minutes. You now owe 90 minutes. The Mac locks at 20:30 tonight.")
        #expect(text.events(model.morningPanel!).map(\.text) == ["21:31 — Borrowed 15 minutes", "21:48 — Borrowed 15 minutes", "In bed by 22:20 — on time"])
        #expect(text.events(model.morningPanel!)[0].detail == reason)
        model.closeMorningPanel()

        bench.go(3, 20, 30) // Night 3: a shift night with no borrowing and no check-in.
        #expect(bench.lock.isShowing)
        #expect(model.engine.tonight.bedtime == nov(3, 22, 30))
        model.requestBorrow()
        #expect(model.pendingWait == nil)
        bench.go(4, 8)
        #expect(model.engine.state.debt == 30)
        model.closeMorningPanel()

        bench.go(4, 20, 59) // Night 4: the rest of the debt, and a late check-in.
        #expect(!bench.lock.isShowing)
        bench.go(4, 21)
        #expect(bench.lock.isShowing)
        checkIn(4, 23, 10)
        bench.go(5, 8)
        #expect(model.engine.state.debt == 0)
        model.closeMorningPanel()

        bench.go(5, 19) // Night 5: the Mac sleeps from 19:00 until the morning.
        model.record(.sleep)
        bench.time.now = nov(6, 7, 30)
        model.record(.userWake)
        model.closeMorningPanel()

        bench.go(6, 21, 30) // Night 6: 7 minutes, then an emergency unlock after bedtime.
        borrow(minutes: 7)
        #expect(model.engine.state.debt == 21)
        bench.go(6, 23)
        model.requestEmergency()
        bench.time.now = model.pendingWait!.end
        model.startSession(reason: reason)
        #expect(model.engine.state.debt == 201)
        bench.go(7, 8)
        model.closeMorningPanel()
        #expect(model.engine.tonight.lockTime == nov(7, 20, 30))

        #expect((1...6).map { status($0).map(text.result) } == [
            "Successful night", "Borrowed 30 minutes", "Bedtime not confirmed", "40 minutes late to bed", "The Mac was off or asleep", "Emergency unlock. Bedtime not confirmed",
        ])
        #expect((1...6).map { status($0).map(NightMark.init) } == [.clean, .missedByMac, .missedByBed, .missedByBed, .away, .missedByMac])
        let summary = MonthSummary(year: 2026, month: 11, nights: model.engine.state.nights)
        #expect(text.summary(summary) == "1 successful · 1 with borrowed time · 1 with an emergency unlock · 1 late to bed · 2 not confirmed · 1 without the Mac")
        #expect(text.accessibilityLabel(SleepDay(year: 2026, month: 11, day: 1), night: model.engine.state.nights[0], tonight: model.engine.tonight)
            == "Sunday 1 November. Successful night. Locked at 21:30. In bed at 22:05.")
    }
}

@MainActor @Suite struct SettingsFlowTests {
    private func settings(_ change: (inout RuleSettings) -> Void) -> RuleSettings {
        var new = RuleSettings()
        change(&new)
        return new
    }

    @Test func theSettingsOpenOnlyInTheMorningWindow() throws {
        let bench = try Bench()
        #expect(bench.model.canEditSettings) // The setup period.
        bench.go(1, 21, 30)
        #expect(bench.model.settingsOpenAt == nov(2, 7))
        bench.go(2, 6, 45)
        #expect(!bench.model.canEditSettings)
        #expect(bench.model.settingsOpenAt == nov(2, 7))
        bench.go(2, 7)
        #expect(bench.model.canEditSettings)
        #expect(bench.model.settingsOpenAt == nil)
        bench.go(2, 10)
        #expect(bench.model.settingsOpenAt == nov(3, 7))
        #expect(bench.model.changeSettings(to: settings { $0.lockTime = ClockTime(21, 0) }) == .settingsClosed)
        #expect(bench.model.engine.newestSettings == RuleSettings())
    }

    @Test func aLessStrictChangeDoesNotAffectTonight() throws {
        let bench = try Bench()
        bench.go(2, 8)
        let new = settings { $0.lockTime = ClockTime(22, 0); $0.interestRate = 4 }
        #expect(bench.model.changeSettings(to: new) == nil)
        #expect(bench.model.engine.tonight.lockTime == nov(2, 21, 30))
        #expect(bench.model.engine.state.settings.interestRate == 4) // Stricter, so it applies now.
        #expect(bench.store.state?.pending?.settings == new)
        bench.go(3, 12)
        #expect(bench.model.engine.tonight.lockTime == nov(3, 22))
    }

    @Test func theChecklistChangesInTheEvening() throws {
        let bench = try Bench()
        bench.go(2, 21)
        #expect(!bench.model.canEditSettings)
        bench.model.changeChecklist(to: ["Teeth"])
        #expect(bench.model.engine.newestSettings.checklist == ["Teeth"])
        #expect(bench.store.state?.settings.checklist == ["Teeth"])
    }

    @Test func problemsAreReturnedAndNothingChanges() throws {
        let bench = try Bench()
        #expect(bench.model.changeSettings(to: settings { $0.bedtime = ClockTime(21, 0) }) == .invalidSettings([.bedtimeNotAfterLockTime]))
        #expect(bench.model.engine.newestSettings == RuleSettings())
    }

    @Test func aPlannedLateNight() throws {
        let bench = try Bench()
        bench.go(2, 8)
        let plan = PlannedLateNight(day: SleepDay(year: 2026, month: 11, day: 6), lockTime: ClockTime(23, 0), bedtime: ClockTime(0, 0))
        #expect(bench.model.plan(plan) == nil)
        #expect(bench.model.plan(plan) == .planExists)
        bench.go(6, 12)
        #expect(bench.model.engine.tonight.isPlanned)
        #expect(bench.model.engine.tonight.lockTime == nov(6, 23))
        #expect(bench.model.cancelPlan(for: plan.day) == .settingsClosed)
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
                else if !code.hasPrefix("//"), ["EscapeHatch", "poorrichard-unlock", "ScaledTime", "FakeTime", "DebugControls", "DebugOptions", "FakeClockReader"].contains(where: code.contains) {
                    uses += 1
                    #expect(conditions.contains(true), "\(file.lastPathComponent):\(number + 1) uses DEBUG code in a release build")
                }
            }
        }
        #expect(uses > 5)
    }
}

@MainActor @Suite struct LockMomentTests {
    @Test func mediaPausesOneTimeAtEachLock() throws {
        let bench = try Bench()
        bench.go(1, 21, 29)
        #expect(bench.media.pauses == 0)
        bench.go(1, 21, 30)
        #expect(bench.media.pauses == 1)
        bench.go(1, 21, 31) // The user can start the music again with the keyboard.
        #expect(bench.media.pauses == 1)

        bench.model.requestBorrow()
        bench.time.now = try #require(bench.model.pendingWait).end
        bench.model.startSession(reason: "I must send one more file")
        #expect(!bench.lock.isShowing)
        #expect(bench.media.pauses == 1)
        bench.model.endSession()
        #expect(bench.lock.isShowing)
        #expect(bench.media.pauses == 2)
    }

    @Test func mediaPausesIfTheUserGoesToBedEarly() throws {
        let bench = try Bench()
        bench.go(1, 21, 0)
        bench.model.goToBedEarly()
        #expect(bench.media.pauses == 1)
    }

    @Test func theCountdownShowsInTheLastMinute() throws {
        let bench = try Bench()
        bench.go(1, 21, 28)
        #expect(!bench.model.showsLockCountdown)
        bench.go(1, 21, 29)
        #expect(bench.model.showsLockCountdown)
        #expect(bench.model.text.timer(from: bench.model.now, to: bench.model.engine.tonight.lockTime) == "1:00")
        bench.time.now += 59
        bench.model.update()
        #expect(bench.model.showsLockCountdown)
        #expect(bench.model.text.timer(from: bench.model.now, to: bench.model.engine.tonight.lockTime) == "0:01")
        bench.go(1, 21, 30)
        #expect(!bench.model.showsLockCountdown)
        #expect(bench.lock.isShowing)
    }

    /// Without any step, the wind-down does nothing. The countdown still shows.
    @Test func theCountdownNeedsNoWindDownStep() throws {
        var settings = RuleSettings()
        settings.windDownSteps = []
        let bench = try Bench(settings: settings)
        bench.go(1, 21, 29)
        #expect(!bench.model.showsSaveNotice)
        #expect(bench.model.showsLockCountdown)
    }

    @Test func noCountdownBeforeTheSetup() throws {
        let bench = try Bench(needsSetup: true)
        bench.go(1, 21, 29)
        #expect(!bench.model.showsLockCountdown)
    }

    @Test func escapeTurnsTheDisplayOff() async throws {
        let bench = try Bench()
        bench.go(1, 21, 30)
        bench.model.escapeLockScreen()
        #expect(bench.displays.sleeps == 1)
        #expect(bench.lock.isShowing)
        for panel in [AppModel.LockPanel.note, .checkIn] { // Here, Escape closes the card.
            bench.model.lockPanel = panel
            bench.model.escapeLockScreen()
            #expect(bench.model.lockPanel == .none)
        }
        bench.model.requestBorrow()
        #expect(bench.model.lockPanel == .borrow)
        bench.model.escapeLockScreen()
        #expect(bench.model.lockPanel == .none)
        #expect(bench.model.pendingWait == nil)
        #expect(bench.displays.sleeps == 1)

        bench.model.openCheckIn()
        bench.model.confirmCheckIn(checkedItems: [])
        bench.model.escapeLockScreen() // During "Good night".
        await bench.settle()
        #expect(bench.displays.sleeps == 2)
    }
}
