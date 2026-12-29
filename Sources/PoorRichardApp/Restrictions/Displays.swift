import AppKit
import PoorRichardCore

/// Displays that are on. A change to a sleeping display fails.
/// - Parameter mirrors: also the displays that show the picture of another display. Each of them has its own colors.
private func activeDisplays(mirrors: Bool = false) -> [CGDirectDisplayID] {
    var displays = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
    guard (mirrors ? CGGetOnlineDisplayList : CGGetActiveDisplayList)(16, &displays, &count) == .success else { return [] }
    return displays.prefix(Int(count)).filter { CGDisplayIsAsleep($0) == 0 }
}

// MARK: Brightness and warm colors

/// Changes the gamma tables. macOS restores them when the app ends, also after a crash.
@MainActor final class DisplayTint {
    struct Table: Equatable {
        var red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue]

        /// macOS rounds the values, so a small difference is no difference.
        func isSame(as other: Table) -> Bool {
            func near(_ a: [CGGammaValue], _ b: [CGGammaValue]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.02 } }
            return near(red, other.red) && near(green, other.green) && near(blue, other.blue)
        }
    }

    /// Nil is no limit.
    var brightness: Int?
    var warmth: Int?
    /// The tables of the user. This class never reads them again while it changes a display, so the picture cannot become darker and darker.
    private var originals: [CGDirectDisplayID: Table] = [:]

    func update() {
        guard brightness != nil || warmth != nil else {
            guard !originals.isEmpty else { return }
            CGDisplayRestoreColorSyncSettings()
            originals = [:]
            appLog.info("display colors restored")
            return
        }
        for display in activeDisplays(mirrors: true) {
            guard let current = Self.read(display) else { continue }
            let original = originals[display] ?? current
            originals[display] = original
            let wanted = Self.tinted(original, brightness: brightness, warmth: warmth)
            guard !current.isSame(as: wanted) else { continue }
            let result = CGSetDisplayTransferByTable(display, UInt32(wanted.red.count), wanted.red, wanted.green, wanted.blue)
            appLog.info("display \(display) brightness \(self.brightness ?? 100) warmth \(self.warmth ?? 0) result \(result.rawValue)")
        }
    }

    static func tinted(_ table: Table, brightness: Int?, warmth: Int?) -> Table {
        let light = Float(brightness ?? 100) / 100, warm = Float(warmth ?? 0) / 100
        return Table(red: table.red.map { $0 * light }, green: table.green.map { $0 * light * (1 - 0.35 * warm) }, blue: table.blue.map { $0 * light * (1 - 0.75 * warm) })
    }

    private static func read(_ display: CGDirectDisplayID) -> Table? {
        let capacity = CGDisplayGammaTableCapacity(display)
        guard capacity > 0 else { return nil }
        var red = [CGGammaValue](repeating: 0, count: Int(capacity)), green = red, blue = red, count: UInt32 = 0
        guard CGGetDisplayTransferByTable(display, capacity, &red, &green, &blue, &count) == .success, count > 0 else { return nil }
        let used = Int(count)
        return Table(red: Array(red.prefix(used)), green: Array(green.prefix(used)), blue: Array(blue.prefix(used)))
    }
}

struct BrightnessLimit: RestrictionDriver {
    let tint: DisplayTint
    let isAvailable = true
    func apply(level: Int) { tint.brightness = level; tint.update() }
    func revert() { tint.brightness = nil; tint.update() }
}

struct WarmColors: RestrictionDriver {
    let tint: DisplayTint
    let isAvailable = true
    func apply(level: Int) { tint.warmth = level; tint.update() }
    func revert() { tint.warmth = nil; tint.update() }
}

// MARK: Dark edges

/// A window on each display that lets all clicks through.
@MainActor final class Vignette: RestrictionDriver {
    private var windows: [NSWindow] = []
    private var level = 0
    let isAvailable = true

    func apply(level: Int) {
        guard level != self.level || windows.map(\.frame) != NSScreen.screens.map(\.frame) else { return }
        revert()
        self.level = level
        windows = NSScreen.screens.map { screen in
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .screenSaver // Above the menus, and below the lock screen.
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.animationBehavior = .none
            let edges = CAGradientLayer()
            edges.type = .radial
            edges.colors = [NSColor.clear.cgColor, NSColor.black.withAlphaComponent(Double(level) / 100).cgColor]
            edges.locations = [0.4, 1]
            edges.startPoint = CGPoint(x: 0.5, y: 0.5)
            edges.endPoint = CGPoint(x: 1, y: 1)
            let view = NSView()
            view.layer = edges
            view.wantsLayer = true
            window.contentView = view
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            return window
        }
        appLog.info("dark edges \(level) on \(self.windows.count) displays")
    }

    func revert() {
        guard !windows.isEmpty else { return }
        windows.forEach { $0.orderOut(nil) }
        windows = []
        level = 0
    }
}

// MARK: Refresh rate

/// macOS restores the refresh rate when the app ends, also after a crash.
@MainActor final class RefreshRateLimit: RestrictionDriver {
    /// The displays that this class changed, with the number of attempts. A change makes the display black for a moment,
    /// so the class stops if macOS does not accept the new rate.
    private var attempts: [CGDirectDisplayID: Int] = [:]
    private static let maximumAttempts = 3

    var isAvailable: Bool {
        !attempts.isEmpty || activeDisplays().contains { display in
            guard let mode = CGDisplayCopyDisplayMode(display) else { return false }
            return Self.target(rates: Self.modes(like: mode, display).map(\.refreshRate), current: mode.refreshRate, level: Restriction.lowestRate, isOurs: false) != nil
        }
    }

    func apply(level: Int) {
        for display in activeDisplays() {
            guard let mode = CGDisplayCopyDisplayMode(display) else { continue }
            let modes = Self.modes(like: mode, display), count = attempts[display]
            guard let rate = Self.target(rates: modes.map(\.refreshRate), current: mode.refreshRate, level: level, isOurs: count != nil) else {
                if count != nil { attempts[display] = 0 } // The rate is correct, so the last change worked.
                continue
            }
            guard count ?? 0 < Self.maximumAttempts, let new = modes.first(where: { $0.refreshRate == rate }) else { continue }
            attempts[display] = (count ?? 0) + 1
            let result = CGDisplaySetDisplayMode(display, new, nil)
            appLog.info("display \(display) refresh rate \(rate) result \(result.rawValue)")
        }
    }

    func revert() {
        guard !attempts.isEmpty else { return }
        attempts = [:]
        CGRestorePermanentDisplayConfiguration() // The configuration that the user selected in the System Settings.
        appLog.info("refresh rate restored")
    }

    /// The rate to set, or nil if nothing must change.
    /// - Parameter isOurs: this class set the current rate, so it can also increase it for a milder step.
    static func target(rates: [Double], current: Double, level: Int, isOurs: Bool) -> Double? {
        let rates = rates.filter { $0 > 0 } // Some displays do not tell their rate.
        let limit = level == Restriction.lowestRate ? rates.min() : rates.filter { $0 < Double(level) + 0.5 }.max()
        guard let limit, current > 0, abs(current - limit) > 0.5, current > limit || isOurs else { return nil }
        return limit
    }

    /// All modes that look the same and have only another rate.
    private static func modes(like mode: CGDisplayMode, _ display: CGDirectDisplayID) -> [CGDisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        let all = CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []
        return all.filter {
            $0.width == mode.width && $0.height == mode.height && $0.pixelWidth == mode.pixelWidth && $0.pixelHeight == mode.pixelHeight && $0.isUsableForDesktopGUI()
        }
    }
}
