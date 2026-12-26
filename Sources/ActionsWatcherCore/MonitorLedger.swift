import Foundation

/// What the app must remember between launches so that silence can be trusted.
public struct MonitorLedger: Codable, Sendable {
    /// When each repository was first observed. Anything that started before is history, not news.
    public var baselines: [String: Date] = [:]
    /// Finished attempts already processed, newest first.
    public var seen: [String: [String]] = [:]
    /// Attempts seen in progress and still waiting for a result.
    public var pending: [String: [String]] = [:]
    /// Failures without a newer result, kept even after leaving the list GitHub returns.
    public var unresolved: [RunRecord] = []
    /// Why an attempt ended, once investigated.
    public var causes: [String: FailureCause] = [:]
    public var dismissed: [String: Date] = [:]
    public var announced: [String: Date] = [:]
    public var lastBillingAlert: Date?

    private static let seenLimit = 600

    public init() {}

    /// Returns attempts that finished since the last observation, including those never seen active.
    public mutating func completions(repository: String, runs: [WorkflowRun], now: Date) -> [RunRecord] {
        let records = runs.map { RunRecord(repository: repository, run: $0) }
        let finished = records.filter { !$0.run.state.isActive }
        guard let baseline = baselines[repository] else {
            baselines[repository] = now
            seen[repository] = finished.map(\.key)
            pending[repository] = records.filter(\.run.state.isActive).map(\.key)
            return []
        }
        let known = Set(seen[repository] ?? []), waiting = Set(pending[repository] ?? [])
        let fresh = finished.filter { !known.contains($0.key) }
        let news = fresh.filter { waiting.contains($0.key) || $0.run.startedAt > baseline }
        seen[repository] = Array((fresh.map(\.key) + (seen[repository] ?? [])).prefix(Self.seenLimit))
        // A lagging response can report a finished attempt as active again.
        let done = known.union(fresh.map(\.key))
        pending[repository] = records.filter { $0.run.state.isActive && !done.contains($0.key) }.map(\.key)
        return news
    }

    /// True only the first time a key is announced.
    public mutating func announce(_ key: String, now: Date) -> Bool {
        guard announced[key] == nil else { return false }
        announced[key] = now
        return true
    }

    public mutating func forget(repository: String) {
        baselines.removeValue(forKey: repository); seen.removeValue(forKey: repository); pending.removeValue(forKey: repository)
        unresolved.removeAll { $0.repository == repository }
    }

    public mutating func prune(now: Date) {
        let limit = now.addingTimeInterval(-60 * 86_400)
        dismissed = dismissed.filter { $0.value > limit }
        announced = announced.filter { $0.value > limit }
        if causes.count > 1000 {
            let known = Set(seen.values.flatMap { $0 } + unresolved.map(\.key))
            causes = causes.filter { known.contains($0.key) }
        }
    }
}

public protocol LedgerStorage: Sendable {
    func load() -> MonitorLedger?
    func save(_ ledger: MonitorLedger)
    func delete()
}

/// A private file: it holds run titles and branch names, never logs or tokens.
public struct FileLedgerStorage: LedgerStorage {
    private let url: URL
    public init(url: URL) { self.url = url }

    public func load() -> MonitorLedger? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(MonitorLedger.self, from: data)
    }

    public func save(_ ledger: MonitorLedger) {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        let manager = FileManager.default
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try? data.write(to: url, options: .atomic)
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func delete() { try? FileManager.default.removeItem(at: url) }
}
