import AppKit
import PoorRichardCore
import PoorRichardStore
import SwiftUI
#if DEBUG
import PoorRichardTestSupport
#endif

@MainActor public final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var model: AppModel!
    private var lock: LockController!
    private var power: PowerMonitor!
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var sessionPanel: SessionPanelController!
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var morningWindow: NSWindow?
    private var timer: Timer?
    private var instanceLock: Int32 = -1

    /// Starts the app. This function does not return.
    public static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        var folder = URL.applicationSupportDirectory.appending(path: "PoorRichard")
        var time: any TimeSource = SystemTime()
        #if DEBUG
        let options = DebugOptions(arguments: CommandLine.arguments)
        folder = options.folder ?? folder
        if let start = options.start { time = ScaledTime(start: start, speed: options.speed) }
        #endif

        guard becomeOnlyInstance(folder) else { exit(0) }
        do {
            model = try AppModel(time: time, store: FileStateStore(file: folder.appending(path: "state.json")),
                                 userStore: FileUserDataStore(file: folder.appending(path: "user.json")),
                                 displays: DisplaySleeper(), session: LoginSession())
        } catch {
            return failToStart(error)
        }

        NSApp.mainMenu = Self.menu()
        lock = LockController(model: model)
        lock.willShow = { [unowned self] in popover.performClose(nil) }
        model.lock = lock
        sessionPanel = SessionPanelController(model: model)
        power = PowerMonitor { [unowned self] in model.record($0) }
        power.start()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "moon.fill", accessibilityDescription: "Poor Richard")
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: 0, weight: .regular)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        popover.behavior = .transient

        update()
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(update), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common) // Also during menus and drags.
        self.timer = timer
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(displaysSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(displaysWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        for name in [NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.didWakeNotification] {
            center.addObserver(self, selector: #selector(update), name: name, object: nil)
        }
    }

    @objc private func displaysSlept() { power.displaysSlept() }

    @objc private func displaysWoke() {
        power.displaysWoke()
        update()
    }

    @objc private func update() {
        power.checkForUser()
        model.update()
        updateMenuBar()
        updateMorningWindow()
        sessionPanel.update()
        if lock.isShowing {
            settingsWindow?.close()
            mainWindow?.close()
        }
    }

    private func updateMenuBar() {
        let tonight = model.engine.tonight
        let title = if let session = model.activeSession {
            (session.endsAtBedtime ? " Bed in " : " Lock in ") + model.text.countdown(from: model.now, to: session.end)
        } else if model.now < tonight.lockTime {
            " Lock in " + model.text.countdown(from: model.now, to: tonight.lockTime)
        } else { "" }
        if statusItem.button?.title != title { statusItem.button?.title = title }
    }

    // MARK: Windows

    @objc private func togglePopover() {
        if popover.isShown { return popover.performClose(nil) }
        guard let button = statusItem.button else { return }
        let view = MenuBarView(model: model, openMain: { [unowned self] in
            popover.performClose(nil)
            openMain()
        }, openSettings: { [unowned self] in
            popover.performClose(nil)
            openSettings()
        })
        let host = NSHostingController(rootView: view) // A new view, so the note starts closed.
        host.sizingOptions = .preferredContentSize // The popover follows the size of the view.
        popover.contentViewController = host
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    @objc private func openMain() {
        guard !lock.isShowing else { return }
        if mainWindow == nil {
            mainWindow = window("Poor Richard", MainView(model: model), [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
        }
        NSApp.setActivationPolicy(.regular) // With a Dock icon, the user can find the window again.
        NSApp.activate()
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    private func openNights() {
        model.mainSection = .nights
        openMain()
    }

    @objc private func openSettings() {
        guard !lock.isShowing else { return }
        if settingsWindow == nil {
            settingsWindow = window("Poor Richard Settings", SettingsView(model: model), [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
            settingsWindow?.setContentSize(NSSize(width: 720, height: 640)) // All of "Schedule" is visible.
            settingsWindow?.center()
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func updateMorningWindow() {
        if let night = model.morningPanel, morningWindow == nil {
            let window = window("Good Morning", MorningPanelView(model: model, night: night) { [unowned self] in openNights() }, [.titled, .closable, .fullSizeContentView])
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.level = .floating
            window.collectionBehavior = [.moveToActiveSpace]
            morningWindow = window
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else if model.morningPanel == nil, let window = morningWindow {
            morningWindow = nil
            window.close()
        }
    }

    private func window(_ title: String, _ view: some View, _ style: NSWindow.StyleMask) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = title
        window.styleMask = style
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed // Settings must not open as a tab of the main window.
        window.delegate = self
        window.center()
        return window
    }

    public func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === mainWindow {
            mainWindow = nil
            if !lock.isShowing { NSApp.setActivationPolicy(.accessory) }
        }
        if window === settingsWindow { settingsWindow = nil } // A new window starts with the saved settings.
        if window === morningWindow {
            morningWindow = nil
            model.closeMorningPanel()
        }
    }

    // MARK: Start

    /// Two copies of the app would show two lock screens and write the same file.
    private func becomeOnlyInstance(_ folder: URL) -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        instanceLock = open(folder.appending(path: "instance.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        return instanceLock >= 0 && flock(instanceLock, LOCK_EX | LOCK_NB) == 0
    }

    private func failToStart(_ error: any Error) {
        appLog.fault("the state cannot be read: \(error)")
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Poor Richard cannot read its data."
        alert.informativeText = "The app stops now, so your debt and your history stay safe. Install the newest version, or see the README for help."
        alert.addButton(withTitle: "Quit")
        alert.runModal()
        exit(1)
    }

    /// A menu bar app shows no menu, but text fields need these commands for copy and paste.
    private static func menu() -> NSMenu {
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let item = NSMenuItem()
            item.submenu = NSMenu(title: title)
            items.forEach { item.submenu?.addItem($0) }
            return item
        }
        func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem { NSMenuItem(title: title, action: action, keyEquivalent: key) }
        let menu = NSMenu()
        menu.addItem(submenu("Poor Richard", [item("Open Poor Richard", #selector(openMain), "0"), item("Settings…", #selector(openSettings), ",")]))
        menu.addItem(submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "Z"), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ]))
        menu.addItem(submenu("Window", [item("Close", #selector(NSWindow.performClose(_:)), "w")]))
        return menu
    }
}
