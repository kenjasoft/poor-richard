import Foundation
import PoorRichardCore

public protocol ClockReader: Sendable {
    func read() -> ClockReading
    /// The same value as `ClockReading.continuous`, without the other work.
    var continuous: Double { get }
    /// Always 1, except with the fake clock of a DEBUG build.
    var speed: Double { get }
}

public enum MachClock {
    public static var continuous: Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }
    public static var uptime: Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
}

public struct SystemClockReader: ClockReader {
    private let bootID: String
    public let speed = 1.0
    public var continuous: Double { MachClock.continuous }

    public init() {
        var size = 0
        sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0)
        var bytes = [UInt8](repeating: 0, count: size)
        sysctlbyname("kern.bootsessionuuid", &bytes, &size, nil, 0)
        bootID = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    public func read() -> ClockReading {
        // `TimeZone.current` can keep an old value in a process without a user session, so read the system link.
        let link = (try? FileManager.default.destinationOfSymbolicLink(atPath: "/etc/localtime")) ?? ""
        let zone = link.range(of: "zoneinfo/").flatMap { TimeZone(identifier: String(link[$0.upperBound...])) }
        let automatic = NSDictionary(contentsOfFile: "/Library/Preferences/com.apple.timezone.auto.plist")?["Active"] as? Bool
        return ClockReading(wall: Date(), continuous: MachClock.continuous, uptime: MachClock.uptime, bootID: bootID,
                            timeZone: zone ?? .current, isTimeZoneAutomatic: automatic ?? false)
    }
}
