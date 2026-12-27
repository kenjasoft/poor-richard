import Foundation
import Observation
import PoorRichardContent
import PoorRichardCore

/// Prepares the cards for the mornings, and keeps the collection.
///
/// It keeps one waiting card for each enabled category. So some days without a network cause no problem.
@MainActor @Observable public final class CardDeck {
    static let retryInterval = 3_600.0

    public private(set) var library: CardLibrary
    @ObservationIgnored private let maker: CardMaker?
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    /// A category whose download failed waits for one hour.
    @ObservationIgnored private var nextTry: [CardCategory: Date] = [:]

    /// - Parameter content: the folder with the lists. Without it, the app works, but it has no cards.
    public init(content: URL?, loader: any ContentLoading, folder: URL) {
        library = CardLibrary(folder: folder)
        do {
            guard let content else { throw CocoaError(.fileNoSuchFile) }
            maker = CardMaker(index: try ContentIndex(folder: content), loader: loader, folder: folder)
        } catch {
            appLog.fault("no card lists: \(error)")
            maker = nil
        }
    }

    /// Call this each second. Returns the cards for the next morning one time, when they are complete.
    func update(_ engine: RulesEngine, now: Date) -> PreparedCards? {
        guard let plan = engine.state.cards, let maker else { return nil }
        let morning = plan.night.next, isDay = engine.phase == .open
        let owned = engine.ownedCards.union(library.collection.map(\.id))
        // These cards belong to the last morning or to the next one, so they are not free.
        let last = engine.state.lastSettledNight.flatMap { $0.cardChoices.isEmpty && engine.morningQuestion == nil ? nil : $0.cards?.all } ?? []
        let reserved = Set(last + (plan.prepared?.all ?? []))
        do { try library.removeOld(before: morning, except: reserved) } catch { appLog.error("the old cards stay: \(error)") }
        let free = library.waiting.filter { !reserved.contains($0.id) && !owned.contains($0.id) && ($0.date == nil || $0.date == morning) }

        if isDay, task == nil {
            let settings = engine.tonightSettings
            let others = settings.enabledCategories.filter { $0 != .history }.sorted { $0.rawValue < $1.rawValue }
            let wanted = (plan.prepared == nil ? plan.selection.all : []) + others
            var seen = Set<CardCategory>()
            let missing = wanted.filter { category in
                seen.insert(category).inserted && !free.contains { $0.category == category } && nextTry[category].map { $0 <= now } ?? true
            }
            if !missing.isEmpty {
                let used = owned.union(library.waiting.map(\.id))
                task = Task { await self.load(missing, with: maker, on: morning, avoiding: used, texts: settings.wisdomTexts, now: now) }
            }
        }
        guard plan.prepared == nil else { return nil }
        return select(plan.selection, from: free, owned: owned, texts: engine.tonightSettings.wisdomTexts, maker, canReplace: !isDay)
    }

    private func load(_ categories: [CardCategory], with maker: CardMaker, on morning: SleepDay, avoiding used: Set<String>, texts: Set<WisdomText>, now: Date) async {
        for category in categories {
            do {
                try library.add(try await maker.card(category, on: morning, avoiding: used, texts: texts))
                nextTry[category] = nil
            } catch {
                appLog.notice("no card for \(category.rawValue, privacy: .public): \(error)")
                nextTry[category] = now.addingTimeInterval(Self.retryInterval)
            }
        }
        task = nil
    }

    /// - Parameter canReplace: the day is over, so bundled cards replace the missing ones, and the bonus card is not necessary.
    private func select(_ selection: CategorySelection, from free: [Card], owned: Set<String>, texts: Set<WisdomText>, _ maker: CardMaker, canReplace: Bool) -> PreparedCards? {
        var used: [Card] = []
        func take(_ category: CardCategory) -> Card? { free.first { card in card.category == category && !used.contains { $0.id == card.id } } }
        for (position, category) in selection.offered.enumerated() {
            if let card = take(category) { used.append(card); continue }
            guard canReplace else { return nil }
            // First the same category, then the one with fewer cards on this morning.
            let others = used.map(\.category) + selection.offered.dropFirst(position + 1)
            func count(_ bundled: CardCategory) -> Int { bundled == category ? -1 : others.filter { $0 == bundled }.count }
            let order = CardCategory.bundled.sorted { count($0) < count($1) }
            let avoided = owned.union(library.waiting.map(\.id)).union(used.map(\.id))
            guard let card = order.lazy.compactMap({ take($0) ?? maker.bundledCard($0, avoiding: avoided, texts: texts) }).first else { return nil }
            used.append(card)
        }
        let extra = selection.extra.flatMap(take)
        if selection.extra != nil, extra == nil, !canReplace { return nil }
        do { for card in used { try library.add(card) } } catch {
            appLog.error("the cards are not saved: \(error)")
            return nil
        }
        return PreparedCards(offered: used.map(\.id), extra: extra?.id)
    }

    /// Moves the selected cards of these nights to the collection.
    func collect(from nights: [NightRecord]) {
        for night in nights {
            for id in [night.cardID, night.bonusCardID].compactMap(\.self) where library.waiting.contains(where: { $0.id == id }) {
                do { try library.collect(id, night: night.day) } catch { appLog.error("the card is not in the collection: \(error)") }
            }
        }
    }
}
