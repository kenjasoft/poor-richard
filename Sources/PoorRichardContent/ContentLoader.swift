import Foundation

/// Reads one address. A protocol, so tests need no network.
public protocol ContentLoading: Sendable {
    func data(from url: URL) async throws -> Data
}

public enum ContentError: Error, Equatable {
    case status(Int)
    case tooLarge
    case badPicture
    /// The page or the object exists, but it cannot become a card: no license, no text, or no public domain mark.
    case notUsable
    /// The index has no more cards that the user does not have.
    case nothingLeft
}

/// The only place that uses the network for the cards. It sends nothing about the user.
public struct WebLoader: ContentLoading {
    /// Wikimedia asks for a name and a contact address.
    public static let userAgent = "PoorRichard/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1") (https://kenjasoft.com)"
    static let sizeLimit = 80_000_000

    private let session: URLSession

    /// - Parameter cache: the folder for the answers. Nil switches the cache off.
    public init(cache: URL?) {
        let settings = URLSessionConfiguration.ephemeral // No cookies.
        settings.httpAdditionalHeaders = ["User-Agent": Self.userAgent]
        settings.timeoutIntervalForRequest = 30
        settings.timeoutIntervalForResource = 180
        settings.httpMaximumConnectionsPerHost = 3
        settings.urlCache = cache.map { URLCache(memoryCapacity: 2_000_000, diskCapacity: 60_000_000, directory: $0) }
        session = URLSession(configuration: settings)
    }

    public func data(from url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ContentError.status(status) }
        guard data.count <= Self.sizeLimit else { throw ContentError.tooLarge }
        return data
    }
}

extension ContentLoading {
    public func json<T: Decodable>(_ type: T.Type, from url: URL) async throws -> T { try JSONDecoder().decode(type, from: await data(from: url)) }
}

extension URL {
    /// Makes an address with query values. Example: `URL("https://example.com/api", ["q": "a b"])`.
    public init(_ base: String, _ query: KeyValuePairs<String, String>) {
        var parts = URLComponents(string: base)!
        parts.queryItems = query.map { URLQueryItem(name: $0, value: $1) }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        self = parts.url!
    }

    /// Always https, and without the `utm_` values that Wikimedia adds.
    public init?(clean text: String) {
        guard var parts = URLComponents(string: text) ?? URLComponents(string: text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "") else { return nil }
        if parts.scheme == "http" { parts.scheme = "https" }
        guard parts.scheme == "https", parts.host()?.isEmpty == false else { return nil }
        let rest = parts.queryItems?.filter { !$0.name.hasPrefix("utm_") } ?? []
        parts.queryItems = rest.isEmpty ? nil : rest
        guard let url = parts.url else { return nil }
        self = url
    }
}

private extension URLComponents {
    func host() -> String? { host }
}
