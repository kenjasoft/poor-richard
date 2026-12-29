import Foundation
import PoorRichardContent
import PoorRichardCore

/// Takes the complete poems of 60 to 120 words from five public domain books.
func buildPoems() async throws {
    let rejected = Set(try String(contentsOfFile: "tools/poems-rejected.txt", encoding: .utf8).split(separator: "\n").map(String.init))
    var result: [ContentIndex.Poem] = []
    /// - Parameter lines: the lines of the poem. An empty line ends a stanza.
    func add(_ book: PoemBook, _ key: String, _ title: String?, _ lines: some Sequence<Substring>) {
        let stanzas = Array(lines).split { $0.allSatisfy(\.isWhitespace) }.map { stanza in stanza.map { $0.replacing("_", with: "").replacing(/\s*--+\s*/, with: "—").replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces) } }
        guard let first = stanzas.first?.first else { return }
        let text = stanzas.map { $0.joined(separator: "\n") }.joined(separator: "\n\n"), id = "\(book.rawValue)/\(key)"
        guard Card.wordRange.contains(text.split(whereSeparator: \.isWhitespace).count), !rejected.contains(id) else { return }
        result.append(.init(id: id, book: book, title: title ?? first.replacing(/[.,;:—]+$/, with: ""), text: text))
    }
    /// "THE CLOD AND THE PEBBLE." becomes "The Clod and the Pebble".
    func title(_ capitals: some StringProtocol) -> String {
        String(capitals).trimmingCharacters(in: CharacterSet(charactersIn: ". ")).capitalized
            .replacing(/\s(Of|And|The|On|In|A|To|By|So|I)\b/) { $0.1 == "I" ? String($0.0) : " " + $0.1.lowercased() }.replacing(/([’'])S\b/) { "\($0.1)s" }
    }
    /// Cuts a text at its Roman numbers. Each number must follow the last one, because a poem can have numbered parts.
    func numbered(_ lines: [Substring], _ mark: Regex<(Substring, Substring)>) -> [(number: Int, lines: [Substring])] {
        var parts: [(number: Int, lines: [Substring])] = []
        for line in lines {
            let number = line.wholeMatch(of: mark).map { romanNumber(String($0.1)) }
            if let number, number == (parts.last?.number ?? 0) + 1 { parts.append((number, [])) } else if !parts.isEmpty { parts[parts.count - 1].lines.append(line) }
        }
        return parts
    }

    for (number, lines) in numbered(try await gutenberg(PoemBook.shakespeare.source), /([IVXLC]+)/) { add(.shakespeare, "\(number)", "Sonnet \(number)", lines) }
    for (number, lines) in numbered(try await gutenberg(PoemBook.browning.source), /([IVXL]+)/) { add(.browning, "\(number)", "Sonnet \(number)", lines) }
    for (number, lines) in numbered(try await gutenberg(PoemBook.housman.source), /\s+([IVXL]+)\s*/) {
        let isTitled = lines.first { !$0.allSatisfy(\.isWhitespace) }?.contains(/^[^a-z]+$/) == true
        guard !isTitled else { continue } // The few poems with a title have notes or a second heading.
        add(.housman, "\(number)", nil, lines)
    }

    // The songs have a title in capitals after empty lines. Two books can have the same title.
    var songs: [(title: String, lines: [Substring])] = [], part = ""
    for line in try await gutenberg(PoemBook.blake.source) {
        if line == "SONGS OF INNOCENCE" || line == "SONGS OF EXPERIENCE" { part = line.hasSuffix("INNOCENCE") ? "innocence" : "experience" }
        if !line.isEmpty, line == line.uppercased(), line.contains(/^[A-Z]/) { songs.append(("\(part)/\(line)", [])) } else if !songs.isEmpty { songs[songs.count - 1].lines.append(line) }
    }
    for song in songs where song.title.hasPrefix("innocence/") || song.title.hasPrefix("experience/") {
        add(.blake, song.title.lowercased().replacing(" ", with: "-").replacing("’", with: ""), title(song.title.split(separator: "/")[1]), song.lines)
    }

    // Three series with four parts, and the numbers start again in each part. Some poems have a title in capitals, and some have a note in brackets.
    let parts = try await gutenberg(PoemBook.dickinson.source).split { $0.contains(/^(I|II|III|IV)\. [A-Z ]+\.$/) }.dropFirst()
    guard parts.count == 12 else { throw ToolError("Dickinson: \(parts.count) parts") }
    for (i, part) in parts.enumerated() {
        for (number, lines) in numbered(Array(part), /([IVXLC]+)\./) {
            var lines = Array(lines.drop { $0.allSatisfy(\.isWhitespace) }), name: String?
            if let first = lines.first, first.contains(/[A-Z]{2}/), first == first.uppercased() {
                name = title(first)
                lines.removeFirst()
            }
            guard !lines.contains(where: { $0.contains("[") || $0.contains(/^[IVX]+\.$/) }) else { continue }
            add(.dickinson, "\(i / 4 + 1).\(i % 4 + 1).\(number)", name, lines)
        }
    }
    for book in PoemBook.allCases { print(book, result.filter { $0.book == book }.count) }
    try write(result, "poems")
}
