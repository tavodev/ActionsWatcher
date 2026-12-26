import Foundation

public enum GitHubError: Error, LocalizedError, Sendable, Equatable {
    case unauthorized, forbidden, notFound, rateLimited(Date), server(Int), invalidResponse
    public var errorDescription: String? {
        switch self {
        case .unauthorized: "La sesión expiró o el token no es válido. Vuelve a conectar tu cuenta."
        case .forbidden: "GitHub rechazó el acceso. Revisa el permiso Actions: read y la autorización de tu organización."
        case .notFound: "No se encontró el repositorio o tu cuenta no tiene acceso."
        case .rateLimited(let date): "Límite de GitHub alcanzado. Reintentaremos después de las \(date.formatted(date: .omitted, time: .shortened))."
        case .server(let code): "GitHub respondió con un error (\(code)). Lo intentaremos de nuevo."
        case .invalidResponse: "GitHub devolvió una respuesta que no pudimos leer."
        }
    }
}

/// The reads the monitor needs. Tests replace it with a scripted implementation.
public protocol GitHubAPI: Sendable {
    func user() async throws -> GitHubUser
    func repositories(page: Int) async throws -> [Repository]
    func repository(_ fullName: String) async throws -> Repository
    func runs(repository: String, tracking: [WorkflowRun], sweep: Bool) async throws -> [WorkflowRun]
    func jobs(repository: String, runID: Int, attempt: Int) async throws -> [WorkflowJob]
    func workflows(repository: String) async throws -> [WorkflowInfo]
    func pulls(repository: String) async throws -> [PullRequest]
    func pull(repository: String, number: Int) async throws -> PullRequest
    func annotations(repository: String, jobID: Int) async throws -> [CheckAnnotation]
    func stepLog(repository: String, jobID: Int, step: Int) async throws -> String?
    func refExists(repository: String, name: String) async throws -> Bool
    /// Nil when the plan's allowance is unknown. Throws `forbidden` when the token cannot read billing.
    func allowance(now: Date) async throws -> ActionsAllowance?
}

/// Keeps the token on GitHub: same-host redirects (renamed repositories) stay authenticated,
/// and any other host (temporary log storage) never receives it.
final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    static func adjusted(_ request: URLRequest, from original: URLRequest?) -> URLRequest {
        var request = request
        let sameOrigin = request.url?.scheme == original?.url?.scheme && request.url?.host == original?.url?.host
            && request.url?.port == original?.url?.port
        request.setValue(sameOrigin ? original?.value(forHTTPHeaderField: "Authorization") : nil,
            forHTTPHeaderField: "Authorization")
        return request
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(Self.adjusted(request, from: task.originalRequest))
    }
}

