import BerthCore
import Foundation

extension Store {
    func taskSession(_ session: SessionSummary) -> TaskSession {
        if let memo = taskSessionMemo[session.id], memo.inputs == taskSessionInputs, memo.summary == session { return memo.value }

        let value = computeTaskSession(session)
        if taskSessionMemo[session.id]?.value != value { taskSessionsVersion += 1 }
        taskSessionMemo[session.id] = (session, taskSessionInputs, value)
        return value
    }

    private func computeTaskSession(_ session: SessionSummary) -> TaskSession {
        let root = repositoryRoots[session.checkout]
        let repository = root.flatMap { repositories[$0] ?? nil }?.lowercased() ?? root
        let looked = pullRequestBranches(of: session).lazy.compactMap { branch in (self.pullRequest(on: branch, of: session.id) ?? nil).map { (repository: branch.repository, pullRequest: $0) } }.first { $0.pullRequest.state != .closed }
        let link = looked.map { PullRequestLink(repository: $0.repository, number: $0.pullRequest.number) }
        let links = session.pullRequests + (link.flatMap { session.pullRequests.contains($0) ? nil : [$0] } ?? [])
        return TaskSession(
            id: session.id,
            lastPrompt: session.lastPrompt,
            repository: repository,
            repositories: Set([repository].compactMap(\.self) + links.map { $0.repository.lowercased() }),
            typedIssues: session.issueRefs + verifiedShortIssues(of: session),
            closingIssues: looked?.pullRequest.closingIssues.map(\.ref) ?? [],
            pullRequests: links,
            issuePullRequests: relatedPullRequests(of: session),
            branches: session.branches
        )
    }
}
