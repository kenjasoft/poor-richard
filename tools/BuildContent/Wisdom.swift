import Foundation
import PoorRichardContent
import PoorRichardCore

/// Cuts four public domain books from Project Gutenberg into passages of 60 to 120 words.
func buildWisdom() async throws {
    func book(_ text: WisdomText) async throws -> [Substring] { try await gutenberg(text.source) }
    /// One line of text, without footnote marks.
    func flat(_ lines: some Sequence<some StringProtocol>) -> String {
        lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
            .replacing(/\[[A-Z0-9]+\]/, with: "").replacing(/--+/, with: "—").replacing(/_/, with: "").replacing(#/ \+ /#, with: " ").replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
    }
    func count(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }
    var result: [ContentIndex.Passage] = []
    /// Some old passages are too hard for a card in the morning.
    func isCalm(_ text: String) -> Bool { !text.contains(/(?i)\b(kill\w*|slay\w*|slave\w*|wom[ae]n|corpse\w*|harlot\w*|adulter\w*|robbers?|hell|gladiators?|whor\w*|torture\w*|virile)\b/) }
    /// Longer texts end after a complete sentence.
    func add(_ text: WisdomText, _ key: String, _ place: String, _ whole: String) {
        guard let passage = count(whole) <= Card.wordRange.upperBound ? whole : Wikimedia.excerpt(whole), count(passage) >= Card.wordRange.lowerBound, isCalm(passage) else { return }
        result.append(.init(id: "\(text.rawValue)/\(key)", text: text, place: place, passage: passage))
    }

    // Verses in chapters. Neighbors go together until the passage is long enough.
    var verses: [(number: Int, chapter: Int, text: String)] = [], chapter = 0, open: [Substring] = []
    func closeVerse() {
        let text = flat(open)
        open = []
        // Some numbers cover two or more verses, for example "58, 59."
        if let match = text.prefixMatch(of: /(\d+)(?:[,\s-]+\d+)*\.\s+/) { verses.append((Int(match.1)!, chapter, String(text[match.range.upperBound...]))) }
    }
    for line in try await book(.dhammapada) {
        if line.hasPrefix("Chapter ") { closeVerse(); chapter += 1 } else if line.isEmpty { closeVerse() } else if chapter > 0 { open.append(line) }
    }
    closeVerse()
    var group: [(number: Int, chapter: Int, text: String)] = []
    for (i, verse) in verses.enumerated() {
        if let last = group.last, last.chapter != verse.chapter { group = [] }
        group.append(verse)
        let text = group.map(\.text).joined(separator: " ")
        let next = i + 1 < verses.count && verses[i + 1].chapter == verse.chapter ? count(verses[i + 1].text) : 1_000
        if count(text) >= Card.wordRange.lowerBound || count(text) + next > Card.wordRange.upperBound {
            let last = group.last!.number, first = group[0].number
            add(.dhammapada, "\(first)", first == last ? "verse \(first)" : "verses \(first)–\(last)", text)
            group = []
        }
    }

    // 81 chapters. The first paragraph starts with "8. 1." or "6.", and the others start with "2."
    var chapters: [(number: Int, lines: [Substring])] = []
    for line in try await book(.taoTeChing) {
        let line = line.hasPrefix("Ch. 1. ") ? line.dropFirst(4) : line
        let number = line.prefixMatch(of: /(\d+)\.(\s|$)/).flatMap { Int($0.1) }
        if let number, number == (chapters.last?.number ?? 0) + 1, number == 1 || line.contains(#/^\d+\. 1\. /#) || isNewChapter(chapters.last!.lines) {
            chapters.append((number, [line]))
        } else if !chapters.isEmpty, !line.hasPrefix("PART") { chapters[chapters.count - 1].lines.append(line) }
    }
    /// Two empty lines come before each chapter.
    func isNewChapter(_ lines: [Substring]) -> Bool { lines.suffix(2).allSatisfy(\.isEmpty) && lines.count > 2 }
    guard chapters.count == 81 else { throw ToolError("Tao Te Ching: \(chapters.count) chapters") }
    for (number, lines) in chapters {
        // The verses of the poems are the lines with spaces at the start.
        var blocks: [String] = [], block: [Substring] = [], isVerse = false
        func close() { if !block.isEmpty { blocks.append(isVerse ? block.map { flat([$0]) }.joined(separator: "\n") : flat(block)); block = [] } }
        for line in lines {
            if line.isEmpty { close(); continue }
            if line.hasPrefix("  ") != isVerse { close(); isVerse.toggle() }
            block.append(line)
        }
        close()
        blocks[0] = blocks[0].replacing(#/^\d+\.( 1\.)?( |$)/#, with: "")
        blocks = blocks.map { $0.replacing(#/^\d\.( |$)/#, with: "") }.filter { !$0.isEmpty }
        var text = blocks.removeFirst()
        for next in blocks { if count(text + " " + next) > Card.wordRange.upperBound { break }; text += "\n\n" + next }
        add(.taoTeChing, "\(number)", "chapter \(number)", text)
    }

    // 12 books with numbered sections.
    var bookNumber = 0, sections: [(book: Int, number: Int, lines: [Substring])] = [], isText = false
    for line in try await book(.meditations) {
        if line == "THE THOUGHTS" || line.hasPrefix("OF MARCUS AURELIUS") { continue }
        if let roman = line.wholeMatch(of: /([IVX]+)\./), romanNumber(String(roman.1)) == bookNumber + 1 { 
            bookNumber += 1
            isText = true
            sections.append((bookNumber, 1, [])) // The first section has no number.
            continue
        }
        if line.hasPrefix("INDEX OF TERMS"), bookNumber == 12 { break }
        guard isText else { continue }
        if let match = line.prefixMatch(of: #/(\d+)\. /#), let number = Int(match.1), number == (sections.last.map { $0.book == bookNumber ? $0.number : 0 } ?? 0) + 1 {
            sections.append((bookNumber, number, [line[match.range.upperBound...]]))
        } else if let last = sections.last, last.book == bookNumber { sections[sections.count - 1].lines.append(line) }
    }
    for section in sections {
        let lines = section.lines.prefix { !$0.contains(/^\s*\[[A-Z]\]|^FOOTNOTE/) } // Footnotes come at the end of a section.
        add(.meditations, "\(section.book).\(section.number)", "book \(section.book), section \(section.number)", flat(lines))
    }

    var number = 0, part: [Substring] = [], isManual = false, headings = 0
    func closePart() { if number > 0 { add(.enchiridion, "\(number)", "chapter \(number)", flat(part)) }; part = [] }
    for line in try await book(.enchiridion) {
        if line.hasPrefix("THE ENCHEIRIDION, OR MANUAL") { headings += 1; isManual = true; continue }
        guard isManual else { continue }
        if let roman = line.wholeMatch(of: /([IVXL]+)\./), romanNumber(String(roman.1)) == number + 1 { closePart(); number += 1 } else { part.append(line) }
    }
    closePart()

    for text in WisdomText.allCases { print(text, result.filter { $0.text == text }.count) }
    try write(result, "wisdom")
}

/// The lines of a book from Project Gutenberg.
func gutenberg(_ source: URL) async throws -> [Substring] {
    let id = source.lastPathComponent
    let data = try await loader.data(from: URL(string: "https://www.gutenberg.org/cache/epub/\(id)/pg\(id).txt")!)
    let whole = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
    guard let start = whole.range(of: "*** START OF"), let end = whole.range(of: "*** END OF") else { throw ToolError("book \(id): no text") }
    return whole[start.upperBound..<end.lowerBound].split(separator: "\n", omittingEmptySubsequences: false)
}

func romanNumber(_ text: String) -> Int {
    let values: [Character: Int] = ["I": 1, "V": 5, "X": 10, "L": 50, "C": 100]
    let numbers = text.map { values[$0]! }
    return zip(numbers, numbers.dropFirst() + [0]).reduce(0) { $0 + ($1.0 < $1.1 ? -$1.0 : $1.0) }
}
