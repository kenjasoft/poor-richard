import Foundation
import PoorRichardCore

/// Makes complete cards: it selects an entry of the index, loads the text and the picture, and checks the licenses.
public struct CardMaker: Sendable {
    /// The number of entries that it tries for one card. An entry can be unusable, for example after a change of a license.
    private static let attempts = 5

    let index: ContentIndex
    let loader: any ContentLoading
    let folder: URL

    /// - Parameter folder: the folder for the pictures.
    public init(index: ContentIndex, loader: any ContentLoading, folder: URL) {
        self.index = index
        self.loader = loader
        self.folder = folder
    }

    /// - Parameters:
    ///   - date: the day when the user sees the card.
    ///   - used: cards that the user has, or that wait already.
    public func card(_ category: CardCategory, on date: SleepDay, avoiding used: Set<String>, texts: Set<WisdomText>) async throws -> Card {
        switch category {
        case .chess, .wisdom, .poems:
            guard let card = bundledCard(category, avoiding: used, texts: texts) else { throw ContentError.nothingLeft }
            return card
        case .artworks: return try await first(index.artworks, avoiding: used) { "artworks/\($0.id)" } make: { try await artwork($0) }
        case .space: return try await first(index.space, avoiding: used) { "space/\($0)" } make: { try await space($0) }
        case .history: return try await history(date, avoiding: used)
        case .science, .mathematics, .places, .nature, .inventions, .thoughtExperiments:
            return try await first(index.articles[category] ?? [], avoiding: used) { "\(category.rawValue)/\($0)" } make: { try await article($0, category) }
        }
    }

    private func first<Entry>(_ entries: [Entry], avoiding used: Set<String>, id: (Entry) -> String, make: (Entry) async throws -> Card) async throws -> Card {
        var failure: any Error = ContentError.nothingLeft
        for entry in entries.filter({ !used.contains(id($0)) }).shuffled().prefix(Self.attempts) {
            do { return try await make(entry) } catch let error as URLError { throw error } catch { failure = error } // Without a network, more attempts do not help.
        }
        throw failure
    }

    /// The HEIC encoder waits for another thread. If it blocks all threads of the Swift thread pool, it never ends, so it has its own queue.
    private static let encoder = DispatchQueue(label: "com.kenjasoft.poorrichard.pictures")

    private func picture(_ url: URL, id: String) async throws -> Picture {
        let data = try await loader.data(from: url), folder = folder
        return try await withCheckedThrowingContinuation { result in
            Self.encoder.async { result.resume(with: Result { try PictureFile.save(data, id: id, in: folder) }) }
        }
    }

    // MARK: Categories with downloads

    func artwork(_ entry: ContentIndex.Artwork) async throws -> Card {
        let object = try await Museum(loader: loader).object(entry.id)
        guard let url = object.pictureURL else { throw ContentError.notUsable }
        let article = try await Wikimedia(loader: loader).article(entry.article)
        guard let text = TextTools.excerpt(article.introduction) else { throw ContentError.notUsable }
        let id = "artworks/\(entry.id)"
        return Card(id: id, category: .artworks, title: TextTools.plain(html: object.title), subtitle: object.subtitle, text: text, credits: [article.credit, object.credit],
                    readMore: article.url, picture: try await picture(url, id: id))
    }

    func space(_ entry: String) async throws -> Card {
        let item = try await SpaceLibrary(loader: loader).item(entry)
        guard let data = item.data.first, let text = SpaceLibrary.text(of: item), let url = item.picture else { throw ContentError.notUsable }
        let id = "space/\(entry)"
        var page = URLComponents(string: "https://images.nasa.gov")!
        page.path = "/details/\(entry)"
        let credit = [data.secondary_creator, data.photographer].compactMap(\.self).first { !$0.isEmpty } ?? "NASA"
        return Card(id: id, category: .space, title: TextTools.clean(data.title), text: text, credits: [Credit("Text and picture: \(credit)", license: .publicDomain, source: page.url)],
                    readMore: page.url, picture: try await picture(url, id: id))
    }

    /// A place or a living thing without a picture is not a good card.
    private static let needPicture: Set<CardCategory> = [.places, .nature]

    func article(_ title: String, _ category: CardCategory) async throws -> Card {
        let wikimedia = Wikimedia(loader: loader)
        let article = try await wikimedia.article(title)
        guard let text = TextTools.excerpt(article.introduction) else { throw ContentError.notUsable }
        var card = Card(id: "\(category.rawValue)/\(title)", category: category, title: article.title, text: text, credits: [article.credit], readMore: article.url)
        try await add(wikimedia.picture(of: article), to: &card)
        guard card.picture != nil || !Self.needPicture.contains(category) else { throw ContentError.notUsable }
        return card
    }

    /// Without an allowed license, the card has no picture.
    private func add(_ source: Wikimedia.CommonsPicture?, to card: inout Card) async throws {
        guard let source else { return }
        do { card.picture = try await picture(source.url, id: card.id) } catch let error as URLError { throw error } catch { return }
        card.credits.append(source.credit)
    }

    /// A morning card must be calm, so these events come only if there is no other one.
    private static var hard: Regex<Substring> { /(?i)\bkill|massacre|murder|bomb|attack|assassinat|terror|execut(?!ive)|crash|shoot|\bshot|gunshot|genocide|war\b|battle|\bdead(?!line)|death|\bdie[ds]?\b|casualt|hostage|\briot|invade|invasion|troops|suicide|earthquake|disaster|hijack|lynch|slave|\brape|holocaust|explo[ds]|coup\b/ }

