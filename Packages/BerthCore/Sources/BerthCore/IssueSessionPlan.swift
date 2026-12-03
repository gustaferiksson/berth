import Foundation

public struct IssueSessionCandidate: Sendable, Equatable {
    public let id: String
    public let lastActivity: Date
    public let issues: Set<IssueRef>

    public init(id: String, lastActivity: Date, issues: Set<IssueRef>) {
        self.id = id
        self.lastActivity = lastActivity
        self.issues = issues
    }
}

public enum IssueSessionPlan: Sendable, Equatable {
    case show(sessionID: String)
    case start(repository: String, prompt: String, pullRequests: [PullRequestLink])
    case noCheckout

    public static func existing(for issue: IssueRef, in candidates: [IssueSessionCandidate]) -> String? {
        candidates.filter { $0.issues.contains(issue) }.max { $0.lastActivity < $1.lastActivity }?.id
    }

    public static func make(issue: IssueRef, url: URL, role: InboxIssue.Role?, linked: [LinkedPullRequest], candidates: [IssueSessionCandidate], hasCheckout: (String) -> Bool) -> Self {
        if let id = existing(for: issue, in: candidates) { return .show(sessionID: id) }

        let repositories = [issue.repository] + linked.map { $0.link.repository.lowercased() }
        guard let repository = repositories.first(where: hasCheckout) else { return .noCheckout }

        let urls = linked.map(\.url.absoluteString).joined(separator: ", ")
        let prompt = role == .reviewRequested
            ? "Review the pull requests for issue #\(issue.number) (\(url.absoluteString)): \(urls)"
            : "Work on issue #\(issue.number) (\(url.absoluteString)). Linked pull requests: \(urls)"
        return .start(repository: repository, prompt: prompt, pullRequests: linked.map(\.link))
    }
}
