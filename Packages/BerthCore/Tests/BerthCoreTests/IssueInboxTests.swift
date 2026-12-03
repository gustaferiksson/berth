@testable import BerthCore
import Foundation
import Testing

struct IssueInboxTests {
    private let now = Date(timeIntervalSince1970: 1_772_366_400)

    private func inbox() throws -> [InboxIssue] {
        let url = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appending(path: "issue-inbox.json")
        return try #require(IssueInbox.parse(Data(contentsOf: url)))
    }

    @Test func deduplicatesIssuesBySearchPriorityAndCountsUniqueOpenPullRequests() throws {
        let issues = try inbox()
        #expect(issues.map(\.id) == ["acme/billing#57", "acme/billing#58", "acme/web#57", "acme/api#15", "acme/web#60"])
        #expect(issues.map(\.title) == ["Export billing reports", "Check dashboard timezone", "Update the web dashboard", "Drop the legacy CSV importer", "Dashboard export status"])
        #expect(issues.map(\.openPullRequestCount) == [3, 0, 0, 0, 0])
        #expect(issues.first?.url.absoluteString == "https://github.com/acme/billing/issues/57")

        #expect(issues.map(\.role) == [.assigned, .assigned, .mine, .mentioned, .mentioned])
        #expect(InboxIssue.Role.searched.map(\.title) == ["Assigned to you", "Created by you", "Mentioned"])
        #expect(issues.map(\.author) == ["lee", nil, "me", nil, nil])
        #expect(issues.map { $0.labels.map(\.name) } == [["enhancement", "billing", "reports", "frontend"], [], ["bug"], [], []])
        #expect(issues.map { $0.labels.map(\.color) } == [["a2eeef", "0e8a16", "1d76db", "5319e7"], [], ["d73a4a"], [], []])
    }

    @Test func emptyQueryHidesOldIssuesAndSearchFindsThem() throws {
        let issues = try inbox()
        let recent = IssueInbox.rank(" \n", in: issues, now: now)
        #expect(recent.issues.map(\.id) == ["acme/billing#58", "acme/billing#57", "acme/web#57", "acme/web#60"])
        #expect(recent.older == 1)
        #expect(IssueInbox.rank("csv", in: issues, now: now).issues.map(\.number) == [15])
        #expect(IssueInbox.rank("billing #57", in: issues, now: now).issues.map(\.repository) == ["acme/billing"])
        #expect(IssueInbox.rank("dashboard", in: issues, now: now).issues.map(\.id) == ["acme/web#60", "acme/billing#58", "acme/web#57"])
    }

    @Test func distinguishesFailuresFromAnEmptyInbox() {
        #expect(IssueInbox.parse(Data("not json".utf8)) == nil)
        #expect(IssueInbox.parse(Data(#"{"data":{"mine":{"nodes":[]}},"errors":[{"message":"Request failed"}]}"#.utf8)) == nil)
        #expect(IssueInbox.parse(Data(#"{"data":{"assigned":{"nodes":[]},"mine":{"nodes":[]},"mentioned":null}}"#.utf8))?.isEmpty == true)
    }

    @Test func sendsThreeLimitedIssueSearchesInOneGraphQLCall() {
        let query = IssueInbox.arguments[3]
        #expect(IssueInbox.arguments.prefix(3) == ["api", "graphql", "-f"])
        #expect(query.matches(of: /sort:updated-desc", type: ISSUE, first: 50/).count == 3)
        #expect(query.contains(#"assigned: search(query: "is:issue is:open archived:false assignee:@me"#))
        #expect(query.contains(#"mine: search(query: "is:issue is:open archived:false author:@me"#))
        #expect(query.contains(#"mentioned: search(query: "is:issue is:open archived:false mentions:@me"#))
        #expect(query.matches(of: /author \{ login \} labels\(first: 4\) \{ nodes \{ name color \} \}/).count == 3)
        #expect(query.contains("timelineItems(itemTypes: [CROSS_REFERENCED_EVENT, CONNECTED_EVENT], first: 50)"))
    }

    private func reviewRequests() throws -> [InboxPullRequest] {
        func node(_ number: Int, _ repository: String, closing: String) -> String {
            #"{"number":\#(number),"title":"Change \#(number)","url":"https://github.com/\#(repository)/pull/\#(number)","isDraft":false,"updatedAt":"2026-03-01T10:00:00Z","headRefName":"b\#(number)","repository":{"nameWithOwner":"\#(repository)"},"closingIssuesReferences":{"nodes":[\#(closing)]}}"#
        }
        let shared = #"{"number":310,"title":"Shared roadmap item","url":"https://github.com/acme/platform/issues/310","state":"OPEN","repository":{"nameWithOwner":"acme/platform"}}"#
        let closed = #"{"number":9,"title":"Already done","url":"https://github.com/acme/web/issues/9","state":"CLOSED","repository":{"nameWithOwner":"acme/web"}}"#
        let json = #"{"data":{"reviewRequested":{"nodes":[\#(node(1, "acme/web", closing: shared)),\#(node(2, "acme/api", closing: shared + "," + closed)),\#(node(3, "acme/api", closing: ""))]},"mine":{"nodes":[\#(node(4, "acme/web", closing: shared))]},"assigned":{"nodes":[]}}}"#
        return try #require(PullRequestInbox.parse(Data(json.utf8)))
    }

    @Test func groupsOpenIssuesLinkedToReviewRequestedPullRequestsAtTheTop() throws {
        let existing = try inbox()
        let issues = try IssueInbox.withReviewRequests(existing, pullRequests: reviewRequests())
        let first = try #require(issues.first)

        #expect(first.id == "acme/platform#310")
        #expect(first.role == .reviewRequested)
        #expect(first.reviewPullRequests.map(\.number) == [1, 2])
        #expect(first.openPullRequestCount == 2)
        #expect(issues.dropFirst().map(\.id) == existing.map(\.id))
        #expect(!issues.contains { $0.id == "acme/web#9" })
    }

    @Test func anIssueInTheReviewSectionIsNotRepeatedLowerDown() throws {
        let own = try InboxIssue(role: .assigned, repository: "Acme/Platform", number: 310, url: #require(URL(string: "https://github.com/acme/platform/issues/310")), title: "Shared roadmap item", updatedAt: now, openPullRequestCount: 0)
        let issues = try IssueInbox.withReviewRequests([own], pullRequests: reviewRequests())

        #expect(issues.map(\.role) == [.reviewRequested])
    }

    @Test func reviewedIssuesStayEvenWhenOldAndHideWithoutRequests() throws {
        let issues = try IssueInbox.withReviewRequests([], pullRequests: reviewRequests())
        #expect(IssueInbox.rank("", in: issues, now: now + 90 * 86_400).issues.map(\.id) == ["acme/platform#310"])
        #expect(try IssueInbox.withReviewRequests([], pullRequests: reviewRequests().filter { $0.role != .reviewRequested }).isEmpty)
    }
}
