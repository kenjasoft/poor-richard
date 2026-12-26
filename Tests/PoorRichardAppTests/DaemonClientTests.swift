import Foundation
import Testing
@testable import PoorRichardCore
import PoorRichardSystem
import PoorRichardTestSupport
@testable import PoorRichardApp

/// A daemon that answers when the test wants it.
@MainActor final class FakeDaemon: DaemonConnecting {
    let time = FakeTime(now: nov(1, 12), timeZone: tokyo)
    lazy var engine = RulesEngine(state: AppState(installedAt: time.now, timeZone: tokyo), time: time)
    var revision = 1
    var requests: [DaemonRequest] = []
    var resets = 0
    var isDamaged = false
    private var replies: [(DaemonRequest, @MainActor (DaemonReply?) -> Void)] = []

    func send(_ request: DaemonRequest, reply: @escaping @MainActor (DaemonReply?) -> Void) {
        requests.append(request)
        replies.append((request, reply))
    }

    func reset() { resets += 1 }

    func answer() {
        while !replies.isEmpty {
            let (request, reply) = replies.removeFirst()
            let old = engine.state
            var failure: RuleError?
            do throws(RuleError) { try engine.perform(request.command) } catch { failure = error }
            if engine.state != old { revision += 1 }
            let needsState = request.command != .sync || request.knownRevision != revision
            var result = DaemonReply(revision: revision, state: needsState ? engine.state : nil,
                                     clock: ClockSnapshot(now: time.now, continuous: MachClock.continuous, timeZone: tokyo), error: failure)
            result.isStateDamaged = isDamaged
            reply(result)
        }
    }

    func breakConnection() {
        let old = replies
        replies = []
        old.forEach { $0.1(nil) }
    }
}

@MainActor @Suite struct DaemonClientTests {
    let daemon = FakeDaemon(), lock = FakeLock()
    let uptime = FakeUptime()
    let client: DaemonClient
    let model: AppModel

    final class FakeUptime { var value = 100.0 }

    init() {
        client = DaemonClient(connection: daemon, uptime: { [uptime] in uptime.value })
        client.sync()
        var first: AppState?
        client.onState = { first = $0 }
        daemon.answer()
        model = AppModel(time: client.time, keeper: client, state: first!, userStore: MemoryUserStore(), displays: FakeDisplays(), session: FakeSession(), apps: FakeApps(), pause: { _ in })
        model.lock = lock
        client.onState = { [model] in model.adopt($0) }
    }

    /// One second of the app and the daemon.
    func second() { uptime.value += 1; model.update(); daemon.answer() }
    func go(_ day: Int, _ hour: Int, _ minute: Int = 0) { daemon.time.now = nov(day, hour, minute); second(); second() }

    @Test func theAppFollowsTheTimeAndTheStateOfTheDaemon() {
        #expect(abs(model.time.now.timeIntervalSince(nov(1, 12))) < 1) // Not the clock of this Mac.
        go(1, 21, 31)
        #expect(lock.isShowing)
        second()
        #expect(daemon.requests.last?.isLockShowing == true)
        #expect(daemon.requests.last?.knownRevision == daemon.revision)
    }

    @Test func aBorrowBlock() {
        go(1, 21, 31)
        model.requestBorrow()
        #expect(model.lockPanel == .borrow) // Immediately, before the answer.
        daemon.answer()
        go(1, 21, 33)
        model.startSession(reason: "I must finish the tax form")
        #expect(!lock.isShowing)
        daemon.answer()
        #expect(!lock.isShowing)
        #expect(daemon.engine.state.openNight?.borrowBlocks.count == 1)
        #expect(model.engine.state == daemon.engine.state)
    }

    /// The answer to an older request must not close the block that the user just opened.
    @Test func anOldAnswerDoesNotChangeANewCommand() {
        go(1, 21, 31)
        model.requestBorrow()
        daemon.answer()
        go(1, 21, 33)
        daemon.revision += 1 // The next answer contains a state.
        model.update()
        model.startSession(reason: "I must finish the tax form")
        #expect(daemon.requests.last?.command == .sync) // The command waits for the first answer.
        daemon.answer()
        #expect(!lock.isShowing)
        #expect(daemon.engine.state.openNight?.borrowBlocks.count == 1)
    }

    @Test func theDaemonCorrectsTheApp() {
        go(1, 21, 31)
        daemon.engine.state.debt = 90
        daemon.revision += 1
        second()
        #expect(model.engine.state.debt == 90)
    }

    @Test func aCommandSurvivesAShortBreak() {
        go(1, 22)
        model.openCheckIn()
        model.confirmCheckIn(checkedItems: [])
        daemon.breakConnection()
        #expect(daemon.resets == 1)
        second()
        #expect(daemon.engine.state.openNight?.checkIn != nil)
    }

    @Test func aCommandDoesNotStartAfterALongBreak() {
        go(1, 21, 31)
        model.requestBorrow()
        daemon.answer()
        go(1, 21, 33)
        model.startSession(reason: "I must finish the tax form")
        for _ in 0..<12 {
            daemon.breakConnection()
            uptime.value += 1
            model.update()
        }
        second()
        second()
        #expect(daemon.engine.state.openNight?.borrowBlocks.isEmpty == true)
        #expect(lock.isShowing) // The daemon decides.
    }

    @Test func aDaemonThatDoesNotAnswer() {
        model.update()
        for _ in 0..<7 { uptime.value += 1; model.update() }
        #expect(daemon.resets == 1)
        #expect(daemon.requests.count == 3) // The first state, the lost request, and one new request.
    }

    @Test func aDamagedState() {
        var isDamaged = false
        client.onDamagedState = { isDamaged = true }
        daemon.isDamaged = true
        second()
        #expect(isDamaged)
    }
}
