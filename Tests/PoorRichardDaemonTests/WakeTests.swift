import Testing
@testable import PoorRichardSystem

@Suite struct WakeFactsTests {
    // The values are from the feasibility tests.
    @Test func aKeyWakeAndALidWakeAreFromAUser() {
        #expect(WakeFacts(wakeType: "HID Activity", wakeReason: "smc.sysState.Wake trackpadkeyboard", idleSeconds: 9.4, awakeSeconds: 0).isUser)
        #expect(WakeFacts(wakeType: "UserActivity Assertion", wakeReason: "smc.sysState.Wake lid", idleSeconds: 900, awakeSeconds: 0).isUser)
    }

    @Test func aTimerWakeIsNotFromAUserUntilThereIsInput() {
        #expect(!WakeFacts(wakeType: "UserActivity Assertion", wakeReason: "rtc", idleSeconds: 31.7, awakeSeconds: 0).isUser)
        #expect(!WakeFacts(wakeType: "", wakeReason: "", idleSeconds: 36.7, awakeSeconds: 5).isUser)
        #expect(WakeFacts(wakeType: "", wakeReason: "", idleSeconds: 0.2, awakeSeconds: 5).isUser)
    }
}

@Suite struct DisplayWakeFactsTests {
    @Test func onlyRealInputAfterAMinuteOfDarknessCounts() {
        #expect(DisplayWakeFacts(idleSeconds: 0.3, darkSeconds: 600, secondsSinceWake: .infinity).isUser)
        #expect(!DisplayWakeFacts(idleSeconds: 605, darkSeconds: 600, secondsSinceWake: .infinity).isUser) // A notification.
        #expect(!DisplayWakeFacts(idleSeconds: 0.3, darkSeconds: 8, secondsSinceWake: .infinity).isUser) // Directly after the check-in.
        #expect(!DisplayWakeFacts(idleSeconds: 0.3, darkSeconds: 600, secondsSinceWake: 1).isUser) // The Mac wake is already recorded.
    }
}
