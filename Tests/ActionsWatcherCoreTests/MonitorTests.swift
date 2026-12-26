import XCTest
@testable import ActionsWatcherCore

final class MonitorTests: XCTestCase {
    func testRepositoryURLsAndNames() {
        XCTAssertEqual(RepositoryLocator.parse("  owner/sample-app \n"), "owner/sample-app")
        XCTAssertEqual(RepositoryLocator.parse("https://github.com/owner/sample-app.git/"), "owner/sample-app")
        for invalid in ["../repo", "owner/..", "owner/repo/actions", "https://evil.com/owner/repo", "owner/repo?token=x", "owner//repo", "owner/repo name", "owner/%2e%2e"] {
            XCTAssertNil(RepositoryLocator.parse(invalid), invalid)
        }
    }

    func testAllActiveAndTerminalStates() {
        for status in ["queued", "waiting", "pending", "requested", "in_progress"] {
            XCTAssertTrue(RunState(status: status, conclusion: nil).isActive, status)
        }
        for conclusion in ["failure", "timed_out", "startup_failure", "action_required"] {
            XCTAssertEqual(RunState(status: "completed", conclusion: conclusion), .failure)
        }
        XCTAssertEqual(RunState(status: "completed", conclusion: "cancelled"), .cancelled)
        XCTAssertEqual(RunState(status: "completed", conclusion: "skipped"), .neutral)
        XCTAssertEqual(RunState(status: "completed", conclusion: nil), .neutral)
    }

    func testActiveRunsAppearBeforeRecentCompletedRuns() {
        let active = record(1, "in_progress", date: Date(timeIntervalSince1970: 100))
        let finished = record(2, "completed", "success", date: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(RunOrdering.sorted([finished, active]).map(\.run.id), [1, 2])
    }

    private func record(_ id: Int, _ status: String, _ conclusion: String? = nil,
                        attempt: Int = 1, date: Date = .now, branch: String = "main") -> RunRecord {
        RunRecord(repository: "owner/repo", run: WorkflowRun(id: id, name: "CI", title: "Commit", branch: branch,
            status: status, conclusion: conclusion, date: date, attempt: attempt))
    }
}
