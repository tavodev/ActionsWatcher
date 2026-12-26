import Foundation

public enum MonitorConnection: Sendable, Equatable {
    case connected
    /// Temporary trouble: the engine keeps trying by itself.
    case offline(String)
    /// The session is no longer valid and only the user can fix it.
    case signedOut(String)
}

public enum MonitorEvent: Sendable {
    case failure(AttentionItem, RunDiagnosis?)
    case billing(AttentionItem)
    case yourTurn(ReleaseTrain)
    case live(RunRecord, title: String)
    case success(RunRecord)
}

public struct MonitorSnapshot: Sendable {
    public var connection: MonitorConnection = .connected
    public var login: String?
    public var records: [RunRecord] = []
    public var repositoryErrors: [String: String] = [:]
    public var attention: [AttentionItem] = []
    /// Still broken, but hidden by the owner.
    public var dismissedFailures: [AttentionItem] = []
    public var diagnoses: [String: RunDiagnosis] = [:]
    public var trains: [ReleaseTrain] = []
    public var dismissedTrains: [ReleaseTrain] = []
    public var lastUpdated: Date?
    public var nextRetry: Date?
    public var events: [MonitorEvent] = []
    public init() {}
}

/// Owns the session, the polling state and the rules. The interface only shows its snapshots.
public actor MonitorEngine {
    public typealias TokenSource = @Sendable (_ login: String?) async throws -> String

    private struct RepositoryState {
        var runs: [WorkflowRun] = []
        var pulls: [PullRequest] = []
        var workflows: [WorkflowInfo] = []
        var defaultBranch: String?
        var error: String?
        var pullsDenied = false
        var loaded = false
    }

    private struct Fetched: Sendable {
        var runs: [WorkflowRun]
        var pulls: [PullRequest]?
        var pullsDenied = false
        var workflows: [WorkflowInfo]?
        var defaultBranch: String?
    }

    /// Cycles between full sweeps: old active runs, workflow list and branches that may be gone.
    private static let sweepEvery = 10
    private static let maximumWait: TimeInterval = 300

    private let tokenSource: TokenSource
    private let makeClient: @Sendable (String) -> any GitHubAPI
    private let storage: any LedgerStorage
    private let clock: @Sendable () -> Date
    private var client: (any GitHubAPI)?
    private var login: String?
    private var ledger: MonitorLedger
    private var states: [String: RepositoryState] = [:]
    private var diagnoses: [String: RunDiagnosis] = [:]
    private var branchExists: [String: Bool] = [:]
    private var connection: MonitorConnection = .connected
    private var cycleCount = 0
    private var failures = 0
    private var softRetry: Date?
    private var rateLimit: Date?
    private var lastUpdated: Date?

    public init(login: String?, storage: any LedgerStorage, tokenSource: @escaping TokenSource,
                makeClient: @escaping @Sendable (String) -> any GitHubAPI = { GitHubClient(token: $0) },
                clock: @escaping @Sendable () -> Date = { .now }) {
        self.login = login; self.storage = storage; self.tokenSource = tokenSource
        self.makeClient = makeClient; self.clock = clock
        ledger = storage.load() ?? MonitorLedger()
    }

    /// Interactive sign-in: validates the credential and returns what the repository picker needs.
    public func signIn() async throws -> (login: String, repositories: [Repository]) {
        let api = makeClient(try await tokenSource(login))
        let account = try await api.user(), repositories = try await api.repositories(page: 1)
        client = api; login = account.login; connection = .connected
        return (account.login, repositories)
    }

    /// The current client, connecting on demand.
    public func api() async throws -> any GitHubAPI {
        if let client { return client }
        let api = makeClient(try await tokenSource(login))
        // Pin the account on the first connection, so switching accounts elsewhere does not change it here.
        if login == nil { login = try await api.user().login }
        client = api
        return api
    }

    /// Runs one polling cycle. `force` skips the wait after an ordinary error, never a GitHub limit.
    public func cycle(repositories: Set<String>, force: Bool = false, interval: TimeInterval = 30) async -> MonitorSnapshot {
        forgetRemoved(keeping: repositories)
        guard !repositories.isEmpty else { return snapshot() }
        let start = clock()
        if let rateLimit, rateLimit > start { return snapshot() }
        if !force, let softRetry, softRetry > start { return snapshot() }

        let sweep = cycleCount % Self.sweepEvery == 0
        var results: [String: Result<Fetched, any Error>]
        do { results = await fetchAll(repositories, sweep: sweep, using: try await api()) }
        catch { return connectionFailed(error, interval: interval) }

        // gh can rotate its token. Read it once more before deciding that the session ended.
        if results.values.contains(where: { $0.isUnauthorized }) {
            client = nil
            do { results = await fetchAll(repositories, sweep: sweep, using: try await api()) }
            catch { return connectionFailed(error, interval: interval) }
            if results.values.contains(where: { $0.isUnauthorized }) {
                client = nil
                return connectionFailed(GitHubError.unauthorized, interval: interval)
            }
        }
        cycleCount += 1
        if sweep { branchExists = [:] }

        rateLimit = nil
        var completed: [RunRecord] = [], fresh: Set<String> = [], succeeded = false, lastError: (any Error)?
        for (repository, result) in results.sorted(by: { $0.key < $1.key }) {
            var state = states[repository] ?? RepositoryState()
            switch result {
            case .success(let fetched):
                succeeded = true
                state.runs = fetched.runs; state.error = nil; state.loaded = true
                state.pulls = fetched.pulls ?? state.pulls; state.pullsDenied = fetched.pullsDenied
                state.workflows = fetched.workflows ?? state.workflows
                state.defaultBranch = fetched.defaultBranch ?? state.defaultBranch
                if ledger.baselines[repository] == nil { fresh.insert(repository) }
                completed += ledger.completions(repository: repository, runs: fetched.runs, now: start)
            case .failure(let error):
                state.error = error.localizedDescription; lastError = error
                if case GitHubError.rateLimited(let date) = error { rateLimit = max(rateLimit ?? date, date) }
            }
            states[repository] = state
        }
        if succeeded {
            connection = .connected; lastUpdated = start; failures = 0; softRetry = nil
        } else if let lastError { noteFailure(lastError, interval: interval) }

        if rateLimit == nil, let client { await investigate(completed: completed, using: client) }
        var result = snapshot()
        result.events = events(completed: completed, in: result, newRepositories: fresh, now: start)
        ledger.prune(now: start)
        storage.save(ledger)
        return result
    }

    public func dismiss(_ key: String) -> MonitorSnapshot {
        ledger.dismissed[key] = clock(); storage.save(ledger)
        return snapshot()
    }

    /// Undoes a dismissal.
    public func restore(_ key: String) -> MonitorSnapshot {
        ledger.dismissed.removeValue(forKey: key); storage.save(ledger)
        return snapshot()
    }

    public func reset() { ledger = MonitorLedger(); states = [:]; diagnoses = [:]; storage.delete() }

    /// Full diagnosis for the detail view, reusing what the monitor already read.
    public func diagnosis(for record: RunRecord) async throws -> RunDiagnosis {
        if let known = diagnoses[record.key] { return known }
        let result = try await RunDiagnosis.investigate(record, using: try await api())
        remember(result, for: record)
        return result
    }

    // MARK: - Fetching

    private func fetchAll(_ repositories: Set<String>, sweep: Bool, using api: any GitHubAPI) async -> [String: Result<Fetched, any Error>] {
        let ordered = repositories.sorted()
        var results: [String: Result<Fetched, any Error>] = [:]
        // At most three repositories at once, as GitHub recommends keeping concurrency low.
        await withTaskGroup(of: (String, Result<Fetched, any Error>).self) { group in
            var pending = ordered.makeIterator()
            func next() -> Bool {
                guard let repository = pending.next() else { return false }
                let state = states[repository] ?? RepositoryState()
                let carried = ledger.unresolved.filter { $0.repository == repository }.map(\.run)
                group.addTask {
                    do { return (repository, .success(try await Self.fetch(repository, state: state, carried: carried, sweep: sweep, using: api))) }
                    catch { return (repository, .failure(error)) }
                }
                return true
            }
            for _ in 0..<3 { _ = next() }
            while let (repository, result) = await group.next() { results[repository] = result; _ = next() }
        }
        return results
    }

    private static func fetch(_ repository: String, state: RepositoryState, carried: [WorkflowRun], sweep: Bool,
                              using api: any GitHubAPI) async throws -> Fetched {
        let refresh = sweep || !state.loaded
        // A failure can leave the list before anyone fixes it. Follow it by ID until a newer result replaces it.
        let tracked = state.runs + (refresh ? carried.map(\.asActive) : [])
        var fetched = Fetched(runs: try await api.runs(repository: repository, tracking: tracked, sweep: refresh))
        if !refresh {
            let present = Set(fetched.runs.map(\.id))
            fetched.runs += carried.filter { !present.contains($0.id) }
        }
        // Everything below adds context. Losing it must not hide the state of the runs.
        if !state.pullsDenied || refresh {
            do { fetched.pulls = try await api.pulls(repository: repository) }
            catch GitHubError.forbidden { fetched.pulls = []; fetched.pullsDenied = true }
            catch GitHubError.notFound { fetched.pulls = []; fetched.pullsDenied = true }
            catch { fetched.pulls = nil }
        } else { fetched.pullsDenied = true }
        if refresh || state.workflows.isEmpty { fetched.workflows = try? await api.workflows(repository: repository) }
        if refresh || state.defaultBranch == nil { fetched.defaultBranch = try? await api.repository(repository).defaultBranch }
        // GitHub does not say in the list whether a change conflicts, so ask only when it looks ready.
        if let pulls = fetched.pulls, let branch = fetched.defaultBranch ?? state.defaultBranch {
            let ready = Set(ReleaseTrainBuilder.build(repository: repository, pulls: pulls, runs: fetched.runs,
                workflows: fetched.workflows ?? state.workflows, defaultBranch: branch)
                .filter { $0.phase == .readyToMerge && $0.isRelease }.map(\.pull.number))
            if !ready.isEmpty {
                var detailed: [PullRequest] = []
                for pull in pulls {
                    let detail = ready.contains(pull.number) ? try? await api.pull(repository: repository, number: pull.number) : nil
                    detailed.append(detail ?? pull)
                }
                fetched.pulls = detailed
            }
        }
        return fetched
    }

    // MARK: - Understanding failures

    private func investigate(completed: [RunRecord], using api: any GitHubAPI) async {
        let now = clock(), records = allRecords
        // Cancelled runs first: only GitHub's note tells a timeout from a replaced run.
        var targets = AttentionRules.uninvestigated(records, causes: ledger.causes, now: now)
        targets += completed.filter { $0.run.state == .cancelled && ledger.causes[$0.key] == nil }
        await diagnose(targets, limit: 8, using: api)
        await checkBranches(using: api)
        await diagnose(currentFailures().map(\.record), limit: 8, using: api)
    }

    private func diagnose(_ records: [RunRecord], limit: Int, using api: any GitHubAPI) async {
        var visited: Set<String> = []
        for record in records where diagnoses[record.key] == nil && visited.insert(record.key).inserted {
            guard visited.count <= limit else { return }
            do { remember(try await RunDiagnosis.investigate(record, using: api), for: record) }
            catch GitHubError.rateLimited(let date) { rateLimit = date; return }
            catch { continue }
        }
    }

    private func remember(_ diagnosis: RunDiagnosis, for record: RunRecord) {
        ledger.causes[record.key] = diagnosis.cause
        if diagnosis.cause != .cancelled { diagnoses[record.key] = diagnosis }
    }

    private func checkBranches(using api: any GitHubAPI) async {
        for item in AttentionRules.openFailures(allRecords, causes: ledger.causes) {
            guard relevance(item.record) == nil, let branch = item.record.run.headBranch else { continue }
            let key = "\(item.record.repository)/\(branch)"
            // An unknown answer keeps the failure visible.
            if branchExists[key] == nil { branchExists[key] = (try? await api.refExists(repository: item.record.repository, name: branch)) }
        }
    }

    private func relevance(_ record: RunRecord) -> Bool? {
        let state = states[record.repository]
        return AttentionRules.isRelevant(record, defaultBranch: state?.defaultBranch, pulls: state?.pulls ?? [], now: clock())
    }

    private func currentFailures() -> [AttentionItem] {
        AttentionRules.openFailures(allRecords, causes: ledger.causes).filter { item in
            relevance(item.record) ?? branchExists["\(item.record.repository)/\(item.record.run.headBranch ?? "")"] ?? true
        }
    }

    // MARK: - Output

    private var allRecords: [RunRecord] {
        states.flatMap { repository, state in state.runs.map { RunRecord(repository: repository, run: $0) } }
    }

    private func snapshot() -> MonitorSnapshot {
        let now = clock(), records = allRecords
        let failures = currentFailures()
        // Remember unresolved failures of loaded repositories; the rest keep what was known.
        ledger.unresolved = failures.map(\.record) + ledger.unresolved.filter { states[$0.repository]?.loaded != true }
        var result = MonitorSnapshot()
        result.connection = connection; result.login = login
        result.records = RunOrdering.sorted(records)
        result.repositoryErrors = states.compactMapValues(\.error)
        let open = AttentionRules.foldBilling(failures, records: records)
        result.attention = open.filter { ledger.dismissed[$0.key] == nil }
        result.dismissedFailures = open.filter { ledger.dismissed[$0.key] != nil }
        let keys = Set(records.map(\.key))
        diagnoses = diagnoses.filter { keys.contains($0.key) }
        result.diagnoses = diagnoses
        let trains = states.sorted { $0.key < $1.key }.flatMap { repository, state in
            state.defaultBranch.map {
                ReleaseTrainBuilder.build(repository: repository, pulls: state.pulls, runs: state.runs, workflows: state.workflows,
                    defaultBranch: $0, causes: ledger.causes, now: now)
            } ?? []
        }
        result.trains = trains.filter { ledger.dismissed[$0.key] == nil }
        result.dismissedTrains = trains.filter { ledger.dismissed[$0.key] != nil }
        result.lastUpdated = lastUpdated
        result.nextRetry = [rateLimit, softRetry].compactMap { $0 }.filter { $0 > now }.max()
        return result
    }

    private func events(completed: [RunRecord], in snapshot: MonitorSnapshot, newRepositories: Set<String>, now: Date) -> [MonitorEvent] {
        var events: [MonitorEvent] = []
        let finished = Set(completed.map(\.key))
        if completed.contains(where: { ledger.causes[$0.key] == .billing }), let block = snapshot.attention.first(where: { $0.cause == .billing }),
           now.timeIntervalSince(ledger.lastBillingAlert ?? .distantPast) > 12 * 3600 {
            ledger.lastBillingAlert = now
            events.append(.billing(block))
        }
        for item in snapshot.attention where item.cause != .billing && finished.contains(item.key) && !item.isRetrying {
            events.append(.failure(item, diagnoses[item.key]))
        }
        for train in snapshot.trains where train.isRelease && train.isYourTurn {
            // Turns that were already waiting when the repository was added are shown, not announced.
            if ledger.announce(train.key, now: now), !newRepositories.contains(train.repository) { events.append(.yourTurn(train)) }
        }
        for record in completed where record.run.state == .success && record.run.role != .automation {
            if record.run.role == .production {
                let train = snapshot.trains.first { $0.repository == record.repository && $0.runIDs.contains(record.run.id) }
                events.append(.live(record, title: train?.pull.title ?? record.run.title))
            } else { events.append(.success(record)) }
        }
        return events
    }

    // MARK: - Trouble

    private func connectionFailed(_ error: any Error, interval: TimeInterval) -> MonitorSnapshot {
        noteFailure(error, interval: interval)
        return snapshot()
    }

    private func noteFailure(_ error: any Error, interval: TimeInterval) {
        if case GitHubError.rateLimited(let date) = error { rateLimit = date }
        failures += 1
        softRetry = clock().addingTimeInterval(Self.wait(after: failures, interval: interval))
        let needsUser = error as? GitHubError == .unauthorized || (error as? any SessionEndingError)?.endsSession == true
        connection = needsUser ? .signedOut(error.localizedDescription) : .offline(error.localizedDescription)
    }

    static func wait(after failures: Int, interval: TimeInterval) -> TimeInterval {
        min(maximumWait, interval * pow(2, Double(min(max(failures, 1), 5) - 1)))
    }

    private func forgetRemoved(keeping repositories: Set<String>) {
        for repository in Set(states.keys).union(ledger.baselines.keys).subtracting(repositories) {
            states.removeValue(forKey: repository); ledger.forget(repository: repository)
        }
    }
}

/// Lets the credential layer say whether an error can fix itself.
public protocol SessionEndingError: Error { var endsSession: Bool { get } }

private extension Result {
    var isUnauthorized: Bool {
        if case .failure(let error) = self { return error as? GitHubError == .unauthorized }
        return false
    }
}

private extension WorkflowRun {
    /// Makes the client resolve this run by ID.
    var asActive: WorkflowRun {
        WorkflowRun(id: id, name: workflowName, title: title, branch: headBranch ?? "", status: "in_progress", date: createdAt)
    }
}
