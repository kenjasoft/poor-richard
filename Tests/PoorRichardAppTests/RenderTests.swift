import AppKit
import SwiftUI
import Testing
import PoorRichardCore
@testable import PoorRichardApp

/// Draws the views into PNG files, without a visible window. Glass buttons and the settings window need the real app.
/// Use it to look at a design change:
/// `RENDER_FOLDER=/tmp/pr swift test --filter RenderTests`
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["RENDER_FOLDER"] != nil))
struct RenderTests {
    let folder = URL(filePath: ProcessInfo.processInfo.environment["RENDER_FOLDER"] ?? "/tmp")

    func render(_ name: String, _ view: some View, width: CGFloat, height: CGFloat, dark: Bool = false) async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.frame(width: width, height: height).background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appending(path: "\(name).png"))
    }

    @Test func allViews() async throws {
        _ = NSApplication.shared
        var settings = RuleSettings()
        settings.checklist = ["Teeth", "Alarm set", "Phone outside the bedroom"]
        let bench = try Bench(settings: settings)
        let model = bench.model!
        bench.go(1, 20, 48)
        try await render("menu", MenuBarView(model: model, openSettings: {}), width: 280, height: 330)
        bench.go(1, 21, 30)
        func lock(_ name: String) async throws {
            let picture = NSScreen.main.flatMap { Wallpaper.blurred(for: $0) }
            try await render(name, LockView(model: model, isMain: true, wallpaper: picture), width: 1280, height: 800, dark: true)
        }
        try await lock("lock")
        model.note = "Call the dentist"
        model.lockPanel = .checkIn
        try await lock("check-in")
        model.lockPanel = .note
        try await lock("note")
        bench.go(1, 23, 10)
        model.lockPanel = .none
        try await lock("late")
        model.confirmCheckIn(checkedItems: ["Teeth"])
        try await lock("after-check-in")
        bench.go(1, 23, 40)
        model.record(.userWake)
        bench.go(2, 7)
        let night = try #require(model.morningPanel)
        try await render("morning-note", MorningPanelView(model: model, night: night), width: 440, height: 280)
        model.note = ""
        try await render("morning-ledger", MorningPanelView(model: try Bench().model, night: night), width: 440, height: 280)
    }
}
