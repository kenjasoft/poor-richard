import Foundation
import ImageIO
import PoorRichardCore
import PoorRichardTestSupport
import Testing
@testable import PoorRichardContent

extension FakeWeb: ContentLoading {
    public func data(from url: URL) async throws -> Data {
        guard let data = try answer(url) else { throw ContentError.status(404) }
        return data
    }
}

let contentFolder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Content").standardizedFileURL
let morning = SleepDay(year: 2026, month: 11, day: 3)

/// The rules for each card, also for real downloads.
func check(_ card: Card, folder: URL, _ location: SourceLocation = #_sourceLocation) {
    let words = card.text.split(whereSeparator: \.isWhitespace).count
    #expect(Card.wordRange.contains(words), "\(card.id): \(words) words", sourceLocation: location)
    #expect(!card.title.isEmpty && !card.title.contains("<"), sourceLocation: location)
    #expect(CardCategory(cardID: card.id) == card.category, sourceLocation: location)
    #expect(!card.credits.isEmpty, sourceLocation: location)
    for credit in card.credits { #expect(!credit.text.contains("<") && !credit.text.isEmpty, sourceLocation: location) }
    if let picture = card.picture {
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: picture.file).path), sourceLocation: location)
        #expect(max(picture.width, picture.height) <= PictureFile.largestSide, sourceLocation: location)
    }
    if card.category == .chess { #expect(card.puzzle?.isValid == true, sourceLocation: location) }
    if [.artworks, .history, .space, .places, .nature].contains(card.category) { #expect(card.picture != nil, sourceLocation: location) }
}

@Suite struct BundledContentTests {
    let index = try! ContentIndex(folder: contentFolder)

    @Test func eachBundledCardIsValid() {
        let cards = index.wisdom.map(CardMaker.wisdom) + index.chess.games.map(CardMaker.chess) + index.chess.puzzles.map { CardMaker.chess($0, index.chess.themes[$0.theme]!) }
            + index.poems.map(CardMaker.poem)
        for card in cards { check(card, folder: contentFolder) }
        #expect(Set(cards.map(\.id)).count == cards.count)
        for text in WisdomText.allCases { #expect(index.wisdom.contains { $0.text == text }) }
        for book in PoemBook.allCases { #expect(index.poems.contains { $0.book == book }) }
    }

    @Test func theListsAreLongAndHaveNoDuplicates() {
        #expect(index.artworks.count >= 150 && Set(index.artworks.map(\.id)).count == index.artworks.count)
        #expect(index.space.count >= 80 && Set(index.space).count == index.space.count)
        for category in ContentIndex.articleCategories { #expect(index.articles[category]!.count >= 100, "\(category)") }
        let articles = index.articles.values.flatMap(\.self)
        #expect(Set(articles).count == articles.count) // An article belongs to one category only.
        #expect(index.poems.count >= 150)
        #expect(index.chess.games.count + index.chess.puzzles.count >= 300)
    }

    /// The position of each game comes from its moves, and the solution continues them.
    @Test func aSolutionWithMateEndsWithMate() throws {
        for id in ["opera-1858", "immortal-1851", "evergreen-1852", "reti-1910", "legal"] {
            let game = try #require(index.chess.games.first { $0.id == id })
            var position = try #require(ChessPosition(fen: game.fen))
            for move in game.solution { position.move(ChessMove(move)!) }
            #expect(position.isCheckmate, "\(id)")
        }
    }
}

@Suite struct LicenseTests {
    @Test(arguments: [("pd", "Public domain"), ("cc0", "CC0"), ("cc-by-4.0", "CC BY 4.0"), ("cc-by-sa-3.0", "CC BY-SA 3.0"), ("cc-by-sa-2.0-de", "CC BY-SA 2.0 DE")])
    func allowed(code: String, name: String) throws {
        let license = try #require(License(commonsCode: code))
        #expect(license.name == name)
        #expect(try JSONDecoder().decode(License.self, from: JSONEncoder().encode(license)) == license)
    }

    @Test(arguments: ["", "gfdl", "fal", "cc-by-nc-2.0", "cc-by-nc-sa-4.0", "cc-by-nd-4.0", "cc-by-sa", "non-free", "attribution", "pdx", "cc-by-9.0"])
    func refused(code: String) {
        #expect(License(commonsCode: code) == nil)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(License.self, from: Data("{\"name\":\"\(code)\"}".utf8)) }
    }
}

@Suite struct TextTests {
    @Test func theExcerptEndsAtASentence() throws {
        let text = try #require(TextTools.excerpt(FakeWeb.text("He") + " " + FakeWeb.text("She")))
        #expect(text.split(separator: " ").count == 117)
        #expect(text.hasSuffix("."))
        #expect(TextTools.excerpt("Too short.") == nil)
        #expect(TextTools.excerpt(String(repeating: "word ", count: 200)) == nil) // One sentence that is too long.
        #expect(TextTools.excerpt("The area is {\\displaystyle A=r^{2}} here. " + FakeWeb.text("He")) == nil) // A formula is not readable.
    }

    @Test func anAbbreviationIsNotTheEnd() {
        #expect(TextTools.sentences("J. S. Bach was born c. 1685 in Eisenach. He was a composer.").count == 2)
        #expect(TextTools.clean("Gravity ( ; from Latin) is  a force ( ).") == "Gravity (from Latin) is a force.")
        #expect(TextTools.clean("Sputnik 2 (Russian pronunciation: [ˈsputnʲɪk], Russian: Спутник-2), or PS-2 (1957), flew.") == "Sputnik 2, or PS-2 (1957), flew.")
        #expect(TextTools.clean("Kyoto (京都市, Kyōto-shi) is a city (in Japan).") == "Kyoto is a city (in Japan).")
        #expect(TextTools.clean("A turbine ( or ) turns, and a sum (or) stays.") == "A turbine turns, and a sum (or) stays.")
        #expect(TextTools.clean("Dimetrodon ( or ; lit. two teeth) lived.") == "Dimetrodon (lit. two teeth) lived.")
        #expect(TextTools.clean(". Heat moves.") == "Heat moves.")
        #expect(TextTools.name(html: "Dieter (dino) https://de.wikipedia.org/wiki/X") == "Dieter (dino)")
        #expect(TextTools.name(html: "The uploader was <b>H</b> at Wikipedia.") == "The uploader was H at Wikipedia")
        #expect(TextTools.name(html: "Charles J.") == "Charles J.")
        #expect(TextTools.plain(html: "<b>Ada</b> &amp; Bob") == "Ada & Bob")
        #expect(TextTools.plain(html: "Ada&#160;B&#xE9;la &#39;x&#039; &#8211; &amp;#39; &#9999999;y") == "Ada Béla 'x' – &#39; y")
    }

    @Test(arguments: [(248, false), (499, false), (500, true)]) func aVerySmallSpacePictureIsNotUsable(width: Int, isUsable: Bool) throws {
        let item = """
            {"data": [{"nasa_id": "PIA1", "title": "Clouds", "description": "\(FakeWeb.text("The rover"))", "secondary_creator": "NASA/JPL"}],
             "links": [{"href": "https://images-assets.nasa.gov/image/PIA1/PIA1~orig.jpg", "render": "image", "width": \(width), "size": 6900}]}
            """
        #expect((SpaceLibrary.text(of: try JSONDecoder().decode(SpaceLibrary.Item.self, from: Data(item.utf8))) != nil) == isUsable)
    }

    @Test func aPartOfAWordIsNotAHardEvent() {
        for text in ["Marie Curie studied physics.", "She studies the skill of grapes.", "The chief executive met a patriot.", "The first snapshot.", "A deadline."] { #expect(CardMaker.isCalm(text), "\(text)") }
        for text in ["He died.", "Two men die.", "Three people were killed.", "The king is executed.", "A riot starts.", "The president is shot dead.", "A gunshot."] { #expect(!CardMaker.isCalm(text), "\(text)") }
    }

    @Test func webAddresses() {
        #expect(URL(clean: "http://a.org/b?utm_source=x&c=1")?.absoluteString == "https://a.org/b?c=1")
        #expect(URL(clean: "http://a.org/a b.jpg")?.absoluteString == "https://a.org/a%20b.jpg")
        #expect(URL(clean: "file:///etc/hosts") == nil)
        #expect(URL("https://a.org", ["q": "a+b & c"]).absoluteString == "https://a.org?q=a%2Bb%20%26%20c")
    }
}

@Suite struct CardMakerTests {
    let web = FakeWeb()
    let folder = FileManager.default.temporaryDirectory.appending(path: "cards-\(UUID())")
    var maker: CardMaker { CardMaker(index: try! ContentIndex(folder: contentFolder), loader: web, folder: folder) }

    func make(_ category: CardCategory, avoiding used: Set<String> = []) async throws -> Card {
        try await maker.card(category, on: morning, avoiding: used, texts: Set(WisdomText.allCases))
    }

    @Test(arguments: CardCategory.allCases) func eachCategoryGivesAValidCard(category: CardCategory) async throws {
        let card = try await make(category)
        #expect(card.category == category)
        check(card, folder: folder)
        #expect(try JSONDecoder().decode(Card.self, from: JSONEncoder().encode(card)) == card)
    }

    @Test func theCreditsAreComplete() async throws {
        let art = try await make(.artworks)
        #expect(art.subtitle == "Vincent van Gogh, 1889. Oil on canvas.")
        #expect(art.credits.map(\.license.name) == ["CC BY-SA 4.0", "CC0"])
        let science = try await make(.science)
        #expect(science.credits[0].text == "Excerpt from Wikipedia: \(science.title)")
        #expect(science.credits[1] == Credit("Picture: Ada & Bob, Wikimedia Commons", license: License(commonsCode: "cc-by-sa-4.0")!, source: URL(string: "https://commons.wikimedia.org/wiki/File:P.jpg")))
        #expect(science.readMore?.absoluteString == "https://en.wikipedia.org/wiki/Page")
        let space = try await make(.space)
        #expect(space.credits[0].text == "Text and picture: NASA/JPL-Caltech")
    }

    @Test(arguments: ["cc-by-nc-2.0", "gfdl", ""]) func aPictureWithAnotherLicenseNeverShows(license: String) async throws {
        web.change { $0.license = license }
        let card = try await make(.science)
        #expect(card.picture == nil && card.credits.count == 1)
        for category in [CardCategory.history, .places, .nature] { await #expect(throws: ContentError.notUsable) { try await make(category) } }
        #expect(try await make(.mathematics).picture == nil)
        #expect(!web.requests.contains { $0.host() == "upload.wikimedia.org" })
    }

    @Test func aPictureThatNeedsAnAuthorMustHaveOne() async throws {
        web.change { $0.artist = "" }
        #expect(try await make(.science).picture == nil)
        web.change { $0.license = "pd" }
        #expect(try await make(.science).credits[1].text == "Picture: Wikimedia Commons")
    }

    @Test func aProtectedArtworkIsNotACard() async {
        web.change { $0.isPublicDomain = false }
        await #expect(throws: ContentError.notUsable) { try await make(.artworks) }
        #expect(!web.requests.contains { $0.host() == "images.metmuseum.org" })
    }

    @Test(arguments: ["NASA/ESA/Hubble", "NASA/JPL-Caltech/University of Arizona", "SpaceX", "NASA/John Smith", ""])
    func aSpacePictureOfAnotherOwnerIsNotACard(credit: String) async {
        web.change { $0.spaceCredit = credit }
        await #expect(throws: ContentError.notUsable) { try await make(.space) }
    }

    @Test func aSpaceTextWithACopyrightNoteIsNotACard() async {
        web.change { $0.spaceText += " Copyright 2020 Jane Smith." }
        await #expect(throws: ContentError.notUsable) { try await make(.space) }
    }

    @Test func aCalmEventComesFirst() async throws {
        for _ in 0..<5 { #expect(try await make(.history).id == "history/11-03-1979-Event 0") }
        let card = try await make(.history, avoiding: ["history/11-03-1979-Event 0"])
        #expect(card.id == "history/11-03-1980-Event 1")
        #expect(card.subtitle == "November 3, 1980")
        #expect(card.date == morning)
        await #expect(throws: ContentError.notUsable) { try await make(.history, avoiding: ["history/11-03-1979-Event 0", "history/11-03-1980-Event 1"]) }
    }

    @Test func withoutANetworkOnlyBundledCardsWork() async throws {
        web.change { $0.isOnline = false }
        for category in CardCategory.allCases where !CardCategory.bundled.contains(category) { await #expect(throws: URLError.self) { try await make(category) } }
        for category in CardCategory.bundled { check(try await make(category), folder: folder) }
    }

    @Test func aCardNeverRepeats() throws {
        var used = Set<String>()
        let index = try ContentIndex(folder: contentFolder)
        for i in 0..<(index.chess.games.count + index.chess.puzzles.count) {
            let card = try #require(maker.bundledCard(.chess, avoiding: used, texts: []))
            #expect(used.insert(card.id).inserted)
            #expect((card.credits.count == 1) == (i < index.chess.games.count)) // The famous games come before the puzzles.
        }
        #expect(maker.bundledCard(.chess, avoiding: used, texts: []) == nil)
        for _ in 0..<20 { #expect(maker.bundledCard(.wisdom, avoiding: [], texts: [.taoTeChing])!.id.hasPrefix("wisdom/taoTeChing/")) }
    }

    @Test func thePictureIsNotTransparentAndNotTooLarge() async throws {
        web.change { $0.pictureSize = (6_000, 3_000) }
        let card = try await make(.science), picture = try #require(card.picture)
        #expect(picture.width == 3_840 && picture.height == 1_920 && picture.isWallpaper)
        let source = CGImageSourceCreateWithURL(folder.appending(path: picture.file) as CFURL, nil)!
        #expect([CGImageAlphaInfo.none, .noneSkipLast, .noneSkipFirst].contains(CGImageSourceCreateImageAtIndex(source, 0, nil)!.alphaInfo))
    }
}

@Suite struct LibraryTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "library-\(UUID())")
    func card(_ id: String, date: SleepDay? = nil) -> Card { Card(id: id, category: .science, title: id, text: "", credits: [], date: date) }

    @Test func theCollectionSurvivesARestart() throws {
        var library = CardLibrary(folder: folder)
        try library.add(card("science/A"))
        try library.add(card("science/A"))
        try library.add(card("science/B"))
        try library.collect("science/A", night: morning)
        try library.collect("science/A", night: morning)
        let again = CardLibrary(folder: folder)
        #expect(again.waiting.map(\.id) == ["science/B"])
        #expect(again.collection.map(\.id) == ["science/A"])
        #expect(again.card("science/A") != nil && again.card("science/C") == nil)
    }

    @Test func aDamagedFileStays() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: folder.appending(path: "cards.json"))
        #expect(CardLibrary(folder: folder).collection.isEmpty)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "cards.json.damaged").path))
    }

    @Test func oldHistoryCardsGoAway() throws {
        var library = CardLibrary(folder: folder)
        for (id, day) in [("science/1", 2), ("science/2", 2), ("science/3", 3)] { try library.add(card(id, date: SleepDay(year: 2026, month: 11, day: day))) }
        try library.add(card("science/4"))
        try library.removeOld(before: morning, except: ["science/2"])
        #expect(library.waiting.map(\.id) == ["science/2", "science/3", "science/4"])
    }
}

/// Real downloads. `LIVE_CARDS=3 swift test --filter LiveContentTests` makes 3 cards for each category.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE_CARDS"] != nil))
struct LiveContentTests {
    @Test(arguments: CardCategory.allCases.filter { !CardCategory.bundled.contains($0) }) func realCards(category: CardCategory) async throws {
        let folder = ProcessInfo.processInfo.environment["LIVE_FOLDER"].map { URL(filePath: $0) } ?? FileManager.default.temporaryDirectory.appending(path: "live-\(UUID())")
        let maker = CardMaker(index: try ContentIndex(folder: contentFolder), loader: WebLoader(cache: nil), folder: folder)
        var used = Set<String>(), report = ""
        for i in 0..<Int(ProcessInfo.processInfo.environment["LIVE_CARDS"]!)! {
            let day = SleepDay(year: 2027, month: i % 12 + 1, day: (i * 7) % 28 + 1)
            let card = try await maker.card(category, on: day, avoiding: used, texts: [])
            used.insert(card.id)
            check(card, folder: folder)
            report += "\(card.id)\n  \(card.title) | \(card.subtitle ?? "-") | \(card.picture.map { "\($0.file) \($0.width)x\($0.height)" } ?? "no picture")\n  \(card.text)\n"
            for credit in card.credits { report += "  * \(credit.text), \(credit.license.name) \(credit.source?.absoluteString ?? "-")\n" }
        }
        try report.write(to: folder.appending(path: "\(category.rawValue).txt"), atomically: true, encoding: .utf8)
    }
}
