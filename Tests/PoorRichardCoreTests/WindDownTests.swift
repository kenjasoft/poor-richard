import Foundation
import Testing
import PoorRichardTestSupport
@testable import PoorRichardCore

@Suite struct WindDownTests {
    private func settings(_ steps: [WindDownStep], windDown: Int = 90) -> RuleSettings {
        var new = RuleSettings()
        new.windDownSteps = steps
        new.windDownMinutes = windDown
        return new
    }

    private func levels(_ night: Night) -> [Restriction: Int] { night.engine.activeSteps.mapValues(\.level) }

    @Test func eachStepStartsBeforeTheLockTimeAndEndsAtWakeTime() {
        var night = Night(settings: settings([
            WindDownStep(.brightness, minutesBefore: 60, level: 80), WindDownStep(.brightness, minutesBefore: 30, level: 40),
            WindDownStep(.grayscale, minutesBefore: 45),
        ]))
        night.go(1, 20, 29)
        #expect(levels(night) == [:])
        night.go(1, 20, 30)
        #expect(levels(night) == [.brightness: 80])
        night.go(1, 20, 45)
        #expect(levels(night) == [.brightness: 80, .grayscale: 1])
        night.go(1, 21, 0)
        #expect(levels(night) == [.brightness: 40, .grayscale: 1])
        for (day, hour) in [(1, 22), (1, 23), (2, 6)] { // Also during the lock.
            night.go(day, hour)
            #expect(levels(night) == [.brightness: 40, .grayscale: 1])
        }
        night.go(2, 6, 30)
        #expect(levels(night) == [:])
    }

    @Test func theStepsStayActiveDuringBorrowedTimeAndEmergencySessions() throws {
        var night = Night()
        night.go(1, 21, 30)
        night.time.now = try night.engine.requestBorrow()
        _ = try night.engine.startBorrow(reason: reason)
        #expect(levels(night) == [.grayscale: 1, .brightness: 60, .networkSpeed: 2, .blockSites: 1, .launchDelay: 30, .scrollSpeed: 50, .pause: 5, .saveWork: 1])
        night.go(1, 23)
        night.time.now = try night.engine.requestEmergency()
        _ = try night.engine.startEmergency(reason: reason)
        #expect(levels(night)[.grayscale] == 1)
    }

    @Test func debtMovesAllStepsEarlier() throws {
        var night = Night()
        night.go(1, 21, 30)
        try night.borrow() // Debt 45.
        night.goToMorning()
        #expect(night.engine.tonight.lockTime == at(11, 2, 20, 45))
        night.go(2, 19, 44)
        #expect(levels(night) == [:])
        night.go(2, 19, 45)
        #expect(levels(night) == [.grayscale: 1, .brightness: 60])
    }

    @Test func aPlannedLateNightMovesAllStepsLater() throws {
        var night = Night()
        try night.cleanNight()
        try night.engine.planLateNight(PlannedLateNight(day: nov(3), lockTime: ClockTime(23, 0), bedtime: ClockTime(0, 0)))
        try night.cleanNight()
        night.go(3, 21, 59)
        #expect(levels(night) == [:])
        night.go(3, 22)
        #expect(levels(night) == [.grayscale: 1, .brightness: 60])
    }

    @Test func aStepThatIsLongerThanTheWindDownStartsWithIt() {
        var night = Night(settings: settings([WindDownStep(.grayscale, minutesBefore: 120)], windDown: 30))
        night.go(1, 20, 59)
        #expect(levels(night) == [:])
        night.go(1, 21)
        #expect(levels(night) == [.grayscale: 1])
        #expect(night.engine.activeSteps[.grayscale]?.start == at(11, 1, 21))
    }

    @Test func pausesRepeatFromTheStartOfTheStep() {
        var night = Night()
        night.go(1, 21, 14)
        #expect(night.engine.lastDue(.pause) == nil)
        night.go(1, 21, 15)
        #expect(night.engine.lastDue(.pause) == at(11, 1, 21, 15))
        #expect(night.engine.lastDue(.saveWork) == at(11, 1, 21, 15))
        night.go(1, 21, 24)
        #expect(night.engine.lastDue(.pause) == at(11, 1, 21, 20))
        #expect(night.engine.lastDue(.saveWork) == at(11, 1, 21, 15))
        #expect(night.engine.lastDue(.grayscale) == nil)
        night.go(2, 6, 30)
        #expect(night.engine.lastDue(.pause) == nil)
    }

    // MARK: Changes

