#if DEBUG
import Foundation

/// DEBUG builds only: closes the lock at once, so a bug cannot lock out the developer.
///
/// To open it, press Shift-Esc five times on the lock screen, or run `touch /tmp/poorrichard-unlock` from another computer.
/// The lock stays closed until the file is removed. `scripts/check-release.sh` makes sure that no release build contains this file.
public enum EscapeHatch {
    static let path = "/tmp/poorrichard-unlock"
    public static let keyPresses = 5

    public static var isOpen: Bool { FileManager.default.fileExists(atPath: path) }
    public static func open() { FileManager.default.createFile(atPath: path, contents: nil) }
    public static func close() { try? FileManager.default.removeItem(atPath: path) }
}
#endif
