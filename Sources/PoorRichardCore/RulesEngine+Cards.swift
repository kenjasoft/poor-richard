import Foundation

extension RulesEngine {
    /// Selects the categories for the next morning. The option level is final after wake time, so this can run at the start of the day.
    mutating func planCards() {
        guard state.cards?.night != state.currentDay else { return }
        let debtTomorrow = state.debt - tonight.shiftMinutes
        let selection = CategorySelection.random(from: settings(for: state.currentDay).enabledCategories, count: state.reward.optionLevel,
                                                 withExtra: state.reward.isBonusPossible(debt: debtTomorrow), using: &random)
        state.cards = CardPlan(night: state.currentDay, selection: selection)
    }

    /// All cards that the user has. A card never comes a second time.
    public var ownedCards: Set<String> { Set(state.nights.flatMap { [$0.cardID, $0.bonusCardID].compactMap(\.self) }) }

    /// The app has the cards for the next morning. This is final for the night.
    ///
    /// A bundled category can replace a category whose download failed. The bonus card is optional.
    public mutating func prepareCards(_ cards: PreparedCards, for night: SleepDay) throws(RuleError) {
        advance()
        guard let plan = state.cards, plan.night == night, plan.prepared == nil else { throw .notAvailableNow }
        let wanted = plan.selection.offered + (cards.extra == nil ? [] : [plan.selection.extra])
        let owned = ownedCards
        let isValid = cards.offered.count == plan.selection.offered.count && Set(cards.all).count == cards.all.count
            && zip(cards.all, wanted).allSatisfy { id, category in
                guard let own = CardCategory(cardID: id), category != nil, !owned.contains(id) else { return false }
                return own == category || CardCategory.bundled.contains(own)
            }
        guard isValid else { throw .cardNotAvailable }
        state.cards?.prepared = cards
    }

    /// The user takes one card after a clean night, and a second one on a bonus morning.
    public mutating func selectCard(_ id: String) throws(RuleError) {
        advance()
        guard let i = state.nights.lastIndex(where: { $0.isSettled }), state.nights[i].cardChoices.contains(id) else { throw .cardNotAvailable }
        if state.nights[i].cardID == nil { state.nights[i].cardID = id } else { state.nights[i].bonusCardID = id }
    }
}

extension NightRecord {
    /// The cards that the user can take now. Empty after the last selection.
    public var cardChoices: [String] {
        guard let reward, let cards else { return [] }
        guard let cardID else { return cards.offered }
        return reward.hasBonus && bonusCardID == nil ? cards.all.filter { $0 != cardID } : []
    }

    /// True if this night can still bring a card at a moment before wake time.
    public func canEarnCard(at now: Date) -> Bool {
        let status = status
        guard status.mac == .onTime, !status.hasTamper else { return false }
        return checkIn == nil ? now <= schedule.bedtime : status.bed == .onTime
    }
}
