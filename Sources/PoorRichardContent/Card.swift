import Foundation
import PoorRichardCore

/// One card: a short text, an optional picture, and its sources.
public struct Card: Equatable, Sendable, Codable, Identifiable {
    public static let wordRange = 60...120

    /// Example: "artworks/436535".
    public var id: String
    public var category: CardCategory
    public var title: String
    /// Example: "Vincent van Gogh, 1889. Oil on canvas."
    public var subtitle: String?
    public var text: String
    public var credits: [Credit]
    public var readMore: URL?
    public var picture: Picture?
    public var puzzle: ChessPuzzle?
    /// The only date for this card. Other cards are good on each day.
    public var date: SleepDay?

    public init(id: String, category: CardCategory, title: String, subtitle: String? = nil, text: String, credits: [Credit], readMore: URL? = nil,
                picture: Picture? = nil, puzzle: ChessPuzzle? = nil, date: SleepDay? = nil) {
        self.id = id
        self.category = category
        self.title = title
        self.subtitle = subtitle
        self.text = text
        self.credits = credits
        self.readMore = readMore
        self.picture = picture
        self.puzzle = puzzle
        self.date = date
    }
}

/// A picture in the folder of the card library.
public struct Picture: Equatable, Sendable, Codable {
    public static let wallpaperWidth = 2_000

    public var file: String
    public var width: Int
    public var height: Int

    public init(file: String, width: Int, height: Int) {
        self.file = file
        self.width = width
        self.height = height
    }

    public var isWallpaper: Bool { width >= Self.wallpaperWidth }
}

/// The source line of a text or a picture. Example: "Excerpt from Wikipedia: Gravity, CC BY-SA 4.0".
public struct Credit: Equatable, Sendable, Codable {
    public var text: String
    public var license: License
    public var source: URL?

    public init(_ text: String, license: License, source: URL?) {
        self.text = text
        self.license = license
        self.source = source
    }
}

/// Only the allowed licenses. There is no way to make a value for another license, also not from a file.
public struct License: Equatable, Sendable, Codable {
    public let name: String
    public let url: URL?
    public let needsAuthor: Bool

    public static let publicDomain = License(name: "Public domain", path: nil, needsAuthor: false)
    public static let cc0 = License(name: "CC0", path: "publicdomain/zero/1.0", needsAuthor: false)
    public static let wikipedia = License(name: "CC BY-SA 4.0", path: "licenses/by-sa/4.0", needsAuthor: true)

    private init(name: String, path: String?, needsAuthor: Bool) {
        self.name = name
        self.url = path.flatMap { URL(string: "https://creativecommons.org/\($0)/") }
        self.needsAuthor = needsAuthor
    }

    /// The license code of Wikimedia Commons. Examples: "pd", "cc-by-sa-3.0", "cc-by-2.0-de". Nil for each other license, for example "cc-by-nc-2.0" or "gfdl".
    public init?(commonsCode: String) {
        let code = commonsCode.lowercased()
        if code == "pd" || code.hasPrefix("pd-") { self = .publicDomain; return }
        if code == "cc0" || code == "cc-zero" { self = .cc0; return }
        guard let match = code.wholeMatch(of: /cc-by(-sa)?-([1-4]\.[05])(-[a-z]{2,3})?/) else { return nil }
        let kind = match.1 == nil ? "by" : "by-sa", version = String(match.2), port = match.3.map { String($0.dropFirst()) }
        self.init(name: "CC \(kind.uppercased()) \(version)" + (port.map { " \($0.uppercased())" } ?? ""),
                  path: "licenses/\(kind)/\(version)" + (port.map { "/\($0)" } ?? ""), needsAuthor: true)
    }

    private enum CodingKeys: CodingKey { case name }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .name)
        let code = name == "Public domain" ? "pd" : name.lowercased().replacingOccurrences(of: " ", with: "-")
        guard let license = License(commonsCode: code) else {
            throw DecodingError.dataCorruptedError(forKey: .name, in: container, debugDescription: "This license is not allowed: \(name)")
        }
        self = license
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
    }
}

/// A position and its solution. The user finds each move of the side that starts, and the board plays the answers.
public struct ChessPuzzle: Equatable, Sendable, Codable {
    public var fen: String
    /// Moves in computer notation: user, answer, user, and so on.
    public var solution: [String]

    public init(fen: String, solution: [String]) {
        self.fen = fen
        self.solution = solution
    }

    public var position: ChessPosition? { ChessPosition(fen: fen) }

    /// True if each move of the solution is legal and the last move belongs to the user.
    public var isValid: Bool {
        guard var position, solution.count % 2 == 1 else { return false }
        for text in solution {
            guard let move = ChessMove(text), position.legalMoves.contains(move) else { return false }
            position.move(move)
        }
        return true
    }
}
