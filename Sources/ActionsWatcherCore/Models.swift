import Foundation

public struct GitHubUser: Codable, Sendable {
    public let login: String
    /// Only present when the token can read the account's billing plan.
    public let plan: Plan?

    public struct Plan: Codable, Sendable { public let name: String }
}

public struct Repository: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let fullName: String
    public let isPrivate: Bool
    public let archived: Bool
    public let defaultBranch: String?

    enum CodingKeys: String, CodingKey {
        case id, name, archived
        case defaultBranch = "default_branch"
        case fullName = "full_name"
        case isPrivate = "private"
    }

    public init(id: Int, fullName: String, isPrivate: Bool = false, archived: Bool = false, defaultBranch: String? = nil) {
        self.id = id
        self.defaultBranch = defaultBranch
        self.name = fullName.split(separator: "/").last.map(String.init) ?? fullName
        self.fullName = fullName
        self.isPrivate = isPrivate
        self.archived = archived
    }
}

public enum RunState: String, Sendable, CaseIterable {
    case running, queued, success, failure, cancelled, neutral

    public init(status: String, conclusion: String?) {
        if status == "completed" {
            switch conclusion {
            case "success": self = .success
            case "failure", "timed_out", "startup_failure", "action_required": self = .failure
            case "cancelled": self = .cancelled
            default: self = .neutral
            }
        } else {
            self = status == "in_progress" ? .running : .queued
        }
    }

    public var isActive: Bool { self == .running || self == .queued }
    public var label: String {
        switch self {
        case .running: "En curso"
        case .queued: "En espera"
        case .success: "Completado"
        case .failure: "Falló"
        case .cancelled: "Cancelado"
        case .neutral: "Omitido"
        }
    }
}

public struct WorkflowRun: Codable, Identifiable, Sendable {
    public let id: Int
    public let name: String?
    public let displayTitle: String?
    public let headBranch: String?
    public let headSHA: String
    public let event: String
    public let status: String
    public let conclusion: String?
    public let htmlURL: URL
    public let createdAt: Date
    public let updatedAt: Date
    public let runStartedAt: Date?
    public let runNumber: Int
    public let runAttempt: Int?
    public let workflowID: Int?
    public let path: String?

    public var state: RunState { RunState(status: status, conclusion: conclusion) }
    public var title: String { displayTitle ?? name ?? "Workflow" }
    public var workflowName: String { name ?? "Workflow" }
    public var attempt: Int { runAttempt ?? 1 }
    public var startedAt: Date { runStartedAt ?? createdAt }
    public var role: WorkflowRole { WorkflowRole(name: name ?? "", path: path ?? "") }
    /// GitHub can move `updated_at` months after a run ends, so an implausible span has no known duration.
    public var duration: TimeInterval? {
        guard !state.isActive else { return nil }
        let span = updatedAt.timeIntervalSince(startedAt)
        return span >= 0 && span <= 6 * 3600 ? span : nil
    }

    enum CodingKeys: String, CodingKey {
        case id, name, event, status, conclusion, path
        case displayTitle = "display_title", headBranch = "head_branch", headSHA = "head_sha"
        case htmlURL = "html_url", createdAt = "created_at", updatedAt = "updated_at"
        case runStartedAt = "run_started_at", runNumber = "run_number", runAttempt = "run_attempt"
        case workflowID = "workflow_id"
    }

    public init(id: Int, name: String, title: String, branch: String, status: String,
                conclusion: String? = nil, date: Date = .now, attempt: Int = 1, workflowID: Int? = nil,
                sha: String = "a3f8c21d9b6e4f0123456789abcdef0123456789ab", event: String = "push",
                path: String? = nil, updated: Date? = nil) {
        self.id = id; self.name = name; self.displayTitle = title; self.headBranch = branch
        self.headSHA = sha; self.path = path
        self.event = event; self.status = status; self.conclusion = conclusion
        self.htmlURL = URL(string: "https://github.com/octocat/Hello-World/actions/runs/\(id)")!
        self.createdAt = date; self.updatedAt = updated ?? date.addingTimeInterval(86)
        self.runStartedAt = date; self.runNumber = id; self.runAttempt = attempt
        self.workflowID = workflowID
    }
}

public struct RunRecord: Codable, Identifiable, Sendable {
    public let repository: String
    public let run: WorkflowRun
    public var id: String { "\(repository)/\(run.id)" }
    /// Identifies one attempt, so dismissing or announcing it never hides a rerun.
    public var key: String { "\(repository)/\(run.id)/\(run.attempt)" }
    public init(repository: String, run: WorkflowRun) { self.repository = repository; self.run = run }
}

public struct WorkflowStep: Codable, Identifiable, Sendable {
    public let name: String
    public let status: String
    public let conclusion: String?
    public let number: Int
    public var id: Int { number }
    public var state: RunState { RunState(status: status, conclusion: conclusion) }
    public init(name: String, status: String, conclusion: String? = nil, number: Int) {
        self.name = name; self.status = status; self.conclusion = conclusion; self.number = number
    }
}

