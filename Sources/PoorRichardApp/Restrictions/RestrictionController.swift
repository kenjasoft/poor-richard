import Foundation
import PoorRichardCore

/// Applies the wind-down effects. A protocol, so tests do not change the Mac.
@MainActor public protocol RestrictionApplying: AnyObject {
    /// Call this each second. It applies each restriction in the list again if the user or macOS changed it, and it reverts all others.
    func update(_ levels: [Restriction: Int])
    /// False if this Mac cannot do it now, for example because the display has only one refresh rate.
    func isAvailable(_ restriction: Restriction) -> Bool
}

/// One effect. Both functions run each second, so they must do nothing if nothing changed.
@MainActor protocol RestrictionDriver {
    var isAvailable: Bool { get }
    func apply(level: Int)
    func revert()
}

/// The effects that change the Mac. `InterruptionController` shows the pauses and the prompts, `AppLimits` controls other apps,
/// and the daemon limits the network.
@MainActor final class RestrictionController: RestrictionApplying {
    private let drivers: [Restriction: any RestrictionDriver]

    init(folder: URL) {
        let backup = RestrictionBackup(file: folder.appending(path: "restrictions.json"))
        let tint = DisplayTint()
        drivers = [
            .grayscale: Grayscale(backup: backup),
            .brightness: BrightnessLimit(tint: tint),
            .warmth: WarmColors(tint: tint),
            .vignette: Vignette(),
            .refreshRate: RefreshRateLimit(),
            .volume: VolumeLimit(backup: backup),
            .scrollSpeed: ScrollLimit(),
        ]
    }

    func update(_ levels: [Restriction: Int]) {
        for (restriction, driver) in drivers {
            if let level = levels[restriction] { driver.apply(level: level) } else { driver.revert() }
        }
    }

    func isAvailable(_ restriction: Restriction) -> Bool { drivers[restriction]?.isAvailable ?? true }
}

/// The values of the user from before the wind-down. macOS keeps the grayscale and the volume after a crash, so these values must be in a file.
@MainActor final class RestrictionBackup {
    struct Values: Equatable, Codable {
        struct ColorFilter: Equatable, Codable { var isOn: Bool; var type: Int }
        struct Volume: Equatable, Codable { var original: Float; var limited: Float }
        var colorFilter: ColorFilter?
        /// The key is the identifier of the sound device.
        var volumes: [String: Volume] = [:]
    }

    private let file: URL
    var values: Values {
        didSet {
            guard values != oldValue else { return }
            do {
                if values == Values() { try FileManager.default.removeItem(at: file) } else { try JSONEncoder().encode(values).write(to: file, options: .atomic) }
            } catch { appLog.error("the backup of the restrictions failed: \(error)") }
        }
    }

    init(file: URL) {
        self.file = file
        values = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Values.self, from: $0) } ?? Values()
    }
}
