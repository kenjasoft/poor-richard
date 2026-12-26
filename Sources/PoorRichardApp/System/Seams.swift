import Foundation

/// The window that covers the screens. A protocol, so tests do not lock the Mac.
@MainActor public protocol LockPresenting: AnyObject {
    /// True while the lock covers all displays.
    var isShowing: Bool { get }
    func show()
    func hide()
}

/// What the app must know about the login session before it shows a panel or changes the displays.
@MainActor public protocol SessionReading {
    /// True if the user can see the desktop: the session is unlocked and the display is on.
    var isUserPresent: Bool { get }
    /// False while another user of this Mac is at the screen.
    var isActive: Bool { get }
}
