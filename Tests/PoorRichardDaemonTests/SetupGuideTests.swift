import Foundation
import Testing
@testable import PoorRichardCore
import PoorRichardSystem
@testable import PoorRichardDaemon

@MainActor @Suite struct SetupGuideTests {
    @Test func aNewInstallationNeverLocksBeforeTheSetup() {
        let bench = Bench(needsSetup: true)
        bench.showsLock = false
        bench.run(until: nov(3, 23))
        #expect(bench.engine.phase == .open)
        #expect(bench.store.state?.nights.isEmpty == true)
        #expect(bench.displays.sleeps == 0)
        #expect(bench.network.plan == NetworkPlan())

        #expect(bench.send(.finishSetup(RuleSettings())).error == nil)
        #expect(bench.engine.tonight.lockTime == nov(4, 21, 30)) // Today's lock time is over.
        #expect(bench.send(.finishSetup(RuleSettings())).error == .notAvailableNow)
        bench.showsLock = true
        bench.run(until: nov(4, 21, 31))
        #expect(bench.engine.phase == .locked(.beforeBedtime))
    }

    @Test func aCorrectedClockAppliesAtOnceBeforeTheSetup() {
        let bench = Bench(needsSetup: true)
        bench.mac.wallOffset = -7_200
        bench.run(3)
        #expect(abs(bench.core.time.now.timeIntervalSince(nov(1, 10))) < 10)
        _ = bench.send(.finishSetup(RuleSettings()))
        bench.mac.wallOffset = 0
        bench.run(3)
        #expect(abs(bench.core.time.now.timeIntervalSince(nov(1, 10))) < 20) // From now on, a manual change waits.
    }

    /// To delete the state file must not be a way out of the lock.
    @Test func aDeletedStateFileDoesNotBringTheSetupBack() {
        let bench = Bench(needsSetup: true)
        _ = bench.send(.finishSetup(RuleSettings()))
        bench.run(until: nov(1, 21))
        bench.store.state = nil
        bench.start()
        #expect(bench.engine.state.needsSetup == nil)
        bench.run(until: nov(1, 21, 31))
        #expect(bench.engine.phase == .locked(.beforeBedtime))
        #expect(bench.night.tamperEvents.map(\.kind) == [.filesDeleted])
    }
}
