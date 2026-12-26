import XCTest
@testable import ActionsWatcherCore

private let repo = "owner/app"

/// A scripted GitHub. Every test changes what the "server" says between cycles.
private final class FakeGitHub: GitHubAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var _runs: [WorkflowRun] = [], _pulls: [PullRequest] = [], _workflows: [WorkflowInfo] = []
    private var _jobs: [Int: [WorkflowJob]] = [:], _notes: [Int: String] = [:], _branches: Set<String> = ["main"]
    private var _error: (any Error)?, _requests = 0

    private func locked<T>(_ work: () -> T) -> T { lock.withLock(work) }
    var runs: [WorkflowRun] { get { locked { _runs } } set { locked { _runs = newValue } } }
    var pulls: [PullRequest] { get { locked { _pulls } } set { locked { _pulls = newValue } } }
    var workflowList: [WorkflowInfo] { get { locked { _workflows } } set { locked { _workflows = newValue } } }
    var jobs: [Int: [WorkflowJob]] { get { locked { _jobs } } set { locked { _jobs = newValue } } }
    var notes: [Int: String] { get { locked { _notes } } set { locked { _notes = newValue } } }
    var branches: Set<String> { get { locked { _branches } } set { locked { _branches = newValue } } }
    var error: (any Error)? { get { locked { _error } } set { locked { _error = newValue } } }
    var requests: Int { locked { _requests } }

    private func check() throws { try lock.withLock { _requests += 1; if let _error { throw _error } } }
    func user() async throws -> GitHubUser { try check(); return try JSONDecoder().decode(GitHubUser.self, from: Data(#"{"login":"me"}"#.utf8)) }
    func repositories(page: Int) async throws -> [Repository] { try check(); return [] }
    func repository(_ fullName: String) async throws -> Repository { try check(); return Repository(id: 1, fullName: fullName, defaultBranch: "main") }
    func runs(repository: String, tracking: [WorkflowRun], sweep: Bool) async throws -> [WorkflowRun] { try check(); return runs }
    func jobs(repository: String, runID: Int, attempt: Int) async throws -> [WorkflowJob] { try check(); return jobs[runID] ?? [] }
    func workflows(repository: String) async throws -> [WorkflowInfo] { try check(); return workflowList }
    func pulls(repository: String) async throws -> [PullRequest] { try check(); return pulls }
    func pull(repository: String, number: Int) async throws -> PullRequest { try check(); return pulls.first { $0.number == number }! }
    func annotations(repository: String, jobID: Int) async throws -> [CheckAnnotation] { try check(); return [CheckAnnotation(message: notes[jobID])] }
    func stepLog(repository: String, jobID: Int, step: Int) async throws -> String? { try check(); return "FAILED tests/test_a.py::test_x - boom" }
    func refExists(repository: String, name: String) async throws -> Bool { try check(); return branches.contains(name) }
    func allowance(now: Date) async throws -> ActionsAllowance? { try check(); return nil }
}

private final class MemoryStorage: LedgerStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var ledger: MonitorLedger?
    func load() -> MonitorLedger? { lock.withLock { ledger } }
    func save(_ value: MonitorLedger) { lock.withLock { ledger = value } }
    func delete() { lock.withLock { ledger = nil } }
}

private final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T { get { lock.withLock { stored } } set { lock.withLock { stored = newValue } } }
}

final class MonitorEngineTests: XCTestCase {
    private let github = FakeGitHub(), storage = MemoryStorage()
    private let now = Box(Date(timeIntervalSince1970: 1_800_000_000))
    private let logins = Box<[String?]>([])

    private func engine(login: String? = "me", tokenError: Box<(any Error)?> = Box(nil)) -> MonitorEngine {
        MonitorEngine(login: login, storage: storage,
            tokenSource: { [logins] login in
                logins.value.append(login)
                if let error = tokenError.value { throw error }
                return "token"
            }, makeClient: { [github] _ in github }, clock: { [now] in now.value })
    }
    private func run(_ id: Int, _ conclusion: String?, name: String = "CI", branch: String = "main", sha: String = "sha", event: String = "push") -> WorkflowRun {
        WorkflowRun(id: id, name: name, title: "Change \(id)", branch: branch, status: conclusion == nil ? "in_progress" : "completed",
            conclusion: conclusion, date: now.value, sha: sha, event: event)
    }
    private func advance(_ seconds: TimeInterval) { now.value = now.value.addingTimeInterval(seconds) }
    private func failedJob(_ id: Int) -> WorkflowJob {
        WorkflowJob(id: id, name: "Tests", status: "completed", conclusion: "failure",
            steps: [WorkflowStep(name: "pytest", status: "completed", conclusion: "failure", number: 4)])
    }

