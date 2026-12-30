import Foundation

/// Each action that changes the state. The app performs it on its own copy and sends it to the daemon, which decides.
public enum RuleCommand: Equatable, Sendable, Codable {
    /// Only follows the clock.
    case sync
    case requestBorrow, startBorrow(reason: String), endBorrow
    case requestEmergency, startEmergency(reason: String), endEmergency
    case cancelWait
    case goToBedEarly, checkIn(checkedItems: [String])
    /// "Were you in bed by bedtime?"
    case answerMorningQuestion(Bool)
    /// The user agrees to the rules, with the settings of the setup guide.
    case finishSetup(RuleSettings)
    case changeSettings(RuleSettings)
    case changeChecklist([String])
    case plan(PlannedLateNight), cancelPlan(SleepDay)
    case prepareCards(PreparedCards, for: SleepDay), selectCard(String)
    case requestUninstall, cancelUninstall
    /// Only checks the rule. The daemon then removes the app.
    case uninstall
    case powerEvent(PowerEvent.Kind)
    case tamperEvent(TamperEvent.Kind)
}

extension RulesEngine {
    public mutating func perform(_ command: RuleCommand) throws(RuleError) {
        switch command {
        case .sync: advance()
        case .requestBorrow: _ = try requestBorrow()
        case .startBorrow(let reason): _ = try startBorrow(reason: reason)
        case .endBorrow: try endBorrow()
        case .requestEmergency: _ = try requestEmergency()
        case .startEmergency(let reason): _ = try startEmergency(reason: reason)
        case .endEmergency: try endEmergency()
        case .cancelWait: cancelWait()
        case .goToBedEarly: try goToBedEarly()
        case .checkIn(let items): try checkIn(checkedItems: items)
        case .answerMorningQuestion(let wasInBed): try answerMorningQuestion(wasInBed)
        case .finishSetup(let new): try finishSetup(with: new)
        case .changeSettings(let new): try changeSettings(to: new)
        case .changeChecklist(let items): try changeChecklist(to: items)
        case .plan(let plan): try planLateNight(plan)
        case .cancelPlan(let day): try cancelPlan(for: day)
        case .prepareCards(let cards, let night): try prepareCards(cards, for: night)
        case .selectCard(let id): try selectCard(id)
        case .requestUninstall: try requestUninstall()
        case .cancelUninstall: cancelUninstall()
        case .uninstall:
            advance()
            guard canUninstall else { throw .notAvailableNow }
        case .powerEvent(let kind):
            record(PowerEvent(time: now, kind: kind))
            advance()
        case .tamperEvent(let kind):
            record(TamperEvent(time: now, kind: kind))
            advance()
        }
    }

    /// Replaces the copy of the app with the state of the daemon.
    public mutating func adopt(_ state: AppState) { self.state = state }
}
