import Foundation
import OSLog
import PoorRichardCore
import PoorRichardStore
import PoorRichardSystem

let daemonLog = Logger(subsystem: "com.kenjasoft.poorrichard", category: "daemon")

/// Owns the state. It follows the clock, answers the app, and makes sure that the app runs.
@MainActor public final class DaemonCore {
    enum Limit {
        /// The app reports each second. Without a report, the daemon looks for the app.
        static let missing = 3.0
        /// Without a report for this time, the app hangs, and the daemon starts it again.
        static let hung = 6.0
        /// The time for a new process until its first report.
        static let start = 10.0
        /// Without a lock screen for this time, the display goes dark.
        static let noLock = 12.0
        /// An app that does not come back is a tamper event. A slow login takes less time.
        static let tamper = 120.0
        /// The same limit for the daemon. The clock record can be 60 seconds old after a crash.
        static let daemonStop = 180.0
        static let displaySleepInterval = 5.0
        static let clockRecordInterval = 60.0
    }

    private let reader: any ClockReader
    private let store: any StateStore
    private let clockStore: any ClockRecordStore
    private let supervisor: any AppSupervising
    private let displays: any DisplaySleeping
    private let network: any NetworkLimiting
    private let files: ProtectedFiles?
    /// Starts the script. It calls the closure if the script ends and the daemon still runs, so the uninstall failed.
    typealias Uninstaller = @MainActor (_ failed: @escaping @MainActor () -> Void) -> Void
    private let uninstall: Uninstaller
    /// Real seconds, also with a fake clock.
    private let uptime: @MainActor () -> Double

    let time: TrustedTime
    private(set) var engine: RulesEngine?
    /// The Mac started after the last record of the daemon.
    public let isFirstStartAfterBoot: Bool

    private var savedState: AppState?
    private var savedRecord: ClockRecord?
    private var revision = Int.random(in: 0..<1_000_000_000) * 1_000
    private var lastTick: Double
    private var lastReport: Double
    private var lastLockReport: Double
    private var lastKill = -Double.infinity
    private var lastDisplaySleep = -Double.infinity
    private var hasReportedStop = false
    /// The user logged in, or the daemon started. The app must start immediately, because the lock can be due.
    private var isFirstCheck = true
    private var isUninstalling = false

    init(reader: any ClockReader, store: any StateStore, clockStore: any ClockRecordStore, supervisor: any AppSupervising,
         displays: any DisplaySleeping, network: any NetworkLimiting, files: ProtectedFiles? = nil, needsSetup: Bool = true, uptime: @escaping @MainActor () -> Double = { MachClock.uptime },
         uninstall: @escaping Uninstaller) {
        self.reader = reader
        self.store = store
        self.clockStore = clockStore
        self.supervisor = supervisor
        self.displays = displays
        self.network = network
        self.files = files
        self.uptime = uptime
        self.uninstall = uninstall
        lastTick = uptime()
        lastReport = lastTick
        lastLockReport = lastTick

        let reading = reader.read()
        let record = clockStore.load()
        var clock = record?.clock ?? TrustedClock(reading)
        if let record { clock.resume(reading, lastSeen: record.lastSeen) }
        time = TrustedTime(reader: reader, clock: clock, zone: record.flatMap { TimeZone(identifier: $0.timeZone) } ?? reading.timeZone)
        isFirstStartAfterBoot = record.map { $0.bootID != reading.bootID } ?? false

        do {
            let loaded = try store.load()
            savedState = loaded
            // Without the clock record, this is a new installation. With it, the state file was deleted, and the rules must continue.
            let new = AppState(installedAt: time.now, timeZone: time.timeZone, needsSetup: needsSetup && record == nil, continuesTonight: record != nil)
            var engine = RulesEngine(state: loaded ?? new, time: time)
            if let record { Self.recordStops(in: &engine, since: record, reading, now: time.now) }
            if loaded == nil, record != nil {
                daemonLog.error("the state file is missing")
                engine.record(TamperEvent(time: time.now, kind: .filesDeleted))
            }
            engine.recoverAfterInterruption()
            self.engine = engine
        } catch {
            // An empty state would cancel the debt, so the daemon only tells the app about the problem.
            daemonLog.fault("the state cannot be read: \(error)")
        }
        save()
        daemonLog.notice("daemon started, first start after boot: \(self.isFirstStartAfterBoot)")
    }

