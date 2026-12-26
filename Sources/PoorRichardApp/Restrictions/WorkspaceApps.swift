import AppKit

/// An app with a Dock icon.
public struct AppInfo: Equatable, Sendable {
    var id: String
    var name: String
    var pid: pid_t
}

/// The other apps of the user. A protocol, so tests do not start or quit apps.
@MainActor public protocol AppControlling: AnyObject {
    var onLaunch: (AppInfo) -> Void { get set }
    var onActivate: (AppInfo) -> Void { get set }
    var running: [AppInfo] { get }
    var front: AppInfo? { get }
    /// Asks the app to quit. An app with unsaved work shows its own question.
    func quit(_ app: AppInfo)
    /// Quits an app that started now. It has no unsaved work yet, so this also uses force.
    func quitNewApp(_ app: AppInfo)
    func open(_ id: String)
    /// Returns false if the app is already hidden.
    func hide(_ app: AppInfo) -> Bool
    func unhide(_ app: AppInfo)
}

@MainActor final class WorkspaceApps: NSObject, AppControlling {
    var onLaunch: (AppInfo) -> Void = { _ in }
    var onActivate: (AppInfo) -> Void = { _ in }
    private let workspace = NSWorkspace.shared

    override init() {
        super.init()
        workspace.notificationCenter.addObserver(self, selector: #selector(launched), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        workspace.notificationCenter.addObserver(self, selector: #selector(activated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    @objc private func launched(_ note: Notification) { if let app = Self.app(note) { onLaunch(app) } }
    @objc private func activated(_ note: Notification) { if let app = Self.app(note) { onActivate(app) } }

    private static func app(_ note: Notification) -> AppInfo? { (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication).flatMap(info) }

    /// Nil for apps that the restrictions must not touch: apps without a Dock icon, Finder and other parts of macOS, Poor Richard, and phone calls.
    private static func info(_ app: NSRunningApplication) -> AppInfo? {
        guard app.activationPolicy == .regular, app != .current, let id = app.bundleIdentifier, let path = app.bundleURL?.path, canLimit(id, path: path) else { return nil }
        return AppInfo(id: id, name: app.localizedName ?? id, pid: app.processIdentifier)
    }

    static func canLimit(_ id: String, path: String) -> Bool {
        !path.hasPrefix("/System/Library/") && id != Bundle.main.bundleIdentifier && !["com.apple.finder", "com.apple.FaceTime", "com.apple.mobilephone"].contains(id)
    }

    var running: [AppInfo] { workspace.runningApplications.compactMap(Self.info) }
    var front: AppInfo? { workspace.frontmostApplication.flatMap(Self.info) }

    private func process(_ app: AppInfo) -> NSRunningApplication? {
        // Another program can have the same number after the end of the app.
        NSRunningApplication(processIdentifier: app.pid).flatMap { $0.bundleIdentifier == app.id ? $0 : nil }
    }

    func quit(_ app: AppInfo) {
        appLog.info("quit \(app.id, privacy: .public)")
        process(app)?.terminate()
    }

    func quitNewApp(_ app: AppInfo) {
        guard let process = process(app) else { return }
        appLog.info("quit \(app.id, privacy: .public) after its start")
        process.hide()
        process.terminate()
        Task { // Many apps ignore the first request directly after their start.
            try? await Task.sleep(for: .seconds(2))
            if !process.isTerminated { process.forceTerminate() }
        }
    }

    func open(_ id: String) {
        guard let url = workspace.urlForApplication(withBundleIdentifier: id) else { return }
        workspace.openApplication(at: url, configuration: .init()) { _, error in
            if let error { appLog.error("\(id, privacy: .public) did not open: \(error)") }
        }
    }

    func hide(_ app: AppInfo) -> Bool {
        guard let process = process(app), !process.isHidden else { return false }
        process.hide() // It returns false also after a success.
        return true
    }

    func unhide(_ app: AppInfo) { process(app)?.unhide() }

    // MARK: Names for the settings

    static func name(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    static func icon(_ id: String) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
}
