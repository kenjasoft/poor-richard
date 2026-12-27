import Foundation
import PoorRichardCore

/// Data that belongs to the user and has no effect on the rules. It stays in the user's Library folder in all phases.
public struct UserData: Equatable, Sendable, Codable {
    public var noteBook = NoteBook()
    /// The night of the last morning panel that the user saw.
    public var lastMorningPanel: SleepDay?
    /// The use of the apps with a session limit in the newest night.
    public var appUse: AppUse?
    /// Apps that the single-app mode hides now. After a crash, the next start shows them again.
    public var hiddenApps: Set<String>?
    /// The picture of the card is the wallpaper of the day. Nil is off.
    public var usesCardWallpaper: Bool?

    public struct AppUse: Equatable, Sendable, Codable {
        public var night: SleepDay
        /// The key is the bundle identifier.
        public var minutes: [String: Int]

        public init(night: SleepDay, minutes: [String: Int]) {
            self.night = night
            self.minutes = minutes
        }
    }

    public init() {}
}

public protocol UserDataStore: Sendable {
    func load() -> UserData
    func save(_ data: UserData) throws
}

public struct FileUserDataStore: UserDataStore {
    public let file: URL
    public init(file: URL) { self.file = file }

    /// A damaged file moves to a side name, so the user can still read the old notes in it.
    public func load() -> UserData {
        guard let data = try? Data(contentsOf: file) else { return UserData() }
        if let result = try? JSONDecoder().decode(UserData.self, from: data) { return result }
        let side = file.appendingPathExtension("damaged")
        try? FileManager.default.removeItem(at: side)
        try? FileManager.default.moveItem(at: file, to: side)
        return UserData()
    }

    public func save(_ data: UserData) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(data).write(to: file, options: .atomic)
    }
}
