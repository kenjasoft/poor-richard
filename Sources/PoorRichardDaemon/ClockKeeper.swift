import Foundation
import PoorRichardCore
import PoorRichardSystem
import Synchronization

/// What the daemon must know about the time after a new start.
struct ClockRecord: Equatable, Sendable, Codable {
    var clock: TrustedClock
    /// The trusted time of this record.
    var lastSeen: Date
    var uptime: Double
    var bootID: String
    var timeZone: String
}

protocol ClockRecordStore: Sendable {
    func load() -> ClockRecord?
    func save(_ record: ClockRecord) throws
}

struct FileClockRecordStore: ClockRecordStore {
    let file: URL

    func load() -> ClockRecord? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(ClockRecord.self, from: $0) } }
    func save(_ record: ClockRecord) throws { try JSONEncoder().encode(record).write(to: file, options: .atomic) }
}

/// The time source of the rules in the daemon.
final class TrustedTime: TimeSource {
    private let reader: any ClockReader
    private let values: Mutex<(clock: TrustedClock, zone: TimeZone)>

    init(reader: any ClockReader, clock: TrustedClock, zone: TimeZone) {
        self.reader = reader
        values = Mutex((clock, zone))
    }

    var now: Date { values.withLock { $0.clock.now(continuous: reader.continuous) } }

    var clock: TrustedClock { values.withLock { $0.clock } }
    func change<T: Sendable>(_ action: (inout TrustedClock) -> T) -> T { values.withLock { action(&$0.clock) } }

    var timeZone: TimeZone {
        get { values.withLock { $0.zone } }
        set { values.withLock { $0.zone = newValue } }
    }
}
