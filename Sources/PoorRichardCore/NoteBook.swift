import Foundation

/// A note that the user writes in the evening for the morning.
public struct MorningNote: Equatable, Sendable, Codable {
    public static let maximumLength = 1_000
    public var day: SleepDay
    public var text: String
}

/// All notes, oldest first. There is one note for each night.
public struct NoteBook: Equatable, Sendable, Codable {
    public private(set) var notes: [MorningNote] = []

    public init() {}

    public func text(for day: SleepDay) -> String? { notes.last { $0.day == day }?.text }

    /// Saves the note of a night. Text after 1,000 characters is cut. An empty text removes the note.
    public mutating func setText(_ text: String, for day: SleepDay) {
        let text = String(text.prefix(MorningNote.maximumLength))
        let isEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let i = notes.lastIndex(where: { $0.day == day }) {
            if isEmpty { notes.remove(at: i) } else { notes[i].text = text }
        } else if !isEmpty {
            notes.append(MorningNote(day: day, text: text))
        }
    }
}
