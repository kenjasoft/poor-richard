import Foundation
import OSLog
import SystemConfiguration

/// Starts the app again if it does not run. A protocol, so tests do not start processes.
@MainActor protocol AppSupervising {
    /// The managed user sees the desktop, so the app must run.
    var isUserAtScreen: Bool { get }
    /// - Parameter isHung: the app has a process, but it does not answer. A user can stop a process with a signal.
    func restartApp(isHung: Bool)
}

/// launchd starts the app again after a crash. This class also handles a user who unloads or disables the agent.
@MainActor final class LaunchdSupervisor: AppSupervising {
    private let user: uid_t, label: String, plist: String
    private var isBusy = false

    init(user: uid_t, label: String, plist: String) {
        self.user = user
        self.label = label
        self.plist = plist
    }

    var isUserAtScreen: Bool {
        var uid: uid_t = 0
        guard let name = SCDynamicStoreCopyConsoleUser(nil, &uid, nil) as String?, name != "loginwindow" else { return false }
        return uid == user
    }

    func restartApp(isHung: Bool) {
        guard !isBusy else { return }
        isBusy = true
        let domain = "gui/\(user)", target = "gui/\(user)/\(label)", plist = plist
        Task {
            await Task.detached { // `launchctl` can need some time, and the clock must continue.
                if Self.launchctl("print", target) == 0 {
                    if isHung { daemonLog.notice("the app hangs; restart result \(Self.launchctl("kickstart", "-k", target))") }
                } else {
                    Self.launchctl("enable", target) // The user can disable the label. Then `bootstrap` fails.
                    daemonLog.notice("the agent was not loaded; bootstrap result \(Self.launchctl("bootstrap", domain, plist))")
                }
            }.value
            isBusy = false
        }
    }

    @discardableResult private nonisolated static func launchctl(_ arguments: String...) -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