    @Test func aStricterTimelineAppliesTonightAndALessStrictOneDoesNot() {
        let base = [WindDownStep(.brightness, minutesBefore: 60, level: 60)]
        let stricter: [[WindDownStep]] = [
            [WindDownStep(.brightness, minutesBefore: 60, level: 50)], // A lower limit.
            [WindDownStep(.brightness, minutesBefore: 75, level: 60)], // An earlier start.
            base + [WindDownStep(.grayscale, minutesBefore: 30)], // One more restriction.
            base + [WindDownStep(.brightness, minutesBefore: 30, level: 40)],
            [WindDownStep(.brightness, minutesBefore: 60, level: 60), WindDownStep(.saveWork, minutesBefore: 10)],
        ]
        let lessStrict: [[WindDownStep]] = [
            [], [WindDownStep(.brightness, minutesBefore: 60, level: 70)], [WindDownStep(.brightness, minutesBefore: 45, level: 60)],
            base + [WindDownStep(.brightness, minutesBefore: 30, level: 90)], // It ends the limit of 60% early.
        ]
        for new in stricter { #expect(settings(base).tonight(changingTo: settings(new)).windDownSteps == new) }
        for new in lessStrict { #expect(settings(base).tonight(changingTo: settings(new)).windDownSteps == base) }
    }

    @Test func eachRestrictionHasItsLevelsFromMildToStrict() {
        let pairs: [(Restriction, mild: Int, strict: Int)] = [
            (.brightness, 80, 40), (.warmth, 20, 80), (.vignette, 20, 80), (.refreshRate, 60, Restriction.lowestRate), (.volume, 50, 0),
            (.typedPrompt, 30, 5), (.pause, 30, 5), (.networkSpeed, 10, 1), (.networkDelay, 100, 500), (.launchDelay, 10, 60), (.sessionLimit, 60, 5), (.scrollSpeed, 80, 20),
        ]
        for (restriction, mild, strict) in pairs {
            #expect(restriction.isStricter(strict, than: mild))
            #expect(!restriction.isStricter(mild, than: strict))
        }
        for restriction in Restriction.allCases { #expect(restriction.levels.contains(restriction.defaultLevel)) }
    }

    @Test func aMixedTimelineIsAtEachMomentTheStricterOne() {
        let old = [WindDownStep(.volume, minutesBefore: 60, level: 50)]
        let new = [WindDownStep(.volume, minutesBefore: 80, level: 70), WindDownStep(.volume, minutesBefore: 30, level: 20)]
        #expect(old.stricter(new) == [
            WindDownStep(.volume, minutesBefore: 80, level: 70), WindDownStep(.volume, minutesBefore: 60, level: 50),
            WindDownStep(.volume, minutesBefore: 30, level: 20),
        ])
        #expect(old.stricter(new) == new.stricter(old))
    }

    @Test func aRemovedStepStaysTonight() throws {
        var night = Night()
        try night.cleanNight()
        try night.engine.changeSettings(to: settings([]))
        night.go(2, 20, 30)
        #expect(levels(night) == [.grayscale: 1, .brightness: 60])
        night.go(3, 20, 30)
        #expect(levels(night) == [:])
    }

    @Test func invalidStepsAreRefused() {
        #expect(settings([WindDownStep(.brightness, minutesBefore: 60, level: 55)]).problems == [.invalidStep])
        #expect(settings([WindDownStep(.grayscale, minutesBefore: 0)]).problems == [.invalidStep])
        #expect(settings([WindDownStep(.volume, minutesBefore: 60), WindDownStep(.volume, minutesBefore: 60, level: 0)]).problems == [.duplicateStep])
        #expect(settings(WindDownStep.standard).problems.isEmpty)
        #expect(WindDownStep.standard == WindDownStep.standard.inOrder)
    }

    /// An update of the app must not make the state file "damaged".
    @Test func settingsWithoutStepsGetTheStandardSteps() throws {
        let data = try JSONEncoder().encode(settings([], windDown: 60))
        #expect(try JSONDecoder().decode(RuleSettings.self, from: data) == settings([], windDown: 60))
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["windDownSteps", "siteGroups", "blockedSites", "allowedSites", "limitedApps"] { old[key] = nil }
        #expect(try JSONDecoder().decode(RuleSettings.self, from: JSONSerialization.data(withJSONObject: old)) == RuleSettings())
        old["interestRate"] = nil
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(RuleSettings.self, from: JSONSerialization.data(withJSONObject: old)) }
    }
}
