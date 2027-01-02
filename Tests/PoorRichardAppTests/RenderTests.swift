import AppKit
import SwiftUI
import Testing
import PoorRichardContent
import PoorRichardCore
import PoorRichardStore
import PoorRichardTestSupport
@testable import PoorRichardApp

/// Draws the views into PNG files. Use it to look at a design change:
/// `RENDER_FOLDER=/tmp/pr swift test --filter RenderTests`
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["RENDER_FOLDER"] != nil))
struct RenderTests {
    let folder = URL(filePath: ProcessInfo.processInfo.environment["RENDER_FOLDER"] ?? "/tmp")

    /// The window is real, but behind the desktop picture. So macOS also draws glass and sidebars, and the user sees nothing.
    func render(_ name: String, _ view: some View, width: CGFloat, height: CGFloat, dark: Bool = false, highContrast: Bool = false) async throws {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: width, height: height), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: highContrast ? (dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua) : dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: view.frame(width: width, height: height).environment(\._colorSchemeContrast, highContrast ? .increased : .standard))
        window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(500))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let capture = Process()
        capture.executableURL = URL(filePath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l\(window.windowNumber)", folder.appending(path: "\(name).png").path]
        try capture.run()
        capture.waitUntilExit()
        window.orderOut(nil)
        #expect(capture.terminationStatus == 0)
    }

    @Test func allViews() async throws {
        _ = NSApplication.shared
        var settings = RuleSettings()
        settings.checklist = ["Teeth", "Alarm set", "Phone outside the bedroom"]
        let bench = try Bench(settings: settings)
        let model = bench.model!
        bench.go(1, 20, 48)
        try await render("menu", MenuBarView(model: model, openMain: {}, openSettings: {}), width: 280, height: 460)
        bench.go(1, 21, 29)
        try await render("countdown", LockCountdownView(model: model).padding(14).frame(width: 260).glassEffect(.regular, in: .rect(cornerRadius: 18)), width: 300, height: 120)
        bench.go(1, 21, 30)
        func lock(_ name: String) async throws {
            let picture = NSScreen.main.flatMap { Wallpaper.blurred(for: $0) }
            try await render(name, LockView(model: model, isMain: true, wallpaper: picture), width: 1280, height: 800, dark: true)
        }
        try await lock("lock")
        model.note = "Call the dentist"
        model.lockPanel = .checkIn
        try await lock("check-in")
        model.lockPanel = .note
        try await lock("note")
        bench.go(1, 23, 10)
        model.lockPanel = .none
        try await lock("late")
        model.confirmCheckIn(checkedItems: ["Teeth"])
        try await lock("after-check-in")
        bench.go(1, 23, 40)
        model.record(.userWake)
        bench.go(2, 7)
        let night = try #require(model.morningPanel)
        try await render("morning-note", MorningPanelView(model: model, night: night, openNights: {}), width: 460, height: 340)
        model.note = ""
        let closed = try Bench()
        closed.go(2, 7)
        try await render("away-question", MorningPanelView(model: closed.model, night: try #require(closed.model.morningPanel), openNights: {}), width: 460, height: 340)
        let forgotten = try Bench()
        forgotten.go(1, 21, 30)
        forgotten.go(2, 7)
        let last = try #require(forgotten.model.morningPanel)
        try await render("morning-question", MorningPanelView(model: forgotten.model, night: last, openNights: {}), width: 460, height: 340)
        try await render("details-question", DayDetails(model: forgotten.model, day: last.day), width: 300, height: 360)
        forgotten.model.answerMorningQuestion(true)
        try await render("morning-ledger", MorningPanelView(model: forgotten.model, night: last, openNights: {}), width: 460, height: 340)
    }

    @Test func setupAndProtection() async throws {
        _ = NSApplication.shared
        NSApp.applicationIconImage = NSImage(contentsOf: Bench.content.deletingLastPathComponent().appending(path: "build/debug/Poor Richard.app/Contents/Resources/AppIcon.icns"))
        let bench = try Bench(needsSetup: true)
        let model = bench.model!
        for page in SetupGuideView.Page.allCases {
            try await render("guide-\(page.rawValue + 1)", SetupGuideView(model: model, page: page) {}, width: 600, height: 650, dark: page == .windDown)
        }
        var wrong = RuleSettings()
        wrong.bedtime = ClockTime(21, 0)
        try await render("guide-problem", SetupGuideView(model: model, page: .times, draft: wrong) {}, width: 600, height: 650)
        try await render("menu-setup", MenuBarView(model: model, openMain: {}, openSettings: {}), width: 280, height: 260)
        for section in [SettingsView.Section.about, .protection, .checkIn] {
            try await render("settings-\(section)", SettingsView(model: model, section: section), width: 700, height: 560)
        }
        let installer = Installer(source: URL(filePath: "/nowhere"), folder: URL(filePath: "/nowhere"))
        for (name, old, stage) in [("new", nil, .ready), ("update", "0.3.0", .ready), ("working", nil, .working), ("done", nil, .done), ("failed", nil, .failed("launchd did not start the daemon."))] as [(String, String?, InstallerView.Stage)] {
            try await render("installer-\(name)", InstallerView(installer: installer, old: old, stage: stage), width: 440, height: 380)
        }
    }

    @Test func windDown() async throws {
        _ = NSApplication.shared
        var settings = RuleSettings()
        settings.windDownSteps = Restriction.allCases.map { WindDownStep($0, minutesBefore: 60) }.inOrder
        let bench = try Bench(settings: settings)
        let model = bench.model!
        func editor(_ name: String, _ step: WindDownStep.Key?, height: CGFloat, dark: Bool = false, _ draft: @escaping (inout RuleSettings) -> Void) async throws {
            try await render(name, SettingsView(model: model, section: .windDown, step: step, draft: { var new = $0; draft(&new); return new }), width: 720, height: height, dark: dark)
        }
        try await editor("editor-standard", .init(.networkSpeed, 45), height: 900) { WindDownPreset.standard.apply(to: &$0) }
        try await editor("editor-strict", .init(.networkSpeed, 30), height: 900, dark: true) { WindDownPreset.strict.apply(to: &$0) }
        try await editor("editor-lists", nil, height: 1250) {
            $0.windDownSteps = [WindDownStep(.blockSites, minutesBefore: 60), WindDownStep(.allowSites, minutesBefore: 30), WindDownStep(.quitApps, minutesBefore: 20), WindDownStep(.sessionLimit, minutesBefore: 60)]
            $0.blockedSites = ["example.com"]
            $0.allowedSites = ["wikipedia.org"]
            $0.limitedApps = ["com.apple.Chess", "com.apple.Music", "com.example.missing"]
        }
        try await editor("editor-all", .init(.scrollSpeed, 60), height: 1100) { _ in }
        let evening = try Bench(settings: settings)
        evening.go(1, 21)
        evening.apps.use("com.apple.Chess")
        try await render("launch-wait", AppLimitView(model: evening.model).padding(14), width: 288, height: 130)
        bench.go(1, 20, 30)
        try await render("pause", InterruptionView(model: model, isMain: true), width: 1000, height: 640, dark: true)
        try await render("save-work", SaveWorkView(model: model).padding(14), width: 260, height: 130)
        bench.time.now += 30; model.update()
        #expect(model.interruption == .prompt)
        try await render("prompt", InterruptionView(model: model, isMain: true), width: 1000, height: 640, dark: true)
    }

    /// A week with each status. It is also saved in `week/`, so the DEBUG app can open it with `--folder`.
    @Test func aWeekWithEachStatus() async throws {
        _ = NSApplication.shared
        let bench = try Bench()
        let model = bench.model!
        func checkIn(_ day: Int, _ hour: Int, _ minute: Int) { bench.go(day, hour, minute); model.openCheckIn(); model.confirmCheckIn(checkedItems: ["Teeth"]) }
        func borrow(_ minutes: Double) {
            model.requestBorrow()
            bench.time.now = model.pendingWait!.end
            model.startSession(reason: reason)
            bench.time.now += minutes * 60
            model.endSession()
        }
        bench.go(1, 21, 40); model.note = "Call the dentist"; checkIn(1, 22, 5)
        bench.go(2, 8)
        _ = model.plan(PlannedLateNight(day: SleepDay(year: 2026, month: 11, day: 7), lockTime: ClockTime(23, 0), bedtime: ClockTime(0, 0)))
        checkIn(2, 22, 0)
        bench.go(3, 21, 30); borrow(12); borrow(8); checkIn(3, 22, 20)
        checkIn(4, 23, 10)
        bench.go(5, 19); model.record(.sleep); bench.time.now = nov(6, 7, 30); model.record(.userWake)
        checkIn(6, 22, 10)
        bench.time.now = nov(6, 22, 20); model.record(.clockChanged)
        checkIn(7, 23, 30)
        bench.go(8, 21, 30); borrow(7); bench.go(8, 21, 45); model.note = "Send the tax form"
        try await render("wait", LockView(model: model, isMain: true, wallpaper: nil), width: 1000, height: 640, dark: true)
        model.requestBorrow(); bench.time.now += 40; model.update()
        try await render("borrow-wait", LockView(model: model, isMain: true, wallpaper: nil), width: 1000, height: 640, dark: true)
        bench.time.now += 90; model.update()
        try await render("borrow-reason", LockView(model: model, isMain: true, wallpaper: nil), width: 1000, height: 640, dark: true)
        model.startSession(reason: reason)
        try await render("session", SessionPanelView(model: model).padding(), width: 260, height: 110)
        try await render("menu-session", MenuBarView(model: model, openMain: {}, openSettings: {}), width: 280, height: 520)
        model.endSession(); bench.go(8, 23)
        try await render("emergency", LockView(model: model, isMain: true, wallpaper: nil), width: 1000, height: 640, dark: true)
        bench.go(9, 8)
        let night = try #require(model.morningPanel)
        #expect(night.day.day == 8)
        try await render("ledger", MorningPanelView(model: model, night: night, step: .ledger, openNights: {}), width: 460, height: 340)
        try await render("calendar", NightsView(model: model), width: 760, height: 640)
        try await render("calendar-dark", NightsView(model: model), width: 760, height: 640, dark: true)
        for dark in [false, true] {
            try await render("contrast-calendar\(dark ? "-dark" : "")", NightsView(model: model), width: 760, height: 640, dark: dark, highContrast: true)
            try await render("contrast-settings\(dark ? "-dark" : "")", SettingsView(model: model, section: .windDown), width: 720, height: 800, dark: dark, highContrast: true)
        }
        try await render("contrast-lock", LockView(model: model, isMain: true, wallpaper: NSImage(size: NSSize(width: 64, height: 40), flipped: false) { NSColor.white.setFill(); $0.fill(); return true }), width: 1000, height: 640, dark: true, highContrast: true)
        try await render("details", DayDetails(model: model, day: SleepDay(year: 2026, month: 11, day: 3)), width: 300, height: 260)
        try await render("main", MainView(model: model), width: 940, height: 680)
        model.mainSection = .notes
        try await render("notes", MainView(model: model), width: 940, height: 680)
        try await render("settings-open", SettingsView(model: model), width: 700, height: 560)
        try await render("settings-borrowing", SettingsView(model: model, section: .borrowing, draft: { var new = $0; new.interestRate = 2; return new }), width: 700, height: 480)
        try await render("settings-problem", SettingsView(model: model, draft: { var new = $0; new.bedtime = ClockTime(21, 0); return new }), width: 700, height: 560)
        try await render("plan", PlanSheet(model: model), width: 420, height: 300)
        bench.go(9, 12)
        try await render("settings-closed", SettingsView(model: model), width: 700, height: 560)
        try FileStateStore(file: folder.appending(path: "week/state.json")).save(model.engine.state)
        try FileUserDataStore(file: folder.appending(path: "week/user.json")).save(model.userData)
    }

    /// 400 nights. The last state is also saved in `year/`, so the DEBUG app can open it with `--folder`.
    @Test func statistics() async throws {
        _ = NSApplication.shared
        let time = FakeTime(now: nov(1, 12), timeZone: tokyo)
        var engine = RulesEngine(state: AppState(installedAt: time.now, timeZone: tokyo), time: time)
        let reasons = ["I must finish the tax form today", "I need to answer an email from my boss", "The tax form is not complete yet", "Two emails need an answer tonight",
                       "I want to see the end of this movie", "One more email to the school of my daughter, because the teacher needs the signed permission before the trip on Friday", "The movie has only ten minutes left"]
        var random = SeededRandom(seed: 7), used = 0
        func show(_ name: String, _ period: Statistics.Period, height: CGFloat = 1240, dark: Bool = false, highContrast: Bool = false) async throws {
            let store = MemoryStore()
            store.state = engine.state
            let model = try AppModel(time: time, store: store, userStore: MemoryUserStore(), displays: FakeDisplays(), session: FakeSession(), apps: FakeApps(), deck: CardDeck(content: nil, loader: FakeWeb(), folder: folder.appending(path: "cards")))
            try await render(name, StatisticsView(model: model, period: period), width: 760, height: height, dark: dark, highContrast: highContrast)
        }
        try await show("statistics-empty", .fourWeeks, height: 500)
        for i in 1...400 {
            let tonight = engine.tonight, chance = Double.random(in: 0..<1, using: &random), progress = Double(i) / 400
            if chance < 0.06 { // The Mac is off.
                engine.record(PowerEvent(time: tonight.windDownStart.addingTimeInterval(-3600), kind: .sleep))
                engine.record(PowerEvent(time: tonight.morningWindowStart, kind: .userWake))
            } else {
                time.now = tonight.lockTime; engine.advance()
                if !tonight.isShiftNight, Double.random(in: 0..<1, using: &random) < 0.35 - 0.2 * progress {
                    time.now = try engine.requestBorrow()
                    _ = try engine.startBorrow(reason: reasons[used % reasons.count]); used += 1
                    time.now += Double.random(in: 120...850, using: &random)
                    try engine.endBorrow()
                }
                if chance > 0.12 {
                    time.now = max(time.now, tonight.bedtime.addingTimeInterval(Double.random(in: -3000...(1500 - 1200 * progress), using: &random)))
                    try engine.checkIn()
                } else if chance > 0.11 {
                    time.now = tonight.bedtime.addingTimeInterval(600)
                    time.now = try engine.requestEmergency()
                    _ = try engine.startEmergency(reason: "The server of my client is down")
                }
            }
            time.now = max(time.now, tonight.morningWindowStart); engine.advance()
            if i == 1 { try await show("statistics-1-night", .fourWeeks) }
            if i == 10 { try await show("statistics-10-nights", .all) }
            if i == 60 { try await show("statistics-60-nights", .fourWeeks) }
        }
        for period in Statistics.Period.allCases { try await show("statistics-\(period)", period) }
        try await show("statistics-dark", .twelveWeeks, dark: true)
        try await show("statistics-contrast", .twelveWeeks, highContrast: true)
        try FileStateStore(file: folder.appending(path: "year/state.json")).save(engine.state)
    }

    /// The reward with real cards. It needs a network.
    @Test func cards() async throws {
        _ = NSApplication.shared
        let bench = try Bench()
        let maker = CardMaker(index: try ContentIndex(folder: Bench.content), loader: WebLoader(cache: nil), folder: bench.cards)
        let deck = CardDeck(content: Bench.content, loader: WebLoader(cache: nil), folder: bench.cards)
        let model = try AppModel(time: bench.time, store: bench.store, userStore: bench.userStore, displays: bench.displays, session: bench.session, apps: bench.apps, deck: deck, pause: { _ in })
        func shot(_ name: String, _ view: some View, width: CGFloat = 560, height: CGFloat = 640, dark: Bool = false) async throws { try await render(name, view, width: width, height: height, dark: dark) }
        let cards = await withTaskGroup(of: Card?.self) { group in // Each category at the same time.
            for category in CardCategory.allCases {
                group.addTask { try? await maker.card(category, on: SleepDay(year: 2026, month: 11, day: 3), avoiding: [], texts: Set(WisdomText.allCases)) }
            }
            var cards: [Card] = []
            for await card in group { if let card { cards.append(card) } }
            return cards
        }
        #expect(cards.count == CardCategory.allCases.count)
        for card in cards {
            let view = CardView(card: card, library: deck.library, text: model.text).padding(28)
            try await shot("card-\(card.category.rawValue)", view, dark: card.category == .space)
            if card.puzzle != nil { try await shot("card-chess-open", CardView(card: card, library: deck.library, text: model.text, isOpen: true).padding(28)) }
        }
        model.update()
        await deck.task?.value
        model.update()
        bench.time.now = nov(1, 21, 30); model.update()
        try await shot("lock-card-line", LockView(model: model, isMain: true, wallpaper: nil), width: 1000, height: 640, dark: true)
        bench.time.now = nov(1, 21, 40); model.update(); model.openCheckIn(); model.confirmCheckIn(checkedItems: [])
        bench.time.now = nov(2, 8); model.update()
        let night = try #require(model.openReward)
        try await shot("reward-tiles", MorningPanelView(model: model, night: night, step: .reward, openNights: {}))
        model.mainSection = .collection
        try await shot("collection-waiting", MainView(model: model), width: 940, height: 680)
        model.selectCard(night.cardChoices[0])
        try await shot("reward-card", MorningPanelView(model: model, night: night, step: .reward, openNights: {}))
        try await shot("collection", MainView(model: model), width: 940, height: 680)
        try await shot("settings-rewards", SettingsView(model: model, section: .rewards), width: 700, height: 760)
        try await shot("details-card", DayDetails(model: model, day: night.day), width: 300, height: 240)
    }
}
