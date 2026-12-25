import AppKit
import Carbon.HIToolbox
import ProbeShared

final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor final class MenuBar: NSObject, NSApplicationDelegate {
    var item: NSStatusItem?
    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item?.button?.image = NSImage(systemSymbolName: "moon.fill", accessibilityDescription: "Poor Richard probe")
        item?.button?.title = " probe"
        log("menubar running bundle=\(Bundle.main.bundleIdentifier ?? "nil") policy=\(NSApp.activationPolicy().rawValue)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            log("menubar item visible=\(self.item?.isVisible ?? false) window=\(self.item?.button?.window?.frame ?? .zero)")
        }
    }
}

@MainActor final class Overlay: NSObject, NSApplicationDelegate {
    var windows: [NSWindow] = []
    var labels: [NSTextField] = []
    var end = Date()
    var lastState = ""
    var escapes = 0
    var received: [String] = []
    let manual = flag("--manual")
    let guided = flag("--guided")
    let steps = [
        "Press Cmd-Tab", "Press Cmd-Space (Spotlight)", "Press Cmd-Opt-Esc (Force Quit)", "Press Cmd-H, then Cmd-Q",
        "Press Ctrl-Up (Mission Control)", "Press Ctrl-Left, then Ctrl-Right (Spaces)", "Swipe up with three or four fingers",
        "Swipe left and right with three or four fingers", "Swipe left with two fingers from the right edge of the trackpad",
        "Move the pointer into each corner of the screen", "Hold Cmd-Space for two seconds (Siri)",
        "Press Fn-C, then Fn-N (Control Center, Notification Center)", "Press Cmd-Shift-5 (screenshot)", "Press Cmd-Shift-Q (cancel the dialog if one appears)",
    ]
    var step = -1
    let kiosk: NSApplication.PresentationOptions = [
        .hideDock, .hideMenuBar, .disableAppleMenu, .disableProcessSwitching,
        .disableForceQuit, .disableSessionTermination, .disableHideApplication,
    ]

