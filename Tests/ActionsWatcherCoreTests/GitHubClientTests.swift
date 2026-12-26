import Foundation
import XCTest
@testable import ActionsWatcherCore

final class GitHubClientTests: XCTestCase, @unchecked Sendable {
    override func tearDown() { MockURLProtocol.stub.set(nil); super.tearDown() }

    func testAuthenticatedReadRequestAndConditionalCache() async throws {
        let requests = RequestLog()
        MockURLProtocol.stub.set { request in
            requests.append(request)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
            if requests.count == 1 { return (200, ["ETag": "\"version-1\""], Data("{\"login\":\"octocat\"}".utf8)) }
            XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"version-1\"")
            return (304, [:], Data())
        }
        let client = makeClient()
        let first = try await client.user(), cached = try await client.user()
        XCTAssertEqual(first.login, "octocat")
        XCTAssertEqual(cached.login, "octocat")
        XCTAssertEqual(requests.count, 2)
    }

    func testExpiredTokenAndMissingRepositoryErrors() async throws {
        MockURLProtocol.stub.set { _ in (401, [:], Data()) }
        do { _ = try await makeClient().user(); XCTFail("Expected unauthorized") }
        catch { XCTAssertEqual(error as? GitHubError, .unauthorized) }
        MockURLProtocol.stub.set { _ in (404, [:], Data()) }
        do { _ = try await makeClient().repository("owner/private"); XCTFail("Expected not found") }
        catch { XCTAssertEqual(error as? GitHubError, .notFound) }
    }

    func testRateLimitStopsFurtherNetworkRequestsUntilReset() async throws {
        let requests = RequestLog()
        MockURLProtocol.stub.set { request in
            requests.append(request)
            return (403, ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": String(Date.now.addingTimeInterval(600).timeIntervalSince1970)], Data())
        }
        let client = makeClient()
        for _ in 0..<2 {
            do { _ = try await client.user(); XCTFail("Expected rate limit") }
            catch { guard case .rateLimited(let date) = error as? GitHubError else { return XCTFail("Unexpected \(error)") }; XCTAssertGreaterThan(date, .now) }
        }
        XCTAssertEqual(requests.count, 1)
    }

    func testSecondaryRateLimitHonorsRetryAfter() async throws {
        MockURLProtocol.stub.set { _ in (429, ["Retry-After": "120"], Data()) }
        do { _ = try await makeClient().user(); XCTFail("Expected rate limit") }
        catch {
            guard case .rateLimited(let date) = error as? GitHubError else { return XCTFail("Wrong error") }
            XCTAssertGreaterThan(date.timeIntervalSinceNow, 110)
        }
    }

    func testPermissionErrorDoesNotMasqueradeAsRateLimit() async throws {
        MockURLProtocol.stub.set { _ in (403, [:], Data("{\"message\":\"Resource not accessible\"}".utf8)) }
        do { _ = try await makeClient().user(); XCTFail("Expected forbidden") }
        catch { XCTAssertEqual(error as? GitHubError, .forbidden) }
    }

    func testRepositoryPageAndJobAttemptPagination() async throws {
        let requests = RequestLog()
        MockURLProtocol.stub.set { request in
            requests.append(request)
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            let page = query.first(where: { $0.name == "page" })!.value!
            if request.url!.path == "/user/repos" {
                XCTAssertEqual(page, "2")
                return (200, [:], Data("[]".utf8))
            }
            XCTAssertEqual(request.url!.path, "/repos/owner/repo/actions/runs/42/attempts/3/jobs")
            let jobs = page == "1" ? (0..<100).map { WorkflowJob(id: $0, name: "matrix-\($0)", status: "completed", conclusion: "success", steps: []) } : []
            return (200, [:], try JSONEncoder().encode(["jobs": jobs]))
        }
        let client = makeClient()
        _ = try await client.repositories(page: 2)
        let jobs = try await client.jobs(repository: "owner/repo", runID: 42, attempt: 3)
        XCTAssertEqual(jobs.count, 100)
        XCTAssertEqual(requests.count, 3)
    }

    func testActiveRunsOutsideRecentPageAreNotLost() async throws {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let recent = WorkflowRun(id: 1, name: "CI", title: "Recent", branch: "main", status: "completed", conclusion: "success")
        let active = WorkflowRun(id: 900, name: "Slow build", title: "Old but active", branch: "main", status: "in_progress", date: .now.addingTimeInterval(-90000))
        let recentData = try encoder.encode(["workflow_runs": [recent]])
        let activeData = try encoder.encode(["workflow_runs": [active]])
        MockURLProtocol.stub.set { request in
            let status = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems?.first(where: { $0.name == "status" })?.value
            return (200, [:], status == nil ? recentData : status == "in_progress" ? activeData : Data("{\"workflow_runs\":[]}".utf8))
        }
        let runs = try await makeClient().runs(repository: "owner/repo")
        XCTAssertEqual(Set(runs.map(\.id)), [1, 900])
    }

    func testMalformedResponseIsReported() async throws {
        MockURLProtocol.stub.set { _ in (200, [:], Data("{\"unexpected\":true}".utf8)) }
        do { _ = try await makeClient().user(); XCTFail("Expected invalid response") }
        catch { XCTAssertEqual(error as? GitHubError, .invalidResponse) }
    }

    func testOldActiveRunsAreResolvedAfterFinishingOutsideRecentPage() async throws {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let active = WorkflowRun(id: 900, name: "CI", title: "Long build", branch: "main", status: "in_progress")
        let completed = WorkflowRun(id: 900, name: "CI", title: "Long build", branch: "main", status: "completed", conclusion: "failure")
        let result = try encoder.encode(completed)
        let requests = RequestLog()
        MockURLProtocol.stub.set { request in
            requests.append(request)
            if request.url!.path.hasSuffix("/900") { return (200, [:], result) }
            return (200, [:], Data("{\"workflow_runs\":[]}".utf8))
        }
        let runs = try await makeClient().runs(repository: "owner/repo", tracking: [active])
        XCTAssertEqual(runs.first?.state, .failure)
        var ledger = MonitorLedger()
        _ = ledger.completions(repository: "owner/repo", runs: [active], now: .now)
        XCTAssertEqual(ledger.completions(repository: "owner/repo", runs: runs, now: .now).count, 1)
        XCTAssertEqual(requests.count, 7)
    }

    func testOneFailedActiveQueryKeepsTheMainList() async throws {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let failed = WorkflowRun(id: 7, name: "CI", title: "New", branch: "main", status: "completed", conclusion: "failure")
        let list = try encoder.encode(["workflow_runs": [failed]])
        MockURLProtocol.stub.set { request in
            let status = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems?.first(where: { $0.name == "status" })?.value
            if status == "requested" { return (502, [:], Data()) }
            return (200, [:], status == nil ? list : Data("{\"workflow_runs\":[]}".utf8))
        }
        let runs = try await makeClient().runs(repository: "owner/repo")
        XCTAssertEqual(runs.map(\.id), [7])
    }

    func testLaggingStatusFilterDoesNotReviveAFinishedRun() async throws {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let date = Date(timeIntervalSince1970: 1_000)
        let done = WorkflowRun(id: 7, name: "CI", title: "T", branch: "main", status: "completed", conclusion: "success", date: date, updated: date.addingTimeInterval(60))
        let stale = WorkflowRun(id: 7, name: "CI", title: "T", branch: "main", status: "in_progress", date: date, updated: date.addingTimeInterval(30))
        let list = try encoder.encode(["workflow_runs": [done]]), active = try encoder.encode(["workflow_runs": [stale]])
        MockURLProtocol.stub.set { request in
            let status = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems?.first(where: { $0.name == "status" })?.value
            return (200, [:], status == nil ? list : status == "in_progress" ? active : Data("{\"workflow_runs\":[]}".utf8))
        }
        let runs = try await makeClient().runs(repository: "owner/repo")
        XCTAssertEqual(runs.first?.state, .success)
    }

    func testRegularCyclesUseOneRequestPerList() async throws {
        let requests = RequestLog()
        MockURLProtocol.stub.set { request in requests.append(request); return (200, [:], Data("{\"workflow_runs\":[]}".utf8)) }
        _ = try await makeClient().runs(repository: "owner/repo", sweep: false)
        XCTAssertEqual(requests.count, 1)
    }

    func testTokenNeverFollowsARedirectToAnotherHost() {
        var original = URLRequest(url: URL(string: "https://api.github.com/repos/o/r/actions/jobs/1/steps/2/logs")!)
        original.setValue("Bearer secret", forHTTPHeaderField: "Authorization")
        for target in ["https://logs.example.com/file?sig=1", "http://api.github.com/x", "https://api.github.com:8443/x"] {
            var redirected = URLRequest(url: URL(string: target)!)
            redirected.setValue("Bearer secret", forHTTPHeaderField: "Authorization")
            XCTAssertNil(RedirectGuard.adjusted(redirected, from: original).value(forHTTPHeaderField: "Authorization"), target)
        }
        let renamed = URLRequest(url: URL(string: "https://api.github.com/repositories/1/actions/runs")!)
        XCTAssertEqual(RedirectGuard.adjusted(renamed, from: original).value(forHTTPHeaderField: "Authorization"), "Bearer secret")
    }

    func testExpiredLogsAndMissingBranches() async throws {
        MockURLProtocol.stub.set { request in (request.url!.path.contains("/git/ref/tags/") ? 200 : request.url!.path.contains("logs") ? 410 : 404, [:], Data()) }
        let log = try await makeClient().stepLog(repository: "owner/repo", jobID: 1, step: 2)
        XCTAssertNil(log)
        let tag = try await makeClient().refExists(repository: "owner/repo", name: "v1.0")
        XCTAssertTrue(tag, "A failed run on a tag must stay visible")
        MockURLProtocol.stub.set { _ in (404, [:], Data()) }
        let branch = try await makeClient().refExists(repository: "owner/repo", name: "fix/gone")
        XCTAssertFalse(branch)
    }

    func testAllowanceReadsTheCurrentMonthAndSkipsPublicRepositories() async throws {
        MockURLProtocol.stub.set { request in
            switch request.url!.path {
            case "/user": return (200, [:], Data(#"{"login":"me","plan":{"name":"pro"}}"#.utf8))
            case "/users/me/repos": return (200, [:], try JSONEncoder().encode([Repository(id: 1, fullName: "me/Open")]))
            default:
                XCTAssertEqual(request.url!.path, "/users/me/settings/billing/usage")
                XCTAssertEqual(request.url!.query, "month=12&year=2026")
                return (200, [:], Data(#"""
                {"usageItems":[
                {"product":"actions","unitType":"Minutes","grossAmount":6,"repositoryName":"secret"},
                {"product":"actions","unitType":"Minutes","grossAmount":3,"repositoryName":"open"},
                {"product":"actions","unitType":"GigabyteHours","grossAmount":5,"repositoryName":"secret"}
                ]}
                """#.utf8))
            }
        }
        let allowance = try await makeClient().allowance(now: Date("2026-12-26T12:00:00Z", strategy: .iso8601))
        XCTAssertEqual(allowance?.used, 6)
        XCTAssertEqual(allowance?.remainingMinutes, 2000)
    }

    func testAllowanceWithoutBillingPermissionIsForbidden() async throws {
        for account in [#"{"login":"me"}"#, #"{"login":"me","plan":{"name":"pro"}}"#] {
            MockURLProtocol.stub.set { request in request.url!.path == "/user" ? (200, [:], Data(account.utf8)) : (404, [:], Data()) }
            do { _ = try await makeClient().allowance(now: .now); XCTFail("Expected forbidden") }
            catch { XCTAssertEqual(error as? GitHubError, .forbidden) }
        }
    }

    private func makeClient() -> GitHubClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return GitHubClient(token: "test-token", session: URLSession(configuration: config))
    }
}

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (Int, [String: String], Data)
    static let stub = StubStore()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let handler = Self.stub.get() else { throw GitHubError.invalidResponse }
            let (status, headers, data) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

private final class StubStore: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: MockURLProtocol.Handler?
    func set(_ value: MockURLProtocol.Handler?) { lock.withLock { handler = value } }
    func get() -> MockURLProtocol.Handler? { lock.withLock { handler } }
}

private final class RequestLog: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []
    var count: Int { lock.withLock { requests.count } }
    func append(_ request: URLRequest) { lock.withLock { requests.append(request) } }
}
