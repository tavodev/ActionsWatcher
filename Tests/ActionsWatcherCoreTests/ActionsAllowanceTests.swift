import XCTest
@testable import ActionsWatcherCore

final class ActionsAllowanceTests: XCTestCase {
    private let now = try! Date("2026-12-26T17:00:00Z", strategy: .iso8601)

    private func item(_ amount: Double, repository: String? = "app") -> UsageItem {
        UsageItem(product: "Actions", unitType: "minutes", grossAmount: amount, repositoryName: repository)
    }
    private func allowance(plan: String = "pro", _ usage: [UsageItem]) -> ActionsAllowance? {
        ActionsAllowance(plan: plan, usage: usage, publicRepositories: ["open"], now: now)
    }

    func testEveryRunnerSpendsTheAllowanceAtItsOwnPrice() {
        // 2,000 Linux, 100 Windows and 10 macOS minutes.
        let result = allowance([item(12), item(1), item(0.62), item(9, repository: "Open")])
        XCTAssertEqual(result?.includedMinutes, 3000)
        XCTAssertEqual(result?.remainingMinutes, 730)
        XCTAssertEqual(result?.level, .comfortable)
    }

    func testLevels() {
        XCTAssertEqual(allowance([])?.remainingMinutes, 3000)
        XCTAssertEqual(allowance([item(16.2)])?.level, .low)
        XCTAssertEqual(allowance([item(18)])?.level, .exhausted)
        XCTAssertEqual(allowance([item(25)])?.remainingMinutes, 0, "Paid usage does not go below zero")
        XCTAssertEqual(allowance([item(25)])?.usedFraction, 1)
    }

    func testPlans() {
        XCTAssertEqual(allowance(plan: "free", [])?.includedMinutes, 2000)
        XCTAssertNil(allowance(plan: "something new", []), "An unknown allowance is not guessed")
    }

    func testBillingMonthFollowsUTC() throws {
        // Still December 31 in Mexico, already January for GitHub.
        let month = BillingMonth(containing: try Date("2027-01-01T03:00:00Z", strategy: .iso8601))
        XCTAssertEqual([month.year, month.month], [2027, 1])
        XCTAssertEqual(month.end, try Date("2027-02-01T00:00:00Z", strategy: .iso8601))
        XCTAssertEqual(BillingMonth(containing: now).end, try Date("2027-01-01T00:00:00Z", strategy: .iso8601))
    }
}
