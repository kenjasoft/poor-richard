import Foundation

/// The state of the Mac at one moment.
public enum Phase: Equatable, Sendable {
    /// Daytime.
    case open
    case windDown
    case locked(LockStage)
    case borrowing(until: Date)
    case emergencySession(until: Date)
}

/// The rows of the lock screen table.
public enum LockStage: Equatable, Sendable {
    /// "Going to bed early", before the lock time and before the check-in.
    case early
    case beforeBedtime
    case beforeBedtimeOnShiftNight
    case afterBedtime
    case checkedIn
}

/// The buttons that the lock screen shows. "Note for the morning" is always available.
public struct LockScreenOptions: Equatable, Sendable {
    public var canCheckIn: Bool
    public var isCheckInLate: Bool
    public var canBorrow: Bool
    public var canUseEmergency: Bool
}

public enum RuleError: Error, Equatable, Sendable, Codable {
    case notAvailableNow
    case alreadyCheckedIn
    case emergencyAlreadyUsed
    /// The wait would end at or after bedtime.
    case notEnoughTimeBeforeBedtime
    case waitNotFinished(until: Date)
    case reasonTooShort
    case settingsClosed
    case invalidSettings([RuleSettings.Problem])
    case planNeedsZeroDebt
    case planNeedsMoreNotice
    case planLimitReached
    case planExists
    case planNotLater
    case planInvalid
    case cardNotAvailable
}

/// All rules of Poor Richard. The engine reads the injected clock and changes `state`. It has no other effects.
///
/// Each public action first calls `advance()`, so the caller can run it at any time and after any pause.
public struct RulesEngine {
    public internal(set) var state: AppState
    let time: any TimeSource
    var random: AnyRandom

    public init(state: AppState, time: any TimeSource, random: any RandomNumberGenerator = SystemRandomNumberGenerator()) {
        self.state = state
        self.time = time
        self.random = AnyRandom(base: random)
    }

    var now: Date { time.now }
    var zone: TimeZone { time.timeZone }

    // MARK: Time

    /// Opens, updates, and finishes nights until the state agrees with the clock.
    /// After a long pause, it finishes each night in order, so each night collects its part of the debt.
    public mutating func advance() {
        guard state.needsSetup != true else { return waitForSetup() }
        while true {
            planCards()
            if state.openNight == nil {
                let settings = settings(for: state.currentDay)
                let schedule = schedule(for: state.currentDay, settings: settings)
                guard now >= schedule.windDownStart else { return }
                state.settings = settings
                if let pending = state.pending, pending.effectiveFrom <= state.currentDay { state.pending = nil }
                var night = NightRecord(schedule: schedule)
                night.isUnobserved = now >= schedule.wakeTime
                state.nights.append(night)
                state.rewardBeforeAnswer = nil // The question about the last night ends here.
            }
            collectEvents()
            finishExpiredSessions()
            guard let night = state.openNight, now >= night.schedule.wakeTime else { return }
            settle()
        }
    }

    /// Without an agreement, the first night moves forward each day.
    private mutating func waitForSetup() {
        let first = AppState.firstNight(after: now, settings: state.settings, timeZone: zone)
        if state.firstDay != first { state.firstDay = first }
        if state.currentDay != first { state.currentDay = first }
        if state.powerLog.count > 1 { state.powerLog.removeFirst(state.powerLog.count - 1) } // The last event tells if the Mac is asleep.
        if !state.tamperLog.isEmpty { state.tamperLog = [] }
    }

    /// Tonight: the frozen schedule after the wind-down starts, or a preview before it.
    public var tonight: NightSchedule {
        state.openNight?.schedule ?? schedule(for: state.currentDay, settings: settings(for: state.currentDay))
    }

