import Foundation
import Testing
@testable import PoorRichardCore
import PoorRichardStore
import PoorRichardSystem
@testable import PoorRichardDaemon

let tokyo = TimeZone(identifier: "Asia/Tokyo")!

func nov(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = tokyo
    return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute, second: second))!
}

/// A Mac whose clocks the test controls.
final class FakeMac: ClockReader, @unchecked Sendable {
    let speed = 1.0
    var real = nov(1, 12)
    var wallOffset = 0.0
    var continuous = 5_000.0
    var uptime = 5_000.0
    var bootID = "A"
    var zone = tokyo
    var isAutomatic = false

    func read() -> ClockReading {
        ClockReading(wall: real + wallOffset, continuous: continuous, uptime: uptime, bootID: bootID, timeZone: zone, isTimeZoneAutomatic: isAutomatic)
    }
}

final class MemoryStore: StateStore, @unchecked Sendable {
    var state: AppState?
    var isDamaged = false
    func load() throws -> AppState? { if isDamaged { throw StateStoreError.damaged }; return state }
    func save(_ state: AppState) throws { self.state = state }
}

final class MemoryClockStore: ClockRecordStore, @unchecked Sendable {
    var record: ClockRecord?
    func load() -> ClockRecord? { record }
    func save(_ record: ClockRecord) throws { self.record = record }
}

@MainActor final class FakeSupervisor: AppSupervising {
    var isUserAtScreen = true
    var restarts: [Bool] = []
    func restartApp(isHung: Bool) { restarts.append(isHung) }
}

@MainActor final class FakeDisplays: DisplaySleeping {
    var sleeps = 0
    func sleepDisplays() { sleeps += 1 }
}

@MainActor final class FakeNetwork: NetworkLimiting {
    var plan: NetworkPlan?
    var reverts = 0
    func update(_ plan: NetworkPlan) { self.plan = plan }
    func revert() { plan = nil; reverts += 1 }
}

@MainActor final class Bench {
    let mac = FakeMac(), store = MemoryStore(), clocks = MemoryClockStore(), supervisor = FakeSupervisor(), displays = FakeDisplays(), network = FakeNetwork()
    var core: DaemonCore!
    var uninstalls = 0
    var failUninstall: (@MainActor () -> Void)?
    var isAppRunning = true
    var showsLock = true

    private let needsSetup: Bool

    init(needsSetup: Bool = false) {
        self.needsSetup = needsSetup
        start()
    }

    func start() {
        core = DaemonCore(reader: mac, store: store, clockStore: clocks, supervisor: supervisor, displays: displays, network: network, needsSetup: needsSetup,
                          uptime: { [mac] in mac.uptime }, uninstall: { [unowned self] failed in
            uninstalls += 1
            failUninstall = failed
        })
        core.tick()
        #expect(supervisor.restarts == (supervisor.isUserAtScreen && !store.isDamaged ? [false] : [])) // The app starts immediately.
        supervisor.restarts = []
    }

    var engine: RulesEngine { core.engine! }
    var night: NightRecord { store.state!.nights.last! }

    /// The Mac is on and the daemon runs. Each step is one second, or more for a long time.
    func run(_ seconds: Double, step: Double = 1) {
        var left = seconds
        while left > 0 {
            let part = min(step, left)
            pass(part)
            if isAppRunning { send(.sync) }
            core.tick()
            left -= part
        }
    }

    func run(until date: Date) { run(date.timeIntervalSince(mac.real), step: 60) }
    func pass(_ seconds: Double, asleep: Bool = false) {
        mac.real += seconds
        mac.continuous += seconds
        if !asleep { mac.uptime += seconds }
    }

    func sleep(until date: Date, then wake: PowerEvent.Kind) {
        core.record(.sleep)
        pass(date.timeIntervalSince(mac.real), asleep: true)
        core.record(wake)
        core.tick()
    }

    /// The Mac is off. The daemon gets the SIGTERM of a normal shutdown.
    func shutDown(until date: Date, isNormal: Bool = true) {
        if isNormal { core.stop() }
        mac.real = date
        mac.continuous = 20
        mac.uptime = 20
        mac.bootID += "+"
        start()
    }

    @discardableResult func send(_ command: RuleCommand, revision: Int? = nil) -> DaemonReply {
        var isLocked = false
        if case .locked? = core.engine?.phase { isLocked = true }
        return core.handle(DaemonRequest(command: command, isLockShowing: showsLock && isLocked, knownRevision: revision))
    }
}

