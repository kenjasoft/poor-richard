import CoreGraphics
import Foundation

/// `pmset displaysleepnow` works without root. The IOKit registry method has no effect on Apple silicon.
struct DisplaySleeper: DisplaySleeping {
    func sleepDisplays() {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        do { try process.run() } catch { appLog.error("display sleep failed: \(error)") }
    }
}

struct LoginSession: SessionReading {
    var isUserPresent: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        let isLocked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
        let isActive = session[kCGSessionOnConsoleKey as String] as? Bool ?? false
        return isActive && !isLocked && CGDisplayIsAsleep(CGMainDisplayID()) == 0
    }
}
