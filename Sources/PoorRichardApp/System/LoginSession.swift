import CoreGraphics
import Foundation

struct LoginSession: SessionReading {
    private var session: [String: Any] { CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:] }

    var isActive: Bool { session[kCGSessionOnConsoleKey as String] as? Bool ?? false }

    var isUserPresent: Bool {
        let isLocked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
        return isActive && !isLocked && CGDisplayIsAsleep(CGMainDisplayID()) == 0
    }
}