@MainActor @Suite struct PowerTests {
    // Acceptance: a Mac that sleeps from 21:00 to 07:00 gives an away night.
    @Test func aNightInSleepIsAnAwayNight() {
        let bench = Bench()
        bench.run(until: nov(1, 21))
        bench.sleep(until: nov(2, 2), then: .unattendedWake)
        bench.sleep(until: nov(2, 7), then: .userWake)
        #expect(bench.night.status.overall == .away)
    }

    // Acceptance: a Mac that a person woke at 23:00, with no check-in, gives "no check-in".
    @Test func aWakeAt23IsNoCheckIn() {
        let bench = Bench()
        bench.run(until: nov(1, 21))
        bench.sleep(until: nov(1, 23), then: .userWake)
        bench.run(60)
        bench.sleep(until: nov(2, 7), then: .userWake)
        #expect(!bench.night.status.isAway)
        #expect(bench.night.status.bed == .none)
        #expect(bench.night.status.overall == .missed)
    }

    @Test func aMacThatIsOffAllNight() {
        let bench = Bench()
        bench.run(until: nov(1, 19))
        bench.shutDown(until: nov(2, 8))
        #expect(bench.core.isFirstStartAfterBoot)
        #expect(bench.night.status.overall == .away)
        #expect(bench.night.tamperEvents.isEmpty)
    }

    @Test(arguments: [true, false]) func aShutdownDuringTheWindDown(isNormal: Bool) {
        let bench = Bench()
        bench.run(until: nov(1, 21))
        bench.shutDown(until: nov(2, 8), isNormal: isNormal)
        #expect(bench.night.status.overall == .away)
        #expect(bench.night.powerEvents.map(\.kind) == [.shutdown])
    }

    @Test func aRestartDuringTheLockComesBackLocked() {
        let bench = Bench()
        bench.run(until: nov(1, 22))
        bench.shutDown(until: nov(1, 22, 2))
        #expect(bench.engine.phase == .locked(.beforeBedtime))
        #expect(bench.night.powerEvents.map(\.kind) == [.shutdown, .unattendedWake])
        bench.core.record(.userWake)
        bench.run(until: nov(2, 6, 31))
        #expect(bench.night.status.bed == .none)
        #expect(bench.night.tamperEvents.isEmpty)
    }

    /// An update of macOS restarts the Mac at night. No person is there.
    @Test func anAutomaticRestartKeepsTheAwayNight() {
        let bench = Bench()
        bench.run(until: nov(1, 21))
        bench.core.record(.sleep)
        bench.pass(3600 * 5, asleep: true)
        bench.shutDown(until: nov(2, 2, 10))
        bench.sleep(until: nov(2, 7), then: .userWake)
        #expect(bench.night.status.overall == .away)
    }

    @Test func aPowerLossChargesTheFullBlock() throws {
        let bench = Bench()
        bench.run(until: nov(1, 21, 30))
        bench.send(.requestBorrow)
        bench.run(120)
        #expect(bench.send(.startBorrow(reason: "I must finish the tax form")).error == nil)
        bench.run(120)
        bench.shutDown(until: nov(1, 21, 40), isNormal: false)
        #expect(bench.night.borrowBlocks.first?.endType == .abnormal)
        #expect(bench.engine.state.debt == 45)
        #expect(bench.engine.phase == .locked(.beforeBedtime))
    }
}

@MainActor @Suite struct ClockTests {
    // Acceptance: a manual clock change does not end a lock.
    @Test(arguments: [9 * 3600.0, -5 * 3600.0]) func aChangeDuringTheLock(offset: Double) {
        let bench = Bench()
        bench.run(until: nov(1, 22))
        bench.mac.wallOffset = offset
        bench.run(30)
        #expect(bench.engine.phase == .locked(.beforeBedtime))
        #expect(bench.core.time.now == nov(1, 22, 0, 30))
        #expect(bench.night.tamperEvents.map(\.kind) == [.clockChanged]) // One event, not one for each second.
        bench.run(until: nov(2, 6, 29))
        #expect(bench.engine.phase == .locked(.afterBedtime))
        bench.run(120)
        #expect(bench.core.time.now == bench.mac.real + offset) // After wake time, the new clock is valid.
        #expect(bench.night.status.overall == .missed)
    }