    public var phase: Phase {
        guard let night = state.openNight, now < night.schedule.wakeTime, now >= night.schedule.windDownStart else { return .open }
        if let session = night.emergency, session.end == nil { return .emergencySession(until: session.scheduledEnd) }
        if let i = night.openBlockIndex { return .borrowing(until: night.borrowBlocks[i].scheduledEnd) }
        if night.checkIn != nil { return .locked(.checkedIn) }
        if now < night.schedule.lockTime { return night.earlyLock == nil ? .windDown : .locked(.early) }
        if now >= night.schedule.bedtime { return .locked(.afterBedtime) }
        return .locked(night.schedule.isShiftNight ? .beforeBedtimeOnShiftNight : .beforeBedtime)
    }

    public var lockScreenOptions: LockScreenOptions? {
        guard case .locked(let stage) = phase, let night = state.openNight else { return nil }
        let emergencyStage = stage == .beforeBedtimeOnShiftNight || stage == .afterBedtime || stage == .checkedIn
        return LockScreenOptions(
            canCheckIn: stage != .checkedIn,
            isCheckInLate: stage == .afterBedtime && now > night.schedule.bedtime,
            canBorrow: stage == .beforeBedtime,
            canUseEmergency: emergencyStage && night.emergency == nil)
    }

    /// The seconds to wait before the next block. Nil if the user cannot borrow, or if the wait would end at or after bedtime.
    public var borrowWaitSeconds: TimeInterval? {
        guard lockScreenOptions?.canBorrow == true, let night = state.openNight else { return nil }
        let wait = BorrowRules.waitSeconds(blocksAlreadyUsed: night.borrowBlocks.count)
        return now.addingTimeInterval(wait) < night.schedule.bedtime ? wait : nil
    }

    private func schedule(for day: SleepDay, settings: RuleSettings) -> NightSchedule {
        NightSchedule(day: day, settings: settings, debt: state.debt, plan: state.plans.first { $0.day == day }, timeZone: zone)
    }

    func settings(for day: SleepDay) -> RuleSettings {
        if let pending = state.pending, pending.effectiveFrom <= day { return pending.settings }
        return state.settings
    }

    /// Changes the newest night. Call it only when a night exists.
    mutating func updateNight<T>(_ change: (inout NightRecord) throws -> T) rethrows -> T {
        try change(&state.nights[state.nights.count - 1])
    }

    private mutating func collectEvents() {
        guard let schedule = state.openNight?.schedule else { return }
        let before = state.powerLog.last { $0.time < schedule.windDownStart }
        let during = state.powerLog.filter { $0.time >= schedule.windDownStart && $0.time < schedule.wakeTime }
        let tampers = state.tamperLog.filter { $0.time >= schedule.windDownStart && $0.time < schedule.wakeTime }
        updateNight {
            $0.powerEvents = (before.map { [$0] } ?? []) + during
            $0.tamperEvents = tampers
        }
    }

    private mutating func finishExpiredSessions() {
        guard let night = state.openNight else { return }
        if let i = night.openBlockIndex {
            let block = night.borrowBlocks[i]
            if now >= block.scheduledEnd {
                closeBlock(at: block.scheduledEnd, type: block.scheduledEnd == night.schedule.bedtime ? .bedtime : .blockEnd)
            }
        }
        if let session = night.emergency, session.end == nil, now >= session.scheduledEnd {
            updateNight { $0.emergency?.end = session.scheduledEnd }
        }
    }

    /// Wake time: collect the debt, then apply the reward rules.
    private mutating func settle() {
        guard let night = state.openNight else { return }
        state.debt = max(0, state.debt - night.schedule.shiftMinutes)
        let cards = state.cards?.prepared, isQuestion = night.needsMorningAnswer
        state.rewardBeforeAnswer = isQuestion ? state.reward : nil // Without an answer, the night stays missed or away.
        let offer = state.reward.morning(after: night.status.overall, debt: state.debt, using: &random)
        updateNight {
            $0.reward = offer
            $0.cards = offer != nil || isQuestion && $0.canEarnCard ? cards : nil
            $0.isSettled = true
        }
        state.pendingWait = nil
        state.currentDay = night.day.next
        let wake = night.schedule.wakeTime
        let lastBefore = state.powerLog.last { $0.time < wake } // It tells if the Mac was off when the next night starts.
        state.powerLog = (lastBefore.map { [$0] } ?? []) + state.powerLog.filter { $0.time >= wake }
        state.tamperLog.removeAll { $0.time < wake }
    }

