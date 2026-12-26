import Foundation

/// Files that must exist while the daemon runs. It keeps a copy of the small ones and writes them again.
@MainActor final class ProtectedFiles {
    private var copies: [String: Data] = [:]
    private let programs: [String]
    private var missing: Set<String> = []

    /// - Parameters:
    ///   - small: launchd files. The daemon can write them again.
    ///   - programs: the daemon can only report that they are missing.
    init(small: [String], programs: [String]) {
        for path in small { copies[path] = FileManager.default.contents(atPath: path) }
        self.programs = programs.filter { FileManager.default.fileExists(atPath: $0) }
    }

    /// Returns true if a file is missing that was there before.
    func check() -> Bool {
        var isNew = false
        for (path, data) in copies where !FileManager.default.fileExists(atPath: path) {
            daemonLog.error("missing file: \(path, privacy: .public)")
            try? data.write(to: URL(filePath: path), options: .atomic)
            isNew = true
        }
        for path in programs {
            if FileManager.default.fileExists(atPath: path) {
                missing.remove(path)
            } else if missing.insert(path).inserted {
                daemonLog.error("missing program: \(path, privacy: .public)")
                isNew = true
            }
        }
        return isNew
    }
}
