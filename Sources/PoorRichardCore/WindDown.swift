import Foundation

/// One effect of the wind-down, in the order of the catalog. The names are in the saved state, so do not change them.
public enum Restriction: String, CaseIterable, Sendable, Codable {
    case grayscale, brightness, warmth, vignette, refreshRate
    case networkSpeed, networkDelay, blockSites, allowSites, disconnect
    case blockApps, launchDelay, sessionLimit, quitApps, singleApp
    case volume, scrollSpeed, typedPrompt, pause, saveWork

    public enum Category: String, CaseIterable, Sendable { case display, network, apps, soundAndInput, interruptions }

    public var category: Category {
        switch self {
        case .grayscale, .brightness, .warmth, .vignette, .refreshRate: .display
        case .networkSpeed, .networkDelay, .blockSites, .allowSites, .disconnect: .network
        case .blockApps, .launchDelay, .sessionLimit, .quitApps, .singleApp: .apps
        case .volume, .scrollSpeed: .soundAndInput
        case .typedPrompt, .pause, .saveWork: .interruptions
        }
    }

    /// All possible levels, from mild to strict. A restriction without levels has only the level 1.
    public var levels: [Int] {
        switch self {
        case .grayscale, .saveWork, .blockSites, .allowSites, .disconnect, .blockApps, .quitApps, .singleApp: [1]
        case .brightness: Array(stride(from: 90, through: 30, by: -10)) // Maximum percent.
        case .warmth, .vignette: Array(stride(from: 10, through: 100, by: 10)) // Strength in percent.
        case .refreshRate: [60, Self.lowestRate] // Hz.
        case .volume: Array(stride(from: 80, through: 0, by: -10)) // Maximum percent.
        case .typedPrompt, .pause: [30, 20, 15, 10, 5] // Minutes from one to the next.
        case .networkSpeed: [20, 10, 5, 2, 1] // Mbps.
        case .networkDelay: [100, 200, 300, 500, 1000] // Milliseconds for both directions together.
        case .launchDelay: [10, 20, 30, 60, 120] // Seconds.
        case .sessionLimit: [60, 45, 30, 20, 15, 10, 5] // Minutes for each app and night.
        case .scrollSpeed: Array(stride(from: 80, through: 10, by: -10)) // Percent of the normal speed.
        }
    }

    /// The level of a new step.
    public var defaultLevel: Int {
        switch self {
        case .grayscale, .saveWork, .blockSites, .allowSites, .disconnect, .blockApps, .quitApps, .singleApp: 1
        case .brightness, .warmth, .vignette, .refreshRate: 60
        case .volume, .scrollSpeed: 50
        case .typedPrompt: 15
        case .pause: 5
        case .networkSpeed: 2
        case .networkDelay: 300
        case .launchDelay, .sessionLimit: 30
        }
    }

    /// The restriction has an effect only on the apps that the user selected.
    public var usesAppList: Bool { self == .blockApps || self == .sessionLimit || self == .quitApps }

    /// The level of `refreshRate` for the lowest rate of the display.
    public static let lowestRate = 0
    public static let pauseSeconds: TimeInterval = 30
    public static let minimumAnswerLength = 10
    /// The time from the save warning until the selected apps quit.
    public static let quitNoticeSeconds: TimeInterval = 300

    func isStricter(_ level: Int, than other: Int) -> Bool {
        (levels.firstIndex(of: level) ?? 0) > (levels.firstIndex(of: other) ?? 0)
    }
}

/// A restriction that starts some minutes before the lock time and stays until wake time, or until a later step of the same restriction.
public struct WindDownStep: Equatable, Sendable, Codable {
    public var restriction: Restriction
    public var minutesBefore: Int
    public var level: Int

    public init(_ restriction: Restriction, minutesBefore: Int, level: Int? = nil) {
        self.restriction = restriction
        self.minutesBefore = minutesBefore
        self.level = level ?? restriction.defaultLevel
    }

    /// A timeline has at most one step for each key.
    public struct Key: Hashable, Sendable {
        public var restriction: Restriction
        public var minutesBefore: Int
        public init(_ restriction: Restriction, _ minutesBefore: Int) { (self.restriction, self.minutesBefore) = (restriction, minutesBefore) }
    }

