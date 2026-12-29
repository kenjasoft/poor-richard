import AppKit
import Carbon.HIToolbox
import PoorRichardSystem
import SwiftUI

/// Covers all displays. The feasibility tests in `prototypes` explain each part.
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
    /// Called before the lock shows, for example to close the popover.
    var willShow: () -> Void = {}

    init(model: AppModel) {
        self.model = model
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(lostFocus), name: NSApplication.didResignActiveNotification, object: nil)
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

    private func takeFocus() {
        if !NSApp.isActive { NSApp.activate() }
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
        DispatchQueue.main.async { [self] in if isShowing { takeFocus() } }
    }

    private func startKeyMonitor() {
        #if DEBUG
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [unowned self] event in
            if event.keyCode == UInt16(kVK_Escape), !event.isARepeat {
                escapes = escapes.filter { $0.timeIntervalSinceNow > -3 } + [Date()]
                if escapes.count >= EscapeHatch.keyPresses {
                    escapes = []
                    EscapeHatch.open()
                    DispatchQueue.main.async { self.model.update() }
                }
            }
            return event
        }
        #endif
    }
}
