import AppKit
import SwiftUI

/// Covers all displays during a pause or a typed prompt. It is not a lock: the kiosk options stay off.
@MainActor final class InterruptionController {
    /// This panel takes the keyboard but does not activate the app. So it also shows above a full-screen app, and the user can continue after it.
    private final class CoverPanel: NSPanel {
        /// Only the panel with the content. A click on another display must not take the keyboard away from it.
        var hasContent = false
        override var canBecomeKey: Bool { hasContent }
        override func performClose(_ sender: Any?) {}
        override func cancelOperation(_ sender: Any?) {}
    }

    /// Above the dark edges, and below the lock screen.
    static let level = NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 1)

    private let model: AppModel
    private var panels: [CoverPanel] = []

    init(model: AppModel) { self.model = model }

    /// Call this each second.
    func update() {
        guard model.interruption != nil else { return close() }
        if panels.map(\.frame) != NSScreen.screens.map(\.frame) {
            close()
            show()
        }
        if let main = panels.first, !main.isKeyWindow { main.makeKeyAndOrderFront(nil) }
    }

    private func close() {
        panels.forEach { $0.orderOut(nil) }
        panels = []
    }

    private func show() {
        panels = NSScreen.screens.enumerated().map { index, screen in
            let panel = CoverPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.hasContent = index == 0
            panel.isReleasedWhenClosed = false
            panel.level = Self.level
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hidesOnDeactivate = false
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.animationBehavior = .none
            panel.contentView = NSHostingView(rootView: InterruptionView(model: model, isMain: index == 0))
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            return panel
        }
    }
}
