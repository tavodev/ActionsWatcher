import Foundation

/// One change on its way from a pull request to where it is used.
public struct ReleaseTrain: Identifiable, Sendable {
    public enum StageKind: String, Sendable { case checks, merge, mainChecks, staging, production }
    public enum StageState: Sendable { case pending, active, done, failed, yourTurn }
    public enum Phase: String, Sendable {
        case waiting, validating, readyToMerge, conflicts, readyToDeploy, deploying, live, broken
    }
    public struct Stage: Identifiable, Sendable {
        public let kind: StageKind
        public let state: StageState
        public let run: WorkflowRun?
        public var id: String { kind.rawValue }
        public init(kind: StageKind, state: StageState, run: WorkflowRun? = nil) { self.kind = kind; self.state = state; self.run = run }
    }

    public let repository: String
    public let pull: PullRequest
    /// True when the change targets the default branch, the one that reaches production.
    public let isRelease: Bool
    public let stages: [Stage]
    public let phase: Phase
    public let since: Date?
    /// Where the owner starts a production deploy.
    public let deployURL: URL?

    public var id: String { "\(repository)#\(pull.number)" }
    /// Changes with each new commit and phase, so a dismissal never hides the next turn.
    public var key: String { "train/\(id)/\(pull.mergeCommitOrHead)/\(phase.rawValue)" }
    public var isYourTurn: Bool { phase == .readyToMerge || phase == .readyToDeploy || phase == .conflicts }
    public var runIDs: Set<Int> { Set(stages.compactMap(\.run?.id)) }

    public init(repository: String, pull: PullRequest, isRelease: Bool, stages: [Stage], phase: Phase, since: Date? = nil,
                deployURL: URL? = nil) {
        self.deployURL = deployURL
        self.repository = repository; self.pull = pull; self.isRelease = isRelease
        self.stages = stages; self.phase = phase; self.since = since
    }
}

extension PullRequest {
    var mergeCommitOrHead: String { mergedAt == nil ? head.sha : mergeCommitSHA ?? head.sha }
}

public enum ReleaseTrainBuilder {
    static let openLifetime: TimeInterval = 7 * 86_400
    static let readyLifetime: TimeInterval = 14 * 86_400
    static let liveLifetime: TimeInterval = 6 * 3600
    /// Time GitHub may need to create the runs that a push or merge triggers.
    static let settle: TimeInterval = 120

    public static func build(repository: String, pulls: [PullRequest], runs: [WorkflowRun], workflows: [WorkflowInfo],
                             defaultBranch: String, causes: [String: FailureCause] = [:], now: Date = .now) -> [ReleaseTrain] {
        let context = Context(repository: repository, runs: runs, defaultBranch: defaultBranch, causes: causes, now: now,
            production: workflows.first { $0.role == .production && $0.state != "disabled_manually" },
            hasChecks: workflows.contains { $0.role == .check })
        let open = pulls.filter { $0.isOpen && now.timeIntervalSince($0.updatedAt) < openLifetime }.prefix(6)
        // Deploying the newest merge also ships the previous ones, so only that release is tracked.
        let release = pulls.filter { $0.mergedAt != nil && $0.base.ref == defaultBranch }
            .max { $0.mergedAt! < $1.mergedAt! }
        let merged = pulls.filter { $0.mergedAt != nil && $0.base.ref != defaultBranch }
            .filter { now.timeIntervalSince($0.mergedAt!) < 3600 }
        return open.compactMap(context.open) + [release].compactMap { $0 }.compactMap(context.release) + merged.compactMap(context.staging)
    }

    private struct Context {
        let repository: String
        let runs: [WorkflowRun]
        let defaultBranch: String
        let causes: [String: FailureCause]
        let now: Date
        let production: WorkflowInfo?
        let hasChecks: Bool
        var hasProduction: Bool { production != nil }
        var deployURL: URL? {
            guard let file = production?.path.split(separator: "/").last else { return nil }
            return URL(string: "https://github.com/\(repository)/actions/workflows/\(file)")
        }