    /// Adds everything that happened while the daemon did not run.
    private static func recordStops(in engine: inout RulesEngine, since record: ClockRecord, _ reading: ClockReading, now: Date) {
        if record.bootID == reading.bootID {
            guard reading.uptime - record.uptime > Limit.daemonStop else { return } // An update or a crash.
            engine.recordStop(from: record.lastSeen, to: now, kind: .daemonStopped)
            daemonLog.error("the daemon did not run for \(reading.uptime - record.uptime) seconds")
        } else {
            let boot = max(record.lastSeen, now.addingTimeInterval(-reading.continuous))
            engine.record(PowerEvent(time: record.lastSeen, kind: .shutdown))
            engine.record(PowerEvent(time: boot, kind: .unattendedWake)) // The first real input changes this to a user wake.
            daemonLog.notice("the Mac was off from \(record.lastSeen) to \(boot)")
            if reading.uptime > Limit.daemonStop { engine.recordStop(from: boot, to: now, kind: .daemonStopped) }
        }
    }

    // MARK: Each second

    public func tick() {
        guard !isUninstalling else { return } // Do not write the files that the script deletes.
        let current = uptime()
        if current - lastTick > 5 { forgiveApp(current) } // The daemon was slow, so the app was possibly slow too.
        lastTick = current
        followClock()
        if files?.check() == true { record(TamperEvent.Kind.filesDeleted) }
        supervise(current)
        // The network belongs to the Mac, so another user must not have a slow one. After a crash, the first update removes old rules.
        network.update(supervisor.isUserAtScreen ? engine?.networkPlan ?? NetworkPlan() : NetworkPlan())
        save()
    }

    private func followClock() {
        let reading = reader.read()
        if engine?.state.needsSetup == true { // There is no lock to protect yet, so a corrected clock applies at once.
            time.change { $0.adopt(reading) }
            time.timeZone = reading.timeZone
            engine?.advance()
            return
        }
        let oldHeld = time.clock.held
        if let change = time.change({ $0.follow(reading) }) {
            daemonLog.notice("manual clock change of \(change) seconds; it waits until the next wake time")
            engine?.record(TamperEvent(time: time.now, kind: .clockChanged))
        }
        if time.clock.held != oldHeld { savedRecord = nil } // The next start needs this value.
        followTimeZone(reading)

        let lastNight = engine?.state.lastSettledNight?.day
        engine?.advance()
        if engine?.state.lastSettledNight?.day != lastNight { // Wake time: accept all changes.
            time.change { $0.adopt(reading) }
            time.timeZone = reading.timeZone
            savedRecord = nil // After a crash, the next start must continue with this clock.
            engine?.advance()
        }
    }

    /// The zone that the daemon refused. It reports each change only one time.
    private var refusedZone: TimeZone?

    private func followTimeZone(_ reading: ClockReading) {
        guard reading.timeZone.identifier != time.timeZone.identifier else { return refusedZone = nil }
        let isNight = engine.map { $0.phase != .open } ?? false
        if reading.isTimeZoneAutomatic || !isNight {
            daemonLog.notice("new time zone: \(reading.timeZone.identifier, privacy: .public)")
            time.timeZone = reading.timeZone
            refusedZone = nil
        } else if refusedZone?.identifier != reading.timeZone.identifier {
            refusedZone = reading.timeZone
            daemonLog.notice("manual time zone change; it waits until the next wake time")
            engine?.record(TamperEvent(time: time.now, kind: .timeZoneChanged))
        }
    }

