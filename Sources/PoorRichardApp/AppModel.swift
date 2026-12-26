import Foundation
import Observation
import OSLog
import PoorRichardCore
import PoorRichardStore

let appLog = Logger(subsystem: "com.kenjasoft.poorrichard", category: "app")

/// Connects the rules to the user interface. All changes go through this class, and it saves after each one.
@MainActor @Observable public final class AppModel {
    /// What the lock screen shows in front of the clock.
    public enum LockPanel: Equatable { case none, note, checkIn, goodNight }

    public private(set) var engine: RulesEngine
    public private(set) var userData: UserData
    public private(set) var now: Date
    public internal(set) var lockPanel = LockPanel.none
    /// The night that the morning panel shows. Nil if the panel is closed.
    public private(set) var morningPanel: NightRecord?

    @ObservationIgnored let time: any TimeSource
    @ObservationIgnored private let store: any StateStore
    @ObservationIgnored private let userStore: any UserDataStore
    @ObservationIgnored private let displays: any DisplaySleeping
    @ObservationIgnored private let session: any SessionReading
    @ObservationIgnored private let pause: @Sendable (Duration) async -> Void
    @ObservationIgnored weak var lock: (any LockPresenting)?
    @ObservationIgnored private var savedState: AppState?
    @ObservationIgnored private var savedUserData: UserData

    /// - Throws: `StateStoreError` if the state file is damaged. The app must not continue with an empty state.
    public init(time: any TimeSource, store: any StateStore, userStore: any UserDataStore, displays: any DisplaySleeping,
                session: any SessionReading, pause: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }) throws {
        self.time = time
        self.store = store
        self.userStore = userStore
        self.displays = displays
        self.session = session
        self.pause = pause
        let loaded = try store.load()
        engine = RulesEngine(state: loaded ?? AppState(installedAt: time.now, timeZone: time.timeZone), time: time)
        savedState = loaded
        let data = userStore.load()
        userData = data
        savedUserData = data
        now = time.now
        engine.recoverAfterInterruption()
    }

    public var phase: Phase { engine.phase }
    public var text: Phrases { Phrases(timeZone: time.timeZone) }

    /// Follows the clock. The app calls this each second and after each event.
    public func update() {
        now = time.now
        engine.advance()
        if case .locked = phase, !isEscapeOpen {
            lock?.show()
        } else {
            if lockPanel != .none { lockPanel = .none }
            lock?.hide()
        }
        showMorningPanelIfNeeded()
        save()
    }

    private var isEscapeOpen: Bool {
        #if DEBUG
        EscapeHatch.isOpen
        #else
        false
        #endif
    }

    private func save() {
        do {
            if engine.state != savedState {
                try store.save(engine.state)
                savedState = engine.state
            }
            if userData != savedUserData {
                try userStore.save(userData)
                savedUserData = userData
            }
        } catch { appLog.error("save failed: \(error)") } // The next update tries again.
    }

    private func perform(_ name: StaticString, _ action: (inout RulesEngine) throws(RuleError) -> Void) {
        do { try action(&engine) } catch { appLog.notice("\(name, privacy: .public) refused: \(String(describing: error), privacy: .public)") }
        update()
    }

    // MARK: Check-in

    /// "Going to bed early": locks the Mac, then opens the check-in.
    public func goToBedEarly() {
        perform("go to bed early") { engine throws(RuleError) in try engine.goToBedEarly() }
        openCheckIn()
    }

    public func openCheckIn() {
        guard engine.lockScreenOptions?.canCheckIn == true else { return }
        lockPanel = .checkIn
    }

    public func confirmCheckIn(checkedItems: [String]) {
        perform("check-in") { engine throws(RuleError) in try engine.checkIn(checkedItems: checkedItems) }
        guard phase == .locked(.checkedIn) else { return }
        lockPanel = .goodNight
        Task {
            await pause(.seconds(3))
            guard lockPanel == .goodNight else { return } // Wake time came, or the user opened the note.
            lockPanel = .none
            displays.sleepDisplays()
        }
    }

    // MARK: Note

    /// The user can write the note from the start of the wind-down until wake time.
    public var canEditNote: Bool { phase != .open }

    public var note: String {
        get { userData.noteBook.text(for: engine.state.currentDay) ?? "" }
        set { if canEditNote { userData.noteBook.setText(newValue, for: engine.state.currentDay) } }
    }

    // MARK: Morning

    /// The first time that the user sees the desktop after wake time.
    private func showMorningPanelIfNeeded() {
        guard let night = engine.state.lastSettledNight, night.day != userData.lastMorningPanel, morningPanel == nil else { return }
        guard phase == .open, session.isUserPresent else { return }
        morningPanel = night
    }

    public func closeMorningPanel() {
        guard let night = morningPanel else { return }
        userData.lastMorningPanel = night.day
        morningPanel = nil
        update()
    }

    // MARK: Settings and events

    /// Returns the problems if the settings are not valid.
    @discardableResult
    public func changeSettings(to new: RuleSettings) -> [RuleSettings.Problem] {
        guard new != engine.newestSettings else { return [] }
        do {
            try engine.changeSettingsFreely(to: new)
        } catch .invalidSettings(let problems) { return problems } catch { appLog.error("settings refused: \(String(describing: error))") }
        update()
        return []
    }

    func record(_ kind: PowerEvent.Kind) {
        engine.record(PowerEvent(time: time.now, kind: kind))
        update()
    }
}
