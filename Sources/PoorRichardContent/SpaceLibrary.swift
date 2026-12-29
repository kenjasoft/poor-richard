import Foundation

/// The image library of NASA. NASA pictures are in the public domain, but the library also has pictures of other owners.
public struct SpaceLibrary: Sendable {
    public struct Item: Decodable, Sendable {
        public struct Data: Decodable, Sendable {
            public var nasa_id: String, title: String, description: String?, secondary_creator: String?, photographer: String?, date_created: String?
        }
        public struct Link: Decodable, Sendable { public var href: String, render: String?, width: Int?, size: Int? }
        public var data: [Data], links: [Link]?

        /// The largest JPEG or PNG that is not too large for a download. A very small picture is not usable.
        var picture: URL? {
            (links ?? []).filter { $0.render == "image" && ($0.size ?? 0) < 40_000_000 && ($0.width ?? .max) >= Wikimedia.smallestWidth && ["jpg", "jpeg", "png"].contains(($0.href as NSString).pathExtension.lowercased()) }
                .max { ($0.width ?? 0) < ($1.width ?? 0) }.flatMap { URL(clean: $0.href) }
        }
    }

    struct Answer: Decodable {
        struct Collection: Decodable { var items: [Item] }
        var collection: Collection
    }

    let loader: any ContentLoading
    public init(loader: any ContentLoading) { self.loader = loader }

    public func search(_ words: String, count: Int = 100) async throws -> [Item] {
        try await loader.json(Answer.self, from: URL("https://images-api.nasa.gov/search", ["q": words, "media_type": "image", "page_size": "\(count)"])).collection.items
    }

    func item(_ id: String) async throws -> Item {
        let answer = try await loader.json(Answer.self, from: URL("https://images-api.nasa.gov/search", ["nasa_id": id]))
        guard let item = answer.collection.items.first(where: { $0.data.first?.nasa_id == id }) else { throw ContentError.notUsable }
        return item
    }

    /// Words of a credit that belong to NASA and its centers.
    private static let own: Set<String> = [
        "nasa", "jpl", "caltech", "gsfc", "goddard", "jsc", "johnson", "ksc", "kennedy", "msfc", "marshall", "ames", "arc", "glenn", "langley", "larc", "hq", "headquarters",
        "space", "flight", "center", "laboratory", "jet", "propulsion", "crew", "expedition", "apollo", "earth", "observatory", "sdo", "photo", "image", "credit", "by", "the", "of", "and",
    ]
    private static var foreign: Regex<Substring> { /(?i)copyright|©|\(c\)|courtesy|all rights|permission|\besa\b|\beso\b|\bjaxa\b|\bcsa\b|\bisro\b|university|univ\.|institut|getty|spacex|boeing|lockheed|msss|noirlab|stsci|\baura\b|\bcxc\b|\bsao\b/ }

    /// NASA gives no copyright field. So this accepts only an item whose credit names NASA and nobody else.
    static func belongsToNASA(_ data: Item.Data) -> Bool {
        let credits = [data.secondary_creator, data.photographer].compactMap(\.self).filter { !$0.isEmpty }
        let words = credits.flatMap { $0.lowercased().split { !$0.isLetter }.map(String.init) }
        return words.contains("nasa") && words.allSatisfy(own.contains)
            && !(data.description ?? "").contains(foreign) && !data.title.contains(foreign)
    }

    /// Removes the number and the date at the start. Example: "AS12-46-6728 (19 Nov. 1969) --- ".
    private static func withoutLabel(_ text: String) -> String { text.replacing(#/^\S+ \([^)]*\d{4}\)\s*[-–—]+\s*/#, with: "") }

    /// The text of the card. Nil if the item is not usable.
    public static func text(of item: Item) -> String? {
        guard let data = item.data.first, belongsToNASA(data), item.picture != nil, let description = data.description,
              let text = TextTools.excerpt(withoutLabel(TextTools.plain(html: description))) else { return nil }
        // Texts for the press and for social media are not good cards.
        return text.contains(/(?i)https?:|www\.|@|#\w|\.gov|\.com|nasa id|image credit|click|download|this video|media|photo ?journal|news conference|press/) ? nil : text
    }
}
