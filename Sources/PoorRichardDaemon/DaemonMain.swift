import Foundation
import PoorRichardCore
import PoorRichardStore
import PoorRichardSystem

/// The start of `poorrichardd`.
///
/// Arguments: `--user 501` is the managed user. `--folder`, `--service`, `--agent`, and `--plist` have the values of a normal installation.
/// `--check-uninstall` only tells if the rules allow an uninstall now: exit code 0 is yes, 1 is no.
/// `--revert-network` removes all network restrictions. `uninstall.sh` uses it if the daemon crashed.
@MainActor public enum DaemonMain {
    private static var keepAlive: [Any] = []

    public static func main() -> Never {
        let arguments = CommandLine.arguments
        func value(_ name: String) -> String? {
            guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        let folder = URL(filePath: value("--folder") ?? Installation.folder)
        let stateFolder = folder.appending(path: "state")
        let store = FileStateStore(file: stateFolder.appending(path: "state.json"))
        let clockStore = FileClockRecordStore(file: stateFolder.appending(path: "clock.json"))
        var reader: any ClockReader = SystemClockReader(), needsSetup = true
        #if DEBUG
        needsSetup = !arguments.contains("--skip-setup")
        if let fake = FakeClockReader(folder: folder, start: value("--start"), base: value("--base"), speed: value("--speed"), wall: value("--wall")) { reader = fake }
        #endif

        if arguments.contains("--check-uninstall") { exit(mayUninstall(store, clockStore, reader) ? 0 : 1) }
        let network = NetworkLimiter(tools: RootNetworkTools(folder: stateFolder), uptime: { MachClock.uptime })
        if arguments.contains("--revert-network") {
            network.revert()
            exit(0)
        }
        guard let user = value("--user").flatMap(uid_t.init) else {
            print("Usage: poorrichardd --user UID")
            exit(64)
        }

        let app = folder.appending(path: "Poor Richard.app"), agentPlist = folder.appending(path: "agent.plist").path
        let core = DaemonCore(
            reader: reader, store: store, clockStore: clockStore,
            supervisor: LaunchdSupervisor(user: user, label: value("--agent") ?? Installation.agent, plist: agentPlist),
            displays: DisplaySleeper(),
            network: network,
            files: ProtectedFiles(small: [value("--plist") ?? Installation.daemonPlist, agentPlist],
                                  programs: [app.appending(path: "Contents/MacOS/PoorRichard").path, folder.appending(path: "poorrichardd").path]),
            needsSetup: needsSetup,
            uninstall: { runUninstaller(folder, failed: $0) })
        do {
            keepAlive.append(try DaemonServer(core: core, service: value("--service") ?? Installation.service, user: user, app: app))
        } catch { daemonLog.fault("the app has no valid signature: \(error)") } // The display fallback still protects the lock.

        let power = PowerMonitor { kind, _ in core.record(kind) }
        power.start(afterBoot: core.isFirstStartAfterBoot)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: 1)
        timer.setEventHandler {
            MainActor.assumeIsolated {
                power.checkForUser()
                core.tick()
            }
        }
        timer.resume()

        signal(SIGTERM, SIG_IGN) // The source below handles it.
        let end = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        end.setEventHandler {
            MainActor.assumeIsolated { core.stop() }
            exit(0)
        }
        end.resume()
        keepAlive += [power, timer, end]
        dispatchMain()
    }

    /// The answer comes from the files, because the script also works if the daemon does not run.
    private static func mayUninstall(_ store: FileStateStore, _ clockStore: FileClockRecordStore, _ reader: any ClockReader) -> Bool {
        guard let state = try? store.load() else { return true } // Nothing to protect, or a damaged file.
        let reading = reader.read(), record = clockStore.load()
        var clock = record?.clock ?? TrustedClock(reading)
        if let record { clock.resume(reading, lastSeen: record.lastSeen) }
        let zone = record.flatMap { TimeZone(identifier: $0.timeZone) } ?? reading.timeZone
        var engine = RulesEngine(state: state, time: TrustedTime(reader: reader, clock: clock, zone: zone))
        engine.advance()
        return engine.canUninstall
    }

    /// The daemon already checked the rules. The script stops the daemon in its last step.
    private static func runUninstaller(_ folder: URL, failed: @escaping @MainActor () -> Void) {
        daemonLog.notice("uninstall starts")
        let process = Process()
        process.executableURL = URL(filePath: "/bin/bash")
        process.arguments = [folder.appending(path: "uninstall.sh").path, "--approved"]
        process.terminationHandler = { _ in DispatchQueue.main.async { MainActor.assumeIsolated { failed() } } }
        do { try process.run() } catch {
            daemonLog.error("the script did not start: \(error)")
            failed()
        }
    }
}