    private func supervise(_ current: Double) {
        guard let engine else { return }
        guard supervisor.isUserAtScreen else {
            isFirstCheck = true
            return forgiveApp(current)
        }
        let silence = current - lastReport
        if silence > Limit.hung {
            if current - lastKill > Limit.start {
                lastKill = current
                supervisor.restartApp(isHung: true)
            }
        } else if isFirstCheck || silence > Limit.missing {
            isFirstCheck = false
            supervisor.restartApp(isHung: false) // No effect if the app has a process.
        }
        if silence > Limit.tamper, !hasReportedStop {
            hasReportedStop = true
            record(TamperEvent.Kind.appStopped)
        }
        if case .locked = engine.phase, !isEscapeOpen {
            // The lock screen cannot show, so a dark display is the only lock.
            if current - lastLockReport > Limit.noLock, current - lastDisplaySleep > Limit.displaySleepInterval {
                lastDisplaySleep = current
                daemonLog.error("the lock does not show; the display goes to sleep")
                displays.sleepDisplays()
            }
        } else {
            lastLockReport = current
        }
    }

    /// Starts the time limits of the app again.
    private func forgiveApp(_ current: Double) {
        lastReport = current
        lastLockReport = current
    }

    private var isEscapeOpen: Bool {
        #if DEBUG
        EscapeHatch.isOpen
        #else
        false
        #endif
    }

    // MARK: Events

    public func record(_ kind: PowerEvent.Kind) {
        daemonLog.notice("power event: \(kind.rawValue, privacy: .public)")
        forgiveApp(uptime())
        followClock() // The Mac slept, so use the new time for the event.
        try? engine?.perform(.powerEvent(kind))
        save()
    }

    private func record(_ kind: TamperEvent.Kind) {
        daemonLog.notice("tamper event: \(kind.rawValue, privacy: .public)")
        try? engine?.perform(.tamperEvent(kind))
    }

    /// Call this before a normal end of the process, for example at a shutdown.
    public func stop() {
        savedRecord = nil
        save() // First, because launchd ends a process that needs too much time.
        network.revert() // The next start applies the restrictions again.
        daemonLog.notice("daemon stopped")
    }

    // MARK: Messages of the app

    public func handle(_ request: DaemonRequest) -> DaemonReply {
        let current = uptime()
        if request.knownRevision == nil { daemonLog.notice("the app is connected") }
        lastReport = current
        hasReportedStop = false
        if request.isLockShowing { lastLockReport = current }
        followClock()

        var failure: RuleError?
        if request.command != .sync {
            do throws(RuleError) {
                guard Self.isAllowed(request.command) else { throw .notAvailableNow }
                try engine?.perform(request.command)
            } catch {
                failure = error
                daemonLog.notice("refused: \(String(describing: error), privacy: .public)")
            }
        }
        save()
        if request.command == .uninstall, failure == nil, engine != nil {
            isUninstalling = true
            network.revert()
            uninstall { [weak self] in
                daemonLog.error("the uninstall failed; the protection continues")
                self?.isUninstalling = false
            }
        }
        // After each command, the app gets the state, because its own copy can be different.
        let needsState = request.command != .sync || request.knownRevision != revision
        var reply = DaemonReply(revision: revision, state: needsState ? engine?.state : nil, clock: snapshot, error: failure)
        reply.isStateDamaged = engine == nil
        return reply
    }

    /// The daemon finds all other events itself. Only the app can see that a person woke the displays.
    private static func isAllowed(_ command: RuleCommand) -> Bool {
        switch command {
        case .tamperEvent: false
        case .powerEvent(let kind): kind == .userWake
        default: true
        }
    }

    private var snapshot: ClockSnapshot {
        let continuous = MachClock.continuous
        return ClockSnapshot(now: time.now, continuous: continuous, speed: reader.speed, timeZone: time.timeZone)
    }

    // MARK: Files

    private func save() {
        guard !isUninstalling else { return }
        do {
            if let engine, engine.state != savedState {
                try store.save(engine.state)
                savedState = engine.state
                revision += 1
            }
            let reading = reader.read()
            if savedRecord.map({ reading.uptime - $0.uptime >= Limit.clockRecordInterval || $0.timeZone != time.timeZone.identifier }) ?? true {
                let record = ClockRecord(clock: time.clock, lastSeen: time.now, uptime: reading.uptime, bootID: reading.bootID,
                                         timeZone: time.timeZone.identifier)
                try clockStore.save(record)
                savedRecord = record
            }
        } catch { daemonLog.error("save failed: \(error)") } // The next second tries again.
    }
}
