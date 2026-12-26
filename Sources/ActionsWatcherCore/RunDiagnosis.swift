import Foundation

public enum FailureCause: String, Codable, Sendable {
    case failure, timeout, billing, cancelled

    public static func from(annotations: [CheckAnnotation]) -> FailureCause? {
        let text = annotations.compactMap(\.message).joined(separator: "\n").lowercased()
        if text.contains("spending limit") || text.contains("account payments have failed") || text.contains("billing issue") { return .billing }
        if text.contains("exceeded the maximum execution time") { return .timeout }
        return nil
    }
}

/// Why a run ended badly. The excerpt can hold private data, so it stays in memory.
public struct RunDiagnosis: Sendable {
    public let cause: FailureCause
    public let jobName: String?
    public let jobURL: URL?
    public let stepName: String?
    public let excerpt: LogExcerpt?
    /// Jobs that only failed because the first one did, such as a final gate.
    public let otherFailedJobs: [String]

    public init(cause: FailureCause, jobName: String? = nil, jobURL: URL? = nil, stepName: String? = nil,
                excerpt: LogExcerpt? = nil, otherFailedJobs: [String] = []) {
        self.cause = cause; self.jobName = jobName; self.jobURL = jobURL; self.stepName = stepName
        self.excerpt = excerpt; self.otherFailedJobs = otherFailedJobs
    }

    public var headline: String {
        switch cause {
        case .billing: "GitHub no inició los jobs por un problema de pagos o límite de gasto."
        case .timeout: "\(jobName ?? "Un job") superó su tiempo máximo y GitHub lo detuvo."
        case .cancelled: "La ejecución se canceló."
        case .failure:
            excerpt?.headline ?? stepName.map { "Falló el paso «\($0)»." } ?? jobName.map { "Falló \($0)." } ?? "La ejecución falló."
        }
    }

    public static func investigate(_ record: RunRecord, using api: some GitHubAPI) async throws -> RunDiagnosis {
        let jobs = try await api.jobs(repository: record.repository, runID: record.run.id, attempt: record.run.attempt)
        let failed = jobs.filter { $0.state == .failure }.sorted(by: endedFirst)
        let cancelled = jobs.filter { $0.state == .cancelled }.sorted(by: endedFirst)
        // A job that ran out of time ends as cancelled, and a gate job can fail right after it.
        for job in (cancelled + failed.filter { ($0.steps ?? []).isEmpty }).prefix(4) {
            let annotations = (try await optional { try await api.annotations(repository: record.repository, jobID: job.id) }) ?? []
            guard let cause = FailureCause.from(annotations: annotations) else { continue }
            return RunDiagnosis(cause: cause, jobName: job.name, jobURL: job.htmlURL,
                stepName: job.steps?.first { $0.state == .cancelled }?.compactName,
                otherFailedJobs: failed.filter { $0.id != job.id }.map(\.name))
        }
        guard let primary = failed.first(where: { $0.steps?.contains { $0.state == .failure } == true }) ?? failed.first else {
            return RunDiagnosis(cause: record.run.state == .cancelled ? .cancelled : .failure)
        }
        let step = primary.steps?.first { $0.state == .failure }
        var excerpt: LogExcerpt?
        if let step, let log = (try await optional {
            try await api.stepLog(repository: record.repository, jobID: primary.id, step: step.number)
        }) ?? nil { excerpt = .extract(from: log) }
        return RunDiagnosis(cause: .failure, jobName: primary.name, jobURL: primary.htmlURL, stepName: step?.compactName,
            excerpt: excerpt, otherFailedJobs: failed.filter { $0.id != primary.id }.map(\.name))
    }

    private static func endedFirst(_ lhs: WorkflowJob, _ rhs: WorkflowJob) -> Bool {
        (lhs.completedAt ?? .distantFuture, lhs.id) < (rhs.completedAt ?? .distantFuture, rhs.id)
    }

    /// A token may lack one permission. That costs detail, not the whole diagnosis.
    private static func optional<T: Sendable>(_ work: () async throws -> T) async throws -> T? {
        do { return try await work() }
        catch GitHubError.forbidden { return nil }
        catch GitHubError.notFound { return nil }
    }
}
