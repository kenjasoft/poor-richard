import Foundation

/// Wikipedia articles, and pictures from Wikimedia Commons with their licenses.
public struct Wikimedia: Sendable {
    public struct Article: Sendable, Equatable {
        public var title: String
        /// The text before the first heading.
        public var introduction: String
        public var url: URL
        /// The name of the main picture. Wikipedia gives only free pictures here, but the license check must still follow.
        public var picture: String?

        public var credit: Credit { Credit("Excerpt from Wikipedia: \(title)", license: .wikipedia, source: url) }
    }

    public struct CommonsPicture: Sendable, Equatable {
        public var url: URL
        public var width: Int
        public var credit: Credit
    }

    /// The number of titles in one request.
    public static let batch = 20
    static let smallestWidth = 500
    /// Wikimedia has this standard size, and it is large enough for a wallpaper.
    static let largestWidth = 3_840

    /// The text of a card, 60 to 120 words. Nil if the article is not suitable.
    public static func excerpt(_ article: Article) -> String? { TextTools.excerpt(article.introduction) }

    public static func excerpt(_ text: String) -> String? { TextTools.excerpt(text) }

    let loader: any ContentLoading
    public init(loader: any ContentLoading) { self.loader = loader }

    // MARK: Articles

    private struct ArticleAnswer: Decodable {
        struct Page: Decodable {
            var title: String, missing: Bool?, extract: String?, pageimage: String?, fullurl: String?, pageprops: [String: String]?
        }
        struct Query: Decodable { var pages: [Page] }
        var query: Query?
    }

    /// Finds up to `batch` articles. A page that does not exist or that is only a list of meanings is not in the result.
    public func articles(_ titles: [String]) async throws -> [Article] {
        let answer = try await loader.json(ArticleAnswer.self, from: URL("https://en.wikipedia.org/w/api.php", [
            "action": "query", "format": "json", "formatversion": "2", "redirects": "1", "titles": titles.joined(separator: "|"),
            "prop": "extracts|pageimages|info|pageprops", "exintro": "1", "explaintext": "1", "exlimit": "20",
            "piprop": "name", "pilimit": "50", "pilicense": "free", "inprop": "url", "ppprop": "disambiguation",
        ]))
        return (answer.query?.pages ?? []).compactMap { page in
            guard page.missing != true, page.pageprops?["disambiguation"] == nil, let text = page.extract, let url = page.fullurl.flatMap(URL.init(clean:)) else { return nil }
            return Article(title: page.title, introduction: text, url: url, picture: page.pageimage)
        }
    }

    public func article(_ title: String) async throws -> Article {
        guard let article = try await articles([title]).first else { throw ContentError.notUsable }
        return article
    }

    // MARK: Pictures

    private struct PictureAnswer: Decodable {
        struct Value: Decodable {
            var text: String
            enum CodingKeys: CodingKey { case value }
            init(from decoder: any Decoder) throws { // Some values are numbers.
                let container = try decoder.container(keyedBy: CodingKeys.self)
                text = (try? container.decode(String.self, forKey: .value)) ?? ""
            }
        }
        struct Info: Decodable {
            var url: String, thumburl: String?, descriptionurl: String?, width: Int, height: Int, mime: String?, metadata: [String: Value]
            enum CodingKeys: String, CodingKey { case url, thumburl, descriptionurl, width, height, mime, metadata = "extmetadata" }
            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                url = try container.decode(String.self, forKey: .url)
                thumburl = try container.decodeIfPresent(String.self, forKey: .thumburl)
                descriptionurl = try container.decodeIfPresent(String.self, forKey: .descriptionurl)
                width = try container.decode(Int.self, forKey: .width)
                height = try container.decode(Int.self, forKey: .height)
                mime = try container.decodeIfPresent(String.self, forKey: .mime)
                metadata = (try? container.decode([String: Value].self, forKey: .metadata)) ?? [:] // An empty list has the type array.
            }
        }
        struct Page: Decodable { var title: String, imageinfo: [Info]? }
        struct Query: Decodable { var pages: [Page]; var normalized: [Name]? }
        struct Name: Decodable { var from: String, to: String }
        var query: Query?
    }

    /// Finds the pictures that are on Commons with an allowed license. The key is the name from the call.
    public func pictures(_ names: [String]) async throws -> [String: CommonsPicture] {
        guard !names.isEmpty else { return [:] }
        let answer = try await loader.json(PictureAnswer.self, from: URL("https://commons.wikimedia.org/w/api.php", [
            "action": "query", "format": "json", "formatversion": "2", "titles": names.map { "File:\($0)" }.joined(separator: "|"),
            "prop": "imageinfo", "iiprop": "url|size|mime|extmetadata", "iiurlwidth": "\(Self.largestWidth)",
            "iiextmetadatafilter": "License|Artist|NonFree|Attribution",
        ]))
        let original = Dictionary((answer.query?.normalized ?? []).map { ($0.to, $0.from) }) { a, _ in a }
        var result: [String: CommonsPicture] = [:]
        for page in answer.query?.pages ?? [] {
            guard let info = page.imageinfo?.first, let picture = Self.picture(info) else { continue }
            result[String((original[page.title] ?? page.title).dropFirst("File:".count))] = picture
        }
        return result
    }

    private static func picture(_ info: PictureAnswer.Info) -> CommonsPicture? {
        let data = info.metadata
        guard let license = data["License"].flatMap({ License(commonsCode: $0.text) }), data["NonFree"]?.text != "true" else { return nil }
        let author = [data["Attribution"], data["Artist"]].lazy.compactMap { $0.map { TextTools.name(html: $0.text) } }.first { !$0.isEmpty }
        if license.needsAuthor, author == nil { return nil } // Without a name, a correct credit is not possible.
        let isDrawing = info.mime == "image/svg+xml"
        guard isDrawing || info.width >= smallestWidth else { return nil }
        let isDirect = ["image/jpeg", "image/png"].contains(info.mime ?? "") && info.width <= largestWidth
        guard let url = URL(clean: isDirect ? info.url : info.thumburl ?? ""), url.path.contains("/wikipedia/commons/") else { return nil }
        let name = author.map { $0.count > 120 ? $0.prefix(117).trimmingCharacters(in: .whitespaces) + "…" : $0 }
        return CommonsPicture(url: url, width: isDrawing ? largestWidth : min(info.width, largestWidth),
                              credit: Credit("Picture: " + (name.map { "\($0), " } ?? "") + "Wikimedia Commons", license: license, source: info.descriptionurl.flatMap(URL.init(clean:))))
    }

    public func picture(of article: Article) async throws -> CommonsPicture? {
        guard let name = article.picture else { return nil }
        return try await pictures([name]).values.first
    }

    // MARK: On this day

    public struct Event: Decodable, Sendable {
        struct Page: Decodable { var title: String }
        var text: String, year: Int?, pages: [Page]
    }

    func events(month: Int, day: Int) async throws -> [Event] {
        struct Answer: Decodable { var selected: [Event] }
        let date = String(format: "%02d/%02d", month, day)
        return try await loader.json(Answer.self, from: URL("https://api.wikimedia.org/feed/v1/wikipedia/en/onthisday/selected/\(date)", [:])).selected
    }
}