    public var key: Key { Key(restriction, minutesBefore) }

    public static let startRange = 5...RuleSettings.windDownRange.upperBound

    var isValid: Bool { Self.startRange.contains(minutesBefore) && restriction.levels.contains(level) }

    /// The first settings of a new installation.
    public static let standard = WindDownPreset.standard.steps
}

/// A ready timeline. The user can change it after the selection.
public enum WindDownPreset: String, CaseIterable, Sendable {
    case gentle, standard, strict

    public var steps: [WindDownStep] {
        switch self {
        case .gentle: [
            WindDownStep(.warmth, minutesBefore: 60, level: 50),
            WindDownStep(.brightness, minutesBefore: 45, level: 80),
            WindDownStep(.grayscale, minutesBefore: 15),
            WindDownStep(.saveWork, minutesBefore: 15),
        ]
        case .standard: [
            WindDownStep(.grayscale, minutesBefore: 60),
            WindDownStep(.brightness, minutesBefore: 60, level: 60),
            WindDownStep(.networkSpeed, minutesBefore: 45, level: 2),
            WindDownStep(.blockSites, minutesBefore: 45),
            WindDownStep(.launchDelay, minutesBefore: 30, level: 30),
            WindDownStep(.scrollSpeed, minutesBefore: 30, level: 50),
            WindDownStep(.pause, minutesBefore: 15, level: 5),
            WindDownStep(.saveWork, minutesBefore: 15),
        ]
        case .strict: [
            WindDownStep(.grayscale, minutesBefore: 90),
            WindDownStep(.brightness, minutesBefore: 90, level: 60),
            WindDownStep(.blockSites, minutesBefore: 90),
            WindDownStep(.networkSpeed, minutesBefore: 60, level: 2),
            WindDownStep(.launchDelay, minutesBefore: 60, level: 60),
            WindDownStep(.typedPrompt, minutesBefore: 60, level: 15),
            WindDownStep(.brightness, minutesBefore: 45, level: 40),
            WindDownStep(.volume, minutesBefore: 45, level: 30),
            WindDownStep(.scrollSpeed, minutesBefore: 45, level: 30),
            WindDownStep(.networkSpeed, minutesBefore: 30, level: 1),
            WindDownStep(.singleApp, minutesBefore: 30),
            WindDownStep(.pause, minutesBefore: 30, level: 5),
            WindDownStep(.saveWork, minutesBefore: 15),
        ]
        }
    }

    public var windDownMinutes: Int {
        switch self {
        case .gentle: 60
        case .standard: 90
        case .strict: 120
        }
    }

    public var siteGroups: Set<SiteGroup> { self == .strict ? Set(SiteGroup.allCases) : [.video] }

    /// Changes only the timeline and the site groups. The lists of the user stay.
    public func apply(to settings: inout RuleSettings) {
        settings.windDownMinutes = windDownMinutes
        settings.windDownSteps = steps
        settings.siteGroups = siteGroups
    }

    /// The preset that the settings have now. Nil if the user changed it.
    public init?(_ settings: RuleSettings) {
        let match = Self.allCases.first {
            var other = settings
            $0.apply(to: &other)
            return other.windDownMinutes == settings.windDownMinutes && other.windDownSteps == settings.windDownSteps.inOrder && other.siteGroups == settings.siteGroups
        }
        guard let match else { return nil }
        self = match
    }
}

extension [WindDownStep] {
    /// First by start, then by the order of the catalog.
    public var inOrder: [WindDownStep] {
        let order = Restriction.allCases
        return sorted {
            ($1.minutesBefore, order.firstIndex(of: $0.restriction)!) < ($0.minutesBefore, order.firstIndex(of: $1.restriction)!)
        }
    }

    var hasDuplicates: Bool {
        Set(map(\.key)).count < count
    }

    /// Moves a step to another start, in steps of 5 minutes. Nothing happens if another step of the same restriction is already there.
    /// - Returns: the key of the step after the move.
    public mutating func move(_ key: WindDownStep.Key, to minutes: Int, windDown: Int) -> WindDownStep.Key {
        let start = Swift.min(Swift.max(Int((Double(minutes) / 5).rounded()) * 5, WindDownStep.startRange.lowerBound), windDown)
        let new = WindDownStep.Key(key.restriction, start)
        guard new != key, !contains(where: { $0.key == new }), let i = firstIndex(where: { $0.key == key }) else { return key }
        self[i].minutesBefore = start
        return new
    }

