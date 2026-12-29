import Foundation
import Testing
import PoorRichardTestSupport
@testable import PoorRichardCore

@Suite struct ListTests {
    @Test func addressesOfTheUserBecomeHosts() {
        let good = [
            "example.com": "example.com", " https://www.Example.com/news?id=1 ": "example.com", "http://news.example.co.jp:8080": "news.example.co.jp",
            "www.example.com": "example.com", "日本語.jp": "xn--wgv71a119e.jp", "user@example.com": "example.com",
        ]
        for (text, host) in good { #expect(Sites.normalized(text) == host, "\(text)") }
        for text in ["", " ", "example", "192.168.1.1", "[::1]", "exa mple.com", "example..com", "-a.com", "a_b.com", "example.com\n0.0.0.0 bank.com", "http://"] {
            #expect(Sites.normalized(text) == nil, "\(text)")
        }
    }

    @Test func allBuiltInSitesAreValid() {
        for group in SiteGroup.allCases {
            #expect(Set(group.sites).count == group.sites.count)
            for site in group.sites { #expect(Sites.normalized(site) == site) }
        }
    }

    @Test func theHosts() {
        #expect(Sites.blockedHosts(groups: [], sites: []) == [])
        #expect(Sites.blockedHosts(groups: [], sites: ["example.com"]) == ["example.com", "www.example.com", "m.example.com", "mask.icloud.com", "mask-h2.icloud.com"] + Sites.firefoxDNS)
        let video = Sites.blockedHosts(groups: [.video], sites: ["youtube.com"])
        #expect(video.contains("www.youtube.com") && !video.contains("facebook.com"))
        #expect(Set(video).count == video.count)
        #expect(Sites.allowedHosts(["wikipedia.org"]).contains("upload.wikimedia.org"))
    }

    @Test func theNetworkPlanFollowsTheNight() {
        var settings = RuleSettings()
        settings.windDownSteps = [
            WindDownStep(.networkSpeed, minutesBefore: 60, level: 5), WindDownStep(.networkDelay, minutesBefore: 50, level: 200), WindDownStep(.networkSpeed, minutesBefore: 30, level: 1),
            WindDownStep(.blockSites, minutesBefore: 30), WindDownStep(.allowSites, minutesBefore: 20), WindDownStep(.disconnect, minutesBefore: 10),
        ]
        settings.siteGroups = []
        settings.blockedSites = ["example.com"]
        var night = Night(settings: settings)
        #expect(night.engine.networkPlan.isEmpty)
        night.go(1, 20, 30)
        var plan = NetworkPlan()
        plan.speed = 5
        #expect(night.engine.networkPlan == plan)
        night.go(1, 21)
        #expect(night.engine.networkPlan.speed == 1)
        #expect(night.engine.networkPlan.delay == 200)
        #expect(night.engine.networkPlan.blockedHosts.contains("www.example.com"))
        #expect(night.engine.networkPlan.allowedHosts == nil)
        night.go(1, 21, 10)
        #expect(night.engine.networkPlan.allowedHosts == []) // An empty list allows nothing.
        #expect(!night.engine.networkPlan.isDisconnected)
        night.go(1, 23)
        #expect(night.engine.networkPlan.isDisconnected)
        night.go(2, 6, 30)
        #expect(night.engine.networkPlan.isEmpty)
    }

    // MARK: Changes in the morning

    private func settings(_ steps: [Restriction], _ change: (inout RuleSettings) -> Void) -> RuleSettings {
        var new = RuleSettings()
        new.windDownSteps = steps.map { WindDownStep($0, minutesBefore: 30) }
        change(&new)
        return new
    }

    @Test func tonightHasTheStricterLists() {
        let old = settings([.blockSites, .allowSites, .quitApps]) { $0.siteGroups = [.video]; $0.blockedSites = ["a.com"]; $0.allowedSites = ["b.com", "c.com"]; $0.limitedApps = ["A"] }
        let new = settings([.blockSites, .allowSites, .quitApps]) { $0.siteGroups = [.news]; $0.blockedSites = ["d.com"]; $0.allowedSites = ["c.com", "e.com"]; $0.limitedApps = ["B"] }
        let tonight = old.tonight(changingTo: new)
        #expect(tonight.siteGroups == [.video, .news])
        #expect(tonight.blockedSites == ["d.com", "a.com"])
        #expect(tonight.allowedSites == ["c.com"])
        #expect(tonight.limitedApps == ["B", "A"])
        // Only stricter: nothing waits for tomorrow, also with another order.
        var more = old
        more.blockedSites = ["z.com", "a.com"]
        more.allowedSites = ["c.com"]
        more.limitedApps = ["B", "A"]
        #expect(old.tonight(changingTo: more) == more)
    }

    /// Without this rule, the first allow list would be empty tonight, and the Mac would have no network.
    @Test func aListWithoutItsStepHasNoEffectOnTonight() {
        let without = settings([.grayscale]) { $0.allowedSites = []; $0.limitedApps = ["A"] }
        let with = settings([.grayscale, .allowSites, .blockApps]) { $0.allowedSites = ["b.com"]; $0.limitedApps = ["B"] }
        #expect(without.tonight(changingTo: with) == with)
        let back = with.tonight(changingTo: without)
        #expect(back.allowedSites == ["b.com"])
        #expect(back.limitedApps == ["B"])
    }

    @Test func invalidListsAreRefused() {
        #expect(settings([]) { $0.blockedSites = ["example.com\n1.2.3.4 bank.com"] }.problems == [.invalidSite])
        #expect(settings([]) { $0.allowedSites = ["www.example.com"] }.problems == [.invalidSite])
        #expect(settings([]) { $0.limitedApps = (0...50).map(String.init) }.problems == [.listTooLong])
    }

    // MARK: Presets and the editor

    @Test func thePresets() {
        for preset in WindDownPreset.allCases {
            var settings = RuleSettings()
            settings.blockedSites = ["example.com"]
            preset.apply(to: &settings)
            #expect(settings.problems.isEmpty)
            #expect(settings.blockedSites == ["example.com"])
            #expect(settings.windDownSteps == settings.windDownSteps.inOrder)
            #expect(settings.windDownSteps.first?.minutesBefore == preset.windDownMinutes) // The first step starts with the wind-down.
            #expect(WindDownPreset(settings) == preset)
            settings.windDownSteps.reverse()
            #expect(WindDownPreset(settings) == preset)
            settings.windDownSteps.removeLast()
            #expect(WindDownPreset(settings) == nil)
        }
        #expect(WindDownPreset(RuleSettings()) == .standard)
        // Each preset is at each moment as strict as the milder one.
        for (mild, strict) in [(WindDownPreset.standard, WindDownPreset.strict)] { #expect(mild.steps.stricter(strict.steps) == strict.steps) }
    }

    @Test func movingAStep() {
        var steps = [WindDownStep(.volume, minutesBefore: 60), WindDownStep(.volume, minutesBefore: 30), WindDownStep(.pause, minutesBefore: 45)]
        #expect(steps.move(.init(.volume, 60), to: 48, windDown: 90) == .init(.volume, 50))
        #expect(steps.map(\.minutesBefore) == [50, 30, 45])
        #expect(steps.move(.init(.volume, 50), to: 31, windDown: 90) == .init(.volume, 50)) // Another step is there.
        #expect(steps.move(.init(.volume, 50), to: 20, windDown: 90) == .init(.volume, 20)) // It can pass the other step.
        #expect(steps.move(.init(.volume, 20), to: -40, windDown: 90) == .init(.volume, 5))
        #expect(steps.move(.init(.volume, 5), to: 400, windDown: 90) == .init(.volume, 90))
        #expect(steps.move(.init(.warmth, 5), to: 40, windDown: 90) == .init(.warmth, 5))
        #expect(steps.count == 3)
    }

    @Test func theStartOfANewStep() {
        #expect([WindDownStep]().freeStart(for: .volume, windDown: 90) == 30)
        #expect([WindDownStep(.volume, minutesBefore: 30), WindDownStep(.pause, minutesBefore: 25)].freeStart(for: .volume, windDown: 90) == 25)
        let full = stride(from: 5, through: 30, by: 5).map { WindDownStep(.volume, minutesBefore: $0) }
        #expect(full.freeStart(for: .volume, windDown: 60) == 35)
        #expect(full.freeStart(for: .volume, windDown: 30) == nil)
    }

    @Test func aShorterWindDownMovesTheSteps() {
        var steps = [WindDownStep(.volume, minutesBefore: 90, level: 80), WindDownStep(.volume, minutesBefore: 60, level: 50), WindDownStep(.volume, minutesBefore: 15, level: 0)]
        steps.limit(to: 45)
        var settings = RuleSettings()
        settings.windDownSteps = steps
        #expect(settings.problems.isEmpty)
        #expect(steps == [WindDownStep(.volume, minutesBefore: 45, level: 50), WindDownStep(.volume, minutesBefore: 15, level: 0)])
    }
}
