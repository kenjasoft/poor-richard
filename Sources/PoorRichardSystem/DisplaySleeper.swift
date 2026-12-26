import Foundation
import OSLog

@MainActor public protocol DisplaySleeping {
    func sleepDisplays()
}

/// `pmset displaysleepnow` works without root. The IOKit registry method has no effect on Apple silicon.
public struct DisplaySleeper: DisplaySleeping {
    public init() {}

    public func sleepDisplays() {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        do { try process.run() } catch {
            Logger(subsystem: "com.kenjasoft.poorrichard", category: "power").error("display sleep failed: \(error)")
        }
    }
}
