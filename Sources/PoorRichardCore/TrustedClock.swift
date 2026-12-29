import Foundation

/// The values of all system clocks at one moment.
public struct ClockReading: Equatable, Sendable {
    /// The clock that the user can change.
    public var wall: Date
    /// Seconds since the start of the Mac, with the time in sleep. Nobody can change it.
    public var continuous: Double
    /// Seconds since the start of the Mac, without the time in sleep.
    public var uptime: Double
    /// A new value for each start of the Mac.
    public var bootID: String
    public var timeZone: TimeZone
    /// macOS sets the time zone from the location. A change is then not manual.
    public var isTimeZoneAutomatic: Bool

    public init(wall: Date, continuous: Double, uptime: Double, bootID: String, timeZone: TimeZone, isTimeZoneAutomatic: Bool) {
        self.wall = wall
        self.continuous = continuous
        self.uptime = uptime
        self.bootID = bootID
        self.timeZone = timeZone
        self.isTimeZoneAutomatic = isTimeZoneAutomatic
    }
}

/// A clock that ignores manual changes until the next wake time.
///
/// It counts with the continuous clock from a known moment. Small corrections by a time server pass through.
/// A larger change stays on hold, in the day too: otherwise a change at 19:00 could delay or skip the lock.
public struct TrustedClock: Equatable, Sendable, Codable {
    static let largestCorrection = 60.0
    /// The sum of small corrections between two wake times. It stops a series of small changes.
    static let largestSum = 120.0
    /// After a start with a wrong clock, the Mac can receive the correct time from the network.
    static let graceAfterBoot = 300.0

    private var wall: Date
    private var continuous: Double
    private var bootID: String
    private var corrections = 0.0
    /// The size of the change that is on hold.
    public private(set) var held = 0.0
    /// The Mac started with a clock that was older than the last known time.
    private var isUncertain = false

    public init(_ reading: ClockReading) {
        wall = reading.wall
        continuous = reading.continuous
        bootID = reading.bootID
    }

    public func now(continuous: Double) -> Date { wall.addingTimeInterval(continuous - self.continuous) }

    /// Continues after a start of the daemon.
    /// - Parameter lastSeen: the newest trusted time that the daemon saved. The time never goes back before it.
    public mutating func resume(_ reading: ClockReading, lastSeen: Date) {
        guard reading.bootID != bootID else { return } // The same start of the Mac: the continuous clock is still valid.
        // A manual change before the restart is still in the wall clock, or a time server corrected it.
        // Both times are possible, so take the earliest one that is not before the last known time.
        let possible = [reading.wall, reading.wall.addingTimeInterval(-held)].filter { $0 >= lastSeen.addingTimeInterval(-Self.largestCorrection) }
        let best = possible.min()
        self = TrustedClock(reading)
        wall = max(best ?? lastSeen, lastSeen)
        held = best.map { reading.wall.timeIntervalSince($0) } ?? reading.wall.timeIntervalSince(lastSeen)
        isUncertain = best == nil
    }

    /// Compares the clocks. Call it each second.
    /// - Returns: the size of a new manual change, in seconds.
    public mutating func follow(_ reading: ClockReading) -> Double? {
        let change = reading.wall.timeIntervalSince(now(continuous: reading.continuous))
        if abs(change) <= Self.largestCorrection {
            held = 0
            isUncertain = false
            if corrections + abs(change) <= Self.largestSum {
                corrections += abs(change)
                wall += change
            }
            return nil
        }
        let difference = abs(change - held)
        guard difference > 1 else { return nil }
        if isUncertain, change > 0, reading.continuous < Self.graceAfterBoot {
            adopt(reading)
            return nil
        }
        held = change
        return difference > Self.largestCorrection ? change : nil // The clocks drift a little, and this is not a new manual change.
    }

    /// Accepts the clock of the system. The daemon calls this at each wake time.
    public mutating func adopt(_ reading: ClockReading) { self = TrustedClock(reading) }
}