public struct WorkflowJob: Codable, Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let status: String
    public let conclusion: String?
    public let steps: [WorkflowStep]?
    public let htmlURL: URL?
    public let startedAt: Date?
    public let completedAt: Date?
    public var state: RunState { RunState(status: status, conclusion: conclusion) }

    enum CodingKeys: String, CodingKey {
        case id, name, status, conclusion, steps
        case htmlURL = "html_url", startedAt = "started_at", completedAt = "completed_at"
    }

    public init(id: Int, name: String, status: String, conclusion: String? = nil, steps: [WorkflowStep],
                htmlURL: URL? = nil, startedAt: Date? = nil, completedAt: Date? = nil) {
        self.htmlURL = htmlURL; self.startedAt = startedAt; self.completedAt = completedAt
        self.id = id; self.name = name; self.status = status; self.conclusion = conclusion; self.steps = steps
    }
}

public struct PullRequest: Codable, Identifiable, Sendable {
    public struct Ref: Codable, Sendable {
        public let ref: String
        public let sha: String
        public init(ref: String, sha: String) { self.ref = ref; self.sha = sha }
    }
    public let number: Int
    public let title: String
    public let state: String
    public let draft: Bool?
    public let htmlURL: URL
    public let createdAt: Date
    public let updatedAt: Date
    public let closedAt: Date?
    public let mergedAt: Date?
    public let mergeCommitSHA: String?
    public let head: Ref
    public let base: Ref
    /// Only the single pull request endpoint reports it; nil means unknown.
    public let mergeable: Bool?

    public var id: Int { number }
    public var isOpen: Bool { state == "open" }
    public var isDraft: Bool { draft ?? false }

    enum CodingKeys: String, CodingKey {
        case number, title, state, draft, head, base, mergeable
        case htmlURL = "html_url", createdAt = "created_at", updatedAt = "updated_at"
        case closedAt = "closed_at", mergedAt = "merged_at", mergeCommitSHA = "merge_commit_sha"
    }

    public init(number: Int, title: String, head: Ref, base: Ref, state: String = "open", draft: Bool = false,
                createdAt: Date = .now, updatedAt: Date = .now, closedAt: Date? = nil, mergedAt: Date? = nil,
                mergeCommitSHA: String? = nil, mergeable: Bool? = nil, repository: String = "octocat/Hello-World") {
        self.number = number; self.title = title; self.head = head; self.base = base
        self.state = state; self.draft = draft; self.createdAt = createdAt; self.updatedAt = updatedAt
        self.closedAt = closedAt; self.mergedAt = mergedAt; self.mergeCommitSHA = mergeCommitSHA; self.mergeable = mergeable
        self.htmlURL = URL(string: "https://github.com/\(repository)/pull/\(number)")!
    }
}

public struct WorkflowInfo: Codable, Sendable {
    public let id: Int
    public let name: String
    public let path: String
    public let state: String?
    public var role: WorkflowRole { WorkflowRole(name: name, path: path) }
    public init(id: Int, name: String, path: String, state: String? = "active") {
        self.id = id; self.name = name; self.path = path; self.state = state
    }
}

public struct CheckAnnotation: Codable, Sendable {
    public let message: String?
    public init(message: String?) { self.message = message }
}

/// What a workflow does in the path from a change to production, read from its name and file.
public enum WorkflowRole: String, Codable, Sendable {
    case check, staging, production, automation

    public init(name: String, path: String) {
        if path.hasPrefix("dynamic/") { self = .automation; return }
        let file = path.split(separator: "/").last.map(String.init) ?? ""
        let words = Set("\(name) \(file)".folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .split { !$0.isLetter }.map(String.init))
        let deploys = words.contains { $0.hasPrefix("deploy") || ($0.hasPrefix("desplieg") || $0.hasPrefix("despleg")) || $0.hasPrefix("publish") }
        let staging = !words.isDisjoint(with: ["staging", "stage", "preview", "dev", "develop", "qa", "preprod", "test"])
        let production = words.contains { $0 == "prod" || $0 == "production" || $0 == "produccion" }
        if deploys && staging { self = .staging }
        else if production && (deploys || words.subtracting(["production", "produccion", "prod", "yml", "yaml"]).isEmpty) { self = .production }
        else if words.contains(where: { $0.hasPrefix("deploy") || ($0.hasPrefix("desplieg") || $0.hasPrefix("despleg")) }) { self = .production }
        else { self = .check }
    }

    public var isDeploy: Bool { self == .staging || self == .production }
}

public enum RepositoryLocator {
    public static func parse(_ input: String) -> String? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("https://github.com/") { value.removeFirst("https://github.com/".count) }
        if value.hasSuffix("/") { value.removeLast() }
        if value.hasSuffix(".git") { value.removeLast(4) }
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts[0].range(of: "^[A-Za-z0-9][A-Za-z0-9-]*$", options: .regularExpression) != nil,
              parts[1].range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil,
              parts[1] != ".", parts[1] != ".." else { return nil }
        return value
    }
}

public enum RunOrdering {
    public static func sorted(_ records: [RunRecord]) -> [RunRecord] {
        records.sorted {
            if $0.run.state.isActive != $1.run.state.isActive { return $0.run.state.isActive }
            if $0.run.createdAt != $1.run.createdAt { return $0.run.createdAt > $1.run.createdAt }
            return $0.id < $1.id
        }
    }
}
