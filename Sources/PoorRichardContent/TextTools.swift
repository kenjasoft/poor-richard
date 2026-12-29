import Foundation

enum TextTools {
    static func words(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }

    /// The sentences of a text. An abbreviation such as "c. 1500" does not end a sentence.
    static func sentences(_ text: String) -> [String] {
        var result: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .localized]) { part, _, _, _ in
            guard let part = part?.trimmingCharacters(in: .whitespacesAndNewlines), !part.isEmpty else { return }
            // Foundation ends a sentence after some abbreviations and initials.
            if let last = result.last, last.contains(/(^|[\s(])(\p{Lu}|[a-z]|c|ca|St|Dr|Mr|Mrs|vs|no|No|approx|e\.g|i\.e|lit|fl|r|b|d|Jr|Sr|Mt|Ft|U\.S)\.$/) {
                result[result.count - 1] = last + " " + part
            } else { result.append(part) }
        }
        return result
    }

    /// The first sentences, 60 to 120 words. Nil if the text is too short, if the sentences do not fit, or if they contain a formula: its plain text is not readable.
    static func excerpt(_ text: String, words range: ClosedRange<Int> = Card.wordRange) -> String? {
        var result: [String] = [], count = 0
        for sentence in sentences(clean(text)) {
            let next = words(sentence)
            if count + next > range.upperBound { break }
            result.append(sentence)
            count += next
        }
        let text = result.joined(separator: " ")
        return count >= range.lowerBound && !text.contains("\\displaystyle") && !text.contains("\\textstyle") ? text : nil
    }

    /// Removes brackets with a pronunciation or a foreign script, empty brackets, and double spaces.
    static func clean(_ text: String) -> String {
        text.replacing(/\s+/, with: " ")
            .replacing(/\s*\([^()]*(pronunciation|pronounced|[ˈˌːəɪʊɛɔʃʒθðŋ]|\p{Script=Greek}|\p{Script=Cyrillic}|\p{Script=Han}|\p{Script=Hiragana}|\p{Script=Katakana}|\p{Script=Arabic}|\p{Script=Hebrew}|\p{Script=Devanagari})[^()]*\)/, with: "")
            .replacing(/\( (or|and|also) ?(?=[;,:)])/, with: "( ") // The rest of two pronunciations. "(or)" without spaces is a normal text.
            .replacing(/\(\s*[;,:\s]+/, with: "(")
            .replacing(/[;,:\s]+\)/, with: ")")
            .replacing(/\s*\(\s*\)/, with: "")
            .replacing(/\s+([,.;:])/) { String($0.1) }
            .replacing(/^[.,;:\s]+/, with: "") // The rest of a hidden template.
            .trimmingCharacters(in: .whitespaces)
    }

    /// The name of an author from a small piece of HTML, without web addresses and without a period at the end.
    static func name(html: String) -> String {
        let text = clean(plain(html: html).replacing(/\(?https?:\/\/\S+/, with: ""))
        return text.contains(/[^.\s]{3,}\.$/) ? String(text.dropLast()) : text
    }

    /// The text of a small piece of HTML.
    static func plain(html: String) -> String {
        var text = html.replacing(/<(style|script)[^>]*>.*?<\/(style|script)>/.dotMatchesNewlines(), with: "").replacing(/<[^>]+>/, with: " ")
        text = text.replacing(/&#(?:[xX]([0-9a-fA-F]{1,6})|([0-9]{1,7}));/) { match in
            let number = match.1.flatMap { UInt32($0, radix: 16) } ?? match.2.flatMap { UInt32($0) }
            return number.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
        }
        for (entity, value) in [("&nbsp;", " "), ("&quot;", "\""), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        return clean(text)
    }
}
