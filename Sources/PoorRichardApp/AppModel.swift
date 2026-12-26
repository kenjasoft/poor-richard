import Foundation
import Observation
import OSLog
import PoorRichardCore
import PoorRichardStore

let appLog = Logger(subsystem: "com.kenjasoft.poorrichard", category: "app")

/// Connects the rules to the user interface. All changes go through this class, and it saves after each one.
@MainActor @Observable public final class AppModel {
    /// What the lock screen shows in front of the clock.
    public enum LockPanel: Equatable { case none, note, checkIn, goodNight, borrow, emergency }

    /// The Mac is open for a short time during the night.
    public struct Session: Equatable {
        public var end: Date
        public var isEmergency: Bool
        /// The next event at the end of the session is bedtime, not the lock.
        public var endsAtBedtime: Bool
    }

    public enum MainSection: String, CaseIterable, Identifiable {
        case nights = "Nights", notes = "Notes"
        public var id: Self { self }
    }

    public private(set) var engine: RulesEngine
    public private(set) var userData: UserData
    public private(set) var now: Date
    public internal(set) var lockPanel = LockPanel.none
    /// The night that the morning panel shows. Nil if the panel is closed.
    public private(set) var morningPanel: NightRecord?
    /// The view that the main window shows, and the note that it scrolls to.
    public var mainSection = MainSection.nights
    public var selectedNote: SleepDay?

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
        // A wait continues after a restart of the app.
        switch engine.state.pendingWait?.kind {
        case .borrow: lockPanel = .borrow
        case .emergency: lockPanel = .emergency
        case nil: break
        }
    }

    public var phase: Phase { engine.phase }
    public var text: Phrases { Phrases(timeZone: time.timeZone) }

    /// Follows the clock. The app calls this each second and after each event.
    public func update() {
        now = time.now
        engine.advance()
        if case .locked = phase, !isEscapeOpen {
            closeExpiredWait()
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

    // MARK: Borrowed time and emergency unlock

    public var activeSession: Session? {
        switch phase {
        case .borrowing(let end): Session(end: end, isEmergency: false, endsAtBedtime: end >= engine.tonight.bedtime)
        case .emergencySession(let end): Session(end: end, isEmergency: true, endsAtBedtime: false)
        default: nil
        }
    }

    public var pendingWait: PendingWait? { engine.state.pendingWait }

    /// Starts the wait. The reason field comes after it.
    public func requestBorrow() {
        perform("borrow request") { engine throws(RuleError) in _ = try engine.requestBorrow() }
        if pendingWait?.kind == .borrow { lockPanel = .borrow }
    }

    public func requestEmergency() {
        perform("emergency request") { engine throws(RuleError) in _ = try engine.requestEmergency() }
        if pendingWait?.kind == .emergency { lockPanel = .emergency }
    }

    public func cancelWait() {
        lockPanel = .none
        perform("cancel") { engine throws(RuleError) in engine.cancelWait() }
    }

    /// Opens the Mac after the wait.
    public func startSession(reason: String) {
        switch pendingWait?.kind {
        case .borrow: perform("borrow") { engine throws(RuleError) in _ = try engine.startBorrow(reason: reason) }
        case .emergency: perform("emergency") { engine throws(RuleError) in _ = try engine.startEmergency(reason: reason) }
        case nil: break
        }
    }

    /// "End now".
    public func endSession() {
        switch phase {
        case .borrowing: perform("end block") { engine throws(RuleError) in try engine.endBorrow() }
        case .emergencySession: perform("end emergency") { engine throws(RuleError) in try engine.endEmergency() }
        default: break
        }
    }

    /// "Going to bed" during a session.
    public func endSessionAndGoToBed() {
        endSession()
        openCheckIn()
    }

    /// Bedtime can arrive during a wait or while the user types the reason.
    private func closeExpiredWait() {
        let isAllowed = switch lockPanel {
        case .borrow: engine.lockScreenOptions?.canBorrow == true && pendingWait != nil
        case .emergency: engine.lockScreenOptions?.canUseEmergency == true && pendingWait != nil
        default: true
        }
        guard !isAllowed else { return }
        lockPanel = .none
        engine.cancelWait()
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
        if phase != .open, let old = morningPanel { // The user did not close it before the next evening.
            userData.lastMorningPanel = old.day
            morningPanel = nil
        }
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

    // `now` changes each second, so a view that reads these values opens and closes the settings at the correct time.
    public var canEditSettings: Bool { _ = now; return engine.canEditSettings }
    public var settingsOpenAt: Date? { _ = now; return engine.settingsOpenAt }

    /// Stricter values apply tonight, and all other values apply from the next night. Returns nil after a success.
    public func changeSettings(to new: RuleSettings) -> RuleError? {
        attempt { engine throws(RuleError) in try engine.changeSettings(to: new) }
    }

    public func plan(_ plan: PlannedLateNight) -> RuleError? {
        attempt { engine throws(RuleError) in try engine.planLateNight(plan) }
    }

    public func cancelPlan(for day: SleepDay) -> RuleError? {
        attempt { engine throws(RuleError) in try engine.cancelPlan(for: day) }
    }

    private func attempt(_ action: (inout RulesEngine) throws(RuleError) -> Void) -> RuleError? {
        do { try action(&engine) } catch { return error }
        update()
        return nil
    }

    /// Phase 4 finds these events.
    func record(_ kind: TamperEvent.Kind) {
        engine.record(TamperEvent(time: time.now, kind: kind))
        update()
    }

    func record(_ kind: PowerEvent.Kind) {
        engine.record(PowerEvent(time: time.now, kind: kind))
        update()
    }
}