    // MARK: Borrowing

    /// Starts the wait before a block. Returns the end of the wait.
    public mutating func requestBorrow() throws(RuleError) -> Date {
        advance()
        guard phase == .locked(.beforeBedtime), let night = state.openNight else { throw .notAvailableNow }
        let end = now.addingTimeInterval(BorrowRules.waitSeconds(blocksAlreadyUsed: night.borrowBlocks.count))
        guard end < night.schedule.bedtime else { throw .notEnoughTimeBeforeBedtime }
        state.pendingWait = PendingWait(kind: .borrow, start: now, end: end)
        return end
    }

    /// Unlocks the Mac for one block. Save the state immediately after this call.
    public mutating func startBorrow(reason: String) throws(RuleError) -> BorrowBlock {
        advance()
        guard phase == .locked(.beforeBedtime), let night = state.openNight else { throw .notAvailableNow }
        try finishWait(.borrow, reason: reason)
        let end = min(now.adding(minutes: state.settings.blockMinutes), night.schedule.bedtime)
        let block = BorrowBlock(start: now, scheduledEnd: end, reason: reason)
        updateNight { $0.borrowBlocks.append(block) }
        return block
    }

    /// "End now". Returns the charged minutes.
    @discardableResult
    public mutating func endBorrow() throws(RuleError) -> Int {
        advance()
        guard case .borrowing = phase else { throw .notAvailableNow }
        return closeBlock(at: now, type: .endedByUser)
    }

    /// Call this when the daemon starts. An open block did not end normally, so the user pays for the full block.
    public mutating func recoverAfterInterruption() {
        if let night = state.openNight, let i = night.openBlockIndex {
            closeBlock(at: night.borrowBlocks[i].scheduledEnd, type: .abnormal)
        }
        advance()
    }

    @discardableResult
    private mutating func closeBlock(at end: Date, type: BorrowBlock.EndType) -> Int {
        guard let i = state.openNight?.openBlockIndex else { return 0 }
        let minutes = updateNight { night in
            let minutes = BorrowRules.chargedMinutes(from: night.borrowBlocks[i].start, to: end)
            night.borrowBlocks[i].end = end
            night.borrowBlocks[i].endType = type
            night.borrowBlocks[i].minutesCharged = minutes
            return minutes
        }
        state.debt += minutes * state.settings.interestRate
        return minutes
    }

    // MARK: Emergency unlock

    public mutating func requestEmergency() throws(RuleError) -> Date {
        advance()
        try checkEmergency()
        let end = now.addingTimeInterval(EmergencyRules.waitSeconds)
        state.pendingWait = PendingWait(kind: .emergency, start: now, end: end)
        return end
    }

    public mutating func startEmergency(reason: String) throws(RuleError) -> EmergencyUnlock {
        advance()
        try checkEmergency()
        try finishWait(.emergency, reason: reason)
        let wake = tonight.wakeTime
        let session = EmergencyUnlock(start: now, scheduledEnd: min(now.adding(minutes: EmergencyRules.sessionMinutes), wake), reason: reason)
        updateNight { $0.emergency = session }
        state.debt += DebtRules.emergencyDebtMinutes
        return session
    }

    public mutating func endEmergency() throws(RuleError) {
        advance()
        guard case .emergencySession = phase else { throw .notAvailableNow }
        let end = now
        updateNight { $0.emergency?.end = end }
    }

