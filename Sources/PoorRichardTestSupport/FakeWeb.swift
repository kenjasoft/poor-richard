#if DEBUG
import CoreGraphics
import Foundation
import ImageIO
import Synchronization

/// Answers like Wikipedia, Commons, the Met, and NASA, but without a network. Each title and each identifier exists.
public final class FakeWeb: Sendable {
    public struct Settings: Sendable {
        public var isOnline = true
        /// Addresses that contain one of these texts fail with the status 404.
        public var broken: [String] = []
        public var license = "cc-by-sa-4.0"
        public var artist = "<a href=\"x\">Ada &amp; Bob</a>"
        public var isPublicDomain = true
        public var spaceCredit = "NASA/JPL-Caltech"
        public var spaceText = FakeWeb.text("The rover")
        public var events = ["A volcano on Io is discovered by a space probe.", "A battle begins and many soldiers are killed."]
        public var pictureSize = (width: 2_400, height: 1_600)
    }

    private let settings = Mutex(Settings())
    private let log = Mutex<[URL]>([])

    public init() {}
    public func change(_ change: (inout Settings) -> Void) { settings.withLock { change(&$0) } }
    public var requests: [URL] { log.withLock { $0 } }

    /// Eight sentences with 13 words each.
    public static func text(_ start: String) -> String { (1...8).map { "\(start) shows us that number \($0) is a good number for this test." }.joined(separator: " ") }

    /// - Returns: nil for the status 404.
    public func answer(_ url: URL) throws -> Data? {
        log.withLock { $0.append(url) }
        let set = settings.withLock { $0 }
        guard set.isOnline else { throw URLError(.notConnectedToInternet) }
        let address = url.absoluteString.removingPercentEncoding ?? ""
        if set.broken.contains(where: address.contains) { return nil }
        let query = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { a, _ in a }
        let titles = query["titles", default: ""].split(separator: "|").map(String.init)
        func json(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value) }
        switch url.host() {
        case "en.wikipedia.org":
            return try json(["query": ["pages": titles.map { title in
                ["title": title, "extract": Self.text(title), "pageimage": "\(title).jpg", "fullurl": "https://en.wikipedia.org/wiki/Page?utm_source=x"]
            }]])
        case "commons.wikimedia.org":
            return try json(["query": ["pages": titles.map { title in
                ["title": title, "imageinfo": [[
                    "url": "https://upload.wikimedia.org/wikipedia/commons/a/ab/P.jpg?utm_source=x", "width": 2_400, "height": 1_600, "mime": "image/jpeg",
                    "descriptionurl": "https://commons.wikimedia.org/wiki/File:P.jpg", "extmetadata": ["License": ["value": set.license], "Artist": ["value": set.artist]],
                ]]] as [String: Any]
            }]])
        case "api.wikimedia.org":
            return try json(["selected": set.events.enumerated().map { ["text": $1, "year": 1979 + $0, "pages": [["title": "Event_\($0)"]]] as [String: Any] }])
        case "collectionapi.metmuseum.org":
            let id = Int(url.lastPathComponent) ?? 0
            return try json(["objectID": id, "isHighlight": true, "isPublicDomain": set.isPublicDomain, "title": "Object \(id)", "artistDisplayName": "Vincent van Gogh", "objectDate": "1889",
                             "medium": "Oil on canvas", "primaryImage": "https://images.metmuseum.org/\(id).jpg", "objectURL": "https://www.metmuseum.org/art/collection/search/\(id)"])
        case "images-api.nasa.gov":
            let id = query["nasa_id", default: ""]
            return try json(["collection": ["items": [["data": [["nasa_id": id, "title": "Picture \(id)", "description": set.spaceText, "secondary_creator": set.spaceCredit]],
                                                       "links": [["href": "http://images-assets.nasa.gov/image/\(id)/a~orig.jpg", "render": "image", "width": 2_400, "size": 1]]]]]])
        default: return Self.picture(set.pictureSize)
        }
    }

    private static func picture(_ size: (width: Int, height: Int)) -> Data {
        let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height / 2)) // The other half is transparent.
        let data = NSMutableData(), target = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(target, context.makeImage()!, nil)
        CGImageDestinationFinalize(target)
        return data as Data
    }
}
#endif
