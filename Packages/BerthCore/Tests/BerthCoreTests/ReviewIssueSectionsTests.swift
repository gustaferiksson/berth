@testable import BerthCore
import Testing

struct ReviewIssueSectionsTests {
    private let export = IssueRef(repository: "acme/billing", number: 57)
    private let ledger = IssueRef(repository: "acme/ledger", number: 58)
    private let docs = IssueRef(repository: "acme/web", number: 88)

    private func entry(_ repository: String, _ number: Int, closes: [IssueRef] = []) -> ReviewIssueSections.Entry {
        .init(link: PullRequestLink(repository: repository, number: number), closes: closes)
    }

    private var pullRequests: [ReviewIssueSections.Entry] {
        [entry("acme/billing", 61, closes: [export]), entry("acme/billing", 62, closes: [ledger]), entry("acme/web", 89, closes: [export]), entry("acme/ledger", 70, closes: [ledger]), entry("acme/mobile", 80)]
    }

    @Test func theTabGroupsEveryPullRequestUnderItsIssueThenNoIssue() {
        let groups = ReviewIssueSections.groups(issues: [export, ledger, docs], pullRequests: pullRequests)

        #expect(groups.map(\.issue) == [export, ledger, nil])
        #expect(groups[0].pullRequests.map(\.number) == [61, 89])
        #expect(groups[1].pullRequests.map(\.number) == [62, 70])
        #expect(groups[2].pullRequests.map(\.number) == [80])
    }

    @Test func aPullRequestClosingTwoIssuesIsListedUnderBoth() {
        let both = entry("acme/core", 5, closes: [export, ledger])
        let groups = ReviewIssueSections.groups(issues: [], pullRequests: [both])

        #expect(groups.map(\.issue) == [export, ledger])
        #expect(groups.allSatisfy { $0.pullRequests == [both.link] })
    }
}
