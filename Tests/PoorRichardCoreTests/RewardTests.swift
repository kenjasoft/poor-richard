import Foundation
import Testing
import PoorRichardTestSupport
@testable import PoorRichardCore

/// Gives the same number each time. With `UInt64.max`, the 25% chance never occurs. With 0, it always occurs.
struct ConstantRandom: RandomNumberGenerator {
    var value: UInt64
    mutating func next() -> UInt64 { value }
}

@Suite struct RewardTests {
    // Plan 6.4: all rows of the table. c = clean, m = missed, a = away. 0 = no reward.
    @Test(arguments: [
        ("cc", [3, 3]), ("mcc", [0, 2, 3]), ("mmccc", [0, 0, 1, 2, 3]), ("mmmmmccc", [0, 0, 0, 0, 0, 1, 2, 3]), ("macc", [0, 0, 2, 3]),
    ])
    func fadeTable(nights: String, options: [Int]) throws {
        var night = Night()
        for kind in nights {
            switch kind {
            case "c": try night.cleanNight()
            case "m": night.missedNight()
            default: night.awayNight()
            }
        }
        #expect(night.state.nights.map { $0.reward?.options ?? 0 } == options)
    }

    @Test func aCleanNightDuringRepaymentGivesAReward() throws {
        var night = Night()
        night.go(1, 21, 30)
        try night.borrow()
        try night.borrow()
        night.goToMorning()
        try night.cleanNight()
        #expect(night.engine.tonight.isShiftNight)
        #expect(night.record(2).reward == RewardOffer(options: 2, hasBonus: false))
    }

    func bonuses(_ random: any RandomNumberGenerator, mornings: Int, debt: Int = 0) -> [Bool] {
        var random = AnyRandom(base: random), state = RewardState()
        return (0..<mornings).map { _ in state.morning(after: .clean, debt: debt, using: &random)!.hasBonus }
    }

    @Test func theBonusIsGuaranteedOnTheSeventhMorning() {
        let result = bonuses(ConstantRandom(value: .max), mornings: 14)
        #expect(result.enumerated().filter(\.element).map(\.offset) == [6, 13])
    }

    @Test func theBonusNeedsZeroDebtAndThreeOptions() {
        #expect(bonuses(ConstantRandom(value: 0), mornings: 3) == [true, true, true])
        #expect(bonuses(ConstantRandom(value: 0), mornings: 10, debt: 1).allSatisfy { !$0 })
        var random = ConstantRandom(value: 0), state = RewardState()
        #expect(state.morning(after: .missed, debt: 0, using: &random) == nil)
        #expect(!state.isBonusPossible(debt: 0))
        #expect(state.morning(after: .clean, debt: 0, using: &random) == RewardOffer(options: 2, hasBonus: false))
        #expect(state.isBonusPossible(debt: 0))
        #expect(!state.isBonusPossible(debt: 1))
    }

    @Test func missedAndAwayMorningsDoNotCountForTheGuarantee() {
        var random = ConstantRandom(value: .max), state = RewardState()
        for _ in 0..<5 { _ = state.morning(after: .clean, debt: 0, using: &random) }
        _ = state.morning(after: .away, debt: 0, using: &random)
        _ = state.morning(after: .missed, debt: 0, using: &random)
        _ = state.morning(after: .clean, debt: 0, using: &random) // 2 options.
        #expect(state.morningsSinceBonus == 5)
    }

    @Test func theChanceIsNear25Percent() {
        // With the guarantee, a cycle has 1 - 0.75^7 / 0.25 = 3.466 mornings on average, so 28.9% of the mornings have a bonus.
        let share = Double(bonuses(SeededRandom(seed: 7), mornings: 20_000).filter { $0 }.count) / 20_000
        #expect(abs(share - 0.2886) < 0.01)
    }

    @Test func categorySelection() {
        var random = SeededRandom(seed: 3)
        let all = Set(CardCategory.allCases)
        var seen = Set<CardCategory>()
        for _ in 0..<50 {
            let result = CategorySelection.random(from: all, count: 3, withExtra: true, using: &random)
            #expect(Set(result.offered + [result.extra!]).count == 4)
            seen.formUnion(result.offered)
        }
        #expect(seen == all)
        let three = CategorySelection.random(from: [.chess, .space, .wisdom], count: 3, withExtra: true, using: &random)
        #expect(three.extra == nil)
        #expect(CategorySelection.random(from: all, count: 1, withExtra: false, using: &random).offered.count == 1)
        var a = SeededRandom(seed: 9), b = SeededRandom(seed: 9)
        #expect(CategorySelection.random(from: all, count: 3, withExtra: true, using: &a) == .random(from: all, count: 3, withExtra: true, using: &b))
    }
}

@Suite struct SimulationTests {
    /// 300 random nights for each seed. The rules must stay true after each step.
    @Test(arguments: 1...12 as ClosedRange<UInt64>)
    func theRulesAlwaysHold(seed: UInt64) throws {
        var random = SeededRandom(seed: seed)
        var night = Night(zone: newYork, seed: seed) // This zone has daylight saving.
        for _ in 0..<300 {
            let tonight = night.engine.tonight
            let debtBefore = night.state.debt
            #expect(tonight.shiftMinutes == min(debtBefore, night.engine.newestSettings.repaymentLimit))
            var added = 0
            switch Int.random(in: 0..<6, using: &random) {
            case 0: night.awayNight()
            case 1: night.missedNight()
            case 2, 3:
                night.go(to: tonight.lockTime)
                if tonight.isShiftNight {
                    #expect(throws: RuleError.notAvailableNow) { try night.engine.requestBorrow() }
                } else {
                    for _ in 0..<Int.random(in: 1...3, using: &random) {
                        try night.borrow(minutes: Bool.random(using: &random) ? nil : Double.random(in: 0..<15, using: &random))
                    }
                    added = night.state.nights.last!.borrowBlocks.reduce(0) { $0 + $1.minutesCharged! } * 3
                }
                night.goToMorning()
            case 4:
                night.go(to: tonight.bedtime.adding(minutes: 1))
                night.time.now = try night.engine.requestEmergency()
                _ = try night.engine.startEmergency(reason: reason)
                added = 180
                night.goToMorning()
            default: try night.cleanNight()
            }
            #expect(night.engine.phase == .open)
            #expect(night.state.debt == debtBefore + added - tonight.shiftMinutes)
            #expect(night.state.debt >= 0)
            #expect((1...3).contains(night.state.reward.optionLevel))
            let last = night.state.nights.last!
            #expect((last.reward != nil) == (last.status.overall == .clean))
        }
        #expect(night.state.nights.count == 300)
        #expect(zip(night.state.nights, night.state.nights.dropFirst()).allSatisfy { $0.day.next == $1.day })
    }
}
