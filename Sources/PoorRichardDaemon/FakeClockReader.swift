#if DEBUG
import Foundation
import PoorRichardCore
import PoorRichardSystem

/// The clock of a DEBUG daemon. It can run faster than real time, and it continues after a new start of the daemon.
///
/// `--base` is the real continuous clock at the moment of `--start`. With `--wall`, the real wall clock at the same moment,
/// the fake wall clock follows the real one, so a real clock change has an effect.
/// The file `wall-offset` in the folder simulates a manual clock change, in seconds. The file `zone` simulates a manual time zone.
/// The file `boot` simulates a restart of the Mac: the time of the boot on the real continuous clock. It has an effect at the next start of the daemon.
struct FakeClockReader: ClockReader {
    let folder: URL
    let start: Date
    let base: Double
    let speed: Double
    let wallBase: Double?
    private let boot: Double?
    private let system = SystemClockReader()

    init?(folder: URL, start: String?, base: String?, speed: String?, wall: String?) {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        guard let start = start.flatMap(format.date(from:)) else { return nil }
        self.folder = folder
        self.start = start
        self.base = base.flatMap(Double.init) ?? MachClock.continuous
        self.speed = speed.flatMap(Double.init) ?? 1
        wallBase = wall.flatMap(Double.init)
        boot = Self.text("boot", in: folder).flatMap(Double.init)
    }

    private var elapsed: Double { (MachClock.continuous - base) * speed }
    var continuous: Double { boot.map { (MachClock.continuous - $0) * speed } ?? 1000 + elapsed }

    private static func text(_ name: String, in folder: URL) -> String? {
        (try? String(contentsOf: folder.appending(path: name), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func read() -> ClockReading {
        func text(_ name: String) -> String? { Self.text(name, in: folder) }
        var reading = system.read()
        let elapsed = elapsed
        let wall = wallBase.map { (reading.wall.timeIntervalSince1970 - $0) * speed } ?? elapsed
        reading.wall = start.addingTimeInterval(wall + (text("wall-offset").flatMap(Double.init) ?? 0))
        reading.continuous = continuous
        if let boot {
            reading.bootID = "simulated \(boot)"
            reading.uptime = MachClock.continuous - boot
        }
        if let zone = text("zone").flatMap(TimeZone.init(identifier:)) {
            reading.timeZone = zone
            reading.isTimeZoneAutomatic = false
        }
        return reading
    }
}
#endif
