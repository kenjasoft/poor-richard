import Foundation

/// One effect of the wind-down. The names are in the saved state, so do not change them.
public enum Restriction: String, CaseIterable, Sendable, Codable {
    case grayscale, brightness, warmth, vignette, refreshRate, volume, typedPrompt, pause, saveWork

    /// All possible levels, from mild to strict. A restriction without levels has only the level 1.
    public var levels: [Int] {
        switch self {
        case .grayscale, .saveWork: [1]
        case .brightness: Array(stride(from: 90, through: 30, by: -10)) // Maximum percent.
        case .warmth, .vignette: Array(stride(from: 10, through: 100, by: 10)) // Strength in percent.
        case .refreshRate: [60, Self.lowestRate] // Hz.
        case .volume: Array(stride(from: 80, through: 0, by: -10)) // Maximum percent.
        case .typedPrompt, .pause: [30, 20, 15, 10, 5] // Minutes from one to the next.
        }
    }

    /// The level of a new step.
    public var defaultLevel: Int {
        switch self {
        case .grayscale, .saveWork: 1
        case .brightness, .warmth, .vignette, .refreshRate: 60
        case .volume: 50
        case .typedPrompt: 15
        case .pause: 5
        }
    }

    /// The level of `refreshRate` for the lowest rate of the display.
    public static let lowestRate = 0
    public static let pauseSeconds: TimeInterval = 30
    public static let minimumAnswerLength = 10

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

    public static let startRange = 5...RuleSettings.windDownRange.upperBound

    var isValid: Bool { Self.startRange.contains(minutesBefore) && restriction.levels.contains(level) }

    /// The first settings: the parts of the "Standard" example night that exist now.
    public static let standard = [
        WindDownStep(.grayscale, minutesBefore: 60),
        WindDownStep(.brightness, minutesBefore: 60, level: 60),
        WindDownStep(.pause, minutesBefore: 15, level: 5),
        WindDownStep(.saveWork, minutesBefore: 15),
    ]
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
        indices.contains { i in self[..<i].contains { $0.restriction == self[i].restriction && $0.minutesBefore == self[i].minutesBefore } }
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
