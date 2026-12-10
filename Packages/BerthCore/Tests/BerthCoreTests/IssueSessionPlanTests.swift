@testable import BerthCore
import Foundation
import Testing

struct IssueSessionPlanTests {
    private let issue = IssueRef(repository: "acme/web", number: 21)
    private let url = URL(string: "https://github.com/acme/web/issues/21")!
    private let linked = [
        LinkedPullRequest(link: PullRequestLink(repository: "acme/api", number: 7), state: .open, title: "API", url: URL(string: "https://github.com/acme/api/pull/7")!, isDraft: false, headRefName: "api"),
        LinkedPullRequest(link: PullRequestLink(repository: "acme/web", number: 9), state: .open, title: "Web", url: URL(string: "https://github.com/acme/web/pull/9")!, isDraft: false, headRefName: "web"),
    ]

    private func plan(role: InboxIssue.Role? = .assigned, candidates: [IssueSessionCandidate] = [], checkouts: Set<String> = ["acme/web", "acme/api"]) -> IssueSessionPlan {
        IssueSessionPlan.make(issue: issue, url: url, role: role, linked: linked, candidates: candidates, hasCheckout: checkouts.contains)
    }

    @Test func showsTheNewestSessionOfTheIssue() {
        let older = IssueSessionCandidate(id: "old", lastActivity: Date(timeIntervalSince1970: 100), issues: [issue])
        let newer = IssueSessionCandidate(id: "new", lastActivity: Date(timeIntervalSince1970: 200), issues: [issue])
        let other = IssueSessionCandidate(id: "other", lastActivity: Date(timeIntervalSince1970: 300), issues: [IssueRef(repository: "acme/web", number: 22)])

        #expect(plan(candidates: [older, other, newer]) == .show(sessionID: "new"))
    }

    @Test func startsOneSessionInTheIssueRepositoryWithAllPullRequests() {
        let expected = "Work on issue #21 (https://github.com/acme/web/issues/21). Linked pull requests: https://github.com/acme/api/pull/7, https://github.com/acme/web/pull/9"

        #expect(plan() == .start(repository: "acme/web", prompt: expected, pullRequests: linked.map(\.link)))
    }

    @Test func reviewRequestsAskForAReview() {
        let expected = "Review the pull requests for issue #21 (https://github.com/acme/web/issues/21): https://github.com/acme/api/pull/7, https://github.com/acme/web/pull/9"

        #expect(plan(role: .reviewRequested) == .start(repository: "acme/web", prompt: expected, pullRequests: linked.map(\.link)))
    }

    @Test func fallsBackToTheFirstLinkedPullRequestRepository() {
        guard case let .start(repository, _, _) = plan(checkouts: ["acme/api"]) else {
            Issue.record("expected a start")
            return
        }

        #expect(repository == "acme/api")
    }

    @Test func needsACheckoutOfSomeRepository() {
        #expect(plan(checkouts: []) == .noCheckout)
    }
}