    func applicationDidFinishLaunching(_ n: Notification) {
        let delay = Double(arg("--delay") ?? "") ?? 0
        log("overlay waiting \(delay)s; policy=\(NSApp.activationPolicy().rawValue) active=\(NSApp.isActive)")
        deadMan(delay + seconds(8) + 3)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.show() }
    }

    func show() {
        end = Date().addingTimeInterval(seconds(8))
        if flag("--regular") { NSApp.setActivationPolicy(.regular); NSApp.activate() }
        if flag("--late") { // Set the options only after the app is active.
            build(); NSApp.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.presentationOptions = self.kiosk }
        } else { NSApp.presentationOptions = kiosk; build() }
        NSApp.activate()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { log("screens changed: \(NSScreen.screens.count)"); self.build() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            log("activated: \(app?.bundleIdentifier ?? "?")")
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in log("active Space changed") }
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { e in
            guard e.type == .keyDown else { return e }
            let f = e.modifierFlags
            let name = (f.contains(.control) ? "ctrl-" : "") + (f.contains(.option) ? "opt-" : "") +
                (f.contains(.shift) ? "shift-" : "") + (f.contains(.command) ? "cmd-" : "") + "key\(e.keyCode)"
            self.received.append(name)
            log("key received by overlay: \(name)")
            self.escapes = e.keyCode == 53 ? self.escapes + 1 : 0
            if self.escapes >= 3 { log("Esc x3: exit"); exit(0) }
            return nil
        }
        if flag("--nohotkeys") {
            // Public Carbon call. It needs the Accessibility permission. It ends with the process.
            let token = PushSymbolicHotKeyMode(OptionBits(kHIHotKeyModeAllDisabled))
            log("hot keys off: trusted=\(AXIsProcessTrusted()) token=\(token != nil) mode=\(GetSymbolicHotKeyMode())")
        }
        if flag("--selftest") { selfTest() }
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in MainActor.assumeIsolated { self.tick() } }
    }

    /// Sends real key events through the window server, but only while the overlay has the keyboard focus.
    func selfTest() {
        log("selftest: post permission=\(CGPreflightPostEventAccess())")
        func post(_ after: Double, _ name: String, _ key: CGKeyCode, _ flags: CGEventFlags) {
            DispatchQueue.main.asyncAfter(deadline: .now() + after) {
                guard NSApp.isActive, NSApp.keyWindow != nil else { log("selftest: skipped \(name), no focus"); return }
                log("selftest: send \(name)")
                let src = CGEventSource(stateID: .hidSystemState)
                let cmd = flags.contains(.maskCommand)
                if cmd { let e = CGEvent(keyboardEventSource: src, virtualKey: 55, keyDown: true); e?.flags = .maskCommand; e?.post(tap: .cghidEventTap) }
                for down in [true, false] { let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down); e?.flags = flags; e?.post(tap: .cghidEventTap) }
                if cmd { let e = CGEvent(keyboardEventSource: src, virtualKey: 55, keyDown: false); e?.flags = []; e?.post(tap: .cghidEventTap) }
            }
        }
        if flag("--shortcuts") {
            let arrow: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
            let all: [(String, CGKeyCode, CGEventFlags)] = [
                ("cmd-Tab", 48, .maskCommand), ("cmd-opt-Esc", 53, [.maskCommand, .maskAlternate]), ("ctrl-Up", 126, arrow),
                ("ctrl-Right", 124, arrow), ("ctrl-Left", 123, arrow), ("cmd-shift-5", 23, [.maskCommand, .maskShift]), ("cmd-Space", 49, .maskCommand),
            ]
            let only = arg("--only")
            var t = 1.0
            for (name, key, f) in all where only == nil || only == name {
                post(t, name, key, f); post(t + 0.8, "a after \(name)", 0, []); t += 1.4
            }
            if flag("--rekey") { DispatchQueue.main.asyncAfter(deadline: .now() + t) { NSApp.deactivate(); NSApp.activate(); self.windows.first?.makeKeyAndOrderFront(nil) }; post(t + 0.8, "a after rekey", 0, []) }
            return
        }
        post(1.5, "a", 0, []); post(2.5, "cmd-H", 4, .maskCommand); post(3.5, "cmd-Tab", 48, .maskCommand)
        post(5.0, "a after cmd-Tab", 0, []); post(6.0, "cmd-H after cmd-Tab", 4, .maskCommand)
    }

    func build() {
        windows.forEach { $0.orderOut(nil) }
        windows = []; labels = []
        for s in NSScreen.screens {
            let w = KeyWindow(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.level = NSWindow.Level(Int(CGShieldingWindowLevel()))
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.backgroundColor = NSColor(red: 0.07, green: 0.09, blue: 0.16, alpha: 1)
            let t = NSTextField(wrappingLabelWithString: "")
            t.font = .systemFont(ofSize: 20); t.textColor = .white; t.alignment = .center
            t.frame = NSRect(x: 100, y: 100, width: s.frame.width - 200, height: s.frame.height - 200)
            w.contentView?.addSubview(t)
            w.setFrame(s.frame, display: true)
            w.makeKeyAndOrderFront(nil)
            windows.append(w); labels.append(t)
        }
    }

    /// Windows of other processes that the window server draws in front of the overlay.
    func windowsAbove() -> [String] {
        guard let me = windows.first else { return [] }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow], CGWindowID(me.windowNumber)) as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard (w[kCGWindowOwnerPID as String] as? Int32) != getpid(), (w[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
            return "\(w[kCGWindowOwnerName as String] ?? "?")@\(w[kCGWindowLayer as String] ?? "?")[\(Int(b["Width"] ?? 0))x\(Int(b["Height"] ?? 0))]"
        }
    }

    func tick() {
        let left = end.timeIntervalSinceNow
        if left <= 0 { log("overlay end"); exit(0) }
        let above = windowsAbove()
        let state = "active=\(NSApp.isActive) key=\(NSApp.keyWindow != nil) front=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil") " +
            "optionsApplied=\(NSApp.currentSystemPresentationOptions.contains(kiosk)) visible=\(windows.allSatisfy { $0.occlusionState.contains(.visible) }) above=\(above)"
        if state != lastState { log("state: \(state)"); lastState = state }
        if !NSApp.isActive { NSApp.activate(); windows.first?.makeKeyAndOrderFront(nil) }
        if guided {
            let now = min(steps.count - 1, Int((seconds(8) - left) / 5))
            if now != step { step = now; log("STEP \(step + 1): \(steps[step])") }
            labels.forEach { $0.font = .systemFont(ofSize: 34); $0.stringValue = "\n\n\nStep \(step + 1) of \(steps.count)\n\n\(steps[step])\n\n\nEach step takes 5 seconds. Press Esc three times to stop." }
            return
        }
        let text = manual ? """
        Poor Richard — lock overlay test. It closes in \(Int(left)) seconds. Press Esc three times to close it now.

        Try each item. Watch for anything that appears in front of this screen.

        Cmd-Tab   ·   Cmd-Space (Spotlight)   ·   Cmd-Opt-Esc (Force Quit)   ·   Cmd-H   ·   Cmd-Q
        Ctrl-Up and Ctrl-Down (Mission Control)   ·   Ctrl-Left and Ctrl-Right (Spaces)   ·   F3 and F4 keys
        Three-finger swipes   ·   two-finger swipe from the right edge (Notification Center)
        Hot corners   ·   Siri (hold Cmd-Space)   ·   Cmd-Shift-Q (log out; if a dialog appears, cancel it)
        Cmd-Shift-5 (screenshot)   ·   Fn-C (Control Center)   ·   Fn-N   ·   Ctrl-Cmd-Q (system lock; then unlock)

        Keys that reached this window: \(received.suffix(8).joined(separator: "  "))
        """ : "Poor Richard lock test\nCloses in \(Int(left) + 1) seconds"
        labels.forEach { $0.stringValue = text }
    }
}

@MainActor var keepDelegate: NSApplicationDelegate? // NSApplication.delegate is a weak reference.
@MainActor func start(_ d: NSApplicationDelegate) -> Never {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    keepDelegate = d
    app.delegate = d
    app.run()
    exit(0)
}
@MainActor func runMenuBar() { if let s = arg("--seconds").flatMap(Double.init) { deadMan(s) }; start(MenuBar()) }
@MainActor func runOverlay() { start(Overlay()) }