    public static func isCalm(_ text: String) -> Bool { !text.contains(hard) }

    func history(_ date: SleepDay, avoiding used: Set<String>) async throws -> Card {
        let wikimedia = Wikimedia(loader: loader)
        let events = try await wikimedia.events(month: date.month, day: date.day).shuffled()
        let calm = events.filter { Self.isCalm($0.text) }
        var attempts = 10
        for event in calm + events.filter({ !Self.isCalm($0.text) }) {
            guard let year = event.year else { continue }
            for page in event.pages.prefix(2) { // The first pages are about the event. The others are only related.
                let title = page.title.replacingOccurrences(of: "_", with: " ")
                let id = String(format: "history/%02d-%02d-%d-", date.month, date.day, year) + title
                guard attempts > 0 else { throw ContentError.notUsable }
                guard !used.contains(id) else { continue }
                attempts -= 1
                let first = TextTools.clean(event.text), count = TextTools.words(first)
                let limits = max(20, Card.wordRange.lowerBound - count)...max(20, Card.wordRange.upperBound - count)
                guard count <= 90, let article = try await wikimedia.articles([title]).first, let text = TextTools.excerpt(article.introduction, words: limits),
                      let source = try await wikimedia.picture(of: article) else { continue }
                var name = DateComponents()
                (name.year, name.month, name.day) = (2000, date.month, date.day)
                let day = Calendar(identifier: .gregorian).date(from: name)!.formatted(.dateTime.month(.wide).day().locale(Locale(identifier: "en_US")))
                let list = URL(clean: "https://en.wikipedia.org/wiki/Wikipedia:Selected_anniversaries/\(day.replacingOccurrences(of: " ", with: "_"))")
                var card = Card(id: id, category: .history, title: article.title, subtitle: "\(day), \(Self.year(year))", text: "\(first)\n\n\(text)",
                                credits: [article.credit, Credit("First sentence from Wikipedia: \(day)", license: .wikipedia, source: list)], readMore: article.url, date: date)
                try await add(source, to: &card)
                if card.picture != nil { return card }
            }
        }
        throw ContentError.notUsable
    }

    private static func year(_ year: Int) -> String { year < 0 ? "\(-year) BC" : "\(year)" }

    // MARK: Bundled categories

    /// These cards need no network.
    public func bundledCard(_ category: CardCategory, avoiding used: Set<String>, texts: Set<WisdomText>) -> Card? {
        switch category {
        case .wisdom:
            guard let entry = index.wisdom.filter({ texts.contains($0.text) && !used.contains("wisdom/\($0.id)") }).randomElement() else { return nil }
            return Self.wisdom(entry)
        case .poems:
            return index.poems.filter { !used.contains("poems/\($0.id)") }.randomElement().map(Self.poem)
        case .chess:
            if let game = index.chess.games.filter({ !used.contains("chess/\($0.id)") }).randomElement() { return Self.chess(game) }
            return index.chess.puzzles.filter { !used.contains("chess/\($0.id)") }.randomElement().flatMap { puzzle in
                index.chess.themes[puzzle.theme].map { Self.chess(puzzle, $0) }
            }
        default: return nil
        }
    }

    static func wisdom(_ entry: ContentIndex.Passage) -> Card {
        Card(id: "wisdom/\(entry.id)", category: .wisdom, title: "\(entry.text.title), \(entry.place)", subtitle: entry.text.author, text: entry.passage,
             credits: [Credit("Translation: \(entry.text.translation). Text from Project Gutenberg", license: .publicDomain, source: entry.text.source)], readMore: entry.text.source)
    }

    static func poem(_ entry: ContentIndex.Poem) -> Card {
        Card(id: "poems/\(entry.id)", category: .poems, title: entry.title, subtitle: "\(entry.book.author). \(entry.book.title)", text: entry.text,
             credits: [Credit("Poem: \(entry.book.author). Text from Project Gutenberg", license: .publicDomain, source: entry.book.source)], readMore: entry.book.source)
    }

    static func chess(_ game: ContentIndex.Chess.Game) -> Card {
        var article: URL?
        if let title = game.article {
            var parts = URLComponents(string: "https://en.wikipedia.org")!
            parts.path = "/wiki/" + title.replacingOccurrences(of: " ", with: "_")
            article = parts.url
        }
        return Card(id: "chess/\(game.id)", category: .chess, title: game.title, subtitle: game.subtitle, text: game.story,
                    credits: [Credit("Text: Poor Richard", license: .cc0, source: nil)], readMore: article, puzzle: ChessPuzzle(fen: game.fen, solution: game.solution))
    }

    static func chess(_ puzzle: ContentIndex.Chess.Puzzle, _ theme: ContentIndex.Chess.Theme) -> Card {
        let page = URL(string: "https://lichess.org/training/\(puzzle.id)")
        return Card(id: "chess/\(puzzle.id)", category: .chess, title: theme.title, subtitle: "Puzzle, difficulty rating \(puzzle.rating)", text: theme.story,
                    credits: [Credit("Puzzle \(puzzle.id): Lichess", license: .cc0, source: page), Credit("Text: Poor Richard", license: .cc0, source: nil)],
                    readMore: page, puzzle: ChessPuzzle(fen: puzzle.fen, solution: puzzle.solution))
    }
}
