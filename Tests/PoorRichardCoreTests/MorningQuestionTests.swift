import Foundation
import Testing
import PoorRichardTestSupport
@testable import PoorRichardCore

@Suite struct MorningQuestionTests {
    @Test func yesIsTheSameAsAnOnTimeCheckIn() throws {
        var evening = Night(), morning = Night()
        try evening.prepare()
        try morning.prepare()
        try evening.cleanNight()
        morning.missedNight()
        #expect(evening.engine.morningQuestion == nil)
        #expect(morning.engine.morningQuestion?.day == nov(1))
        #expect(morning.record(1).status.bed == .none && morning.record(1).reward == nil)

        try morning.engine.answerMorningQuestion(true)
        #expect(morning.record(1).status == evening.record(1).status)
        #expect(morning.record(1).reward == evening.record(1).reward)
        #expect(morning.record(1).cardChoices == evening.record(1).cardChoices && !morning.record(1).cardChoices.isEmpty)
        #expect(morning.state.reward == evening.state.reward)
        #expect(morning.state.debt == 0)
        #expect(morning.state.cards?.night == nov(2) && morning.state.cards?.selection.offered.count == 3)
        try morning.engine.selectCard(morning.record(1).cardChoices[0])
        #expect(morning.engine.morningQuestion == nil)
        #expect(throws: RuleError.notAvailableNow) { try morning.engine.answerMorningQuestion(false) }
    }

    @Test func noIsTheSameAsALateCheckIn() throws {
        var night = Night()
        try night.prepare()
        night.missedNight()
        try night.engine.answerMorningQuestion(false)
        #expect(night.record(1).status.bed == .late(minutes: nil))
        #expect(night.record(1).status.overall == .missed && NightMark(night.record(1).status) == .missedByBed)
        #expect(night.record(1).cardChoices.isEmpty && night.record(1).cards == nil)
        #expect(night.state.reward.optionLevel == 2 && night.state.debt == 0)
        let month = MonthSummary(year: 2026, month: 11, nights: night.state.nights)
        #expect(month.lateToBed == 1 && month.noCheckIn == 0)
    }

    @Test func theQuestionEndsAtTheNextWindDown() throws {
        var night = Night()
        night.missedNight()
        night.go(2, 20, 29)
        #expect(night.engine.morningQuestion != nil)
        night.go(2, 20, 30)
        #expect(night.engine.morningQuestion == nil)
        #expect(throws: RuleError.notAvailableNow) { try night.engine.answerMorningQuestion(true) }
        #expect(night.record(1).status.bed == .none && night.state.reward.optionLevel == 2)
    }

    /// Without an answer, the option level falls. A later "yes" gives back only the level of that night.
    @Test func theOptionLevelFollowsTheAnswers() throws {
        var night = Night()
        night.missedNight()
        night.missedNight()
        #expect(night.state.reward.optionLevel == 1)
        try night.engine.answerMorningQuestion(true)
        #expect(night.record(2).reward?.options == 2)
        #expect(night.state.reward.optionLevel == 3)
        for day in 3...5 {
            night.missedNight()
            try night.engine.answerMorningQuestion(true)
            #expect(night.record(day).reward?.options == 3)
        }
        #expect(CleanRow(nights: night.state.nights).current == 4)
    }

    @Test func aNightWithBorrowedTimeStaysMissed() throws {
        var night = Night()
        night.go(1, 21, 30)
        try night.borrow()
        night.goToMorning()
        #expect(night.engine.morningQuestion != nil)
        try night.engine.answerMorningQuestion(true)
        #expect(night.record(1).status.bed == .onTime && night.record(1).status.overall == .missed)
        #expect(night.record(1).reward == nil && night.state.reward.optionLevel == 2 && night.state.debt == 45)
    }

    @Test func noQuestionAfterACheckIn() throws {
        var night = Night()
        night.go(1, 23)
        try night.engine.checkIn()
        night.goToMorning()
        #expect(night.engine.morningQuestion == nil)
    }

    /// The user closes the Mac at 19:30 and goes to bed on time.
    @Test(arguments: [true, false, nil]) func anAwayNightCountsOnlyAfterYes(answer: Bool?) throws {
        var night = Night()
        night.missedNight() // Option level 2.
        try night.prepare()
        night.awayNight()
        #expect(night.engine.morningQuestion?.day == nov(2) && night.record(2).status.isAway)
        if let answer { try night.engine.answerMorningQuestion(answer) }
        let record = night.record(2)
        if answer == true {
            #expect(record.status.overall == .clean && record.reward?.options == 2 && record.cardChoices.count == 2)
            #expect(night.state.reward.optionLevel == 3)
        } else {
            #expect(record.status.isAway && record.reward == nil && record.cardChoices.isEmpty)
            #expect(night.state.reward.optionLevel == 2)
        }
        night.go(3, 20, 30)
        #expect(night.record(2).status == record.status && night.engine.morningQuestion == nil)
    }

    @Test func afterSomeDaysTheQuestionIsOnlyAboutTheLastNight() throws {
        var night = Night()
        night.go(6, 12) // The Mac was off.
        #expect(night.engine.morningQuestion?.day == nov(5))
        try night.engine.answerMorningQuestion(true)
        #expect(night.state.nights.map(\.status.overall) == [.away, .away, .away, .away, .clean])
        #expect(night.record(5).reward != nil && night.record(5).cardChoices.isEmpty) // The app had no time to prepare cards.
    }

    @Test func anAwayNightWithATamperEventHasNoQuestion() {
        var night = Night()
        night.go(1, 18)
        night.engine.record(PowerEvent(time: at(11, 1, 19), kind: .sleep))
        night.engine.record(TamperEvent(time: at(11, 1, 23), kind: .clockChanged))
        night.goToMorning()
        #expect(night.record(1).status.isAway && night.engine.morningQuestion == nil)
    }

    @Test func theFileKeepsTheQuestionAndAcceptsOldFiles() throws {
        var night = Night()
        night.missedNight()
        let data = try JSONEncoder().encode(night.state)
        #expect(try JSONDecoder().decode(AppState.self, from: data) == night.state)
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(old.removeValue(forKey: "rewardBeforeAnswer") != nil)
        let state = try JSONDecoder().decode(AppState.self, from: JSONSerialization.data(withJSONObject: old))
        let engine = RulesEngine(state: state, time: night.time)
        #expect(engine.morningQuestion == nil && state.nights == night.state.nights)
    }
}
