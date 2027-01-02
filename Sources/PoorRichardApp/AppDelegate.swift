import AppKit
import PoorRichardContent
import PoorRichardCore
import PoorRichardStore
import PoorRichardSystem
import SwiftUI
#if DEBUG
import PoorRichardTestSupport
#endif

@MainActor public final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var model: AppModel!
    private var client: DaemonClient?
    private var activity: (any NSObjectProtocol)?
    private var lock: LockController!
    private var power: PowerMonitor!
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var restrictions: RestrictionController!
    private var sessionPanel: FloatingPanelController<SessionPanelView>!
    private var savePanel: FloatingPanelController<SaveWorkView>!
    private var countdownPanel: FloatingPanelController<LockCountdownView>!
    private var appPanel: FloatingPanelController<AppLimitView>!
    private var interruptions: InterruptionController!
    private var endSignal: (any DispatchSourceSignal)?
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var guideWindow: NSWindow?
    private var morningWindow: NSWindow?
    private var timer: Timer?
    private var instanceLock: Int32 = -1

    /// Starts the app. This function does not return.
    public static func main() {
        if CommandLine.arguments.contains("--revert") { // `uninstall.sh` uses this after the end of the app.
            RestrictionController(folder: folder).update([:])
            CardWallpaper(folder: folder).update(nil)
            exit(0)
        }
        if Installer.isWanted { return InstallerDelegate.main() }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    /// The data of the user.
    private static var folder: URL {
        #if DEBUG
        if let folder = DebugOptions(arguments: CommandLine.arguments).folder { return folder }
        #endif
        return URL.applicationSupportDirectory.appending(path: "PoorRichard")
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let folder = Self.folder
        guard becomeOnlyInstance(folder) else { exit(0) }
        restrictions = RestrictionController(folder: folder)
        restrictions.update([:]) // After a crash, some effects are still active. The first update applies the correct ones again.
        revertAtTheEnd()
        // Without this, macOS slows the timer of a background app, and the daemon then thinks that the app hangs.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Poor Richard follows the clock")
        let userStore = FileUserDataStore(file: folder.appending(path: "user.json"))

        #if DEBUG
        let options = DebugOptions(arguments: CommandLine.arguments)
        guard let service = options.service else { // Without the daemon.
            let time: any TimeSource = options.start.map { ScaledTime(start: $0, speed: options.speed) } ?? SystemTime()
            do {
                start(try AppModel(time: time, store: FileStateStore(file: folder.appending(path: "state.json")), userStore: userStore,
                                   displays: DisplaySleeper(), session: LoginSession(), apps: WorkspaceApps(), deck: Self.deck(), needsSetup: !options.skipsSetup))
            } catch { failToStart("\(error)") }
            return
        }
        connect(XPCDaemonConnection(service: service, isPrivileged: options.isPrivileged), userStore)
        #else
        guard FileManager.default.fileExists(atPath: Installation.daemonPlist) else {
            return stop("Poor Richard is not installed.", "Download Poor Richard again and open it, or run make install in the source folder.")
        }
        connect(XPCDaemonConnection(service: Installation.service, isPrivileged: true), userStore)
        #endif
    }

    /// The daemon owns the state, so the app starts after its first answer.
    private func connect(_ connection: any DaemonConnecting, _ userStore: any UserDataStore) {
        let client = DaemonClient(connection: connection)
        self.client = client
        client.onDamagedState = { [unowned self] in failToStart("damaged") }
        client.onState = { [unowned self] state in
            if let model { return model.adopt(state) }
            start(AppModel(time: client.time, keeper: client, state: state, userStore: userStore, displays: DisplaySleeper(), session: LoginSession(), apps: WorkspaceApps(), deck: Self.deck()))
        }
        makeStatusItem()
        Task {
            while model == nil {
                client.sync()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private static func deck() -> CardDeck {
        let caches = URL.cachesDirectory.appending(path: "\(Bundle.main.bundleIdentifier ?? "com.kenjasoft.poorrichard")/cards")
        return CardDeck(content: Bundle.main.resourceURL?.appending(path: "Content"), loader: WebLoader(cache: caches), folder: folder.appending(path: "cards"))
    }

    private func makeStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "moon.fill", accessibilityDescription: "Poor Richard")
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: 0, weight: .regular)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        popover.behavior = .transient
    }

    private func start(_ model: AppModel) {
        self.model = model
        NSApp.mainMenu = Self.menu()
        lock = LockController(model: model)
        lock.willShow = { [unowned self] in popover.performClose(nil) }
        model.lock = lock
        model.restrictions = restrictions
        model.media = MediaPauser()
        model.wallpaper = CardWallpaper(folder: Self.folder)
        sessionPanel = FloatingPanelController { model.activeSession != nil } content: { SessionPanelView(model: model) }
        savePanel = FloatingPanelController { model.showsSaveNotice && !model.showsLockCountdown } content: { SaveWorkView(model: model) }
        // Also above a full-screen pause, because the user must always see it.
        countdownPanel = FloatingPanelController(level: NSWindow.Level(InterruptionController.level.rawValue + 1)) { model.showsLockCountdown } content: { LockCountdownView(model: model) }
        appPanel = FloatingPanelController(position: .center) { model.appLimits.notice != nil || !model.appLimits.waits.isEmpty } content: { AppLimitView(model: model) }
        model.appLimits.onChange = { [unowned self] in DispatchQueue.main.async { [self] in appPanel.update() } }
        interruptions = InterruptionController(model: model)
        model.closedInterruption = { [unowned self] in
            DispatchQueue.main.async { [self] in // The button that called this is still in the window.
                savePanel.update()
                interruptions.update()
            }
        }
        power = PowerMonitor { [unowned self] kind, source in
            if source == .displays || client == nil { model.record(kind) } // The daemon records the other events.
        }
        power.start()

        if statusItem == nil { makeStatusItem() }
        update()
        if model.needsSetup { openGuide() }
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
        savePanel.update()
        countdownPanel.update()
        appPanel.update()
        interruptions.update()
        if lock.isShowing {
            settingsWindow?.close()
            mainWindow?.close()
            guideWindow?.close()
        }
    }

    private func updateMenuBar() {
        let tonight = model.engine.tonight
        let title = if model.needsSetup { "" } else if let session = model.activeSession {
            (session.endsAtBedtime ? " Bed in " : " Lock in ") + model.text.countdown(from: model.now, to: session.end)
        } else if model.now < tonight.lockTime {
            " Lock in " + model.text.countdown(from: model.now, to: tonight.lockTime)
        } else { "" }
        if statusItem.button?.title != title { statusItem.button?.title = title }
    }

    // MARK: Windows

    @objc private func togglePopover() {
        guard model != nil else { return showNoAnswer() }
        if popover.isShown { return popover.performClose(nil) }
        guard let button = statusItem.button else { return }
        let view = MenuBarView(model: model, openMain: { [unowned self] in
            popover.performClose(nil)
            openMain()
        }, openSettings: { [unowned self] in
            popover.performClose(nil)
            openSettings()
        }, openGuide: { [unowned self] in
            popover.performClose(nil)
            openGuide()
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
        present(mainWindow)
    }

    private func openNights() {
        model.mainSection = .nights
        openMain()
    }

    @objc private func openSettings() {
        guard !lock.isShowing else { return }
        if settingsWindow == nil {
            settingsWindow = window("Poor Richard Settings", SettingsView(model: model), [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
            settingsWindow?.setContentSize(NSSize(width: 720, height: 780)) // The timeline and its inspector are visible.
            settingsWindow?.center()
        }
        present(settingsWindow)
    }

    /// The window keeps its page and its values if the user closes it and opens it again.
    private func openGuide() {
        if guideWindow == nil {
            let view = SetupGuideView(model: model) { [unowned self] in
                guideWindow?.close()
                guideWindow = nil
                update()
            }
            let window = window("Welcome", view, [.titled, .closable, .fullSizeContentView])
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            guideWindow = window
        }
        present(guideWindow)
    }

    /// With the type `.accessory`, the menu bar continues to show the menus of the app before. The Dock icon also helps the user to find the window again.
    private func present(_ window: NSWindow?) {
        NSApp.setActivationPolicy(.regular)
        // The popover already made this app active, and macOS then keeps the old menus. This makes it draw the menu bar again.
        NSMenu.setMenuBarVisible(false)
        NSMenu.setMenuBarVisible(true)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func updateMorningWindow() {
        if let night = model.morningPanel, morningWindow == nil {
            let window = window("Good Morning", MorningPanelView(model: model, night: night) { [unowned self] in openNights() }, [.titled, .closable, .fullSizeContentView])
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.level = .floating
            window.collectionBehavior = [.moveToActiveSpace]
            morningWindow = window
            present(window)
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
        let isOtherOpen = [mainWindow, settingsWindow, guideWindow, morningWindow].contains { // It then still needs the Dock icon and the menus.
            $0 != nil && $0 !== window && ($0!.isVisible || $0!.isMiniaturized)
        }
        if !isOtherOpen, !lock.isShowing { NSApp.setActivationPolicy(.accessory) }
        if window === mainWindow { mainWindow = nil }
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

    /// launchd ends the app with SIGTERM: at a logout, an update, or the uninstall.
    private func revertAtTheEnd() {
        signal(SIGTERM, SIG_IGN) // The source below handles it.
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [unowned self] in
            MainActor.assumeIsolated { revert() }
            exit(0)
        }
        source.resume()
        endSignal = source
    }

    public func applicationWillTerminate(_ notification: Notification) { revert() }

    private func revert() { if let model { model.revert() } else { restrictions?.update([:]) } }

    private func failToStart(_ error: String) {
        appLog.fault("the state cannot be read: \(error, privacy: .public)")
        stop("Poor Richard cannot read its data.", "The app stops now, so your history stays safe. Install the newest version, or see the README for help.")
    }

    private func showNoAnswer() {
        let alert = NSAlert()
        alert.messageText = "Poor Richard waits for its protection service."
        alert.informativeText = "If this message stays, install Poor Richard again. Your history and your settings stay."
        NSApp.activate()
        alert.runModal()
    }

    private func stop(_ message: String, _ information: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = information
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
