import Foundation

/// The only source of the current time for the rules. Tests and DEBUG builds inject a fake clock.
public protocol TimeSource: Sendable {
    var now: Date { get }
    var timeZone: TimeZone { get }
}

public struct SystemTime: TimeSource {
    public init() {}
    public var now: Date { Date() }
    public var timeZone: TimeZone { .autoupdatingCurrent }
}
