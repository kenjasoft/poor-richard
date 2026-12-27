import PoorRichardCore
import PoorRichardStore

/// Receives each change of the app.
@MainActor public protocol StateKeeper: AnyObject {
    /// - Parameters:
    ///   - command: the app already performed it with success. `.sync` comes each second.
    ///   - state: the state of the app after the command.
    func keep(_ command: RuleCommand, _ state: AppState, isLockShowing: Bool)
    /// The daemon answers. Nil without a daemon.
    var isAnswering: Bool? { get }
}

/// Saves the state in a file of the user. DEBUG builds and tests use it. The installed app uses `DaemonClient`.
@MainActor final class FileKeeper: StateKeeper {
    private let store: any StateStore
    private(set) var saved: AppState?
    let isAnswering: Bool? = nil

    init(store: any StateStore) throws {
        self.store = store
        saved = try store.load()
    }

    func keep(_ command: RuleCommand, _ state: AppState, isLockShowing: Bool) {
        guard state != saved else { return }
        do {
            try store.save(state)
            saved = state
        } catch { appLog.error("save failed: \(error)") } // The next second tries again.
    }
}
