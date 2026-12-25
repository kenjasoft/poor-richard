import AppKit
import ApplicationServices
import CoreAudio
import IOKit.pwr_mgt
import ProbeShared

func displays() -> [CGDirectDisplayID] {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16); var n: UInt32 = 0
    CGGetActiveDisplayList(16, &ids, &n)
    return Array(ids.prefix(Int(n)))
}

/// RGB gamma value of the last table entry (white).
func gammaWhite(_ d: CGDirectDisplayID) -> String {
    var r = [CGGammaValue](repeating: 0, count: 256), g = r, b = r; var n: UInt32 = 0
    CGGetDisplayTransferByTable(d, 256, &r, &g, &b, &n)
    let i = max(0, Int(n) - 1)
    return String(format: "%.2f/%.2f/%.2f", r[i], g[i], b[i])
}

func gammaTest() {
    for d in displays() { log("gamma before: \(gammaWhite(d))") }
    if flag("--read") { return }
    deadMan(seconds(3) + 3)
    let warm = flag("--warm")
    let gain: (Float, Float, Float) = warm ? (1, 0.78, 0.55) : (0.5, 0.5, 0.5)
    for d in displays() {
        let ramp = (0..<256).map { Float($0) / 255 }
        let e = CGSetDisplayTransferByTable(d, 256, ramp.map { $0 * gain.0 }, ramp.map { $0 * gain.1 }, ramp.map { $0 * gain.2 })
        log("gamma set result=\(e.rawValue) after: \(gammaWhite(d))")
    }
    Thread.sleep(forTimeInterval: seconds(3))
    for d in displays() { log("gamma still: \(gammaWhite(d))") }
    if !flag("--no-restore") { CGDisplayRestoreColorSyncSettings() }
}

func grayscaleTest() {
    let ma = "/System/Library/Frameworks/MediaAccessibility.framework/MediaAccessibility"
    let sky = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
    let ua = "/System/Library/PrivateFrameworks/UniversalAccess.framework/UniversalAccess"
    let force = symbol(sky, "CGDisplayForceToGray", as: (@convention(c) (Bool) -> Void).self)
    let isForced = symbol(sky, "SLDisplayUsesForceToGray", as: (@convention(c) () -> Bool).self)
    let uaSet = symbol(ua, "UAGrayscaleSetEnabled", as: (@convention(c) (Bool) -> Void).self)
    let uaGet = symbol(ua, "UAGrayscaleIsEnabled", as: (@convention(c) () -> Bool).self)
    let catGet = symbol(ma, "MADisplayFilterPrefGetCategoryEnabled", as: (@convention(c) (Int) -> Bool).self)
    let typeGet = symbol(ma, "MADisplayFilterPrefGetType", as: (@convention(c) (Int) -> Int).self)
    func state() -> String { "forced=\(isForced?().description ?? "n/a") ua=\(uaGet?().description ?? "n/a") filterOn=\(catGet?(1).description ?? "n/a") filterType=\(typeGet?(1).description ?? "n/a")" }
    log("grayscale before: \(state())")
    if flag("--read") { return }
    if flag("--off") { force?(false); uaSet?(false); Thread.sleep(forTimeInterval: 0.5); log("grayscale off: \(state())"); return }
    if catGet?(1) == true || uaGet?() == true { log("the user already uses a color filter; test skipped"); return }
    let useUA = flag("--ua")
    if useUA { uaSet?(true) } else { force?(true) }
    Thread.sleep(forTimeInterval: seconds(3))
    log("grayscale during (\(useUA ? "UniversalAccess" : "CGDisplayForceToGray")): \(state())")
    if flag("--no-restore") { _exit(0) }
    if useUA { uaSet?(false) } else { force?(false) }
    Thread.sleep(forTimeInterval: 0.5)
    log("grayscale after: \(state())")
}

