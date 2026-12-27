#if DEBUG
import Foundation

/// Command-line arguments of DEBUG builds.
/// Example: `--folder /tmp/pr --start 2026-11-01T21:29:50 --speed 300`
struct DebugOptions {
    var folder: URL?
    /// The start of the fake clock, in the system time zone. Without it, the app uses the real clock.
    var start: Date?
    var speed = 1.0
    /// The name of a DEBUG daemon. Without it, the app keeps the state in its own folder.
    var service: String?
    /// The daemon runs as root.
    var isPrivileged = false
    /// A new state starts without the setup guide.
    var skipsSetup = false

    init(arguments: [String]) {
        func value(_ name: String) -> String? {
            guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        service = value("--service")
        isPrivileged = arguments.contains("--privileged")
        skipsSetup = arguments.contains("--skip-setup")
        folder = value("--folder").map { URL(filePath: $0) }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        start = value("--start").flatMap(format.date(from:))
        speed = value("--speed").flatMap(Double.init) ?? 1
    }
}
#endif
