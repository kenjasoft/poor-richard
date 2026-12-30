import Foundation

extension RulesEngine {
    /// Before the first lock time, all settings are open and each change applies immediately.
    public var isSetupPeriod: Bool {
        if state.needsSetup == true { return true }
        guard state.currentDay == state.firstDay, state.openNight?.earlyLock == nil else { return false }
        return now < tonight.lockTime
    }

    /// The morning window of today. It belongs to the night that ended today.
    public var isMorningWindow: Bool {
        guard state.openNight == nil, let last = state.lastSettledNight?.schedule else { return false }
        return now >= last.morningWindowStart && now < last.morningWindowEnd
    }

    public var canEditSettings: Bool { isSetupPeriod || isMorningWindow }

    /// The settings that the editor shows: with the changes that did not start yet.
    public var newestSettings: RuleSettings { state.pending?.settings ?? state.settings }

    /// The settings of the current night.
    public var tonightSettings: RuleSettings { settings(for: state.currentDay) }

    /// The end of the setup guide. The first night is the next one whose lock time is in the future.
    public mutating func finishSetup(with new: RuleSettings) throws(RuleError) {
        advance()
        guard state.needsSetup == true else { throw .notAvailableNow }
        let problems = new.problems
        guard problems.isEmpty else { throw .invalidSettings(problems) }
        state.needsSetup = nil
        state.settings = new
        state.firstDay = AppState.firstNight(after: now, settings: new, timeZone: zone)
        state.currentDay = state.firstDay
        advance()
    }

    /// The first night after the setup guide, if it ends now with these settings.
    public func firstNight(with settings: RuleSettings) -> NightSchedule {
        NightSchedule(day: AppState.firstNight(after: now, settings: settings, timeZone: zone), settings: settings, debt: 0, timeZone: zone)
    }

    /// Applies each stricter value tonight. All other values start on the night after tonight.
    public mutating func changeSettings(to new: RuleSettings) throws(RuleError) {
        advance()
        guard canEditSettings else { throw .settingsClosed }
        let problems = new.problems
        guard problems.isEmpty else { throw .invalidSettings(problems) }

        if isSetupPeriod {
            if state.openNight != nil { state.nights.removeLast() } // The wind-down started, but the schedule can still move.
            state.settings = new
            state.pending = nil
            state.cards = nil // The enabled categories can be different.
            state.firstDay = AppState.firstNight(after: now, settings: new, timeZone: zone)
            state.currentDay = state.firstDay
            advance()
            return
        }
        let tonight = settings(for: state.currentDay).tonight(changingTo: new)
        state.settings = tonight
        state.pending = tonight == new ? nil : PendingSettings(settings: new, effectiveFrom: state.currentDay.next)
    }

    /// The checklist makes no rule weaker or stricter, so it can change at any time, and the change applies immediately.
    public mutating func changeChecklist(to items: [String]) throws(RuleError) {
        advance()
        var new = state.settings
        new.checklist = items
        let problems = new.problems.filter { $0 == .tooManyChecklistItems || $0 == .emptyChecklistItem }
        guard problems.isEmpty else { throw .invalidSettings(problems) }
        state.settings = new
        state.pending?.settings.checklist = items
    }

    /// The next time that the settings open. Nil if they are open now.
    public var settingsOpenAt: Date? {
        if canEditSettings { return nil }
        if state.openNight == nil, let last = state.lastSettledNight?.schedule, now < last.morningWindowStart { return last.morningWindowStart }
        return tonight.morningWindowStart
    }

    // MARK: Planned late nights

    public mutating func planLateNight(_ plan: PlannedLateNight) throws(RuleError) {
        advance()
        guard canEditSettings else { throw .settingsClosed }
        guard state.debt == 0 else { throw .planNeedsZeroDebt }
        guard !state.plans.contains(where: { $0.day == plan.day }) else { throw .planExists }
        let sameMonth = state.plans.filter { $0.day.year == plan.day.year && $0.day.month == plan.day.month }
        guard sameMonth.count < PlannedLateNight.maximumPerMonth else { throw .planLimitReached }

        let normal = settings(for: plan.day)
        guard plan.lockTime.minutesAfterNoon > normal.lockTime.minutesAfterNoon,
              plan.bedtime.minutesAfterNoon > normal.bedtime.minutesAfterNoon else { throw .planNotLater }
        var planned = normal
        planned.lockTime = plan.lockTime
        planned.bedtime = plan.bedtime
        guard planned.problems.isEmpty else { throw .planInvalid }
        guard plan.day.date(at: plan.lockTime, in: zone).timeIntervalSince(now) >= PlannedLateNight.minimumNotice else {
            throw .planNeedsMoreNotice
        }
        state.plans.append(plan)
        state.plans.sort { $0.day < $1.day }
    }

    /// To cancel a plan makes the rules stricter, so it applies immediately.
    public mutating func cancelPlan(for day: SleepDay) throws(RuleError) {
        advance()
        guard canEditSettings else { throw .settingsClosed }
        guard day >= state.currentDay else { throw .notAvailableNow } // A used plan stays, so it counts for the month.
        state.plans.removeAll { $0.day == day }
    }

    // MARK: Uninstall

    /// The first request starts the process. It completes in the next morning window.
    public mutating func requestUninstall() throws(RuleError) {
        advance()
        guard canEditSettings else { throw .settingsClosed }
        if state.uninstallRequest == nil { state.uninstallRequest = state.lastSettledNight?.day ?? state.currentDay }
    }

    public mutating func cancelUninstall() { state.uninstallRequest = nil }

    /// The user can remove the app now. Before the first lock time, no request is necessary.
    public var canUninstall: Bool {
        if isSetupPeriod { return true }
        guard let request = state.uninstallRequest else { return false }
        guard isMorningWindow, let last = state.lastSettledNight else { return false }
        return last.day > request
    }
}
