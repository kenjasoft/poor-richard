import AppKit
import SwiftUI

/// A small floating panel in the corner, for borrowed time and for the save-work prompt. It stays above all windows and never takes the keyboard.
@MainActor final class FloatingPanelController<Content: View> {
    private let isWanted: () -> Bool
    private let content: () -> Content
    private var panel: NSPanel?

    init(when isWanted: @escaping () -> Bool, @ViewBuilder content: @escaping () -> Content) {
        self.isWanted = isWanted
        self.content = content
    }

    func update() {
        if !isWanted() {
            panel?.orderOut(nil)
            panel = nil
        } else if panel == nil {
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
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        if let area = NSScreen.screens.first?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: area.maxX - host.fittingSize.width - 16, y: area.maxY - 16))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }
}
