import Foundation
import Testing
@testable import PoorRichardCore

extension Night {
    /// Gives one new card for each selected category.
    mutating func prepare() throws {
        engine.advance()
        let plan = state.cards!, day = plan.night
        func id(_ category: CardCategory) -> String { "\(category.rawValue)/\(day)" }
        try engine.prepareCards(PreparedCards(offered: plan.selection.offered.map(id), extra: plan.selection.extra.map(id)), for: day)
    }
}

@Suite struct CardTests {
    // Plan 6.4: the table, with real cards for each night.
    @Test(arguments: [
        ("cc", [3, 3]), ("mcc", [0, 2, 3]), ("mmccc", [0, 0, 1, 2, 3]), ("mmmmmccc", [0, 0, 0, 0, 0, 1, 2, 3]), ("macc", [0, 0, 2, 3]),
    ])
    func fadeTable(nights: String, options: [Int]) throws {
        var night = Night()
        for (i, kind) in nights.enumerated() {
            try night.prepare()
            switch kind {
            case "c": try night.cleanNight()
            case "m": night.missedNight()
            default: night.awayNight()
            }
            #expect(night.record(i + 1).cardChoices.count == options[i])
            if let first = night.record(i + 1).cardChoices.first { try night.engine.selectCard(first) }
        }
        #expect(night.engine.ownedCards.count >= options.filter { $0 > 0 }.count)
    }

    @Test func theSelectionIsReadyAtTheStartOfTheDay() throws {
        var night = Night()
        night.engine.advance()
        let first = try #require(night.state.cards)
        #expect(first.night == nov(1) && first.selection.offered.count == 3 && first.selection.extra != nil)
        #expect(first.categories == first.selection.offered)
        night.missedNight()
        let second = try #require(night.state.cards)
        #expect(second.night == nov(2) && second.selection.offered.count == 2 && second.selection.extra == nil)
    }

    @Test func aBonusIsPossibleIfTonightRepaysAllDebt() throws {
        var night = Night()
        night.go(1, 21, 30)
        try night.borrow(minutes: 5) // Debt 15.
        night.goToMorning()
        #expect(night.state.debt == 15 && night.state.cards?.selection.extra == nil) // Only 2 options.
        try night.cleanNight()
        #expect(night.state.debt == 0 && night.state.cards?.selection.extra != nil)
    }

    @Test func onlyCorrectCardsAreAccepted() throws {
        var night = Night()
        night.engine.advance()
        let selection = try #require(night.state.cards?.selection)
        let good = selection.offered.map { "\($0.rawValue)/1" }
        let other = CardCategory.allCases.first { !selection.all.contains($0) && !CardCategory.bundled.contains($0) }
        func refuses(_ cards: PreparedCards, _ day: SleepDay = nov(1), _ error: RuleError = .cardNotAvailable) {
            #expect(throws: error) { try night.engine.prepareCards(cards, for: day) }
        }
        refuses(PreparedCards(offered: Array(good.dropLast()), extra: nil))
        refuses(PreparedCards(offered: [good[0], good[0], good[1]], extra: nil))
        refuses(PreparedCards(offered: ["nothing/1"] + good.dropFirst(), extra: nil))
        if let other { refuses(PreparedCards(offered: ["\(other.rawValue)/1"] + good.dropFirst(), extra: nil)) }
        refuses(PreparedCards(offered: good, extra: nil), nov(2), .notAvailableNow)
        try night.engine.prepareCards(PreparedCards(offered: ["wisdom/x", "chess/x", "wisdom/y"], extra: nil), for: nov(1)) // Bundled cards replace all others.
        #expect(night.state.cards?.categories == [.wisdom, .chess, .wisdom])
        refuses(PreparedCards(offered: good, extra: nil), nov(1), .notAvailableNow) // The first call is final.
    }

