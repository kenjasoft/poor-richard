import Foundation
import PoorRichardCore

/// The lists that are part of the app. `tools/BuildContent` makes them.
public struct ContentIndex: Sendable {
    public struct Artwork: Codable, Sendable {
        public var id: Int
        /// The title of its Wikipedia article.
        public var article: String
        public init(id: Int, article: String) { self.id = id; self.article = article }
    }

    public struct Passage: Codable, Sendable {
        /// Example: "taoTeChing/8".
        public var id: String
        public var text: WisdomText
        /// Example: "Chapter 8".
        public var place: String
        public var passage: String
        public init(id: String, text: WisdomText, place: String, passage: String) { self.id = id; self.text = text; self.place = place; self.passage = passage }
    }

    public struct Poem: Codable, Sendable {
        /// Example: "shakespeare/18".
        public var id: String
        public var book: PoemBook
        public var title: String
        public var text: String
        public init(id: String, book: PoemBook, title: String, text: String) { self.id = id; self.book = book; self.title = title; self.text = text }
    }

    public struct Chess: Codable, Sendable {
        public struct Game: Codable, Sendable {
            public var id: String, title: String, subtitle: String, story: String, article: String?, fen: String, solution: [String]
            public init(id: String, title: String, subtitle: String, story: String, article: String?, fen: String, solution: [String]) {
                self.id = id; self.title = title; self.subtitle = subtitle; self.story = story; self.article = article; self.fen = fen; self.solution = solution
            }
        }
        public struct Puzzle: Codable, Sendable {
            public var id: String, theme: String, rating: Int, fen: String, solution: [String]
            public init(id: String, theme: String, rating: Int, fen: String, solution: [String]) {
                self.id = id; self.theme = theme; self.rating = rating; self.fen = fen; self.solution = solution
            }
        }
        public struct Theme: Codable, Sendable { public var title: String, story: String }
        public var games: [Game], puzzles: [Puzzle], themes: [String: Theme]
        public init(games: [Game], puzzles: [Puzzle], themes: [String: Theme]) { self.games = games; self.puzzles = puzzles; self.themes = themes }
    }

    /// The categories whose cards come from Wikipedia. Each one has a list of article titles.
    public static let articleCategories: [CardCategory] = [.science, .mathematics, .places, .nature, .inventions, .thoughtExperiments]

    public var artworks: [Artwork], space: [String], articles: [CardCategory: [String]], wisdom: [Passage], poems: [Poem], chess: Chess

    /// - Parameter folder: `Content` in the repository, or its copy in the app.
    public init(folder: URL) throws {
        func read<T: Decodable>(_ name: String) throws -> T {
            try JSONDecoder().decode(T.self, from: Data(contentsOf: folder.appending(path: "\(name).json")))
        }
        artworks = try read("artworks")
        space = try read("space")
        articles = Dictionary(uniqueKeysWithValues: try Self.articleCategories.map { ($0, try read($0.rawValue)) })
        wisdom = try read("wisdom")
        poems = try read("poems")
        chess = try read("chess")
    }
}

/// The books for the category "poems". All poets died before 1940, so the texts are in the public domain.
public enum PoemBook: String, CaseIterable, Sendable, Codable {
    case shakespeare, blake, browning, dickinson, housman

    public var author: String {
        switch self {
        case .shakespeare: "William Shakespeare"
        case .blake: "William Blake"
        case .browning: "Elizabeth Barrett Browning"
        case .dickinson: "Emily Dickinson"
        case .housman: "A. E. Housman"
        }
    }

    /// The first edition and its year.
    public var title: String {
        switch self {
        case .shakespeare: "Sonnets, 1609"
        case .blake: "Songs of Innocence and of Experience, 1794"
        case .browning: "Sonnets from the Portuguese, 1850"
        case .dickinson: "Poems, 1890–1896"
        case .housman: "A Shropshire Lad, 1896"
        }
    }

    public var source: URL {
        let book = switch self {
        case .shakespeare: 1041
        case .blake: 1934
        case .browning: 2002
        case .dickinson: 12242
        case .housman: 5720
        }
        return URL(string: "https://www.gutenberg.org/ebooks/\(book)")!
    }
}

extension WisdomText {
    public var title: String {
        switch self {
        case .dhammapada: "Dhammapada"
        case .taoTeChing: "Tao Te Ching"
        case .meditations: "Meditations"
        case .enchiridion: "Enchiridion"
        }
    }

    public var author: String {
        switch self {
        case .dhammapada: "Buddhist verses"
        case .taoTeChing: "Laozi"
        case .meditations: "Marcus Aurelius"
        case .enchiridion: "Epictetus"
        }
    }

    /// The translator and the year. All translators died before 1901, so the texts are in the public domain.
    public var translation: String {
        switch self {
        case .dhammapada: "F. Max Müller, 1881"
        case .taoTeChing: "James Legge, 1891"
        case .meditations: "George Long, 1862"
        case .enchiridion: "George Long, 1877"
        }
    }

    public var source: URL {
        let book = switch self {
        case .dhammapada: 2017
        case .taoTeChing: 216
        case .meditations: 15877
        case .enchiridion: 10661
        }
        return URL(string: "https://www.gutenberg.org/ebooks/\(book)")!
    }
}
