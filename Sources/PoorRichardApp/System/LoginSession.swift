import CoreGraphics
import Foundation

struct LoginSession: SessionReading {
    var isUserPresent: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        let isLocked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
        let isActive = session[kCGSessionOnConsoleKey as String] as? Bool ?? false
        return isActive && !isLocked && CGDisplayIsAsleep(CGMainDisplayID()) == 0
    }
}
