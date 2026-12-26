import Foundation

/// Something that is broken now and has no newer good result.
public struct AttentionItem: Identifiable, Sendable {
    public let key: String
    public let cause: FailureCause
    public let record: RunRecord
    /// More than one only for a billing block, which stops every run at once.
    public let count: Int
    /// A newer attempt is already running.
    public let isRetrying: Bool
    public var id: String { key }

    public init(key: String, cause: FailureCause, record: RunRecord, count: Int = 1, isRetrying: Bool = false) {
        self.key = key; self.cause = cause; self.record = record; self.count = count; self.isRetrying = isRetrying
    }
}

public enum AttentionRules {
    /// Old failures on side branches are abandoned work, not something to act on.
    static let sideBranchLifetime: TimeInterval = 14 * 86_400

    /// The latest failed run of each workflow and branch that no later result replaced.
    /// Cancelled and skipped runs prove nothing, so they never hide an earlier failure.
    public static func openFailures(_ records: [RunRecord], causes: [String: FailureCause]) -> [AttentionItem] {
        let groups = Dictionary(grouping: records, by: group)
        return groups.values.compactMap { group -> AttentionItem? in
            let newestFirst = group.sorted { newer($0.run, $1.run) }
            guard let index = newestFirst.firstIndex(where: { $0.run.state == .success || cause(of: $0, causes) != nil }),
                  let cause = cause(of: newestFirst[index], causes) else { return nil }
            let record = newestFirst[index]
            return AttentionItem(key: record.key, cause: cause, record: record,
                isRetrying: newestFirst[..<index].contains(where: \.run.state.isActive))
        }.sorted { newer($0.record.run, $1.record.run) }
    }

    /// Cancelled runs that are the latest word of their group and may hide a timeout.
    public static func uninvestigated(_ records: [RunRecord], causes: [String: FailureCause], now: Date) -> [RunRecord] {
        Dictionary(grouping: records, by: group).values.flatMap { group in
            group.sorted { newer($0.run, $1.run) }.prefix { $0.run.state != .success && $0.run.state != .failure }
                .filter { $0.run.state == .cancelled && causes[$0.key] == nil && now.timeIntervalSince($0.run.createdAt) < sideBranchLifetime }
        }
    }

    public static func cause(of record: RunRecord, _ causes: [String: FailureCause]) -> FailureCause? {
        switch record.run.state {
        case .failure: record.run.conclusion == "timed_out" ? .timeout : causes[record.key] ?? .failure
        case .cancelled: causes[record.key] == .timeout ? .timeout : nil
        default: nil
        }
    }

    /// Whether anyone still cares about the branch. Nil means GitHub has to be asked if the branch exists.
    public static func isRelevant(_ record: RunRecord, defaultBranch: String?, pulls: [PullRequest], now: Date) -> Bool? {
        let run = record.run
        guard run.role != .automation else { return false }
        guard let branch = run.headBranch, branch != defaultBranch, !run.role.isDeploy else { return true }
        guard now.timeIntervalSince(run.createdAt) < sideBranchLifetime else { return false }
        let related = pulls.filter { $0.head.ref == branch }
        if related.contains(where: \.isOpen) { return true }
        if run.event.hasPrefix("pull_request"), related.contains(where: { ($0.closedAt ?? .distantPast) > run.createdAt }) { return false }
        return nil
    }

    /// Folds a billing block into one item and drops it once GitHub starts jobs again.
    public static func foldBilling(_ items: [AttentionItem], records: [RunRecord]) -> [AttentionItem] {
        let billing = items.filter { $0.cause == .billing }
        let others = items.filter { $0.cause != .billing }
        let blocks = Dictionary(grouping: billing) { owner($0.record.repository) }.compactMap { owner, group -> AttentionItem? in
            guard let latest = group.max(by: { $0.record.run.createdAt < $1.record.run.createdAt }) else { return nil }
            let recovered = records.contains {
                Self.owner($0.repository) == owner && $0.run.state == .success && $0.run.role != .automation
                    && $0.run.createdAt > latest.record.run.createdAt
            }
            return recovered ? nil : AttentionItem(key: "billing/\(latest.key)", cause: .billing, record: latest.record, count: group.count)
        }
        return blocks + others
    }

    public static func owner(_ repository: String) -> String { String(repository.prefix { $0 != "/" }) }

    private static func group(_ record: RunRecord) -> String {
        "\(record.repository)/\(record.run.workflowID.map(String.init) ?? record.run.workflowName)/\(record.run.headBranch ?? "")"
    }

    static func newer(_ lhs: WorkflowRun, _ rhs: WorkflowRun) -> Bool {
        lhs.createdAt == rhs.createdAt ? lhs.id > rhs.id : lhs.createdAt > rhs.createdAt
    }
}