func refreshTest() {
    let d = CGMainDisplayID()
    guard let old = CGDisplayCopyDisplayMode(d) else { return }
    log("refresh before: \(old.refreshRate)")
    if flag("--read") { return }
    let want = Double(arg("--hz") ?? "60")!
    let modes = CGDisplayCopyAllDisplayModes(d, [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as! [CGDisplayMode]
    guard let m = modes.first(where: { $0.width == old.width && $0.height == old.height && $0.pixelWidth == old.pixelWidth && abs($0.refreshRate - want) < 0.5 }) else {
        log("no \(want) Hz mode at this size"); return
    }
    deadMan(seconds(3) + 3)
    let e = CGDisplaySetDisplayMode(d, m, nil)
    Thread.sleep(forTimeInterval: seconds(3))
    log("refresh set result=\(e.rawValue) now: \(CGDisplayCopyDisplayMode(d)?.refreshRate ?? 0)")
    if !flag("--no-restore") { CGDisplaySetDisplayMode(d, old, nil) }
}

// MARK: Volume
func defaultOutput() -> AudioDeviceID {
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var d = AudioDeviceID(0); var s = UInt32(MemoryLayout<AudioDeviceID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &s, &d)
    return d
}
var volAddr = AudioObjectPropertyAddress(mSelector: 0x766D_7663 /* 'vmvc' virtual main volume */, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
func volume(_ d: AudioDeviceID) -> Float? {
    var v = Float32(0); var s = UInt32(4)
    return AudioObjectGetPropertyData(d, &volAddr, 0, nil, &s, &v) == noErr ? v : nil
}
@discardableResult func setVolume(_ d: AudioDeviceID, _ v: Float) -> OSStatus {
    var v = v; return AudioObjectSetPropertyData(d, &volAddr, 0, nil, 4, &v)
}
func volumeTest() {
    let d = defaultOutput()
    guard let old = volume(d) else { log("the output device has no software volume"); return }
    let cap = old * 0.5
    log(String(format: "volume before %.2f, cap %.2f", old, cap))
    let block: AudioObjectPropertyListenerBlock = { _, _ in
        if let v = volume(d), v > cap + 0.001 { setVolume(d, cap); log(String(format: "listener clamped %.2f to %.2f", v, cap)) }
    }
    AudioObjectAddPropertyListenerBlock(d, &volAddr, DispatchQueue.global(), block)
    setVolume(d, cap)
    Thread.sleep(forTimeInterval: 0.3)
    setVolume(d, old) // Simulates the user, who increases the volume again.
    Thread.sleep(forTimeInterval: 0.5)
    log(String(format: "volume after the simulated increase %.2f", volume(d) ?? -1))
    AudioObjectRemovePropertyListenerBlock(d, &volAddr, DispatchQueue.global(), block)
    Thread.sleep(forTimeInterval: 0.2)
    setVolume(d, old)
    log(String(format: "volume restored %.2f", volume(d) ?? -1))
}

// MARK: Apps
@MainActor func launchWatchTest() {
    let target = arg("--bundle") ?? "com.apple.Chess"
    guard NSRunningApplication.runningApplications(withBundleIdentifier: target).isEmpty else { log("\(target) already runs; test skipped"); return }
    var stage = 0
    let c = NSWorkspace.shared.notificationCenter
    for (n, name) in [(NSWorkspace.willLaunchApplicationNotification, "willLaunch"), (NSWorkspace.didLaunchApplicationNotification, "didLaunch"), (NSWorkspace.didTerminateApplicationNotification, "didTerminate")] {
        c.addObserver(forName: n, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier == target else { return }
            log("\(name) pid=\(app.processIdentifier) finishedLaunching=\(app.isFinishedLaunching)")
            if name == "didLaunch" {
                stage += 1
                let t = Date()
                log("launch \(stage): terminate() accepted=\(app.terminate())")
                Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { timer in
                    let age = Date().timeIntervalSince(t)
                    if flag("--retry"), !app.isTerminated, Int(age * 20) % 10 == 9 { _ = app.terminate() }
                    if app.isTerminated { timer.invalidate(); log(String(format: "terminated after %.2f s", age)) }
                    else if age > 4 { timer.invalidate(); log("polite terminate had no effect in 4 s; forceTerminate()=\(app.forceTerminate())") }
                }
            }
            if name == "didTerminate" {
                if stage >= 2 { exit(0) }
                // Relaunch only after the end of the process. An earlier attempt fails with "miscellaneous error".
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { open(target) }
            }
        }
    }
    func open(_ id: String) {
        guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { log("no app"); exit(1) }
        let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = false; cfg.addsToRecentItems = false
        log("open \(id)")
        NSWorkspace.shared.openApplication(at: u, configuration: cfg) { _, e in if let e { log("open error \(e.localizedDescription)") } }
    }
    deadMan(20)
    DispatchQueue.main.async { open(target) }
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApp.run()
}

// MARK: Scroll
let scrollFactor = 0.3
var scrollCount = 0
func scrollTest() {
    let trusted = flag("--prompt")
        ? AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        : AXIsProcessTrusted()
    log("scroll: accessibility trusted=\(trusted)")
    if !trusted, let limit = Double(arg("--wait") ?? "") {
        // The process must stay alive. macOS adds it to the Accessibility list only while it runs.
        let t = Date()
        while !AXIsProcessTrusted(), Date().timeIntervalSince(t) < limit { CFRunLoopRunInMode(.defaultMode, 0.5, false) }
        log("scroll: after \(Int(Date().timeIntervalSince(t))) s trusted=\(AXIsProcessTrusted())")
    }
    let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: 1 << CGEventType.scrollWheel.rawValue, callback: { _, type, e, _ in
        guard type == .scrollWheel else { return Unmanaged.passUnretained(e) }
        scrollCount += 1
        for f in [CGEventField.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2] {
            e.setIntegerValueField(f, value: Int64((Double(e.getIntegerValueField(f)) * scrollFactor).rounded(.towardZero)))
        }
        for f in [CGEventField.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2] {
            e.setDoubleValueField(f, value: e.getDoubleValueField(f) * scrollFactor)
        }
        return Unmanaged.passUnretained(e)
    }, userInfo: nil)
    guard let tap else { log("scroll: event tap NOT created (no permission)"); return }
    log("scroll: event tap created; scroll now for \(Int(seconds(10))) s")
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    CFRunLoopRunInMode(.defaultMode, seconds(10), false)
    log("scroll: \(scrollCount) events changed to \(Int(scrollFactor * 100))%")
}

// MARK: Display sleep
func pmsetDisplaySleep() -> Int32 {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["displaysleepnow"]
    try? p.run(); p.waitUntilExit(); return p.terminationStatus
}
func displaySleepTest() {
    func asleep() -> Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }
    func wake() { var id = IOPMAssertionID(0); IOPMAssertionDeclareUserActivity("PoorRichard probe" as CFString, kIOPMUserActiveLocal, &id) }
    // The public-registry method. It worked on Intel Macs.
    let w = IORegistryEntryFromPath(kIOMainPortDefault, "IOService:/IOResources/IODisplayWrangler")
    log("IODisplayWrangler present=\(w != 0)")
    if w != 0 {
        let r = IORegistryEntrySetCFProperty(w, "IORequestIdle" as CFString, kCFBooleanTrue)
        Thread.sleep(forTimeInterval: 1.5)
        log("IORequestIdle result=\(r) asleep=\(asleep())"); wake(); Thread.sleep(forTimeInterval: 1.5)
    }
    let rounds = Int(arg("--rounds") ?? "2")!
    for i in 1...rounds { // A loop of display sleep is the daemon fallback when the lock cannot show.
        let t = Date(); let r = pmsetDisplaySleep()
        while !asleep(), Date().timeIntervalSince(t) < 4 { Thread.sleep(forTimeInterval: 0.02) }
        log(String(format: "round %d: pmset result=%d asleep=%@ after %.2f s", i, r, asleep().description, Date().timeIntervalSince(t)))
        Thread.sleep(forTimeInterval: 1); wake(); Thread.sleep(forTimeInterval: 1.5)
        log("round \(i): after user activity asleep=\(asleep())")
    }
    let s = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
    log("session locked=\(s["CGSSessionScreenIsLocked"] ?? 0)")
}

// MARK: XPC, network fetch, wallpaper
func xpcTest() {
    let name = arg("--service") ?? "com.kenjasoft.poorrichard.probe.xpc"
    let c = NSXPCConnection(machServiceName: name, options: flag("--privileged") ? .privileged : [])
    c.remoteObjectInterface = NSXPCInterface(with: ProbeDaemonProtocol.self)
    c.resume()
    let done = DispatchSemaphore(value: 0); var code: Int32 = 1
    let p = c.remoteObjectProxyWithErrorHandler { e in log("xpc REJECTED or failed: \((e as NSError).domain) \((e as NSError).code)"); done.signal() } as! ProbeDaemonProtocol
    p.ping { pid, euid, caller in log("xpc OK daemon pid=\(pid) euid=\(euid) callerUID=\(caller)"); code = 0; done.signal() }
    if done.wait(timeout: .now() + 5) == .timedOut { log("xpc timeout") }
    exit(code)
}

/// URLSession uses the Network framework stack, which is not the BSD socket path that curl uses.
func fetchTest() {
    let cfg = URLSessionConfiguration.ephemeral; cfg.timeoutIntervalForRequest = seconds(8)
    let t = Date(); let done = DispatchSemaphore(value: 0); var code: Int32 = 0
    URLSession(configuration: cfg).dataTask(with: URL(string: arg("--url")!)!) { d, r, e in
        let s = Date().timeIntervalSince(t)
        if let e { log("URLSession failed: \((e as NSError).domain) \((e as NSError).code)"); code = 1 }
        else { log(String(format: "URLSession status=%d bytes=%d %.2f s = %.1f Mbps", (r as? HTTPURLResponse)?.statusCode ?? 0, d?.count ?? 0, s, Double(d?.count ?? 0) * 8 / 1e6 / s)) }
        done.signal()
    }.resume()
    done.wait(); exit(code)
}

@MainActor func wallpaperTest() {
    guard let path = arg("--image") else { return }
    for s in NSScreen.screens {
        do { try NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: path), for: s, options: [.imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: false, .fillColor: NSColor.black])
            log("wallpaper set; API now reports \(NSWorkspace.shared.desktopImageURL(for: s)?.lastPathComponent ?? "nil")")
        } catch { log("wallpaper error \(error.localizedDescription)") }
    }
}