        func open(_ pull: PullRequest) -> ReleaseTrain? {
            let isRelease = pull.base.ref == defaultBranch
            let checks = stage(.checks, runs.filter { $0.headSHA == pull.head.sha && $0.role == .check })
            let staging = stage(.staging, runs.filter { $0.headSHA == pull.head.sha && $0.role == .staging })
            var phase: ReleaseTrain.Phase
            switch checks.state {
            case .failed: phase = .broken
            case .active: phase = .validating
            case .done where pull.isDraft: phase = .waiting
            case .done: phase = pull.mergeable == false ? .conflicts : .readyToMerge
            default: phase = !hasChecks && !pull.isDraft ? .readyToMerge : .waiting
            }
            // Staging runs on the same commit as a release, so a release waits for it.
            if isRelease, phase == .readyToMerge || phase == .conflicts || phase == .validating {
                if staging.state == .failed { phase = .broken } else if staging.state == .active { phase = .validating }
            }
            let turn = phase == .readyToMerge || phase == .conflicts
            var stages = [checks]
            if isRelease, staging.run != nil { stages.append(staging) }
            stages.append(.init(kind: .merge, state: turn ? .yourTurn : .pending))
            if isRelease, hasProduction { stages.append(.init(kind: .production, state: .pending)) }
            return ReleaseTrain(repository: repository, pull: pull, isRelease: isRelease, stages: stages, phase: phase,
                since: turn ? checks.run?.updatedAt : checks.run?.startedAt)
        }

        func release(_ pull: PullRequest) -> ReleaseTrain? {
            guard hasProduction, let merged = pull.mergedAt, now.timeIntervalSince(merged) < readyLifetime else { return nil }
            let onMain = runs.filter { $0.headSHA == pull.mergeCommitSHA }
            let checks = stage(.mainChecks, onMain.filter { $0.role == .check })
            let deploy = stage(.production, runs.filter {
                $0.role == .production && ($0.headSHA == pull.mergeCommitSHA || $0.createdAt > merged)
            })
            var production = deploy.state
            let phase: ReleaseTrain.Phase, since: Date?
            switch deploy.state {
            case .done:
                phase = .live; since = deploy.run?.updatedAt
                if let since, now.timeIntervalSince(since) > liveLifetime { return nil }
            case .active: phase = .deploying; since = deploy.run?.startedAt
            case .failed: phase = .broken; since = deploy.run?.updatedAt
            default:
                switch checks.state {
                case .failed: phase = .broken; since = checks.run?.updatedAt
                case .active: phase = .validating; since = checks.run?.startedAt
                case .pending where hasChecks && now.timeIntervalSince(merged) < settle: phase = .validating; since = merged
                default: phase = .readyToDeploy; since = checks.run?.updatedAt ?? merged; production = .yourTurn
                }
            }
            var stages = [ReleaseTrain.Stage(kind: .merge, state: .done)]
            if checks.run != nil || phase == .validating { stages.append(checks) }
            stages.append(.init(kind: .production, state: production, run: deploy.run))
            return ReleaseTrain(repository: repository, pull: pull, isRelease: true, stages: stages, phase: phase, since: since,
                deployURL: deployURL)
        }

        /// A change merged into an integration branch, shown only while staging is being updated.
        func staging(_ pull: PullRequest) -> ReleaseTrain? {
            let deploy = stage(.staging, runs.filter { $0.headSHA == pull.mergeCommitSHA && $0.role == .staging })
            guard deploy.state == .active else { return nil }
            return ReleaseTrain(repository: repository, pull: pull, isRelease: false,
                stages: [.init(kind: .merge, state: .done), deploy], phase: .deploying, since: deploy.run?.startedAt)
        }

        /// Joins the latest meaningful run of each workflow into one stage.
        private func stage(_ kind: ReleaseTrain.StageKind, _ candidates: [WorkflowRun]) -> ReleaseTrain.Stage {
            let latest = Dictionary(grouping: candidates) { $0.workflowID.map(String.init) ?? $0.workflowName }.values.compactMap { group in
                group.sorted(by: AttentionRules.newer).first { $0.state != .neutral && ($0.state != .cancelled || isFailure($0)) }
            }
            if let run = latest.first(where: isFailure) { return .init(kind: kind, state: .failed, run: run) }
            if let run = latest.first(where: \.state.isActive) { return .init(kind: kind, state: .active, run: run) }
            if let run = latest.max(by: { $0.updatedAt < $1.updatedAt }) { return .init(kind: kind, state: .done, run: run) }
            return .init(kind: kind, state: .pending)
        }

        private func isFailure(_ run: WorkflowRun) -> Bool {
            AttentionRules.cause(of: RunRecord(repository: repository, run: run), causes) != nil
        }
    }
}
