import BerthCore
import Foundation

extension Store {
    private static let issuesPerSession = 3
    private static let lookupsPerPass = 6
    private static let lookupLifetime: TimeInterval = 600
    private static let lookupRetry: TimeInterval = 60
    private static let sweepReferences = 6

    func state(of issue: IssueRef) -> IssueState? {
        pullRequests.values.compactMap(\.self).flatMap(\.closingIssues).first { $0.ref == issue }?.state
    }

    func title(of task: StoredTask) -> String {
        let issueTitles = Dictionary(pullRequests.values.compactMap(\.self).flatMap(\.closingIssues).map { ($0.ref, $0.title) }) { first, _ in first }
        let newest = task.sessionIDs.compactMap { rowState(of: .session($0)).session }.max { $0.lastPrompt < $1.lastPrompt }
        return task.name ?? task.issue.flatMap { issueTitles[$0] } ?? newest?.title ?? "Task"
    }

    func shortIssueRefs(of session: SessionSummary) -> [IssueRef] {
        guard let root = repositoryRoots[session.checkout], let repository = repositories[root] ?? nil else { return [] }

        return session.issueNumbers.prefix(Self.issuesPerSession).map { IssueRef(repository: repository, number: $0) }
    }

    func verifiedShortIssues(of session: SessionSummary) -> [IssueRef] {
        shortIssueRefs(of: session).filter { issueLinks.links(of: $0) != nil }
    }

    func namedIssues(of session: SessionSummary) -> [IssueRef] {
        let closing = ownPullRequests(of: session).flatMap(\.pullRequest.closingIssues).map(\.ref)
        return (session.issueRefs + session.createdIssues + closing + verifiedShortIssues(of: session)).reduce(into: []) { refs, ref in
            if !refs.contains(ref) { refs.append(ref) }
        }
    }

    func issuePullRequestLinks(of session: SessionSummary) -> [PullRequestLink] {
        let own = Set(session.pullRequests.map { $0.repository.lowercased() + "#\($0.number)" })
        var seen = own
        return namedIssues(of: session).prefix(Self.issuesPerSession).flatMap { issueLinks.links(of: $0) ?? [] }.filter { seen.insert($0.repository.lowercased() + "#\($0.number)").inserted && !pullRequestMemory.isUnlinked($0, of: session.id) }
    }

    func issuePullRequestOrigins(of session: SessionSummary) -> [PullRequestLink: IssueRef] {
        namedIssues(of: session).prefix(Self.issuesPerSession).reversed().reduce(into: [:]) { origins, issue in
            for link in issueLinks.links(of: issue) ?? [] { origins[PullRequestLink(repository: link.repository.lowercased(), number: link.number)] = issue }
        }
    }

    func referencedPullRequestLinks(of session: SessionSummary) -> [PullRequestLink] {
        guard session.referencedPullRequests.count < Self.sweepReferences else { return [] }

        let issueLinked = Set(issuePullRequestLinks(of: session).map { $0.repository.lowercased() + "#\($0.number)" })
        let own = Set(session.pullRequests.map { $0.repository.lowercased() + "#\($0.number)" })
        return session.referencedPullRequests.filter { !own.contains($0.repository.lowercased() + "#\($0.number)") && !issueLinked.contains($0.repository.lowercased() + "#\($0.number)") && !pullRequestMemory.isUnlinked($0, of: session.id) }
    }

    func relatedPullRequests(of session: SessionSummary) -> [PullRequestLink] {
        issuePullRequestLinks(of: session) + referencedPullRequestLinks(of: session)
    }

    func refreshIssueLinks() {
        guard Snapshot.output == nil, hasScanned, issueLookup == nil else { return }

        let sessions = activeSessions.sorted { $0.lastPrompt > $1.lastPrompt }
        let wanted = sessions.flatMap { namedIssues(of: $0) + shortIssueRefs(of: $0) }.reduce(into: [IssueRef]()) { refs, ref in
            if !refs.contains(ref) { refs.append(ref) }
        }
        let due = wanted.filter { ref in
            !issueLinks.isNotIssue(ref) && (issueLookedUpAt[ref].map { $0.timeIntervalSinceNow < -Self.lookupLifetime } ?? true)
        }
        guard !due.isEmpty else { return }

        issueLookup = Task { [weak self] in
            for issue in due.prefix(Self.lookupsPerPass) {
                guard let reference = IssueReference.parse("\(issue.repository)#\(issue.number)") else { continue }

                let result = await Task.detached { PullRequestStatus.issueTimeline(issue: reference) }.value
                guard let self else { return }

                issueLookedUpAt[issue] = if case .failure(.requestFailed) = result { .now - Self.lookupLifetime + Self.lookupRetry } else { .now }
                issueLinks.record(result, for: issue)
            }
            guard let self else { return }

            issueLookup = nil
            if due.count > Self.lookupsPerPass { refreshIssueLinks() }
            let links = Set(activeSessions.flatMap { relatedPullRequests(of: $0) }.filter { linkedPullRequests[$0] == nil })
            await fetchPullRequests([], linked: links)
        }
    }
}
