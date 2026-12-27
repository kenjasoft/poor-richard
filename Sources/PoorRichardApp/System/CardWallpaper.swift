import AppKit

/// Shows the picture of a card as the wallpaper. A protocol, so tests do not change the Mac.
@MainActor public protocol WallpaperChanging: AnyObject {
    /// Call this each second. Nil brings the wallpaper of the user back.
    func update(_ picture: URL?)
}

/// macOS gives no correct address for a video wallpaper. So this keeps a copy of the file where macOS saves the wallpaper settings.
@MainActor final class CardWallpaper: WallpaperChanging {
    private static let store = URL.applicationSupportDirectory.appending(path: "com.apple.wallpaper/Store/Index.plist")

    private let backup: URL
    /// The path of the picture that this class set.
    private let record: URL
    private var current: String?
    private var failed: URL?

    init(folder: URL) {
        backup = folder.appending(path: "wallpaper.plist")
        record = folder.appending(path: "wallpaper-picture.txt")
        current = try? String(contentsOf: record, encoding: .utf8)
    }

    func update(_ picture: URL?) {
        guard picture?.path != current, picture == nil || picture != failed else { return }
        do {
            // If the user selected another wallpaper in the meantime, that choice wins.
            let isOurs = current != nil && NSScreen.screens.contains { NSWorkspace.shared.desktopImageURL(for: $0)?.path == current }
            if let picture {
                if !isOurs { try Data(contentsOf: Self.store).write(to: backup, options: .atomic) }
                try picture.path.write(to: record, atomically: true, encoding: .utf8) // First the record, so a crash cannot lose the backup.
                current = picture.path
                try show(picture)
            } else {
                if isOurs { try restore() }
                try? FileManager.default.removeItem(at: backup)
                try? FileManager.default.removeItem(at: record)
                current = nil
            }
        } catch {
            failed = picture
            appLog.error("the wallpaper did not change: \(error)")
        }
    }

    private func show(_ picture: URL) throws {
        for screen in NSScreen.screens {
            let image = NSImageRep(contentsOf: picture)
            let isPortrait = image.map { $0.pixelsWide < $0.pixelsHigh } ?? false // The full picture in the center, on a dark background.
            try NSWorkspace.shared.setDesktopImageURL(picture, for: screen, options: [
                .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: !isPortrait,
                .fillColor: NSColor(srgbRed: 0.08, green: 0.08, blue: 0.1, alpha: 1),
            ])
        }
    }

    private func restore() throws {
        try Data(contentsOf: backup).write(to: Self.store, options: .atomic)
        let restart = Process() // The agent reads the file again at its start.
        restart.executableURL = URL(filePath: "/usr/bin/killall")
        restart.arguments = ["WallpaperAgent"]
        try restart.run()
        restart.waitUntilExit()
    }
}
