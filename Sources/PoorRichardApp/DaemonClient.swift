import Foundation
import PoorRichardCore
import PoorRichardSystem
import Synchronization

/// The time of the daemon. A change of the system clock has no effect on it.
final class DaemonTime: TimeSource {
    private let snapshot = Mutex<ClockSnapshot?>(nil)

    func set(_ new: ClockSnapshot) { snapshot.withLock { $0 = new } }
    var now: Date { snapshot.withLock { $0?.now(continuous: MachClock.continuous) } ?? Date() }
    var timeZone: TimeZone { snapshot.withLock { $0 }.flatMap { TimeZone(identifier: $0.timeZone) } ?? .autoupdatingCurrent }
}

/// Sends one request to the daemon. A protocol, so tests need no XPC.
@MainActor protocol DaemonConnecting: AnyObject {
    /// - Parameter reply: nil if the daemon did not answer.
    func send(_ request: DaemonRequest, reply: @escaping @MainActor (DaemonReply?) -> Void)
    /// Starts a new connection for the next request.
    func reset()
}

@MainActor final class XPCDaemonConnection: DaemonConnecting {
    private let service: String
    private let isPrivileged: Bool
    private var connection: NSXPCConnection?

    /// - Parameter isPrivileged: the service belongs to a root daemon.
    init(service: String, isPrivileged: Bool) {
        self.service = service
        self.isPrivileged = isPrivileged
    }

    func send(_ request: DaemonRequest, reply: @escaping @MainActor (DaemonReply?) -> Void) {
        let connection = connection ?? open()
        let finish: @Sendable (Data?) -> Void = { data in
            // The main queue keeps the order of the replies.
            DispatchQueue.main.async { MainActor.assumeIsolated { reply(data.flatMap { try? JSONDecoder().decode(DaemonReply.self, from: $0) }) } }
        }
        let daemon = connection.remoteObjectProxyWithErrorHandler { @Sendable error in // It runs on a queue of XPC, not on the main actor.
            appLog.error("no answer from the daemon: \(error)")
            finish(nil)
        } as? any DaemonXPC
        guard let daemon, let data = try? JSONEncoder().encode(request) else { return finish(nil) }
        daemon.send(data) { @Sendable in finish($0) }
    }

    func reset() {
        connection?.invalidate()
        connection = nil
    }

    private func open() -> NSXPCConnection {
        let new = NSXPCConnection(machServiceName: service, options: isPrivileged ? .privileged : [])
        new.remoteObjectInterface = NSXPCInterface(with: DaemonXPC.self)
        new.resume()
        connection = new
        return new
    }
}

/// Gives each command to the daemon and brings back its state. It sends one command at a time, so the order is always correct.
@MainActor final class DaemonClient: StateKeeper {
    private static let answerLimit = 5.0
    /// An old command must not start later, for example a borrow block that the user requested before a problem.
    private static let commandLimit = 10.0

    let time = DaemonTime()
    /// The daemon has a new state.
    var onState: (AppState) -> Void = { _ in }
    /// The daemon cannot read its state file.
    var onDamagedState: () -> Void = {}

    private let connection: any DaemonConnecting
    private let uptime: () -> Double
    private var queue: [(command: RuleCommand, since: Double)] = []
    private var waiting: (id: Int, since: Double)?
    private var lastID = 0
    private var revision: Int?
    private var lastAnswer: Double?
    private var isLockShowing = false

    init(connection: any DaemonConnecting, uptime: @escaping () -> Double = { MachClock.uptime }) {
        self.connection = connection
        self.uptime = uptime
    }

    var isAnswering: Bool? { lastAnswer.map { uptime() - $0 < Self.answerLimit } ?? false }

    func keep(_ command: RuleCommand, _ state: AppState, isLockShowing: Bool) {
        self.isLockShowing = isLockShowing
        if command == .sync { sync() } else { add(command) }
    }

    /// Asks for the time and the state.
    func sync() { if queue.isEmpty { add(.sync) } else { sendNext() } }

    private func add(_ command: RuleCommand) {
        queue.append((command, uptime()))
        sendNext()
    }

    private func sendNext() {
        if let waiting {
            guard uptime() - waiting.since > Self.answerLimit else { return }
            fail()
        }
        let count = queue.count
        queue.removeAll { uptime() - $0.since > Self.commandLimit }
        if queue.count < count { revision = nil } // The copy of the app contains a command that the daemon never received.
        guard let next = queue.first else { return }
        lastID += 1
        let id = lastID
        waiting = (id, uptime())
        connection.send(DaemonRequest(command: next.command, isLockShowing: isLockShowing, knownRevision: revision)) { [weak self] in
            self?.receive($0, id: id)
        }
    }

    private func receive(_ reply: DaemonReply?, id: Int) {
        guard id == waiting?.id else { return }
        guard let reply else { return fail() } // The next second tries again.
        waiting = nil
        lastAnswer = uptime()
        queue.removeFirst()
        time.set(reply.clock)
        if reply.isStateDamaged { return onDamagedState() }
        // With more commands in the queue, this state is already old. The reply to the last command brings the state again.
        if queue.isEmpty {
            revision = reply.revision
            if let state = reply.state { onState(state) }
        } else { sendNext() }
    }

    private func fail() {
        waiting = nil
        revision = nil
        connection.reset()
    }
}