    private func checkEmergency() throws(RuleError) {
        guard let options = lockScreenOptions else { throw .notAvailableNow }
        guard state.openNight?.emergency == nil else { throw .emergencyAlreadyUsed }
        guard options.canUseEmergency else { throw .notAvailableNow }
    }

    public mutating func cancelWait() { state.pendingWait = nil }

    private mutating func finishWait(_ kind: PendingWait.Kind, reason: String) throws(RuleError) {
        guard let wait = state.pendingWait, wait.kind == kind else { throw .notAvailableNow }
        guard now >= wait.end else { throw .waitNotFinished(until: wait.end) }
        guard BorrowRules.isValidReason(reason) else { throw .reasonTooShort }
        state.pendingWait = nil
    }

    // MARK: Check-in

    /// Locks the Mac during the wind-down. The check-in comes after this.
    public mutating func goToBedEarly() throws(RuleError) {
        advance()
        guard phase == .windDown else { throw .notAvailableNow }
        let time = now
        updateNight { $0.earlyLock = time }
    }

    /// "I'm going to bed now". It ends a borrow block or an emergency session.
    public mutating func checkIn(checkedItems: [String] = []) throws(RuleError) {
        advance()
        guard state.openNight?.checkIn == nil || phase == .open else { throw .alreadyCheckedIn }
        switch phase {
        case .open, .windDown: throw .notAvailableNow
        case .borrowing: closeBlock(at: now, type: .endedByUser)
        case .emergencySession: try endEmergency()
        case .locked: break
        }
        let time = now
        updateNight { $0.checkIn = CheckIn(time: time, checkedItems: checkedItems) }
        state.pendingWait = nil
    }

    /// The last night, if the app must ask: "Were you in bed by bedtime?" The question ends at the next wind-down.
    public var morningQuestion: NightRecord? { state.rewardBeforeAnswer == nil ? nil : state.nights.last }

    /// "Yes" has the same effect as an on-time check-in. "No" has the same effect as a late one, but an away night stays away.
    public mutating func answerMorningQuestion(_ wasInBed: Bool) throws(RuleError) {
        advance()
        guard let before = state.rewardBeforeAnswer else { throw .notAvailableNow }
        state.rewardBeforeAnswer = nil
        updateNight { $0.morningAnswer = wasInBed }
        guard let night = state.nights.last, night.status.overall == .clean else { return updateNight { $0.cards = nil } }
        state.reward = before
        let offer = state.reward.morning(after: .clean, debt: state.debt, using: &random)
        updateNight { $0.reward = offer }
        state.cards = nil // The option level is different now, so the next morning needs a new selection.
        planCards()
    }

    // MARK: Events

    /// Adds a power event. The time can be in the past: after a power loss, the daemon adds the shutdown at the next start.
    /// Add all events before the next call of `advance()`, and call `advance()` after each event.
    /// If the engine does not run at all during a night and nobody tampered, the night is an away night.
    public mutating func record(_ event: PowerEvent) {
        let i = state.powerLog.firstIndex { $0.time > event.time } ?? state.powerLog.endIndex
        state.powerLog.insert(event, at: i)
    }

    /// Adds a tamper event. It counts only between the start of the wind-down and wake time.
    public mutating func record(_ event: TamperEvent) {
        state.tamperLog.append(event)
    }

    /// The rules did not run between two moments, and the Mac was on. Each night in this time gets one event.
    public mutating func recordStop(from start: Date, to end: Date, kind: TamperEvent.Kind) {
        var day = SleepDay(containing: start, in: zone)
        while true {
            let night = schedule(for: day, settings: settings(for: day))
            guard night.windDownStart <= end else { return }
            let time = max(start, min(end, night.lockTime))
            if time < night.wakeTime { record(TamperEvent(time: time, kind: kind)) }
            day = day.next
        }
    }
}

/// Lets the engine store any random source.
struct AnyRandom: RandomNumberGenerator {
    var base: any RandomNumberGenerator
    mutating func next() -> UInt64 { base.next() }
}
