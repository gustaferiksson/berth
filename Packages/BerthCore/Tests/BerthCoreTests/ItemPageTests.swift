@testable import BerthCore
import Foundation
import Testing

struct ItemPageTests {
    private static let pullRequest = """
    {"data":{"viewer":{"login":"nora"},"repository":{"nameWithOwner":"acme/ledger","mergeCommitAllowed":true,"squashMergeAllowed":true,"rebaseMergeAllowed":false,"issueOrPullRequest":{
      "__typename":"PullRequest","number":42,"url":"https://github.com/acme/ledger/pull/42","title":"Round half up","state":"OPEN","isDraft":false,"merged":false,
      "body":"Uses decimal rounding","createdAt":"2026-01-04T12:00:00Z","updatedAt":"2026-01-05T12:00:00Z","author":{"login":"jules"},
      "labels":{"nodes":[]},"assignees":{"nodes":[]},"comments":{"totalCount":1,"nodes":[]},
      "baseRefName":"main","headRefName":"rounding","mergeStateStatus":"BLOCKED","commitCount":{"totalCount":2},
      "files":{"nodes":[{"path":"Sources/Round.swift","additions":10,"deletions":2,"changeType":"MODIFIED"},null]},
      "pendingReviews":{"nodes":[{"id":"PRR_other","viewerDidAuthor":false},{"id":"PRR_mine","viewerDidAuthor":true}]},
      "projectItems":{"nodes":[{"project":{"title":"Roadmap"},"fieldValueByName":{"name":"In review"}},{"project":{"title":"Backlog"},"fieldValueByName":{}}]},
      "timelineItems":{"nodes":[
        {"__typename":"PullRequestCommit","commit":{"abbreviatedOid":"abc1234","messageHeadline":"Round half up","committedDate":"2026-01-04T12:30:00Z","author":{"user":{"login":"jules"}}}},
        {"__typename":"IssueComment","author":null,"body":"Ghost comment","createdAt":"2026-01-04T13:00:00Z"},
        {"__typename":"PullRequestReview","author":{"login":"nora"},"state":"CHANGES_REQUESTED","body":"Add a test","createdAt":"2026-01-04T14:00:00Z"},
        {"__typename":"LabeledEvent","actor":{"login":"jules"},"createdAt":"2026-01-04T15:00:00Z","label":{"name":"billing"}},
        {"__typename":"ReviewRequestedEvent","actor":{"login":"jules"},"createdAt":"2026-01-04T15:30:00Z","requestedReviewer":{"name":"Payments"}},
        {"__typename":"SubscribedEvent","createdAt":"2026-01-04T16:00:00Z"},
        {"__typename":"MergedEvent","actor":{"login":"nora"},"createdAt":"2026-01-05T09:00:00Z"}
      ]}
    }}}}
    """

