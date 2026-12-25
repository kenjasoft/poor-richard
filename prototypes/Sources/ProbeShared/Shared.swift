import Foundation
import IOKit

@objc public protocol ProbeDaemonProtocol {
    func ping(reply: @escaping (_ pid: Int32, _ euid: UInt32, _ callerUID: UInt32) -> Void)
}

/// Appends one timestamped line to stdout and, if set, to a log file.
public final class ProbeLog: @unchecked Sendable {
    public static let shared = ProbeLog()
    public var path: String?
    private let lock = NSLock()
    private let format: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS Z"
        return f
    }()
    public func write(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        let line = "\(format.string(from: Date())) \(text)\n"
        FileHandle.standardOutput.write(Data(line.utf8))
        guard let path else { return }
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
        if let h = FileHandle(forWritingAtPath: path) {
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: Data(line.utf8))
            try? h.close()
        }
    }
}
public func log(_ text: String) { ProbeLog.shared.write(text) }

public func symbol<T>(_ library: String, _ name: String, as type: T.Type) -> T? {
    guard let h = dlopen(library, RTLD_NOW), let p = dlsym(h, name) else { return nil }
    return unsafeBitCast(p, to: type)
}

/// Finds manual clock changes: the wall clock and the continuous monotonic clock must advance together.
/// `mach_continuous_time` also advances during sleep, so sleep does not cause a false result.
public struct ClockSample {
    public let wall: Double
    public let monotonic: Double
    public static func now() -> ClockSample {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        let ns = Double(mach_continuous_time()) * Double(tb.numer) / Double(tb.denom)
        return ClockSample(wall: Date().timeIntervalSince1970, monotonic: ns / 1e9)
    }
    public func jump(since old: ClockSample) -> Double { (wall - old.wall) - (monotonic - old.monotonic) }
}

public func bootTime() -> Double {
    var tv = timeval(); var size = MemoryLayout<timeval>.size
    sysctlbyname("kern.boottime", &tv, &size, nil, 0)
    return Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6
}

/// Power state from the IOKit root domain. Capability bits: 1 CPU, 2 graphics, 4 audio, 8 network.
public func rootDomainSnapshot() -> String {
    let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    defer { IOObjectRelease(s) }
    func p(_ k: String) -> String {
        guard let v = IORegistryEntryCreateCFProperty(s, k as CFString, nil, 0)?.takeRetainedValue() else { return "-" }
        return "\(v)"
    }
    return "caps=\(p("System Capabilities")) userFullWake=\(p("IOPMUserTriggeredFullWake")) wakeType=\(p("Wake Type")) wakeReason=\(p("Wake Reason")) lastSleep=\(p("Last Sleep Reason")) lidClosed=\(p("AppleClamshellState")) hidIdle=\(String(format: "%.1f", hidIdle()))"
}

/// Seconds since the last real keyboard, mouse, or trackpad input. A notification or a power assertion does not reset it.
public func hidIdle() -> Double {
    let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
    defer { IOObjectRelease(s) }
    let v = IORegistryEntryCreateCFProperty(s, "HIDIdleTime" as CFString, nil, 0)?.takeRetainedValue() as? NSNumber
    return (v?.doubleValue ?? -1) / 1e9
}