    /// The clocks of a Mac drift a little. This is not a second change.
    @Test func aChangeOfTheDayIsNotReportedAgainAtNight() {
        let bench = Bench()
        bench.run(until: nov(1, 15))
        bench.mac.wallOffset = 3600
        bench.run(until: nov(1, 22))
        bench.mac.wallOffset += 1.5
        bench.run(5)
        #expect(bench.night.tamperEvents.isEmpty)
        bench.mac.wallOffset += 3600
        bench.run(5)
        #expect(bench.night.tamperEvents.map(\.kind) == [.clockChanged])
    }

    /// The clock record must not be older than the clock that the daemon accepted.
    @Test func aCrashDirectlyAfterWakeTimeKeepsTheNewClock() {
        let bench = Bench()
        bench.run(until: nov(1, 22))
        bench.mac.wallOffset = 3600
        bench.run(30) // The regular record comes each minute, so it is now 30 seconds older than wake time.
        bench.run(until: nov(2, 6, 29, 30))
        while bench.engine.state.openNight != nil { bench.run(1) }
        bench.start()
        #expect(abs(bench.core.time.now.timeIntervalSince(bench.mac.real + 3600)) < 1)
    }

    @Test func aChangeInTheAfternoonDoesNotMoveTheLock() {
        let bench = Bench()
        bench.run(until: nov(1, 19))
        bench.mac.wallOffset = -6 * 3600
        bench.run(until: nov(1, 21, 31))
        #expect(bench.engine.phase == .locked(.beforeBedtime))
    }

    @Test(arguments: [9 * 3600.0, -3 * 3600.0], [true, false]) func aChangeAndThenARestart(offset: Double, isCorrected: Bool) {
        let bench = Bench()
        bench.run(until: nov(1, 22))
        bench.mac.wallOffset = offset
        bench.run(5)
        if isCorrected { bench.mac.wallOffset = 0 } // A time server corrected the clock during the start.
        bench.shutDown(until: nov(1, 22, 3))
        bench.run(5)
        #expect(bench.engine.phase == .locked(.beforeBedtime))
        #expect(abs(bench.core.time.now.timeIntervalSince(nov(1, 22, 3, 5))) < 2)
        #expect(bench.night.tamperEvents.count == 1)
    }

    /// The clock starts at 2001 after an empty battery. The network then gives the correct time.
    @Test func anEmptyBattery() {
        let bench = Bench()
        bench.run(until: nov(1, 19))
        bench.mac.wallOffset = -800_000_000
        bench.shutDown(until: nov(3, 12))
        #expect(bench.core.time.now >= nov(1, 19))
        bench.mac.wallOffset = 0
        bench.run(5)
        #expect(bench.core.time.now == bench.mac.real)
        #expect(bench.store.state!.nights.allSatisfy { $0.tamperEvents.isEmpty && $0.status.isAway })
    }

    @Test func smallCorrectionsPassButASeriesDoesNot() {
        let bench = Bench()
        bench.run(until: nov(1, 21, 31))
        bench.mac.wallOffset = 2
        bench.run(2)
        #expect(bench.core.time.now == bench.mac.real + 2)
        for _ in 0..<600 { // 50 seconds at a time, to reach the morning.
            bench.mac.wallOffset += 50
            bench.run(1)
        }
        #expect(bench.engine.phase == .locked(.beforeBedtime))
        #expect(bench.night.tamperEvents.count > 0)
    }

    @Test func timeZones() {
        let bench = Bench()
        bench.mac.zone = TimeZone(identifier: "Asia/Seoul")!
        bench.run(2)
        #expect(bench.core.time.timeZone.identifier == "Asia/Seoul") // In the day.
        bench.run(until: nov(1, 22))
        bench.mac.zone = TimeZone(identifier: "Pacific/Honolulu")!
        bench.run(10)
        #expect(bench.core.time.timeZone.identifier == "Asia/Seoul")
        #expect(bench.night.tamperEvents.map(\.kind) == [.timeZoneChanged])
        #expect(bench.engine.phase == .locked(.beforeBedtime))
        bench.run(until: nov(2, 6, 31))
        #expect(bench.core.time.timeZone.identifier == "Pacific/Honolulu")
    }

    @Test func aTripWithTheAutomaticTimeZone() {
        let bench = Bench()
        bench.run(until: nov(1, 22))
        bench.mac.isAutomatic = true
        bench.mac.zone = TimeZone(identifier: "Asia/Bangkok")!
        bench.run(5)
        #expect(bench.core.time.timeZone.identifier == "Asia/Bangkok")
        #expect(bench.night.tamperEvents.isEmpty)
        #expect(bench.engine.phase == .locked(.beforeBedtime)) // The schedule of tonight is fixed.
    }
}