    @Test func oneCardAndABonusCard() throws {
        var night = Night()
        for seed in 1...50 where night.state.lastSettledNight?.reward?.hasBonus != true { // Until the bonus comes.
            night = Night(seed: UInt64(seed))
            try night.prepare()
            #expect(throws: RuleError.cardNotAvailable) { try night.engine.selectCard("chess/1") }
            try night.cleanNight()
        }
        let cards = try #require(night.record(1).cards)
        #expect(night.record(1).reward?.hasBonus == true)
        #expect(night.record(1).cardChoices == cards.offered) // The extra card is not visible yet.
        try night.engine.selectCard(cards.offered[1])
        #expect(night.record(1).cardChoices == [cards.offered[0], cards.offered[2], cards.extra!])
        #expect(throws: RuleError.cardNotAvailable) { try night.engine.selectCard(cards.offered[1]) }
        try night.engine.selectCard(cards.extra!)
        #expect(night.record(1).cardChoices.isEmpty)
        #expect(throws: RuleError.cardNotAvailable) { try night.engine.selectCard(cards.offered[0]) }
        #expect(night.engine.ownedCards == [cards.offered[1], cards.extra!])
        // A card that the user has never comes again.
        let plan = try #require(night.state.cards)
        let again = [cards.offered[1]] + ["wisdom/1", "chess/1"]
        #expect(throws: RuleError.cardNotAvailable) { try night.engine.prepareCards(PreparedCards(offered: again, extra: nil), for: plan.night) }
    }

    @Test func aMissedNightBringsNoCard() throws {
        var night = Night()
        try night.prepare()
        night.missedNight()
        #expect(night.record(1).cardChoices.isEmpty) // The cards only wait for the answer in the morning.
        #expect(throws: RuleError.cardNotAvailable) { try night.engine.selectCard("wisdom/1") }
    }

    @Test func theLockScreenKnowsIfACardIsPossible() throws {
        var night = Night()
        night.go(1, 21, 30)
        #expect(night.state.openNight!.canEarnCard)
        night.go(1, 22, 31)
        #expect(night.state.openNight!.canEarnCard) // The user can still answer in the morning.
        try night.engine.checkIn()
        #expect(!night.state.openNight!.canEarnCard) // Too late.
        night.goToMorning()
        night.go(2, 22, 0)
        try night.engine.checkIn()
        night.go(3, 2, 0)
        #expect(night.state.openNight!.canEarnCard) // On time.
        night.goToMorning()
        night.go(3, 21, 30)
        try night.borrow(minutes: 1)
        #expect(!night.state.openNight!.canEarnCard)
    }

    @Test func aChangeOfTheCategoriesStartsTheSelectionAgain() throws {
        var night = Night()
        try night.prepare()
        var settings = RuleSettings()
        settings.enabledCategories = [.chess, .wisdom, .space]
        try night.engine.changeSettings(to: settings) // The setup period.
        #expect(night.state.cards?.prepared == nil)
        #expect(Set(night.state.cards!.selection.offered) == settings.enabledCategories && night.state.cards!.selection.extra == nil)
        night.missedNight()
        settings.enabledCategories = Set(CardCategory.allCases)
        settings.wisdomTexts = [.meditations]
        let before = night.state.cards
        try night.engine.changeSettings(to: settings)
        #expect(night.state.cards == before) // Neutral: from the next night.
        #expect(night.engine.tonightSettings.wisdomTexts.count == 4)
        settings.wisdomTexts = []
        #expect(settings.problems == [.noWisdomText])
    }

    /// Settings from the version with six categories: the new ones start enabled, and the choice of the user stays.
    @Test func newCategoriesStartEnabled() throws {
        var settings = RuleSettings()
        settings.enabledCategories = [.chess, .wisdom, .space]
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(RuleSettings.self, from: data) == settings)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["knownCategories"] = nil
        let old = try JSONDecoder().decode(RuleSettings.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.enabledCategories == [.chess, .wisdom, .space, .mathematics, .poems, .places, .nature, .inventions, .thoughtExperiments])
    }

    /// A state from Phase 6 has no cards. It must not be "damaged".
    @Test func anOldStateStillWorks() throws {
        var night = Night()
        try night.cleanNight()
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(night.state)) as? [String: Any])
        json["cards"] = nil
        var settings = try #require(json["settings"] as? [String: Any])
        settings["wisdomTexts"] = nil
        json["settings"] = settings
        let old = try JSONDecoder().decode(AppState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.settings.wisdomTexts.count == 4)
        var engine = RulesEngine(state: old, time: night.time)
        engine.advance()
        #expect(engine.state.cards?.night == nov(2))
        #expect(engine.state.lastSettledNight?.cardChoices.isEmpty == true)
    }
}
