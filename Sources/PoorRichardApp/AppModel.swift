import Foundation
import Observation
import OSLog
import PoorRichardContent
import PoorRichardCore
import PoorRichardStore
import PoorRichardSystem

let appLog = Logger(subsystem: "com.kenjasoft.poorrichard", category: "app")

/// Connects the rules to the user interface. Each change is a `RuleCommand`: this class performs it on its own copy of the state,
/// so the screen changes immediately, and then gives it to the `StateKeeper`.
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

    /// A full-screen window of the wind-down.
    public enum Interruption: Equatable { case pause(until: Date), prompt }

    public enum MainSection: String, CaseIterable, Identifiable {
        case nights = "Nights", statistics = "Statistics", collection = "Collection", notes = "Notes"
        public var id: Self { self }
    }

    public private(set) var engine: RulesEngine
    public private(set) var userData: UserData
    public private(set) var now: Date
    public internal(set) var lockPanel = LockPanel.none
    public private(set) var interruption: Interruption?
    /// The save-work prompt is open.
    public private(set) var showsSaveNotice = false
    /// The restrictions for other apps.
    public let appLimits: AppLimits
    /// The night that the morning panel shows. Nil if the panel is closed.
    public private(set) var morningPanel: NightRecord?
    /// The view that the main window shows, and the note that it scrolls to.
    public var mainSection = MainSection.nights
    public var selectedNote: SleepDay?
    /// The card that the collection opens.
    public var selectedCard: String?
    /// The cards for the mornings, and the collection.
    public let deck: CardDeck

    @ObservationIgnored let time: any TimeSource
    @ObservationIgnored private let keeper: any StateKeeper
    @ObservationIgnored private let userStore: any UserDataStore
    @ObservationIgnored private let displays: any DisplaySleeping
    @ObservationIgnored private let session: any SessionReading
    @ObservationIgnored private let pause: @Sendable (Duration) async -> Void
    @ObservationIgnored weak var lock: (any LockPresenting)?
    @ObservationIgnored var wallpaper: (any WallpaperChanging)?
    @ObservationIgnored weak var restrictions: (any RestrictionApplying)?
    @ObservationIgnored var media: (any MediaPausing)?
    /// The user closed a pause or a prompt, so its window must go away before the next second.
    @ObservationIgnored var closedInterruption: () -> Void = {}
    /// The last pause and the last prompts that the user saw or missed during the lock.
    @ObservationIgnored private var handled: [Restriction: Date] = [:]
    @ObservationIgnored private var savedUserData: UserData

    public init(time: any TimeSource, keeper: any StateKeeper, state: AppState, userStore: any UserDataStore, displays: any DisplaySleeping,
                session: any SessionReading, apps: any AppControlling, deck: CardDeck, pause: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.deck = deck
        self.time = time
        self.keeper = keeper
        self.userStore = userStore
        self.displays = displays
        self.session = session
        self.pause = pause
        engine = RulesEngine(state: state, time: time)
        let data = userStore.load()
        userData = data
        savedUserData = data
        appLimits = AppLimits(apps: apps, use: data.appUse, hidden: data.hiddenApps ?? [])
        now = time.now
        deck.collect(from: state.nights)
        // A wait continues after a restart of the app.
        switch state.pendingWait?.kind {
        case .borrow: lockPanel = .borrow
        case .emergency: lockPanel = .emergency
        case nil: break
        }
    }

    /// Without the daemon. Tests and DEBUG builds use it.
    /// - Throws: `StateStoreError` if the state file is damaged. The app must not continue with an empty state.
    public convenience init(time: any TimeSource, store: any StateStore, userStore: any UserDataStore, displays: any DisplaySleeping,
                            session: any SessionReading, apps: any AppControlling, deck: CardDeck, needsSetup: Bool = false, pause: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }) throws {
        let keeper = try FileKeeper(store: store)
        var engine = RulesEngine(state: keeper.saved ?? AppState(installedAt: time.now, timeZone: time.timeZone, needsSetup: needsSetup), time: time)
        engine.recoverAfterInterruption()
        self.init(time: time, keeper: keeper, state: engine.state, userStore: userStore, displays: displays, session: session, apps: apps, deck: deck, pause: pause)
    }

    public var phase: Phase { engine.phase }
    public var text: Phrases { Phrases(timeZone: time.timeZone) }

    /// Follows the clock. The app calls this each second and after each event.
    public func update() {
        finish(.sync)
        prepareCards()
    }

    private func finish(_ command: RuleCommand) {
        refresh()
        keeper.keep(command, engine.state, isLockShowing: lock?.isShowing ?? false)
        saveUserData()
    }

    /// The daemon has a different state, and its state is always correct.
    func adopt(_ state: AppState) {
        engine.adopt(state)
        refresh()
    }

    private func refresh() {
        now = time.now
        engine.advance()
        if case .locked = phase, !isEscapeOpen {
            closeExpiredWait()
            if lock?.isShowing == false { media?.pause() }
            lock?.show()
        } else {
            if lockPanel != .none { lockPanel = .none }
            lock?.hide()
        }
        // The brightness and the volume belong to the Mac, so they must not stay limited for another user.
        let levels = session.isActive ? engine.activeSteps.mapValues(\.level) : [:]
        restrictions?.update(levels)
        appLimits.update(levels, selected: engine.state.settings.limitedApps, night: engine.state.currentDay, now: now, isPresent: canInterrupt && session.isUserPresent)
        if engine.activeSteps[.sessionLimit] != nil { userData.appUse = appLimits.use }
        keepHiddenApps()
        updateInterruption()
        showMorningPanelIfNeeded()
        if session.isActive { wallpaper?.update(cardWallpaper) }
    }

    private func keepHiddenApps() {
        let hidden = appLimits.hidden.isEmpty ? nil : appLimits.hidden
        if userData.hiddenApps != hidden { userData.hiddenApps = hidden }
    }

    /// Call this before the end of the app.
    func revert() {
        restrictions?.update([:])
        appLimits.showHidden()
        keepHiddenApps()
        saveUserData()
    }

    private var isEscapeOpen: Bool {
        #if DEBUG
        EscapeHatch.isOpen
        #else
        false
        #endif
    }

    private func saveUserData() {
        guard userData != savedUserData else { return }
        do {
            try userStore.save(userData)
            savedUserData = userData
        } catch { appLog.error("save failed: \(error)") } // The next update tries again.
    }

    /// Returns nil after a success.
    @discardableResult private func perform(_ command: RuleCommand) -> RuleError? {
        do { try engine.perform(command) } catch {
            appLog.notice("refused: \(String(describing: error), privacy: .public)")
            update()
            return error
        }
        finish(command)
        return nil
    }

    // MARK: Wind-down

    /// The user works on the Mac in the evening.
    private var canInterrupt: Bool {
        switch phase {
        case .windDown, .borrowing, .emergencySession: !isEscapeOpen
        case .open, .locked: false
        }
    }

    private func updateInterruption() {
        let due = { [engine] in engine.lastDue($0) }
        switch interruption {
        case .pause(let end) where now >= end || due(.pause) == nil: interruption = nil
        case .prompt where due(.typedPrompt) == nil: interruption = nil
        default: break
        }
        guard canInterrupt else {
            interruption = nil
            showsSaveNotice = false
            for restriction in [Restriction.pause, .typedPrompt, .saveWork] { handled[restriction] = due(restriction) }
            return
        }
        /// True one time for each due moment.
        func isNew(_ restriction: Restriction) -> Bool {
            guard let moment = due(restriction), moment != handled[restriction], session.isUserPresent else { return false }
            handled[restriction] = moment
            return true
        }
        if isNew(.saveWork) { showsSaveNotice = phase == .windDown }
        guard interruption == nil else { return }
        if isNew(.pause) {
            interruption = .pause(until: now.addingTimeInterval(Restriction.pauseSeconds))
        } else if isNew(.typedPrompt) {
            interruption = .prompt
        }
    }

    /// The Mac locks in one minute or less. No setting can switch this notice off. In borrowed time, the session panel shows the same countdown.
    public var showsLockCountdown: Bool {
        guard !needsSetup, !isEscapeOpen, phase == .windDown || phase == .open else { return false }
        let left = engine.tonight.lockTime.timeIntervalSince(now)
        return left > 0 && left <= 60
    }

    /// The answer only makes the user stop for a moment. The app does not save it.
    public func answerPrompt(_ answer: String) {
        guard interruption == .prompt, answer.trimmingCharacters(in: .whitespacesAndNewlines).count >= Restriction.minimumAnswerLength else { return }
        interruption = nil
        closedInterruption()
    }

    public func closeSaveNotice() {
        showsSaveNotice = false
        closedInterruption()
    }

    public func isAvailable(_ restriction: Restriction) -> Bool {
        restriction.category == .network ? isInstalled : restrictions?.isAvailable(restriction) ?? true // Only the root daemon can limit the network.
    }

    // MARK: Check-in

    /// "Going to bed early": locks the Mac, then opens the check-in.
    public func goToBedEarly() {
        perform(.goToBedEarly)
        openCheckIn()
    }

    public func openCheckIn() {
        guard engine.lockScreenOptions?.canCheckIn == true else { return }
        lockPanel = .checkIn
    }

    public func confirmCheckIn(checkedItems: [String]) {
        perform(.checkIn(checkedItems: checkedItems))
        guard phase == .locked(.checkedIn) else { return }
        lockPanel = .goodNight
        Task {
            await pause(.seconds(3))
            guard lockPanel == .goodNight else { return } // Wake time came, or the user opened the note.
            lockPanel = .none
            displays.sleepDisplays()
        }
    }

    /// The Escape key on the lock screen. It closes an open card. Without a card, it turns the display off, as on the lock screen of macOS.
    func escapeLockScreen() {
        switch lockPanel {
        case .note, .checkIn: lockPanel = .none
        case .borrow, .emergency: cancelWait()
        case .none, .goodNight:
            lockPanel = .none // So the "Good night" task does not turn the display off again later.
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
        perform(.requestBorrow)
        if pendingWait?.kind == .borrow { lockPanel = .borrow }
    }

    public func requestEmergency() {
        perform(.requestEmergency)
        if pendingWait?.kind == .emergency { lockPanel = .emergency }
    }

    public func cancelWait() {
        lockPanel = .none
        perform(.cancelWait)
    }

    /// Opens the Mac after the wait.
    public func startSession(reason: String) {
        switch pendingWait?.kind {
        case .borrow: perform(.startBorrow(reason: reason))
        case .emergency: perform(.startEmergency(reason: reason))
        case nil: break
        }
    }

    /// "End now".
    public func endSession() {
        switch phase {
        case .borrowing: perform(.endBorrow)
        case .emergencySession: perform(.endEmergency)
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
        keeper.keep(.cancelWait, engine.state, isLockShowing: lock?.isShowing ?? false)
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

    /// The last night, while the user can still answer "Were you in bed by bedtime?"
    public var morningQuestion: NightRecord? { engine.morningQuestion }
    public func answerMorningQuestion(_ wasInBed: Bool) { perform(.answerMorningQuestion(wasInBed)) }

    public func closeMorningPanel() {
        guard let night = morningPanel else { return }
        userData.lastMorningPanel = night.day
        morningPanel = nil
        update()
    }

    // MARK: Cards

    /// The next morning gets its cards in the day. At the start of the wind-down, bundled cards replace the missing ones.
    private func prepareCards() {
        guard let cards = deck.update(engine, now: now), let night = engine.state.cards?.night else { return }
        let command = RuleCommand.prepareCards(cards, for: night)
        do { try engine.perform(command) } catch { return appLog.error("the cards are not valid: \(String(describing: error), privacy: .public)") }
        finish(command)
    }

    /// The newest finished night, if the user can still take a card for it.
    public var openReward: NightRecord? { engine.state.lastSettledNight.flatMap { $0.cardChoices.isEmpty ? nil : $0 } }

    /// Puts a card into the collection.
    public func selectCard(_ id: String) {
        guard perform(.selectCard(id)) == nil, let night = engine.state.lastSettledNight else { return }
        deck.collect(from: [night])
        wallpaper?.update(cardWallpaper)
    }

    public var usesCardWallpaper: Bool {
        get { userData.usesCardWallpaper ?? false }
        set {
            userData.usesCardWallpaper = newValue ? true : nil
            update()
        }
    }

    /// The picture for today: the card of the last night. It goes away at the next wake time.
    var cardWallpaper: URL? {
        guard usesCardWallpaper, let night = engine.state.lastSettledNight else { return nil }
        return [night.cardID, night.bonusCardID].lazy.compactMap { $0 }.compactMap { [deck] in deck.library.card($0)?.picture }
            .first(where: \.isWallpaper).map(deck.library.file(of:))
    }

    // MARK: Setup guide

    /// The user did not agree to the rules yet, so the app never locks the Mac.
    public var needsSetup: Bool { engine.state.needsSetup == true }

    /// The user agrees to the rules. Returns nil after a success.
    public func finishSetup(with settings: RuleSettings) -> RuleError? {
        let command = RuleCommand.finishSetup(settings)
        do { try engine.perform(command) } catch { return error }
        // In the evening, the first pause comes after one interval, and not at the moment of the agreement.
        for restriction in [Restriction.pause, .typedPrompt] { handled[restriction] = engine.lastDue(restriction) }
        finish(command)
        return nil
    }

    // MARK: Settings

    // `now` changes each second, so a view that reads these values opens and closes the settings at the correct time.
    public var canEditSettings: Bool { _ = now; return engine.canEditSettings }
    public var settingsOpenAt: Date? { _ = now; return engine.settingsOpenAt }

    /// Stricter values apply tonight, and all other values apply from the next night. Returns nil after a success.
    public func changeSettings(to new: RuleSettings) -> RuleError? { perform(.changeSettings(new)) }

    /// The checklist is not a rule, so it can change at any time.
    public func changeChecklist(to items: [String]) { perform(.changeChecklist(items)) }

    public func plan(_ plan: PlannedLateNight) -> RuleError? { perform(.plan(plan)) }

    public func cancelPlan(for day: SleepDay) -> RuleError? { perform(.cancelPlan(day)) }

    // MARK: Uninstall

    /// The daemon is installed, so the app can remove itself.
    public var isInstalled: Bool { keeper.isAnswering != nil }
    /// The daemon answers now. Nil without a daemon.
    public var isProtected: Bool? { _ = now; return keeper.isAnswering }
    public var canUninstall: Bool { _ = now; return engine.canUninstall }
    public var hasUninstallRequest: Bool { engine.state.uninstallRequest != nil }
    public func requestUninstall() { perform(.requestUninstall) }
    public func cancelUninstall() { perform(.cancelUninstall) }
    /// The daemon removes the app, and this process ends.
    public func uninstall() { perform(.uninstall) }

    // MARK: Events

    func record(_ kind: TamperEvent.Kind) { perform(.tamperEvent(kind)) }
    func record(_ kind: PowerEvent.Kind) { perform(.powerEvent(kind)) }
}
