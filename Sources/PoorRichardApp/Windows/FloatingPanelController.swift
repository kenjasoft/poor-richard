import AppKit
import SwiftUI

/// A small floating panel, for example for borrowed time and for the save-work prompt. It stays above all windows and never takes the keyboard.
@MainActor final class FloatingPanelController<Content: View> {
    enum Position { case corner, center }

    private let position: Position
    private let level: NSWindow.Level
    private let isWanted: () -> Bool
    private let content: () -> Content
    private var panel: NSPanel?

    init(position: Position = .corner, level: NSWindow.Level = .floating, when isWanted: @escaping () -> Bool, @ViewBuilder content: @escaping () -> Content) {
        self.position = position
        self.level = level
        self.isWanted = isWanted
        self.content = content
    }

    func update() {
        if !isWanted() {
            panel?.orderOut(nil)
            panel = nil
        } else if let panel {
            if let size = panel.contentView?.fittingSize, abs(size.height - panel.frame.height) > 1 { // The content changed.
                panel.setFrame(NSRect(x: panel.frame.minX, y: panel.frame.maxY - size.height, width: size.width, height: size.height), display: true)
            }
        } else {
            show()
        }
    }

    private func show() {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: content().padding(14).frame(width: 260).glassEffect(.regular, in: .rect(cornerRadius: 18)))
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = level
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        if let area = NSScreen.screens.first?.visibleFrame {
            let size = host.fittingSize
            panel.setFrameTopLeftPoint(position == .corner
                ? NSPoint(x: area.maxX - size.width - 16, y: area.maxY - 16)
                : NSPoint(x: area.midX - size.width / 2, y: area.midY + area.height / 6 + size.height / 2)) // Above the center, like an alert.
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }
}