public actor GitHubClient: GitHubAPI {
    /// Stores the decoded value, so an unchanged response costs neither quota nor parsing.
    private struct CacheEntry { let value: any Sendable; let etag: String; var lastUsed: Date }
    private static let cacheLimit = 200
    private let token: String
    private let session: URLSession
    private let baseURL: URL
    private var cache: [URL: CacheEntry] = [:]
    private var blockedUntil: Date?

    public init(token: String, session: URLSession? = nil,
                baseURL: URL = URL(string: "https://api.github.com")!) {
        self.token = token; self.baseURL = baseURL
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.urlCache = nil
        self.session = session ?? URLSession(configuration: config)
    }

    public func user() async throws -> GitHubUser { try await get("user") }

    public func repositories(page: Int = 1) async throws -> [Repository] {
        try await get("user/repos", query: ["sort": "pushed", "per_page": "100", "page": String(page)])
    }

    public func repository(_ fullName: String) async throws -> Repository {
        guard let validated = RepositoryLocator.parse(fullName) else { throw GitHubError.notFound }
        return try await get("repos/\(validated)")
    }

    public func runs(repository: String, tracking previousRuns: [WorkflowRun] = [], sweep: Bool = true) async throws -> [WorkflowRun] {
        guard let name = RepositoryLocator.parse(repository) else { throw GitHubError.notFound }
        let recent: RunsResponse = try await get("repos/\(name)/actions/runs", query: ["per_page": "100"])
        var records = Dictionary(recent.workflowRuns.map { ($0.id, $0) }, uniquingKeysWith: Self.newest)
        // The last 100 runs cover normal work. A periodic sweep finds active runs older than that,
        // and losing one of these extra queries must not discard the main list.
        if sweep {
            sweeping: for status in ["in_progress", "queued", "waiting", "pending", "requested"] {
                var page = 1
                while true {
                    let active: RunsResponse
                    do {
                        active = try await get("repos/\(name)/actions/runs", query: [
                            "status": status, "per_page": "100", "page": String(page)
                        ])
                    } catch let error as GitHubError {
                        if case .server = error { continue sweeping }
                        throw error
                    }
                    for run in active.workflowRuns { records[run.id] = records[run.id].map { Self.newest($0, run) } ?? run }
                    if active.workflowRuns.count < 100 { break }
                    page += 1
                }
            }
        }
        // A long-running build can finish outside the most recently created runs.
        // Resolve previously active runs that disappeared from the active endpoints.
        for previous in previousRuns where previous.state.isActive && records[previous.id] == nil {
            do {
                let resolved: WorkflowRun = try await get("repos/\(name)/actions/runs/\(previous.id)")
                records[resolved.id] = resolved
            } catch GitHubError.notFound {
                // Deleted runs no longer have a result to display.
                continue
            }
        }
        return records.values.sorted { $0.createdAt > $1.createdAt }
    }

    /// The status filter can lag behind the general list, so keep whichever copy is further along.
    private static func newest(_ lhs: WorkflowRun, _ rhs: WorkflowRun) -> WorkflowRun {
        if lhs.attempt != rhs.attempt { return lhs.attempt > rhs.attempt ? lhs : rhs }
        return rhs.updatedAt > lhs.updatedAt ? rhs : lhs
    }

    public func workflows(repository: String) async throws -> [WorkflowInfo] {
        let response: WorkflowsResponse = try await get("repos/\(try validated(repository))/actions/workflows", query: ["per_page": "100"])
        return response.workflows
    }

    public func pulls(repository: String) async throws -> [PullRequest] {
        try await get("repos/\(try validated(repository))/pulls",
            query: ["state": "all", "sort": "updated", "direction": "desc", "per_page": "40"])
    }

    public func pull(repository: String, number: Int) async throws -> PullRequest {
        try await get("repos/\(try validated(repository))/pulls/\(number)")
    }

    public func annotations(repository: String, jobID: Int) async throws -> [CheckAnnotation] {
        try await get("repos/\(try validated(repository))/check-runs/\(jobID)/annotations", query: ["per_page": "30"])
    }

    /// Raw text of one step. Nil when GitHub no longer keeps the log.
    public func stepLog(repository: String, jobID: Int, step: Int) async throws -> String? {
        let name = try validated(repository)
        do {
            let (data, _) = try await send(try request("repos/\(name)/actions/jobs/\(jobID)/steps/\(step)/logs"))
            // The failure is at the end; very large logs are cut from the front.
            return String(decoding: data.suffix(8_000_000), as: UTF8.self)
        } catch GitHubError.notFound { return nil }
        catch GitHubError.server(410) { return nil }
    }

    public func refExists(repository: String, name: String) async throws -> Bool {
        let repo = try validated(repository)
        for kind in ["heads", "tags"] {
            do { _ = try await send(try request("repos/\(repo)/git/ref/\(kind)/\(name)")); return true }
            catch GitHubError.notFound { continue }
        }
        return false
    }

    public func allowance(now: Date) async throws -> ActionsAllowance? {
        let account = try await user(), month = BillingMonth(containing: now)
        // GitHub omits the plan instead of failing when the token lacks the permission.
        guard let plan = account.plan?.name else { throw GitHubError.forbidden }
        let usage: UsageResponse
        do {
            usage = try await get("users/\(account.login)/settings/billing/usage",
                query: ["year": String(month.year), "month": String(month.month)])
        } catch GitHubError.notFound { throw GitHubError.forbidden }
        return ActionsAllowance(plan: plan, usage: usage.usageItems,
            publicRepositories: try await publicRepositories(of: account.login), now: now)
    }

    /// Lowercased names, without the owner, as the usage report gives them.
    private func publicRepositories(of login: String) async throws -> Set<String> {
        var names: Set<String> = [], page = 1
        while true {
            let batch: [Repository] = try await get("users/\(login)/repos", query: ["type": "owner", "per_page": "100", "page": String(page)])
            names.formUnion(batch.filter { !$0.isPrivate }.map { $0.name.lowercased() })
            if batch.count < 100 { return names }
            page += 1
        }
    }

    private func validated(_ repository: String) throws -> String {
        guard let name = RepositoryLocator.parse(repository) else { throw GitHubError.notFound }
        return name
    }

    public func jobs(repository: String, runID: Int, attempt: Int) async throws -> [WorkflowJob] {
        guard let name = RepositoryLocator.parse(repository) else { throw GitHubError.notFound }
        var jobs: [WorkflowJob] = [], page = 1
        while true {
            let response: JobsResponse = try await get("repos/\(name)/actions/runs/\(runID)/attempts/\(attempt)/jobs",
                query: ["per_page": "100", "page": String(page)])
            jobs += response.jobs
            if response.jobs.count < 100 { return jobs }
            page += 1
        }
    }

    private func request(_ path: String, query: [String: String] = [:]) throws -> URLRequest {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.isEmpty ? nil : query.sorted { $0.key < $1.key }.map(URLQueryItem.init)
        guard let url = components.url else { throw GitHubError.invalidResponse }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("ActionsWatcher/2.0", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if let blockedUntil, blockedUntil > .now { throw GitHubError.rateLimited(blockedUntil) }
        let (data, response) = try await session.data(for: request, delegate: RedirectGuard())
        guard let http = response as? HTTPURLResponse else { throw GitHubError.invalidResponse }
        if http.statusCode == 200 || http.statusCode == 304 { return (data, http) }
        if http.statusCode == 429 || (http.statusCode == 403 &&
            (http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" ||
             http.value(forHTTPHeaderField: "Retry-After") != nil ||
             String(data: data, encoding: .utf8)?.localizedCaseInsensitiveContains("rate limit") == true)) {
            let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init).map { Date.now.addingTimeInterval($0) }
            let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
            let date = max(retry ?? reset ?? Date.now.addingTimeInterval(60), .now.addingTimeInterval(1))
            blockedUntil = date
            throw GitHubError.rateLimited(date)
        }
        switch http.statusCode {
        case 401: throw GitHubError.unauthorized
        case 403: throw GitHubError.forbidden
        case 404: throw GitHubError.notFound
        default: throw GitHubError.server(http.statusCode)
        }
    }

    private func get<T: Decodable & Sendable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        var request = try request(path, query: query)
        let url = request.url!
        let cached = cache[url]
        if let cached { request.setValue(cached.etag, forHTTPHeaderField: "If-None-Match") }
        let (data, http) = try await send(request)
        if http.statusCode == 304 {
            guard let value = cached?.value as? T else { throw GitHubError.invalidResponse }
            cache[url]?.lastUsed = .now
            return value
        }
        guard let value = try? Self.decoder.decode(T.self, from: data) else { throw GitHubError.invalidResponse }
        if let etag = http.value(forHTTPHeaderField: "ETag") {
            cache[url] = CacheEntry(value: value, etag: etag, lastUsed: .now)
            if cache.count > Self.cacheLimit, let oldest = cache.min(by: { $0.value.lastUsed < $1.value.lastUsed })?.key {
                cache.removeValue(forKey: oldest)
            }
        }
        return value
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(value, strategy: .iso8601) { return date }
            return try Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        }
        return decoder
    }()

    private struct WorkflowsResponse: Decodable { let workflows: [WorkflowInfo] }
    private struct RunsResponse: Decodable {
        let workflowRuns: [WorkflowRun]
        enum CodingKeys: String, CodingKey { case workflowRuns = "workflow_runs" }
    }
    private struct UsageResponse: Decodable { let usageItems: [UsageItem] }
    private struct JobsResponse: Decodable { let jobs: [WorkflowJob] }
}
