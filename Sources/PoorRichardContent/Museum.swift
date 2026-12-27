import Foundation

/// The collection of the Metropolitan Museum of Art. Its data and its public domain pictures are CC0.
public struct Museum: Sendable {
    public struct Object: Decodable, Sendable {
        public var objectID: Int, isHighlight: Bool, isPublicDomain: Bool
        public var title: String, artistDisplayName: String?, culture: String?, objectDate: String?, medium: String?, objectURL: String?
        public var primaryImage: String?

        /// Example: "Vincent van Gogh, 1889. Oil on canvas."
        var subtitle: String {
            let maker = [artistDisplayName, culture].compactMap(\.self).first { !$0.isEmpty }
            let first = [maker, objectDate].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
            return [first, medium ?? ""].filter { !$0.isEmpty }.map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
        }

        public var pictureURL: URL? { isPublicDomain ? primaryImage.flatMap { $0.isEmpty ? nil : URL(clean: $0) } : nil }
        var credit: Credit { Credit("Picture and data: The Metropolitan Museum of Art", license: .cc0, source: objectURL.flatMap(URL.init(clean:))) }
    }

    let loader: any ContentLoading
    public init(loader: any ContentLoading) { self.loader = loader }

    public func object(_ id: Int) async throws -> Object {
        try await loader.json(Object.self, from: URL("https://collectionapi.metmuseum.org/public/collection/v1/objects/\(id)", [:]))
    }
}
