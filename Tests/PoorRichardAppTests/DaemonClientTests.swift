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
    let uptime = FakeUptime(), web = FakeWeb()
    let client: DaemonClient
    let model: AppModel

    final class FakeUptime { var value = 100.0 }

    init() {
        client = DaemonClient(connection: daemon, uptime: { [uptime] in uptime.value })
        client.sync()
        var first: AppState?
        client.onState = { first = $0 }
        daemon.answer()
        model = AppModel(time: client.time, keeper: client, state: first!, userStore: MemoryUserStore(), displays: FakeDisplays(), session: FakeSession(), apps: FakeApps(), deck: CardDeck(content: Bench.content, loader: web, folder: FileManager.default.temporaryDirectory.appending(path: "client-\(UUID())")), pause: { _ in })
        model.lock = lock
        client.onState = { [model] in model.adopt($0) }
    }

    /// One second of the app and the daemon.
    func second() { uptime.value += 1; model.update(); daemon.answer() }
    func go(_ day: Int, _ hour: Int, _ minute: Int = 0) { daemon.time.now = nov(day, hour, minute); second(); second() }

    @Test func theDaemonGetsTheAnswerInTheMorning() {
        second()
        go(1, 21, 30)
        go(2, 8)
        #expect(model.morningQuestion != nil && daemon.engine.morningQuestion != nil)
        model.answerMorningQuestion(true)
        second()
        #expect(daemon.engine.state.lastSettledNight?.morningAnswer == true)
        #expect(model.engine.state == daemon.engine.state && model.morningQuestion == nil)
    }

    @Test func theSettingsShowIfTheDaemonAnswers() {
        second()
        #expect(model.isInstalled && model.isProtected == true)
        for _ in 0..<6 { uptime.value += 1; model.update(); daemon.breakConnection() }
        #expect(model.isInstalled && model.isProtected == false)
        second(); second()
        #expect(model.isProtected == true)
    }

    @Test func theAppFollowsTheTimeAndTheStateOfTheDaemon() {
        second() // Gets the time again, because other tests can delay this test.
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

    /// The daemon and the app have different random numbers. The selection of the daemon wins, also for the bonus.
    @Test func cards() async throws {
        web.change { $0.pictureSize = (600, 400) } // This test needs about 40 pictures, and their size has no effect here.
        for day in 1...8 {
            for _ in 0..<3 { second(); await model.deck.task?.value }
            second()
            let plan = try #require(daemon.engine.state.cards)
            #expect(plan.prepared != nil && model.engine.state == daemon.engine.state)
            go(day, 21, 40)
            model.openCheckIn()
            model.confirmCheckIn(checkedItems: [])
            daemon.answer()
            go(day + 1, 8)
            var count = 0
            while let id = model.openReward?.cardChoices.first {
                #expect(model.deck.library.card(id) != nil)
                model.selectCard(id)
                daemon.answer()
                second()
                count += 1
            }
            let night = try #require(daemon.engine.state.lastSettledNight)
            #expect(count == (night.reward?.hasBonus == true ? 2 : 1))
            #expect(night.cardID != nil && model.engine.state == daemon.engine.state)
        }
        #expect(Set(model.deck.library.collection.map(\.id)) == daemon.engine.ownedCards)
        #expect(daemon.engine.state.nights.contains { $0.bonusCardID != nil }) // At the latest after 7 mornings.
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
