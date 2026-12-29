import Foundation
import PoorRichardContent
import PoorRichardCore

// Makes the files in `Content`. Run it in the repository folder:
//     swift run BuildContent artworks|space|chess|wisdom|poems, or a category from Wikipedia: science|mathematics|places|nature|inventions|thoughtExperiments
// `chess` needs a part of the Lichess puzzle database: swift run BuildContent chess puzzles.csv

let output = URL(filePath: "Content")
let loader = PoliteLoader()

/// Repeats a request if the server asks for a pause or does not answer in time.
struct PoliteLoader: ContentLoading {
    private let web = WebLoader(cache: nil)
    private let gate = Gate()

    /// At most 5 requests each second, and 2 for the museum. It refuses more for some time.
    actor Gate {
        private var next = ContinuousClock.now
        private var count = 0
        func enter(_ host: String?) async throws {
            let start = max(next, .now)
            next = start + .milliseconds(host == "collectionapi.metmuseum.org" ? 500 : 200)
            count += 1
            if count % 50 == 0 { FileHandle.standardError.write(Data("\(count) requests\n".utf8)) }
            try await Task.sleep(until: start)
        }
    }

    func data(from url: URL) async throws -> Data {
        var pause = 2.0
        while true {
            try await gate.enter(url.host())
            do { return try await web.data(from: url) } catch ContentError.status(let code) where [429, 403, 503].contains(code) && pause < 100 {
                try await Task.sleep(for: .seconds(pause))
                pause *= 2
            } catch let error as URLError where error.code == .timedOut && pause < 10 {
                pause *= 2 // One slow answer must not stop the tool.
            }
        }
    }
}

func write(_ value: some Encodable, _ name: String) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    try encoder.encode(value).write(to: output.appending(path: "\(name).json"))
    print("wrote \(name).json")
}

/// Runs `work` for each item, with a limit for work at the same time. Keeps the order.
func parallel<Item: Sendable, Result: Sendable>(_ items: [Item], limit: Int, _ work: @escaping @Sendable (Item) async throws -> Result?) async throws -> [Result] {
    try await withThrowingTaskGroup(of: (Int, Result?).self) { group in
        var results: [Int: Result] = [:], next = 0
        func start() {
            guard next < items.count else { return }
            let i = next, item = items[i]
            next += 1
            group.addTask { (i, try await work(item)) }
        }
        for _ in 0..<limit { start() }
        while let (i, result) = try await group.next() {
            if let result { results[i] = result }
            start()
        }
        return results.sorted { $0.key < $1.key }.map(\.value)
    }
}

extension Array {
    func groups(of size: Int) -> [[Element]] { stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) } }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "artworks": try await buildArtworks()
case "space": try await buildSpace()
case "chess": try buildChess(puzzles: arguments.dropFirst().first)
case "wisdom": try await buildWisdom()
case "poems": try await buildPoems()
case let name:
    if let category = name.flatMap(CardCategory.init(rawValue:)), ContentIndex.articleCategories.contains(category) { try await buildArticles(category) } else {
        print("Usage: swift run BuildContent artworks|space|chess|wisdom|poems|" + ContentIndex.articleCategories.map(\.rawValue).joined(separator: "|"))
    }
}