@MainActor @Suite struct SupervisionTests {
    @Test func aMissingAppComesBack() {
        let bench = Bench()
        bench.run(until: nov(1, 22))
        #expect(bench.supervisor.restarts.isEmpty)
        #expect(bench.displays.sleeps == 0)
        bench.isAppRunning = false
        bench.run(4)
        #expect(bench.supervisor.restarts == [false]) // In less than 5 seconds.
        bench.isAppRunning = true
        bench.run(200)
        #expect(bench.supervisor.restarts.count == 1)
        #expect(bench.night.tamperEvents.isEmpty)
        #expect(bench.displays.sleeps == 0)
    }

    @Test func anAppThatDoesNotComeBack() {
        let bench = Bench()
        bench.run(until: nov(1, 22))
        bench.isAppRunning = false
        bench.run(60)
        #expect(bench.supervisor.restarts.prefix(4) == [false, false, false, true]) // After 6 seconds, the daemon stops a process that hangs.
        #expect(bench.supervisor.restarts.filter { $0 }.count == 5) // Each new process gets 10 seconds.
        #expect((8...11).contains(bench.displays.sleeps))
        #expect(bench.night.tamperEvents.isEmpty)
        bench.run(120)
        #expect(bench.night.tamperEvents.map(\.kind) == [.appStopped])
    }

    @Test func anAppThatDoesNotShowTheLock() {
        let bench = Bench()
        bench.showsLock = false
        bench.run(until: nov(1, 21, 29))
        #expect(bench.displays.sleeps == 0)
        bench.run(120)
        #expect(bench.displays.sleeps > 5)
    }

    @Test func noFallbackWithoutTheUser() {
        let bench = Bench()
        bench.supervisor.isUserAtScreen = false
        bench.isAppRunning = false
        bench.run(until: nov(1, 23))
        #expect(bench.supervisor.restarts.isEmpty)
        #expect(bench.displays.sleeps == 0)
        #expect(bench.night.tamperEvents.isEmpty)
    }

    @Test func theAppStartsImmediatelyAfterALogin() {
        let bench = Bench()
        bench.supervisor.isUserAtScreen = false
        bench.isAppRunning = false
        bench.run(20)
        bench.supervisor.isUserAtScreen = true
        bench.run(1)
        #expect(bench.supervisor.restarts == [false])
    }

    @Test func sleepIsNotAMissingApp() {
        let bench = Bench()
        bench.run(until: nov(1, 22))
        bench.sleep(until: nov(1, 23), then: .userWake)
        #expect(bench.supervisor.restarts.isEmpty)
        #expect(bench.displays.sleeps == 0)
    }

    @Test func aStoppedDaemonIsATamperEvent() {
        let bench = Bench()
        bench.run(until: nov(1, 20, 30))
        bench.pass(3600 * 12) // The daemon does not run, but the Mac is on.
        bench.start()
        #expect(bench.night.tamperEvents.map(\.kind) == [.daemonStopped])
        #expect(bench.night.status.overall == .missed)
        #expect(bench.engine.state.debt == 0)
    }

    @Test func aStopOfTwoNights() {
        let bench = Bench()
        bench.run(until: nov(1, 20, 30))
        bench.pass(3600 * 36)
        bench.start()
        #expect(bench.store.state!.nights.map(\.status.overall) == [.missed, .missed])
        #expect(bench.store.state!.nights.allSatisfy { $0.tamperEvents.count == 1 })
    }

    @Test func anUpdateIsNotATamperEvent() {
        let bench = Bench()
        bench.run(until: nov(1, 22))
        bench.core.stop()
        bench.pass(20)
        bench.start()
        #expect(bench.night.tamperEvents.isEmpty)
    }
}

@MainActor @Suite struct MessageTests {
    @Test func theAppGetsTheStateOnlyAfterAChange() throws {
        let bench = Bench()
        let first = bench.send(.sync)
        #expect(first.state != nil)
        #expect(bench.send(.sync, revision: first.revision).state == nil)
        bench.run(until: nov(1, 20, 31))
        #expect(bench.send(.sync, revision: first.revision).state?.openNight != nil)
    }