    @Test func parsesPullRequestPage() throws {
        let page = try #require(ItemPageQuery.parse(Data(Self.pullRequest.utf8)))
        #expect(page.preview.number == 42)
        #expect(page.viewer == "nora")
        #expect(page.viewerIsAuthor == false)
        #expect(page.files == [.init(path: "Sources/Round.swift", additions: 10, deletions: 2, changeType: "MODIFIED")])
        #expect(page.mergeMethods == [.squash, .merge])
        #expect(page.mergeState == .blocked)
        #expect(page.pendingReviewID == "PRR_mine")
        #expect(page.commitCount == 2)
        #expect(page.projectStatuses == [.init(project: "Roadmap", status: "In review"), .init(project: "Backlog", status: nil)])
        #expect(page.timeline.map(\.kind) == [
            .commit(sha: "abc1234", headline: "Round half up"),
            .comment(body: "Ghost comment"),
            .review(state: .changesRequested, body: "Add a test"),
            .event("added the label billing"),
            .event("requested a review from Payments"),
            .event("merged this"),
        ])
        #expect(page.timeline[1].author == nil)
        #expect(page.timeline[5].author == "nora")
    }

    @Test func authorOfThePullRequestIsRecognisedCaseInsensitively() throws {
        let output = Self.pullRequest.replacing("\"viewer\":{\"login\":\"nora\"}", with: "\"viewer\":{\"login\":\"Jules\"}")
        let page = try #require(ItemPageQuery.parse(Data(output.utf8)))
        #expect(page.viewerIsAuthor)
    }

    @Test func parsesIssuePage() throws {
        let output = """
        {"data":{"viewer":{"login":"nora"},"repository":{"nameWithOwner":"acme/ledger","mergeCommitAllowed":true,"squashMergeAllowed":true,"rebaseMergeAllowed":true,"issueOrPullRequest":{
          "__typename":"Issue","number":7,"url":"https://github.com/acme/ledger/issues/7","title":"Totals drift","issueState":"CLOSED","stateReason":"COMPLETED",
          "body":"","createdAt":"2026-01-04T12:00:00Z","updatedAt":"2026-01-05T12:00:00Z","author":null,
          "labels":{"nodes":[{"name":"bug","color":"d73a4a"}]},"assignees":{"nodes":[{"login":"jules"}]},"comments":{"totalCount":0,"nodes":[]},
          "closedByPullRequestsReferences":{"nodes":[{"number":42,"title":"Round half up","state":"MERGED","merged":true,"repository":{"nameWithOwner":"acme/ledger"}}]},
          "timelineItems":{"nodes":[
            {"__typename":"RenamedTitleEvent","actor":{"login":"jules"},"createdAt":"2026-01-04T13:00:00Z","previousTitle":"Drift","currentTitle":"Totals drift"},
            {"__typename":"CrossReferencedEvent","actor":{"login":"jules"},"createdAt":"2026-01-04T14:00:00Z","source":{"__typename":"PullRequest","number":42}},
            {"__typename":"ClosedEvent","actor":{"login":"nora"},"createdAt":"2026-01-05T12:00:00Z"}
          ]}
        }}}}
        """
        let page = try #require(ItemPageQuery.parse(Data(output.utf8)))
        #expect(page.preview.kind == .issue)
        #expect(page.preview.state == .completed)
        #expect(page.preview.related.map(\.number) == [42])
        #expect(page.isOpen == false)
        #expect(page.files.isEmpty)
        #expect(page.mergeMethods == [.squash, .merge, .rebase])
        #expect(page.timeline.map(\.kind) == [.event("renamed this from Drift to Totals drift"), .event("mentioned this in #42"), .event("closed this")])
    }

    @Test func crossRepositoryMentionsKeepTheirRepository() throws {
        let mention = { (repository: String) in
            #"{"__typename":"CrossReferencedEvent","actor":{"login":"jules"},"createdAt":"2026-01-04T14:00:00Z","source":{"__typename":"PullRequest","number":26,"title":"Move to the new runtime","state":"OPEN","merged":false,"repository":{"nameWithOwner":"\#(repository)"}}}"#
        }
        let output = """
        {"data":{"viewer":{"login":"nora"},"repository":{"nameWithOwner":"acme/ledger","issueOrPullRequest":{
          "__typename":"Issue","number":7,"url":"https://github.com/acme/ledger/issues/7","title":"Upgrade the runtime","issueState":"OPEN",
          "body":"","createdAt":"2026-01-04T12:00:00Z","updatedAt":"2026-01-05T12:00:00Z","author":null,"milestone":{"title":"Q1"},
          "labels":{"nodes":[]},"assignees":{"nodes":[]},"comments":{"totalCount":0,"nodes":[]},
          "timelineItems":{"nodes":[\(mention("acme/web")),\(mention("acme/api"))]}
        }}}}
        """
        let page = try #require(ItemPageQuery.parse(Data(output.utf8)))
        #expect(page.milestone == "Q1")
        #expect(page.timeline.map(\.kind) == [.event("mentioned this in acme/web#26"), .event("mentioned this in acme/api#26")])
        #expect(page.timeline.compactMap(\.reference?.repository) == ["acme/web", "acme/api"])
        #expect(page.timeline.map(\.event) == [.referenced, .referenced])
    }

    @Test func rejectsMalformedRepository() {
        #expect(ItemPageQuery.arguments(repository: "acme", number: 1, includesProjects: false) == nil)
        #expect(ItemPageQuery.arguments(repository: "acme/ledger; rm", number: 1, includesProjects: false) == nil)
    }

    @Test func projectStatusIsQueriedOnlyWhenEnabled() {
        let query = { (includes: Bool) in ItemPageQuery.arguments(repository: "acme/ledger", number: 1, includesProjects: includes)?.joined(separator: " ") ?? "" }
        #expect(query(true).contains("projectItems"))
        #expect(!query(false).contains("projectItems"))
    }

    @Test func writesPassUserTextAsOneArgument() {
        let body = "--admin \n$(rm -rf /) `x`"
        #expect(ItemAction.comment(repository: "acme/ledger", number: 3, isPullRequest: true, body: body) == ["pr", "comment", "3", "--repo", "acme/ledger", "--body=\(body)"])
        #expect(ItemAction.comment(repository: "acme/ledger", number: 3, isPullRequest: false, body: "hi").first == "issue")
        #expect(ItemAction.review(repository: "acme/ledger", number: 3, event: .requestChanges, body: "x") == ["pr", "review", "3", "--repo", "acme/ledger", "--request-changes", "--body=x"])
        #expect(ItemAction.submitPendingReview(reviewID: "PRR_1", event: .approve, body: body).contains("body=\(body)"))
    }

    @Test func mergeNamesTheMethodAndNeverDeletesTheBranch() {
        let arguments = ItemAction.merge(repository: "acme/ledger", number: 3, method: .squash)
        #expect(arguments == ["pr", "merge", "3", "--repo", "acme/ledger", "--squash"])
        #expect(!arguments.contains("--delete-branch"))
        #expect(!arguments.contains("--admin"))
    }

    @Test func closeAndReopenIssue() {
        #expect(ItemAction.setIssueOpen(repository: "acme/ledger", number: 7, isOpen: false) == ["issue", "close", "7", "--repo", "acme/ledger"])
        #expect(ItemAction.setIssueOpen(repository: "acme/ledger", number: 7, isOpen: true) == ["issue", "reopen", "7", "--repo", "acme/ledger"])
    }
}
