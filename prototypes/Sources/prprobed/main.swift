// Prototype daemon. Works as a root LaunchDaemon, or as a user LaunchAgent for tests without root.
// Arguments: --service NAME --state DIR [--cdhash HEX] [--watch gui/UID/LABEL]
import Foundation
import IOKit
import IOKit.pwr_mgt
import ProbeShared

setvbuf(stdout, nil, _IONBF, 0)
func arg(_ name: String) -> String? {
    let a = CommandLine.arguments
    guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
    return a[i + 1]
}
let service = arg("--service") ?? "com.kenjasoft.poorrichard.probe.xpc"
let state = arg("--state") ?? NSTemporaryDirectory()
try? FileManager.default.createDirectory(atPath: state, withIntermediateDirectories: true,
                                         attributes: [.posixPermissions: 0o755])
ProbeLog.shared.path = state + "/events.log"
log("daemon start pid=\(getpid()) euid=\(geteuid()) boottime=\(Int(bootTime())) \(rootDomainSnapshot())")

// MARK: XPC
final class Handler: NSObject, ProbeDaemonProtocol, NSXPCListenerDelegate {
    func ping(reply: @escaping (Int32, UInt32, UInt32) -> Void) {
        reply(getpid(), geteuid(), NSXPCConnection.current()?.effectiveUserIdentifier ?? .max)
    }
    func listener(_ l: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = NSXPCInterface(with: ProbeDaemonProtocol.self)
        c.exportedObject = self
        c.resume()
        return true
    }
}
let handler = Handler()
let listener = NSXPCListener(machServiceName: service)
listener.delegate = handler
if let h = arg("--cdhash") {
    // An ad-hoc signature has no team ID. The code directory hash is the only identity that a caller cannot forge.
    listener.setConnectionCodeSigningRequirement("cdhash H\"\(h)\"")
    log("xpc requires cdhash \(h)")
}
listener.resume()

// MARK: Power events, method A: private IOPMConnection (reports capability changes, includes dark wakes)
typealias ConnRef = OpaquePointer
typealias Callback = @convention(c) (UnsafeMutableRawPointer?, ConnRef, UInt32, UInt32) -> Void
let iokit = "/System/Library/Frameworks/IOKit.framework/IOKit"
let connCreate = symbol(iokit, "IOPMConnectionCreate", as: (@convention(c) (CFString, UInt32, UnsafeMutablePointer<ConnRef?>) -> IOReturn).self)
let connNotify = symbol(iokit, "IOPMConnectionSetNotification", as: (@convention(c) (ConnRef, UnsafeMutableRawPointer?, Callback) -> IOReturn).self)
let connQueue = symbol(iokit, "IOPMConnectionSetDispatchQueue", as: (@convention(c) (ConnRef, DispatchQueue) -> Void).self)
let connAck = symbol(iokit, "IOPMConnectionAcknowledgeEvent", as: (@convention(c) (ConnRef, UInt32) -> IOReturn).self)
var conn: ConnRef?
let callback: Callback = { _, c, token, bits in
    log("A capability event bits=\(String(bits, radix: 2)) \(rootDomainSnapshot())")
    _ = connAck?(c, token) // Without this call, each sleep waits up to 30 seconds.
}
if let connCreate, let connNotify, let connQueue,
   connCreate("PoorRichardProbe" as CFString, 0b1111, &conn) == kIOReturnSuccess, let conn {
    let r = connNotify(conn, nil, callback)
    connQueue(conn, .main)
    log("A IOPMConnection registered result=\(r)")
} else { log("A IOPMConnection NOT available") }

// MARK: Power events, method B: public IORegisterForSystemPower
var rootPort: io_connect_t = 0
var notifyPort: IONotificationPortRef?
var notifier: io_object_t = 0
let msgCanSleep: UInt32 = 0xe000_0270, msgWillSleep: UInt32 = 0xe000_0280
let msgPoweredOn: UInt32 = 0xe000_0300, msgWillPowerOn: UInt32 = 0xe000_0320
rootPort = IORegisterForSystemPower(nil, &notifyPort, { _, _, type, argument in
    switch type {
    case msgCanSleep, msgWillSleep:
        log("B \(type == msgCanSleep ? "canSleep" : "willSleep")")
        IOAllowPowerChange(rootPort, Int(bitPattern: argument))
    case msgWillPowerOn: log("B willPowerOn")
    case msgPoweredOn: log("B hasPoweredOn \(rootDomainSnapshot())")
    default: break
    }
}, &notifier)
IONotificationPortSetDispatchQueue(notifyPort, .main)
log("B IORegisterForSystemPower port=\(rootPort != 0)")

// MARK: Clock
var last = ClockSample.now()
func checkClock(_ why: String) {
    let now = ClockSample.now()
    let jump = now.jump(since: last)
    if abs(jump) > 5 { log("CLOCK jump \(String(format: "%+.1f", jump))s found by \(why); boottime=\(Int(bootTime()))") }
    last = now
}
let center = NotificationCenter.default
let o1 = center.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { _ in checkClock("notification") }
let o2 = center.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in
    NSTimeZone.resetSystemTimeZone()
    log("TIMEZONE changed to \(TimeZone.current.identifier)")
}
let clockTimer = DispatchSource.makeTimerSource(queue: .main)
clockTimer.schedule(deadline: .now() + 1, repeating: 1)
clockTimer.setEventHandler { checkClock("1 s poll") }
clockTimer.resume()

// MARK: Watchdog
func run(_ path: String, _ args: [String]) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return -1 }
    p.waitUntilExit(); return p.terminationStatus
}
let watchTimer = DispatchSource.makeTimerSource(queue: .global())
if let target = arg("--watch"), let plist = arg("--watch-plist") {
    let domain = target.split(separator: "/").dropLast().joined(separator: "/")
    watchTimer.schedule(deadline: .now() + 1, repeating: 1)
    watchTimer.setEventHandler {
        if run("/bin/launchctl", ["print", target]) != 0 {
            _ = run("/bin/launchctl", ["enable", target]) // The user can disable the label. Then bootstrap fails.
            let r = run("/bin/launchctl", ["bootstrap", domain, plist])
            log("WATCHDOG agent was not loaded; bootstrap result=\(r)")
        }
    }
    watchTimer.resume()
}

// MARK: Shutdown
signal(SIGTERM, SIG_IGN)
let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
term.setEventHandler { log("SIGTERM (shutdown, or unload)"); exit(0) }
term.resume()
RunLoop.main.run()
