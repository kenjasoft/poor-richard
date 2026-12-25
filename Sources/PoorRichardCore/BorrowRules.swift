import Foundation

public enum BorrowRules {
    public static let minimumChargeMinutes = 5
    public static let minimumReasonLength = 20

    /// The wait before a block: 60 s, then 120 s, then 180 s for each subsequent block of the night.
    public static func waitSeconds(blocksAlreadyUsed: Int) -> TimeInterval {
        TimeInterval(min(blocksAlreadyUsed + 1, 3) * 60)
    }

    /// Minutes to charge: the used minutes, rounded up, and at least 5.
    public static func chargedMinutes(from start: Date, to end: Date) -> Int {
        max(minimumChargeMinutes, end.minutesRoundedUp(since: start))
    }

    public static func isValidReason(_ reason: String) -> Bool {
        reason.trimmingCharacters(in: .whitespacesAndNewlines).count >= minimumReasonLength
    }
}

public enum DebtRules {
    public static let emergencyDebtMinutes = 180

    public static func shift(debt: Int, limit: Int) -> Int { min(debt, limit) }
}

public enum EmergencyRules {
    public static let waitSeconds: TimeInterval = 10 * 60
    public static let sessionMinutes = 15
}