    func testStartsWithoutNetworkAndRecoversByItself() async {
        github.error = URLError(.notConnectedToInternet)
        let engine = engine()
        var snapshot = await engine.cycle(repositories: [repo])
        guard case .offline = snapshot.connection else { return XCTFail("Expected offline") }
        XCTAssertNotNil(snapshot.nextRetry)
        github.error = nil; github.runs = [run(1, "success")]; advance(31)
        snapshot = await engine.cycle(repositories: [repo])
        XCTAssertEqual(snapshot.connection, .connected)
        XCTAssertEqual(snapshot.records.count, 1)
    }

    func testManualRefreshSkipsTheWaitButNotAGitHubLimit() async {
        let engine = engine()
        github.error = URLError(.timedOut)
        _ = await engine.cycle(repositories: [repo])
        github.error = nil
        var before = github.requests
        _ = await engine.cycle(repositories: [repo])
        XCTAssertEqual(github.requests, before, "Automatic cycles wait")
        let forced = await engine.cycle(repositories: [repo], force: true)
        XCTAssertEqual(forced.connection, .connected)

        github.error = GitHubError.rateLimited(now.value.addingTimeInterval(600))
        _ = await engine.cycle(repositories: [repo], force: true)
        github.error = nil; before = github.requests
        _ = await engine.cycle(repositories: [repo], force: true)
        XCTAssertEqual(github.requests, before)
        advance(601)
        let resumed = await engine.cycle(repositories: [repo])
        XCTAssertGreaterThan(github.requests, before)
        XCTAssertNil(resumed.nextRetry)
    }

    func testWaitGrowsAndHasALimit() {
        XCTAssertEqual([1, 2, 3, 4, 5, 9].map { MonitorEngine.wait(after: $0, interval: 30) }, [30, 60, 120, 240, 300, 300])
    }

    func testAsksForThePinnedAccountAndRereadsTheTokenOnce() async {
        let engine = engine(login: "work")
        github.error = GitHubError.unauthorized
        let snapshot = await engine.cycle(repositories: [repo])
        guard case .signedOut = snapshot.connection else { return XCTFail("Expected signed out") }
        XCTAssertEqual(logins.value, ["work", "work"])
        github.error = nil
        let recovered = await engine.cycle(repositories: [repo], force: true)
        XCTAssertEqual(recovered.connection, .connected)
    }

    func testPinsTheAccountOnTheFirstConnection() async {
        let snapshot = await engine(login: nil).cycle(repositories: [repo])
        XCTAssertEqual(snapshot.login, "me")
    }

    func testShortFailureIsAnnouncedOnceWithItsCause() async {
        let engine = engine()
        _ = await engine.cycle(repositories: [repo])
        advance(10); github.runs = [run(2, "failure")]; github.jobs = [2: [failedJob(20)]]; advance(20)
        let snapshot = await engine.cycle(repositories: [repo])
        guard case .failure(let item, let diagnosis)? = snapshot.events.first else { return XCTFail("Expected a failure") }
        XCTAssertEqual(item.record.run.id, 2)
        XCTAssertEqual(diagnosis?.headline, "test_x: boom")
        XCTAssertEqual(diagnosis?.stepName, "pytest")
        let next = await engine.cycle(repositories: [repo])
        XCTAssertTrue(next.events.isEmpty)
        XCTAssertEqual(next.attention.count, 1)
    }

    func testFailureWhileClosedIsAnnouncedAfterRestart() async {
        _ = await engine().cycle(repositories: [repo])
        advance(3600); github.runs = [run(3, "failure")]; advance(3600)
        let snapshot = await engine().cycle(repositories: [repo])
        XCTAssertEqual(snapshot.events.count, 1)
    }

