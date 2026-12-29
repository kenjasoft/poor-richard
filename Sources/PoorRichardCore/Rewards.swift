import Foundation

public enum CardCategory: String, CaseIterable, Sendable, Codable {
    case artworks, history, chess, wisdom, space, science, mathematics, poems, places, nature, inventions, thoughtExperiments

    /// The cards of these categories are part of the app, so they are always available.
    public static let bundled: [CardCategory] = [.wisdom, .chess, .poems]

    /// A card identifier starts with its category. Example: "artworks/436535".
    public init?(cardID: String) {
        guard let name = cardID.split(separator: "/", maxSplits: 1).first, let category = CardCategory(rawValue: String(name)) else { return nil }
        self = category
    }
}

/// The works for the category "wisdom". The user can select each one.
public enum WisdomText: String, CaseIterable, Sendable, Codable {
    case dhammapada, taoTeChing, meditations, enchiridion
}

/// What the user gets on one morning.
public struct RewardOffer: Equatable, Sendable, Codable {
    /// The number of categories to select from, 1 to 3.
    public var options: Int
    /// The user selects a second card from the categories that remain.
    public var hasBonus: Bool
}

public struct RewardState: Equatable, Sendable, Codable {
    public static let maximumLevel = 3
    public static let bonusGuaranteedAfter = 7

    /// The option level `L`, 1 to 3.
    public private(set) var optionLevel = maximumLevel
    /// Mornings that could give a bonus but did not, since the last bonus.
    public private(set) var morningsSinceBonus = 0

    public init() {}

    /// The fade rule and the bonus rule. Call this one time at each wake time.
    /// - Parameter debt: the debt after the collection of this morning.
    mutating func morning(after status: OverallStatus, debt: Int, using random: inout some RandomNumberGenerator) -> RewardOffer? {
        switch status {
        case .away:
            return nil
        case .missed:
            optionLevel = max(1, optionLevel - 1)
            return nil
        case .clean:
            let options = optionLevel
            optionLevel = min(Self.maximumLevel, optionLevel + 1)
            guard options == Self.maximumLevel, debt == 0 else { return RewardOffer(options: options, hasBonus: false) }
            morningsSinceBonus += 1
            let hasBonus = morningsSinceBonus >= Self.bonusGuaranteedAfter || Int.random(in: 0..<4, using: &random) == 0
            if hasBonus { morningsSinceBonus = 0 }
            return RewardOffer(options: options, hasBonus: hasBonus)
        }
    }

    /// True if tomorrow can bring a bonus. Then the app prepares one more card.
    public func isBonusPossible(debt: Int) -> Bool { optionLevel == Self.maximumLevel && debt == 0 }
}

public struct CategorySelection: Equatable, Sendable, Codable {
    public var offered: [CardCategory]
    /// A fourth category for a possible bonus, if one is enabled.
    public var extra: CardCategory?

    public var all: [CardCategory] { offered + (extra.map { [$0] } ?? []) }

    /// Selects `count` different categories at random.
    public static func random(from enabled: Set<CardCategory>, count: Int, withExtra: Bool,
                              using random: inout some RandomNumberGenerator) -> CategorySelection {
        // A set has no stable order. Sort it, so the same random numbers always give the same result.
        let shuffled = enabled.sorted { $0.rawValue < $1.rawValue }.shuffled(using: &random)
        return CategorySelection(offered: Array(shuffled.prefix(count)), extra: withExtra ? shuffled.dropFirst(count).first : nil)
    }
}

/// The identifiers of the cards for one morning.
public struct PreparedCards: Equatable, Sendable, Codable {
    public var offered: [String]
    /// Only for the second selection of a bonus morning.
    public var extra: String?

    public init(offered: [String], extra: String?) {
        self.offered = offered
        self.extra = extra
    }

    public var all: [String] { offered + (extra.map { [$0] } ?? []) }
}

/// The cards for the morning after one night.
public struct CardPlan: Equatable, Sendable, Codable {
    public var night: SleepDay
    public var selection: CategorySelection
    /// Nil until the app has all cards.
    public var prepared: PreparedCards?

    /// The categories that the lock screen shows. If a download failed, a card can have a different category than the selection.
    public var categories: [CardCategory] { prepared.map { $0.offered.compactMap(CardCategory.init(cardID:)) } ?? selection.offered }
}
