import Foundation

/// All settings that the rules use.
public struct RuleSettings: Equatable, Sendable, Codable {
    public var lockTime = ClockTime(21, 30)
    public var bedtime = ClockTime(22, 30)
    public var wakeTime = ClockTime(6, 30)
    public var windDownMinutes = 60
    /// A step that is longer than the wind-down starts with the wind-down.
    public var windDownSteps = WindDownStep.standard
    /// For `Restriction.blockSites`.
    public var siteGroups = WindDownPreset.standard.siteGroups
    public var blockedSites: [String] = []
    /// For `Restriction.allowSites`.
    public var allowedSites: [String] = []
    /// Bundle identifiers, for each restriction with `usesAppList`.
    public var limitedApps: [String] = []
    public var morningWindowStart = ClockTime(7, 0)
    public var morningWindowEnd = ClockTime(10, 0)
    public var blockMinutes = 15
    public var interestRate = 3
    public var repaymentLimit = 60
    public var checklist: [String] = []
    public var enabledCategories = Set(CardCategory.allCases)
    /// The categories that existed when these settings were saved. A category from a newer version starts enabled.
    private var knownCategories = Set(CardCategory.allCases)
    public var wisdomTexts = Set(WisdomText.allCases)

    public init() {}

    public static let windDownRange = 30...240
    public static let bedtimeAfterLockRange = 15...180
    public static let blockRange = 5...30
    public static let interestRange = 2...5
    public static let repaymentRange = 30...120
    public static let maximumChecklistItems = 8
    public static let minimumCategories = 3
    public static let maximumListItems = 50

    public enum Problem: Error, Equatable, Sendable, Codable {
        case windDownLength
        case bedtimeNotAfterLockTime
        case wakeTimeNotAfterBedtime
        case wakeTimeAfterNoon
        case morningWindowBeforeWakeTime
        case morningWindowEmptyOrAfterNoon
        case blockLength
        case interestRate
        case repaymentLimit
        /// With the largest debt shift, the wind-down must still start at or after noon. A sleep day starts at noon.
        case nightStartsBeforeNoon
        case tooManyChecklistItems
        case emptyChecklistItem
        case tooFewCategories
        case noWisdomText
        case duplicateStep
        case invalidStep
        case invalidSite
        case listTooLong
    }