    func testHungDeployIsAnnounced() async {
        let engine = engine()
        _ = await engine.cycle(repositories: [repo])
        advance(5); github.runs = [run(4, "cancelled", name: "Deploy staging", branch: "develop")]
        github.jobs = [4: [WorkflowJob(id: 40, name: "Deploy", status: "completed", conclusion: "cancelled", steps: [])]]
        github.notes = [40: "The job has exceeded the maximum execution time of 45m0s"]
        let snapshot = await engine.cycle(repositories: [repo])
        XCTAssertEqual(snapshot.attention.first?.cause, .timeout)
        XCTAssertEqual(snapshot.events.count, 1)
    }

    func testReplacedRunIsNotAFailure() async {
        let engine = engine()
        _ = await engine.cycle(repositories: [repo])
        advance(5); github.runs = [run(5, "cancelled")]
        github.jobs = [5: [WorkflowJob(id: 50, name: "Tests", status: "completed", conclusion: "cancelled", steps: [])]]
        github.notes = [50: "The operation was canceled."]
        let snapshot = await engine.cycle(repositories: [repo])
        XCTAssertTrue(snapshot.attention.isEmpty && snapshot.events.isEmpty)
        let before = github.requests
        _ = await engine.cycle(repositories: [repo])
        XCTAssertEqual(github.requests - before, 3, "Runs, pull requests and the empty workflow list only")
    }

    func testBillingBlockIsOneAlert() async {
        let engine = engine()
        _ = await engine.cycle(repositories: [repo])
        advance(5); github.runs = (1...3).map { run($0, "failure", name: "Workflow \($0)") }
        github.jobs = Dictionary(uniqueKeysWithValues: (1...3).map { ($0, [WorkflowJob(id: $0 * 10, name: "test", status: "completed", conclusion: "failure", steps: [])]) })
        github.notes = [10: "account payments have failed", 20: "spending limit needs to be increased", 30: "spending limit needs to be increased"]
        let snapshot = await engine.cycle(repositories: [repo])
        XCTAssertEqual(snapshot.attention.count, 1)
        XCTAssertEqual(snapshot.attention.first?.count, 3)
        XCTAssertEqual(snapshot.events.count, 1)
    }

    func testFailureOnADeletedBranchDoesNotStay() async {
        let engine = engine()
        github.branches = ["main", "fix/live"]
        github.runs = [run(1, "failure", branch: "fix/live"), run(2, "failure", branch: "fix/gone")]
        let snapshot = await engine.cycle(repositories: [repo])
        XCTAssertEqual(snapshot.attention.map(\.record.run.id), [1])
    }

    func testUnresolvedFailureSurvivesLeavingTheList() async {
        let engine = engine()
        github.runs = [run(1, "failure", name: "Deploy prod")]
        _ = await engine.cycle(repositories: [repo])
        github.runs = [run(2, "success")]
        var snapshot = await engine.cycle(repositories: [repo])
        XCTAssertEqual(snapshot.attention.map(\.record.run.id), [1])
        advance(60); github.runs = [run(3, "success", name: "Deploy prod")]
        snapshot = await engine.cycle(repositories: [repo])
        XCTAssertTrue(snapshot.attention.isEmpty)
    }

    func testDismissalAppliesToOneAttempt() async throws {
        let engine = engine()
        github.runs = [run(1, "failure")]
        let first = await engine.cycle(repositories: [repo])
        let after = await engine.dismiss(try XCTUnwrap(first.attention.first?.key))
        XCTAssertTrue(after.attention.isEmpty)
        advance(60); github.runs = [run(1, "failure"), run(2, "failure")]
        let later = await engine.cycle(repositories: [repo])
        XCTAssertEqual(later.attention.map(\.record.run.id), [2])
    }

    func testDismissalCanBeUndone() async throws {
        let engine = engine()
        github.runs = [run(1, "failure")]
        let first = await engine.cycle(repositories: [repo])
        let key = try XCTUnwrap(first.attention.first?.key)
        let hidden = await engine.dismiss(key)
        XCTAssertEqual(hidden.dismissedFailures.map(\.key), [key])
        let restored = await engine.restore(key)
        XCTAssertEqual(restored.attention.map(\.key), [key])
        XCTAssertTrue(restored.dismissedFailures.isEmpty)
        // It was already announced, so bringing it back stays silent.
        let later = await engine.cycle(repositories: [repo])
        XCTAssertTrue(later.events.isEmpty)
    }

