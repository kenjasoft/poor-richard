import Foundation
import PoorRichardCore

/// Loads and saves the state. Phase 4 adds a store that talks to the daemon.
public protocol StateStore: Sendable {
    /// Returns nil if no state exists: this is a new installation.
    func load() throws -> AppState?
    func save(_ state: AppState) throws
}

public enum StateStoreError: Error, Equatable {
    /// Both the state file and its backup are damaged. Do not start with an empty state: that would cancel the debt.
    case damaged
    /// A newer version of the app wrote the file.
    case newerVersion(Int)
}

/// Saves the state as JSON, with one backup of the previous state.
public struct FileStateStore: StateStore {
    public let file: URL
    public var backup: URL { file.appendingPathExtension("backup") }

    public init(file: URL) { self.file = file }

    public func load() throws -> AppState? {
        let manager = FileManager.default
        let candidates = [file, backup].filter { manager.fileExists(atPath: $0.path) }
        guard !candidates.isEmpty else { return nil }
        for candidate in candidates {
            guard let data = try? Data(contentsOf: candidate) else { continue }
            if let header = try? JSONDecoder().decode(Header.self, from: data), header.version > AppState.currentVersion {
                throw StateStoreError.newerVersion(header.version)
            }
            if let state = try? Self.decoder.decode(AppState.self, from: data) { return state }
        }
        throw StateStoreError.damaged
    }

    public func save(_ state: AppState) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Keep the old file only if it is valid. A damaged file must not replace a good backup.
        if let old = try? Data(contentsOf: file), (try? Self.decoder.decode(AppState.self, from: old)) != nil {
            try old.write(to: backup, options: .atomic)
        }
        try Self.encoder.encode(state).write(to: file, options: .atomic)
    }

    private struct Header: Decodable { var version: Int }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}
