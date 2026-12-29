import Foundation
import Testing
import PoorRichardCore
@testable import PoorRichardApp

@Suite struct ReasonWordsTests {
    @Test func theSubjectsOfTheReasons() {
        let words = ReasonWords.common(in: [
            "I must finish the tax form today", "I need to answer an email from my boss", "The tax form is not complete yet",
            "Two emails need an answer tonight", "I want to finish this movie tonight", "One more email to the school",
        ])
        #expect(words.first?.text == "email")
        #expect(words.first?.reasons == [1, 3, 5]) // "emails" is the same word.
        #expect(words.contains { $0.text == "tax form" && $0.reasons == [0, 2] }) // One subject, not two.
        #expect(!words.contains { $0.text.contains("tonight") || $0.text.contains("movie") })
    }

    @Test func unrelatedWordsStaySeparate() {
        let reason = "One more email to the school of my daughter, because the teacher needs it"
        #expect(ReasonWords.common(in: [reason, reason]).map(\.text) == ["email", "school", "daughter", "teacher"])
    }

    @Test func fewReasonsHaveNoFrequentWords() {
        #expect(ReasonWords.common(in: []).isEmpty)
        #expect(ReasonWords.common(in: ["I must finish the tax form"]).isEmpty)
        #expect(ReasonWords.common(in: ["aaaaaaaaaaaaaaaaaaaaaaaa", "?!?!?!?!?!?!?!?!?!?!?!?!", "🙂🙂🙂🙂🙂🙂🙂🙂🙂🙂🙂🙂🙂🙂🙂🙂🙂🙂🙂🙂"]).isEmpty)
    }

    @Test func thereIsALimit() {
        let reasons = ["The dog, the cat, the horse, the bird, the fish, the mouse, the cow, and the sheep are hungry", "Food for the dog, the cat, the horse, the bird, the fish, the mouse, and the cow",
                       "The dog, the cat, the horse, the bird, the fish, and the mouse are sick", "A photo of the dog, the cat, the horse, the bird, and the fish", "The dog, the cat, the horse, and the bird",
                       "The dog, the cat, and the horse are loud", "The dog and the cat are fighting", "The dog must go outside now"]
        let words = ReasonWords.common(in: reasons)
        #expect(words.count == ReasonWords.maximum)
        #expect(words.first?.text == "dog")
        #expect(zip(words, words.dropFirst()).allSatisfy { $0.reasons.count >= $1.reasons.count })
    }
}

@Suite struct StatisticsPhraseTests {
    let text = Phrases(timeZone: tokyo, locale: Locale(identifier: "en_GB"))

    @Test func theSentences() {
        #expect(text.clock(minutesAfterNoon: 607.4) == "22:07")
        #expect(text.clock(minutesAfterNoon: 720) == "0:00")
        #expect(text.clock(minutesAfterNoon: 1439.8) == "12:00")
        #expect(text.lateness(-23.2) == "23 minutes before bedtime")
        #expect(text.lateness(1) == "1 minute after bedtime")
        #expect(text.lateness(-0.4) == "At bedtime")
        #expect(text.percent(18.0 / 26) == "69%")
        #expect(text.duration(1) == "1 minute" && text.duration(119) == "119 minutes" && text.duration(120) == "2 h" && text.duration(532) == "8 h 52 min")
        #expect(text.shortMonth(SleepDay(year: 2027, month: 1, day: 1), withYear: true) == "Jan 2027")
        #expect(text.shortMonth(SleepDay(year: 2027, month: 2, day: 1), withYear: false) == "Feb")
        #expect(text.nights(1) == "1 night")
        #expect(text.shortDay(SleepDay(year: 2026, month: 11, day: 3)) == "3 Nov")
    }
}
