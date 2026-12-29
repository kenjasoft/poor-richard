import AppKit
import Foundation
import Testing
import PoorRichardContent
import PoorRichardTestSupport
@testable import PoorRichardCore
@testable import PoorRichardApp

extension Bench {
    var deck: CardDeck { model.deck }
    var state: AppState { model.engine.state }

    /// Lets the downloads of the day finish.
    func prepare() async {
        model.update()
        await deck.task?.value
        model.update()
    }

    /// A clean night that starts on this day. It ends at 08:00.
    func cleanNight(_ day: Int) {
        go(day, 21, 40)
        model.openCheckIn()
        model.confirmCheckIn(checkedItems: [])
        go(day + 1, 8)
    }
}

@MainActor @Suite struct CardFlowTests {
    let text = Phrases(timeZone: tokyo, locale: Locale(identifier: "en_GB"))

    // The acceptance test of Phase 7: the morning works with the network off.
    @Test func theDayPreparesTheCardsAndTheMorningNeedsNoNetwork() async throws {
        let bench = try Bench()
        #expect(bench.state.cards?.prepared == nil)
        await bench.prepare()
        let selection = try #require(bench.state.cards?.selection), prepared = try #require(bench.state.cards?.prepared)
        #expect(prepared.all.compactMap(CardCategory.init(cardID:)) == selection.all)
        #expect(Set(bench.deck.library.waiting.map(\.category)).isSuperset(of: selection.all))
        bench.web.change { $0.isOnline = false }

        bench.go(1, 21, 30)
        let night = try #require(bench.state.openNight)
        let names = selection.offered.map(text.shortName).joined(separator: " · ")
        #expect(text.cardLine(night, categories: bench.state.cards!.categories, now: bench.time.now) == "Go to bed by 22:30. Then you can choose a card tomorrow morning: \(names)")
        bench.cleanNight(1)
        #expect(bench.model.morningPanel != nil)
        #expect(bench.model.openReward?.cardChoices == prepared.offered)
        for id in prepared.all { #expect(bench.deck.library.card(id) != nil) }
        bench.model.selectCard(prepared.offered[0])
        #expect(bench.deck.library.collection.map(\.id) == [prepared.offered[0]])
        #expect(bench.state.lastSettledNight?.cardID == prepared.offered[0])
        try bench.restart()
        #expect(bench.deck.library.collection.map(\.id) == [prepared.offered[0]])
    }

    @Test func withoutANetworkBundledCardsReplaceTheOthers() async throws {
        let bench = try Bench()
        bench.web.change { $0.isOnline = false }
        await bench.prepare()
        #expect(bench.state.cards?.prepared == nil || Set(bench.state.cards!.selection.all).isSubset(of: CardCategory.bundled))
        bench.go(1, 20, 30) // The wind-down starts.
        let prepared = try #require(bench.state.cards?.prepared)
        #expect(prepared.offered.count == 3 && Set(prepared.offered).count == 3)
        #expect(Set(bench.state.cards!.categories) == Set(CardCategory.bundled))
        bench.cleanNight(1)
        #expect(bench.model.openReward?.cardChoices.count == 3)
    }

    @Test func aFailedDownloadTriesAgainAfterOneHour() async throws {
        let bench = try Bench()
        bench.web.change { $0.isOnline = false }
        await bench.prepare()
        let first = bench.web.requests.count
        #expect(first > 0)
        bench.web.change { $0.isOnline = true }
        bench.go(1, 12, 59)
        await bench.prepare()
        #expect(bench.web.requests.count == first)
        bench.go(1, 13, 0)
        await bench.prepare()
        #expect(bench.state.cards?.prepared != nil)
        // During the wind-down, there are no downloads.
        bench.go(1, 20, 30)
        let count = bench.web.requests.count
        await bench.prepare()
        #expect(bench.web.requests.count == count)
    }

    /// Plan 6.4 with real nights and real card contents: missed, missed, clean, clean, clean.
    @Test func theFadeRuleWithCards() async throws {
        let bench = try Bench()
        var options: [Int] = []
        for (i, isClean) in [false, false, true, true, true].enumerated() {
            await bench.prepare()
            if isClean { bench.cleanNight(i + 1) } else { bench.go(i + 1, 22); bench.go(i + 2, 8) }
            let choices = bench.model.openReward?.cardChoices ?? []
            options.append(choices.count)
            if let id = choices.first { bench.model.selectCard(id) }
            while let id = bench.model.openReward?.cardChoices.first { bench.model.selectCard(id) } // A bonus.
        }
        #expect(options == [0, 0, 1, 2, 3])
        #expect(bench.deck.library.collection.count >= 3)
        #expect(Set(bench.deck.library.collection.map(\.id)) == bench.model.engine.ownedCards)
    }

    @Test func theUserCanSelectTheCardLater() async throws {
        let bench = try Bench()
        await bench.prepare()
        bench.cleanNight(1)
        let offered = try #require(bench.model.openReward?.cardChoices)
        bench.model.closeMorningPanel()
        await bench.prepare() // The cards of today must not take the cards that still wait.
        #expect(Set(bench.state.cards!.prepared!.all).isDisjoint(with: bench.state.lastSettledNight!.cards!.all))
        for id in offered { #expect(bench.deck.library.card(id) != nil) }
        bench.go(2, 19)
        bench.model.selectCard(offered[2])
        #expect(bench.deck.library.collection.map(\.id) == [offered[2]])
    }

    @Test func theAnswerInTheMorningGivesTheCard() async throws {
        let bench = try Bench()
        await bench.prepare()
        let prepared = try #require(bench.state.cards?.prepared)
        bench.go(1, 21, 30)
        bench.go(2, 8)
        let question = try #require(bench.model.morningQuestion)
        #expect(bench.model.morningPanel?.day == question.day && bench.model.openReward == nil)
        #expect(text.morningQuestion(question) == "Were you in bed by 22:30?")
        #expect(text.checkInResult(question) == "You did not confirm that you went to bed")
        await bench.prepare() // The cards of the next morning must not take the cards that wait for the answer.
        #expect(Set(bench.state.cards!.prepared!.all).isDisjoint(with: prepared.all))
        for id in prepared.all { #expect(bench.deck.library.card(id) != nil) }
        try bench.restart()

        bench.model.answerMorningQuestion(true)
        #expect(bench.model.morningQuestion == nil && bench.model.openReward?.cardChoices == prepared.offered)
        #expect(text.checkInResult(bench.state.lastSettledNight!) == "In bed by 22:30 — confirmed in the morning")
        #expect(text.result(bench.state.lastSettledNight!.status) == "Successful night")
        bench.model.selectCard(prepared.offered[0])
        #expect(bench.deck.library.collection.map(\.id) == [prepared.offered[0]])
        await bench.prepare() // This download still has the topics of the old selection.
        await bench.prepare()
        #expect(bench.state.cards?.prepared?.offered.count == 3)

        bench.go(2, 21, 30)
        bench.go(3, 8)
        bench.model.answerMorningQuestion(false)
        #expect(bench.model.openReward == nil)
        #expect(text.checkInResult(bench.state.lastSettledNight!) == "In bed after 22:30 — confirmed in the morning")
        #expect(text.result(bench.state.lastSettledNight!.status) == "Late to bed")
    }

    @Test func theLockScreenDoesNotPromiseALostCard() async throws {
        let bench = try Bench()
        await bench.prepare()
        bench.go(1, 21, 30)
        bench.model.openCheckIn()
        bench.model.confirmCheckIn(checkedItems: [])
        func line() -> String { text.cardLine(bench.state.openNight!, categories: [.chess, .wisdom, .chess], now: bench.time.now) }
        #expect(line() == "You can choose a card tomorrow morning: Chess · Wisdom")
        bench.go(2, 8)
        bench.go(2, 23)
        #expect(line() == "If you were already in bed by 22:30, do not confirm now. The app asks you in the morning.")
        bench.model.openCheckIn()
        bench.model.confirmCheckIn(checkedItems: [])
        #expect(line() == "You get no card tomorrow morning.")
    }

    @Test func theWallpaperIsForOneDay() async throws {
        let bench = try Bench()
        await bench.prepare()
        bench.cleanNight(1)
        let id = try #require(bench.model.openReward?.cardChoices.first { bench.deck.library.card($0)?.picture != nil })
        bench.model.selectCard(id)
        #expect(bench.wallpaper.picture == nil) // Off by default.
        bench.model.usesCardWallpaper = true
        let picture = try #require(bench.deck.library.card(id)?.picture)
        #expect(bench.wallpaper.picture == bench.deck.library.file(of: picture))
        bench.go(2, 22)
        #expect(bench.wallpaper.picture != nil)
        bench.go(3, 6, 31) // Wake time.
        #expect(bench.wallpaper.picture == nil)
    }

    @Test func aSmallPictureIsNotAWallpaper() async throws {
        let bench = try Bench()
        bench.web.change { $0.pictureSize = (1_999, 3_000) }
        bench.model.usesCardWallpaper = true
        await bench.prepare()
        bench.cleanNight(1)
        bench.model.selectCard(try #require(bench.model.openReward?.cardChoices.first { bench.deck.library.card($0)?.picture != nil }))
        #expect(bench.wallpaper.picture == nil)
    }

    @Test func withoutTheListsTheAppStillWorks() throws {
        let bench = try Bench()
        let deck = CardDeck(content: nil, loader: bench.web, folder: bench.cards)
        #expect(deck.update(bench.model.engine, now: bench.time.now) == nil)
    }
}

@Suite struct ChessGameTests {
    @Test @MainActor func eachPieceHasItsOwnVectorDrawing() {
        let pieces = Array("rnbqkpRNBQKP").compactMap { ChessPosition(fen: "4k3/8/8/8/\($0)7/8/8/4K3 w - - 0 1")?[ChessSquare("a4")!] }
        #expect(pieces.count == 12 && Set(pieces.map(ChessPieceArt.source)).count == 12)
        for piece in pieces {
            let image = ChessPieceArt.image(piece, side: 42)
            #expect(image.isValid && image.size.width == 42)
            #expect(image.representations.allSatisfy { !($0 is NSBitmapImageRep) } && !image.representations.isEmpty)
        }
    }

    let mate = ChessPuzzle(fen: "4kb1r/p2n1ppp/4q3/4p1B1/4P3/1Q6/PPP2PPP/2KR4 w k - 1 16", solution: ["b3b8", "d7b8", "d1d8"]) // The Opera Game.
    func s(_ name: String) -> ChessSquare { ChessSquare(name)! }

    @Test func theUserFindsEachMove() {
        var game = ChessGame(mate)
        #expect(game.message == "White to move. Find the best move.")
        #expect(game.square(row: 7, column: 0) == s("a1"))
        game.click(s("e5")) // A black piece.
        #expect(game.selected == nil)
        game.click(s("b3"))
        #expect(game.targets.contains(s("b8")))
        game.click(s("b7"))
        #expect(game.message == "Qb7 is not the best move. Try again." && game.count == 0)
        game.click(s("b3")); game.click(s("b8"))
        #expect(game.count == 1 && !game.isSolved)
        game.click(s("d1")) // The answer comes first.
        #expect(game.selected == nil)
        game.playAnswer()
        #expect(game.message == "Correct. Find the next move.")
        game.playAnswer() // Now the user must move.
        #expect(game.count == 2)
        game.click(s("d1")); game.click(s("d8"))
        #expect(game.isSolved && game.position.isCheckmate)
        #expect(game.notation == "16. Qb8+ Nxb8 17. Rd8#")
    }

    @Test func theSolutionIsAvailable() {
        var game = ChessGame(mate)
        game.showSolution()
        #expect(game.isSolved && game.message == "This is the solution.")
    }

    @Test func blackIsAtTheBottomAndTheCursorMoves() {
        var game = ChessGame(ChessPuzzle(fen: "4k3/8/8/8/8/8/r7/4K3 b - - 0 40", solution: ["a2a1"]))
        #expect(game.square(row: 7, column: 7) == s("a8"))
        let start = game.cursor
        game.moveCursor(.up)
        #expect(game.cursor.rank == start.rank - 1)
        for _ in 0..<10 { game.moveCursor(.left) }
        #expect(game.cursor.file == 7)
        game.click(s("a2")); game.click(s("a1"))
        #expect(game.notation == "40… Ra1+")
    }

    @Test func anotherMateIsAlsoCorrect() {
        var game = ChessGame(ChessPuzzle(fen: "7k/R7/8/8/8/8/8/KR5Q w - - 0 1", solution: ["b1b8"]))
        #expect(!game.isSolved)
        game.click(s("h1")); game.click(s("b7"))
        #expect(game.count == 0)
        game = ChessGame(ChessPuzzle(fen: "7k/R7/8/8/8/8/8/KR6 w - - 0 1", solution: ["b1h1", "h8g8", "a7a8"]))
        game.click(s("b1")); game.click(s("b8"))
        #expect(game.isSolved)
    }
}