    @Test func theDaemonDecides() {
        let bench = Bench()
        bench.run(until: nov(1, 22))
        #expect(bench.send(.startBorrow(reason: "A long and valid reason")).error == .notAvailableNow)
        #expect(bench.send(.changeSettings(RuleSettings())).error == .settingsClosed)
        #expect(bench.send(.changeChecklist(["Teeth"])).state?.settings.checklist == ["Teeth"])
        #expect(bench.send(.tamperEvent(.clockChanged)).error == .notAvailableNow)
        #expect(bench.send(.powerEvent(.sleep)).error == .notAvailableNow)
        #expect(bench.send(.uninstall).error == .notAvailableNow)
        #expect(bench.uninstalls == 0)
        #expect(bench.send(.checkIn(checkedItems: [])).state?.openNight?.checkIn != nil)
        #expect(bench.send(.powerEvent(.userWake)).error == nil)
        #expect(bench.night.tamperEvents.isEmpty)
    }

    @Test func theAnswerInTheMorning() {
        let bench = Bench()
        bench.run(until: nov(1, 22))
        #expect(bench.send(.answerMorningQuestion(true)).error == .notAvailableNow)
        bench.run(until: nov(2, 7))
        let night = bench.send(.answerMorningQuestion(true)).state?.lastSettledNight
        #expect(night?.morningAnswer == true && night?.status.overall == .clean && night?.reward != nil)
        #expect(bench.store.state?.lastSettledNight == night)
        #expect(bench.send(.answerMorningQuestion(false)).error == .notAvailableNow)
    }

    @Test func uninstallInTheMorning() {
        let bench = Bench()
        #expect(bench.engine.canUninstall)
        bench.run(until: nov(2, 7, 30))
        #expect(bench.send(.uninstall).error == .notAvailableNow)
        #expect(bench.send(.requestUninstall).error == nil)
        #expect(bench.send(.uninstall).error == .notAvailableNow)
        bench.run(until: nov(3, 7, 30))
        #expect(bench.send(.uninstall).error == nil)
        #expect(bench.uninstalls == 1)
        bench.isAppRunning = false
        bench.run(60)
        #expect(bench.supervisor.restarts.isEmpty) // The daemon does not start the app again.
        bench.failUninstall?()
        bench.run(10)
        #expect(!bench.supervisor.restarts.isEmpty) // After a failed uninstall, the protection continues.
    }

    @Test func aDamagedStateDoesNotStartFromZero() {
        let bench = Bench()
        bench.store.isDamaged = true
        bench.start()
        let reply = bench.send(.sync)
        #expect(reply.isStateDamaged)
        #expect(reply.state == nil)
    }

    @Test func messagesSurviveJSON() throws {
        let day = SleepDay(year: 2026, month: 11, day: 3)
        let commands: [RuleCommand] = [
            .sync, .answerMorningQuestion(true), .startBorrow(reason: "x"), .checkIn(checkedItems: ["Teeth"]), .changeSettings(RuleSettings()), .changeChecklist(["Teeth"]), .cancelPlan(day),
            .plan(PlannedLateNight(day: day, lockTime: ClockTime(23), bedtime: ClockTime(0, 30))), .powerEvent(.userWake), .uninstall,
        ]
        for command in commands {
            let request = DaemonRequest(command: command, isLockShowing: true, knownRevision: 7)
            #expect(try JSONDecoder().decode(DaemonRequest.self, from: JSONEncoder().encode(request)).command == command)
        }
        let bench = Bench()
        bench.run(until: nov(1, 22))
        let reply = bench.send(.checkIn(checkedItems: ["Teeth"]))
        #expect(try JSONDecoder().decode(DaemonReply.self, from: JSONEncoder().encode(reply)).state == reply.state)
    }
}

@MainActor @Suite struct ProtectedFilesTests {
    @Test func theDaemonWritesAMissingFileAgain() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "poorrichard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plist = folder.appending(path: "agent.plist"), program = folder.appending(path: "app")
        try Data("plist".utf8).write(to: plist)
        try Data("app".utf8).write(to: program)
        let files = ProtectedFiles(small: [plist.path], programs: [program.path])
        #expect(!files.check())
        try FileManager.default.removeItem(at: plist)
        #expect(files.check())
        #expect(try String(contentsOf: plist, encoding: .utf8) == "plist")
        #expect(!files.check())
        try FileManager.default.removeItem(at: program)
        #expect(files.check())
        #expect(!files.check()) // One report for each missing program.
    }
}
