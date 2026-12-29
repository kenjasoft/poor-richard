import NaturalLanguage

/// Finds the subjects that occur in more than one reason. Example: "email" for "I must answer an email" and "Two emails to my boss".
enum ReasonWords {
    struct Word: Hashable, Identifiable {
        var text: String
        /// The positions of the reasons that contain the word.
        var reasons: Set<Int>
        var id: String { text }
    }

    static let maximum = 6
    /// Nouns that say nothing about the subject.
    private static let ignored: Set<String> = ["minute", "hour", "time", "thing", "something", "today", "tonight", "tomorrow", "morning", "evening", "night", "end", "bit", "lot", "mac"]

    /// The most frequent words first.
    static func common(in reasons: [String]) -> [Word] {
        var found: [String: Word] = [:], order: [(key: String, previous: String?)] = []
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
        for (i, reason) in reasons.enumerated() {
            var last: (key: String, end: String.Index)?
            tagger.string = reason
            tagger.enumerateTags(in: reason.startIndex..<reason.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitPunctuation, .omitWhitespace, .joinContractions]) { tag, range in
                guard tag == .noun else { return true }
                let lemma = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue
                let text = lemma.flatMap { $0.isEmpty ? nil : $0 } ?? String(reason[range])
                let key = text.lowercased()
                guard key.count > 1, !ignored.contains(key) else { return true }
                let isNext = last.map { reason[$0.end..<range.lowerBound].allSatisfy(\.isWhitespace) } ?? false
                if found[key] == nil { order.append((key, isNext ? last?.key : nil)) }
                last = (key, range.upperBound)
                found[key, default: Word(text: text, reasons: [])].reasons.insert(i)
                return true
            }
        }
        // Two neighbors that always occur together are one subject. Example: "tax form".
        var words: [Word] = [], lastKey: String?
        for (key, previous) in order {
            guard let word = found[key], word.reasons.count > 1 else { continue }
            if let previous, previous == lastKey, words.last?.reasons == word.reasons { words[words.count - 1].text += " " + word.text } else { words.append(word) }
            lastKey = key
        }
        let ranked = words.enumerated().sorted { ($1.element.reasons.count, $0.offset) < ($0.element.reasons.count, $1.offset) }
        return ranked.prefix(maximum).map(\.element)
    }
}