    func testReleaseTurnsAreAnnouncedOnce() async {
        let engine = engine()
        github.workflowList = [WorkflowInfo(id: 1, name: "CI", path: "ci.yml"), WorkflowInfo(id: 2, name: "Deploy prod", path: "deploy-prod.yml")]
        _ = await engine.cycle(repositories: [repo])
        advance(60)
        let head = PullRequest.Ref(ref: "develop", sha: "head"), base = PullRequest.Ref(ref: "main", sha: "base")
        github.pulls = [PullRequest(number: 7, title: "Release v2", head: head, base: base, createdAt: now.value, updatedAt: now.value)]
        github.runs = [run(1, "success", branch: "develop", sha: "head", event: "pull_request")]
        let ready = await engine.cycle(repositories: [repo])
        XCTAssertEqual(turns(ready), [.readyToMerge])
        let again = await engine.cycle(repositories: [repo])
        XCTAssertEqual(turns(again), [])

        advance(60); let merged = now.value; advance(30)
        github.pulls = [PullRequest(number: 7, title: "Release v2", head: head, base: base, state: "closed", updatedAt: merged, closedAt: merged, mergedAt: merged, mergeCommitSHA: "merge")]
        github.runs = [run(2, "success", sha: "merge")]
        let deploy = await engine.cycle(repositories: [repo])
        XCTAssertEqual(turns(deploy), [.readyToDeploy])

        advance(60); github.runs = [run(3, "success", name: "Deploy prod", sha: "merge"), run(2, "success", sha: "merge")]
        let live = await engine.cycle(repositories: [repo])
        XCTAssertTrue(live.events.contains { if case .live(_, "Release v2") = $0 { true } else { false } })
        XCTAssertEqual(live.trains.first?.phase, .live)
    }

    func testMissingPullRequestPermissionKeepsMonitoring() async {
        final class NoPulls: GitHubAPI, @unchecked Sendable {
            let base: FakeGitHub
            init(_ base: FakeGitHub) { self.base = base }
            func user() async throws -> GitHubUser { try await base.user() }
            func repositories(page: Int) async throws -> [Repository] { [] }
            func repository(_ fullName: String) async throws -> Repository { try await base.repository(fullName) }
            func runs(repository: String, tracking: [WorkflowRun], sweep: Bool) async throws -> [WorkflowRun] { base.runs }
            func jobs(repository: String, runID: Int, attempt: Int) async throws -> [WorkflowJob] { [] }
            func workflows(repository: String) async throws -> [WorkflowInfo] { [] }
            func pulls(repository: String) async throws -> [PullRequest] { throw GitHubError.forbidden }
            func pull(repository: String, number: Int) async throws -> PullRequest { throw GitHubError.forbidden }
            func annotations(repository: String, jobID: Int) async throws -> [CheckAnnotation] { throw GitHubError.forbidden }
            func stepLog(repository: String, jobID: Int, step: Int) async throws -> String? { nil }
            func refExists(repository: String, name: String) async throws -> Bool { throw GitHubError.forbidden }
            func allowance(now: Date) async throws -> ActionsAllowance? { throw GitHubError.forbidden }
        }
        github.runs = [run(1, "failure", branch: "fix/a")]
        let engine = MonitorEngine(login: "me", storage: storage, tokenSource: { _ in "token" }, makeClient: { [github] _ in NoPulls(github) })
        let snapshot = await engine.cycle(repositories: [repo])
        XCTAssertEqual(snapshot.connection, .connected)
        XCTAssertTrue(snapshot.repositoryErrors.isEmpty)
        XCTAssertEqual(snapshot.attention.count, 1, "Unknown branches stay visible")
    }

    private func turns(_ snapshot: MonitorSnapshot) -> [ReleaseTrain.Phase] {
        snapshot.events.compactMap { if case .yourTurn(let train) = $0 { train.phase } else { nil } }
    }
}
