import Foundation

/// The window that covers the screens. A protocol, so tests do not lock the Mac.
@MainActor public protocol LockPresenting: AnyObject {
    func show()
    func hide()
}

@MainActor public protocol DisplaySleeping {
    func sleepDisplays()
}

/// What the app must know about the login session before it shows the morning panel.
@MainActor public protocol SessionReading {
    /// True if the user can see the desktop: the session is unlocked and the display is on.
    var isUserPresent: Bool { get }
}
