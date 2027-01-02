import AppKit
import Carbon.HIToolbox
import PoorRichardSystem
import SwiftUI

/// Covers all displays.
@MainActor final class LockController: NSObject, LockPresenting {
    /// A panel, because `build()` needs the style `.nonactivatingPanel`.
    private final class LockWindow: NSPanel {
        /// Only the window with the buttons. A click on another display must not take the keyboard away from it.
        var hasButtons = false
        override var canBecomeKey: Bool { hasButtons }
        override var canBecomeMain: Bool { hasButtons }
        // The user cannot close or hide the window from the keyboard.
        override func performClose(_ sender: Any?) {}
        override func performMiniaturize(_ sender: Any?) {}
        override func cancelOperation(_ sender: Any?) {}
    }

    private static let kiosk: NSApplication.PresentationOptions = [
        .hideDock, .hideMenuBar, .disableAppleMenu, .disableProcessSwitching,
        .disableForceQuit, .disableSessionTermination, .disableHideApplication,
    ]

    private unowned let model: AppModel
    /// Empty while no display is connected.
    private var windows: [LockWindow] = []
    private(set) var isShowing = false
    private var hotKeys: UnsafeMutableRawPointer?
    private var keyMonitor: Any?
    private var escapes: [Date] = []
    private var previousApp: NSRunningApplication?
    /// The key that turns the display on must not turn it off again.
    private var displayWoke = Date.distantPast
    /// Called before the lock shows, for example to close the popover.
    var willShow: () -> Void = {}

    init(model: AppModel) {
        self.model = model
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(lostFocus), name: NSApplication.didResignActiveNotification, object: nil)
        // After an unlock of macOS, the app before the lock comes to the front. This app then gets no `didResignActive`.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(lostFocus), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(displaysWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    /// Call this each second during the lock. It also repairs the lock if another app took the focus.
    func show() {
        if !isShowing {
            isShowing = true
            willShow()
            previousApp = NSWorkspace.shared.frontmostApplication
            // A menu bar app lets Cmd-Tab activate another app for a moment. A regular app does not.
            NSApp.setActivationPolicy(.regular)
            NSApp.presentationOptions = Self.kiosk
            build()
            startKeyMonitor()
            appLog.info("lock shown on \(self.windows.count) displays")
        } else if windows.isEmpty { build() } // The first display is connected again.
        if hotKeys == nil {
            // Sends system shortcuts, such as Cmd-Shift-5, to this app. It needs the Accessibility permission.
            hotKeys = PushSymbolicHotKeyMode(OptionBits(kHIHotKeyModeAllDisabled))
        }
        takeFocus()
    }

    func hide() {
        guard isShowing else { return }
        isShowing = false
        windows.forEach { $0.orderOut(nil) }
        windows = []
        if let hotKeys { PopSymbolicHotKeyMode(hotKeys) }
        hotKeys = nil
        keyMonitor.map(NSEvent.removeMonitor)
        keyMonitor = nil
        NSApp.presentationOptions = []
        NSApp.setActivationPolicy(.accessory)
        if let previousApp, previousApp != .current { previousApp.activate() } // So the user can continue immediately.
        previousApp = nil
        appLog.info("lock hidden")
    }

    /// `NSApp.isActive` is also true if this app only has a key window in front of the active app. Then the other app gets the keyboard
    /// after the next unlock of macOS: the Escape key ended its full-screen mode, and the lock screen went away for a moment.
    private var isFront: Bool { NSWorkspace.shared.frontmostApplication == .current }

    private func takeFocus() {
        if !isFront { NSApp.activate(ignoringOtherApps: true) } // macOS ignores `activate()` without a click of the user.
        for window in windows where !window.isVisible { window.orderFrontRegardless() }
        if NSApp.keyWindow == nil || !windows.contains(where: { $0 === NSApp.keyWindow }) { windows.first?.makeKeyAndOrderFront(nil) }
    }

    private func build() {
        let old = windows, screens = NSScreen.screens
        guard !screens.isEmpty else { return } // The old windows cover the display that comes back.
        windows = screens.enumerated().map { index, screen in
            // Without this style, a window of a regular app does not show above the full-screen window of another app.
            let window = LockWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.hasButtons = index == 0
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.level = NSWindow.Level(Int(CGShieldingWindowLevel()))
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.backgroundColor = .black
            window.appearance = NSAppearance(named: .darkAqua) // White text on the glass buttons.
            window.animationBehavior = .none
            // The first screen has the menu bar. Only this screen shows the buttons.
            let view = LockView(model: model, isMain: index == 0, wallpaper: Wallpaper.blurred(for: screen))
            window.contentView = NSHostingView(rootView: view)
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            return window
        }
        old.forEach { $0.orderOut(nil) } // Only after the new windows are visible, so the desktop never shows.
        // With this style, macOS would not activate this app, and the kiosk options would have no effect. The other windows keep the style,
        // because they would go behind a full-screen window without it.
        windows.first?.styleMask.remove(.nonactivatingPanel)
        windows.first?.makeKeyAndOrderFront(nil)
    }

    @objc private func screensChanged() {
        guard isShowing else { return }
        build()
        takeFocus()
    }

    @objc private func lostFocus() {
        guard isShowing else { return }
        // macOS removes the kiosk options while another app is active. Do not wait for the next second.
        DispatchQueue.main.async { [self] in if isShowing, !isFront { takeFocus() } }
    }

    @objc private func displaysWoke() { displayWoke = Date() }

    private func startKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [unowned self] event in
            guard event.keyCode == UInt16(kVK_Escape), !event.isARepeat else { return event }
            #if DEBUG
            if event.modifierFlags.contains(.shift) { // Without Shift, the first press turns the display off, and the others do not arrive.
                escapes = escapes.filter { $0.timeIntervalSinceNow > -3 } + [Date()]
                if escapes.count >= EscapeHatch.keyPresses {
                    escapes = []
                    EscapeHatch.open()
                    DispatchQueue.main.async { self.model.update() }
                }
                return nil
            }
            #endif
            if displayWoke.timeIntervalSinceNow > -1 { return nil }
            // The user types with an input method, for example Japanese. Escape then cancels the text that is not confirmed yet.
            if let text = NSApp.keyWindow?.firstResponder as? any NSTextInputClient, text.hasMarkedText() { return event }
            model.escapeLockScreen() // Not with a keyboard shortcut of a button: a text field keeps the Escape key.
            return nil
        }
    }
}