    /// A free start for a new step: 30 minutes, or the next later time, or an earlier time. Nil if there is none.
    public func freeStart(for restriction: Restriction, windDown: Int) -> Int? {
        let later = stride(from: Swift.min(30, windDown), through: WindDownStep.startRange.lowerBound, by: -5), earlier = stride(from: 35, through: windDown, by: 5)
        func isFree(_ start: Int) -> Bool { !contains { $0.key == .init(restriction, start) } }
        return later.first(where: isFree) ?? earlier.first(where: isFree)
    }

    /// Makes the wind-down shorter. A step that is too long starts with the wind-down. If two steps then start together, the later one stays.
    public mutating func limit(to windDown: Int) {
        var starts: Set<WindDownStep.Key> = []
        self = inOrder.reversed().compactMap { step in // The later steps first.
            var step = step
            step.minutesBefore = Swift.min(step.minutesBefore, windDown)
            return starts.insert(step.key).inserted ? step : nil
        }.inOrder
    }

    /// The timeline that is at each moment as strict as the stricter one of the two.
    func stricter(_ other: [WindDownStep]) -> [WindDownStep] {
        let mixed = merged(with: other)
        // Without this, a step that changes nothing makes two equal timelines different.
        if mixed == other.merged(with: other) { return other }
        if mixed == merged(with: self) { return self }
        return mixed
    }

    private func merged(with other: [WindDownStep]) -> [WindDownStep] {
        Restriction.allCases.flatMap { restriction -> [WindDownStep] in
            let lists = [self, other].map { $0.filter { $0.restriction == restriction } }
            var result: [WindDownStep] = []
            for start in Set(lists.joined().map(\.minutesBefore)).sorted(by: >) {
                let levels = lists.compactMap { $0.filter { $0.minutesBefore >= start }.min { $0.minutesBefore < $1.minutesBefore }?.level }
                guard let level = levels.max(by: { restriction.isStricter($1, than: $0) }) else { continue }
                // Each save-work prompt is an event, so all of them stay.
                if restriction == .saveWork || result.last?.level != level { result.append(WindDownStep(restriction, minutesBefore: start, level: level)) }
            }
            return result
        }.inOrder
    }
}

/// A restriction that is active now.
public struct ActiveStep: Equatable, Sendable {
    public var level: Int
    public var start: Date
}

extension RulesEngine {
    /// The restrictions for this moment. They stay active during the lock and during borrowed time. Empty in the day.
    public var activeSteps: [Restriction: ActiveStep] {
        guard phase != .open, let schedule = state.openNight?.schedule else { return [:] }
        var active: [Restriction: ActiveStep] = [:]
        for step in state.settings.windDownSteps.inOrder {
            let start = max(schedule.lockTime.adding(minutes: -step.minutesBefore), schedule.windDownStart)
            if start <= now { active[step.restriction] = ActiveStep(level: step.level, start: start) }
        }
        return active
    }

    /// The newest moment when a pause, a typed prompt, or a save-work prompt was due.
    public func lastDue(_ restriction: Restriction) -> Date? {
        guard let step = activeSteps[restriction] else { return nil }
        switch restriction {
        case .saveWork: return step.start
        case .pause, .typedPrompt:
            let interval = Double(step.level * 60)
            return step.start.addingTimeInterval((now.timeIntervalSince(step.start) / interval).rounded(.down) * interval)
        default: return nil
        }
    }
}

extension RulesEngine {
    /// What the network must do now. The daemon applies it.
    public var networkPlan: NetworkPlan {
        let active = activeSteps, settings = state.settings
        var plan = NetworkPlan()
        plan.speed = active[.networkSpeed]?.level
        plan.delay = active[.networkDelay]?.level
        plan.isDisconnected = active[.disconnect] != nil
        if active[.blockSites] != nil { plan.blockedHosts = Sites.blockedHosts(groups: settings.siteGroups, sites: settings.blockedSites) }
        if active[.allowSites] != nil { plan.allowedHosts = Sites.allowedHosts(settings.allowedSites) }
        return plan
    }
}
