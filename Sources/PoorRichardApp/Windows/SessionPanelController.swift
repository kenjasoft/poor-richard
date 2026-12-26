import AppKit
import SwiftUI

/// The small floating panel during borrowed time. It stays above all windows and never takes the keyboard.
@MainActor final class SessionPanelController {
    private let model: AppModel
    private var panel: NSPanel?

    init(model: AppModel) { self.model = model }

    func update() {
        if model.activeSession == nil {
            panel?.orderOut(nil)
            panel = nil
        } else if panel == nil {
            show()
        }
    }

    private func show() {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: SessionPanelView(model: model).padding(14).frame(width: 260).glassEffect(.regular, in: .rect(cornerRadius: 18)))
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
