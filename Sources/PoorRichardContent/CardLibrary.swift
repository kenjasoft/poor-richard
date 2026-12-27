import Foundation
import PoorRichardCore

/// The cards of the user on this Mac: the cards that wait for a morning, and the collection. The pictures are in the same folder.
///
/// The daemon owns the selections (`NightRecord.cardID`). This file has the contents of the cards.
public struct CardLibrary: Sendable {
    public struct Collected: Equatable, Sendable, Codable, Identifiable {
        public var card: Card
        /// The night that brought this card.
        public var night: SleepDay
        public var id: String { card.id }
        public init(card: Card, night: SleepDay) { self.card = card; self.night = night }
    }

    struct Contents: Equatable, Codable {
        var waiting: [Card] = []
        var collection: [Collected] = []
    }

    public let folder: URL
    private var file: URL { folder.appending(path: "cards.json") }
    private var contents: Contents

    public var waiting: [Card] { contents.waiting }
    /// Oldest first.
    public var collection: [Collected] { contents.collection }

    public init(folder: URL) {
        self.folder = folder
        contents = Contents()
        guard let data = try? Data(contentsOf: file) else { return }
        if let saved = try? JSONDecoder().decode(Contents.self, from: data) {
            contents = saved
            return
        }
        // Keep the damaged file, because it has the only copy of the collection.
        let side = file.appendingPathExtension("damaged")
        try? FileManager.default.removeItem(at: side)
        try? FileManager.default.moveItem(at: file, to: side)
    }

    public func card(_ id: String) -> Card? { contents.waiting.first { $0.id == id } ?? contents.collection.first { $0.id == id }?.card }
    public func file(of picture: Picture) -> URL { folder.appending(path: picture.file) }

    public mutating func add(_ card: Card) throws {
        guard self.card(card.id) == nil else { return }
        try change { $0.waiting.append(card) }
    }

    /// Moves a waiting card to the collection. No effect if it is there already.
    public mutating func collect(_ id: String, night: SleepDay) throws {
        guard let card = contents.waiting.first(where: { $0.id == id }) else { return }
        try change {
            $0.waiting.removeAll { $0.id == id }
            $0.collection.append(Collected(card: card, night: night))
        }
    }

    /// Removes waiting cards for a date that is over.
    public mutating func removeOld(before date: SleepDay, except kept: Set<String>) throws {
        let old = contents.waiting.filter { card in card.date.map { $0 < date } == true && !kept.contains(card.id) }
        guard !old.isEmpty else { return }
        try change { $0.waiting.removeAll(where: old.contains) }
        for card in old { if let picture = card.picture { try? FileManager.default.removeItem(at: file(of: picture)) } }
    }

    private mutating func change(_ change: (inout Contents) -> Void) throws {
        var new = contents
        change(&new)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(new).write(to: file, options: .atomic)
        contents = new
    }
}
