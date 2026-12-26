import Foundation

/// What is left of the Actions usage that the account's plan includes each month.
/// GitHub grants it in dollars and each runner spends it at its own rate, so minutes are standard Linux minutes.
public struct ActionsAllowance: Sendable, Equatable {
    public enum Level: Sendable { case comfortable, low, exhausted }

    /// Price of a standard Linux minute, the unit GitHub uses to explain the allowance.
    static let linuxMinute = 0.006
    /// GitHub has no endpoint for the allowance itself, only this table in its documentation:
    /// https://docs.github.com/en/billing/concepts/product-billing/github-actions
    static let includedByPlan: [String: Double] = ["free": 12, "pro": 18]

    /// Dollars, as GitHub reports them.
    public let included: Double
    public let used: Double
    public let resetsAt: Date

    public init(included: Double, used: Double, resetsAt: Date) {
        self.included = included; self.used = used; self.resetsAt = resetsAt
    }

    /// Nil when the plan is not one of the documented personal plans.
    init?(plan: String, usage: [UsageItem], publicRepositories: Set<String>, now: Date) {
        guard let included = Self.includedByPlan[plan.lowercased()] else { return nil }
        // Standard runners are free in public repositories, but GitHub lists them with their full price.
        let used = usage.filter { item in
            item.isActionsMinutes && !(item.repositoryName.map { publicRepositories.contains($0.lowercased()) } ?? false)
        }.reduce(0) { $0 + $1.grossAmount }
        self.init(included: included, used: used, resetsAt: BillingMonth(containing: now).end)
    }

    public var includedMinutes: Int { Int((included / Self.linuxMinute).rounded()) }
    /// Rounded down, so it never promises a minute that is not there. The margin absorbs binary fractions.
    public var remainingMinutes: Int { max(0, Int(((included - used) / Self.linuxMinute + 0.0001).rounded(.down))) }
    public var usedFraction: Double { min(1, max(0, used / included)) }
    /// GitHub also warns at 90 %.
    public var level: Level { remainingMinutes == 0 ? .exhausted : remainingMinutes * 10 <= includedMinutes ? .low : .comfortable }
}

/// GitHub bills metered products by calendar month in UTC.
struct BillingMonth: Equatable {
    let year: Int, month: Int, end: Date

    init(containing date: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let parts = calendar.dateComponents([.year, .month], from: date)
        year = parts.year!; month = parts.month!
        end = calendar.date(byAdding: .month, value: 1, to: calendar.date(from: parts)!)!
    }
}

struct UsageItem: Decodable, Sendable {
    let product: String
    let unitType: String
    let grossAmount: Double
    let repositoryName: String?

    /// Storage is also an Actions product, with its own separate allowance.
    var isActionsMinutes: Bool { product.lowercased() == "actions" && unitType.lowercased() == "minutes" }
}