    public var problems: [Problem] {
        var found: [Problem] = []
        func check(_ isValid: Bool, _ problem: Problem) { if !isValid { found.append(problem) } }

        let lock = lockTime.minutesAfterNoon, bed = bedtime.minutesAfterNoon, wake = wakeTime.minutesAfterNoon
        check(Self.windDownRange.contains(windDownMinutes), .windDownLength)
        check(Self.bedtimeAfterLockRange.contains(bed - lock), .bedtimeNotAfterLockTime)
        check(wakeTime.minutes < 720, .wakeTimeAfterNoon)
        check(wake > bed, .wakeTimeNotAfterBedtime)
        check(morningWindowStart.minutes >= wakeTime.minutes, .morningWindowBeforeWakeTime)
        check(morningWindowEnd.minutes > morningWindowStart.minutes && morningWindowEnd.minutes <= 720, .morningWindowEmptyOrAfterNoon)
        check(Self.blockRange.contains(blockMinutes), .blockLength)
        check(Self.interestRange.contains(interestRate), .interestRate)
        check(Self.repaymentRange.contains(repaymentLimit), .repaymentLimit)
        check(lock - repaymentLimit - windDownMinutes >= 0, .nightStartsBeforeNoon)
        check(checklist.count <= Self.maximumChecklistItems, .tooManyChecklistItems)
        check(checklist.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }, .emptyChecklistItem)
        check(enabledCategories.count >= Self.minimumCategories, .tooFewCategories)
        check(!wisdomTexts.isEmpty, .noWisdomText) // These texts also replace a card that did not download.
        check(!windDownSteps.hasDuplicates, .duplicateStep)
        check(windDownSteps.allSatisfy(\.isValid), .invalidStep)
        check((blockedSites + allowedSites).allSatisfy { Sites.normalized($0) == $0 }, .invalidSite)
        check([blockedSites, allowedSites, limitedApps].allSatisfy { $0.count <= Self.maximumListItems }, .listTooLong)
        return found
    }

    /// The settings for tonight after a change: each stricter value applies now, and each other value stays as it is.
    ///
    /// If the mixed result is not valid, the rules of tonight stay completely unchanged. Tonight can never become less strict.
    func tonight(changingTo new: RuleSettings) -> RuleSettings {
        func earlier(_ a: ClockTime, _ b: ClockTime) -> ClockTime { a.minutesAfterNoon <= b.minutesAfterNoon ? a : b }
        func later(_ a: ClockTime, _ b: ClockTime) -> ClockTime { a.minutes >= b.minutes ? a : b }
        var mixed = self
        mixed.lockTime = earlier(lockTime, new.lockTime)
        mixed.bedtime = earlier(bedtime, new.bedtime)
        mixed.wakeTime = later(wakeTime, new.wakeTime) // A longer lock is stricter.
        mixed.windDownMinutes = max(windDownMinutes, new.windDownMinutes)
        mixed.windDownSteps = windDownSteps.stricter(new.windDownSteps)
        mixed.siteGroups = list(\.siteGroups, new, for: .blockSites) { $0.union($1) }
        mixed.blockedSites = list(\.blockedSites, new, for: .blockSites, combine: Self.all)
        mixed.allowedSites = list(\.allowedSites, new, for: .allowSites) { old, new in new.filter(old.contains) } // Fewer sites are stricter.
        mixed.limitedApps = list(\.limitedApps, new, for: .blockApps, .sessionLimit, .quitApps, combine: Self.all)
        mixed.morningWindowStart = later(morningWindowStart, new.morningWindowStart) // A shorter window is stricter.
        mixed.morningWindowEnd = morningWindowEnd.minutes <= new.morningWindowEnd.minutes ? morningWindowEnd : new.morningWindowEnd
        mixed.blockMinutes = min(blockMinutes, new.blockMinutes)
        mixed.interestRate = max(interestRate, new.interestRate)
        mixed.repaymentLimit = max(repaymentLimit, new.repaymentLimit)
        // The categories are neutral: they apply from the next night. The checklist is not a rule: it always applies now.
        var result = mixed.problems.isEmpty ? mixed : self
        result.checklist = new.checklist
        return result
    }

    /// The list for tonight. A list has an effect only if its timeline has a step that uses it, so an unused list must not change the other one.
    private func list<List>(_ list: KeyPath<RuleSettings, List>, _ new: RuleSettings, for restrictions: Restriction..., combine: (List, List) -> List) -> List {
        func isUsed(_ settings: RuleSettings) -> Bool { settings.windDownSteps.contains { restrictions.contains($0.restriction) } }
        guard isUsed(self) else { return new[keyPath: list] }
        return isUsed(new) ? combine(self[keyPath: list], new[keyPath: list]) : self[keyPath: list]
    }

    private static func all(_ old: [String], _ new: [String]) -> [String] { new + old.filter { !new.contains($0) } }
}

extension RuleSettings {
    /// A state from an older version gets the standard values for the wind-down. All other values must exist.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        lockTime = try values.decode(ClockTime.self, forKey: .lockTime)
        bedtime = try values.decode(ClockTime.self, forKey: .bedtime)
        wakeTime = try values.decode(ClockTime.self, forKey: .wakeTime)
        windDownMinutes = try values.decode(Int.self, forKey: .windDownMinutes)
        windDownSteps = try values.decodeIfPresent([WindDownStep].self, forKey: .windDownSteps) ?? WindDownStep.standard
        siteGroups = try values.decodeIfPresent(Set<SiteGroup>.self, forKey: .siteGroups) ?? WindDownPreset.standard.siteGroups
        blockedSites = try values.decodeIfPresent([String].self, forKey: .blockedSites) ?? []
        allowedSites = try values.decodeIfPresent([String].self, forKey: .allowedSites) ?? []
        limitedApps = try values.decodeIfPresent([String].self, forKey: .limitedApps) ?? []
        morningWindowStart = try values.decode(ClockTime.self, forKey: .morningWindowStart)
        morningWindowEnd = try values.decode(ClockTime.self, forKey: .morningWindowEnd)
        blockMinutes = try values.decode(Int.self, forKey: .blockMinutes)
        interestRate = try values.decode(Int.self, forKey: .interestRate)
        repaymentLimit = try values.decode(Int.self, forKey: .repaymentLimit)
        checklist = try values.decode([String].self, forKey: .checklist)
        let known = try values.decodeIfPresent(Set<CardCategory>.self, forKey: .knownCategories) ?? [.artworks, .history, .chess, .wisdom, .space, .science]
        enabledCategories = try values.decode(Set<CardCategory>.self, forKey: .enabledCategories).union(Set(CardCategory.allCases).subtracting(known))
        wisdomTexts = try values.decodeIfPresent(Set<WisdomText>.self, forKey: .wisdomTexts) ?? Set(WisdomText.allCases)
    }
}

/// Settings that start on a later night.
public struct PendingSettings: Equatable, Sendable, Codable {
    public var settings: RuleSettings
    public var effectiveFrom: SleepDay
}
