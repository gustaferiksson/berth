@testable import BerthCore
import Testing

struct ReviewIssueSectionsTests {
    private let export = IssueRef(repository: "acme/billing", number: 57)
    private let ledger = IssueRef(repository: "acme/ledger", number: 58)
    private let docs = IssueRef(repository: "acme/web", number: 88)

    private func entry(_ repository: String, _ number: Int, closes: [IssueRef] = []) -> ReviewIssueSections.Entry {
        .init(link: PullRequestLink(repository: repository, number: number), closes: closes)
    }

    private var repositories: [ReviewIssueSections.Repository] {
        [
            .init(id: "billing", pullRequests: [entry("acme/billing", 61, closes: [export]), entry("acme/billing", 62, closes: [ledger])]),
            .init(id: "web", pullRequests: [entry("acme/web", 89, closes: [export])]),
            .init(id: "ledger", pullRequests: [entry("acme/ledger", 70, closes: [ledger])]),
            .init(id: "mobile", pullRequests: [entry("acme/mobile", 80)]),
            .init(id: "infra", pullRequests: []),
        ]
    }

    @Test func aRepositoryWithPullRequestsForTwoIssuesAppearsInBothSections() {
        let layout = ReviewIssueSections.layout(issues: [export, ledger, docs], repositories: repositories, members: [])

        #expect(layout.sections.map(\.issue) == [export, ledger])
        #expect(layout.sections[0].rows.map(\.id) == ["billing", "web"])
        #expect(layout.sections[1].rows.map(\.id) == ["billing", "ledger"])
        #expect(layout.sections[0].rows[0].pullRequests == [PullRequestLink(repository: "acme/billing", number: 61)])
        #expect(layout.sections[1].rows[0].pullRequests == [PullRequestLink(repository: "acme/billing", number: 62)])
    }

    @Test func aRowShowsEveryPullRequestOfTheRepositoryThatClosesTheIssue() {
        let repositories = [ReviewIssueSections.Repository(id: "core", pullRequests: [entry("acme/core", 1, closes: [export]), entry("acme/core", 2, closes: [export]), entry("acme/core", 3, closes: [ledger])])]
        let layout = ReviewIssueSections.layout(issues: [export], repositories: repositories, members: [])

        #expect(layout.sections[0].rows[0].pullRequests.map(\.number) == [1, 2])
        #expect(layout.sections[0].pullRequestCount == 2)
        #expect(layout.sections[1].issue == ledger)
    }

    @Test func foldersWithoutAnIssuePullRequestGoToTheLeftoversWithTheirPills() {
        let layout = ReviewIssueSections.layout(issues: [export], repositories: repositories, members: [])

        #expect(layout.loose.map(\.id) == ["mobile", "infra"])
        #expect(layout.loose[0].pullRequests == [PullRequestLink(repository: "acme/mobile", number: 80)])
        #expect(layout.loose[1].pullRequests.isEmpty)
    }

    @Test func issuesWithoutPullRequestsKeepTheirOrderAfterTheSections() {
        let layout = ReviewIssueSections.layout(issues: [docs, export, ledger], repositories: repositories, members: [])

        #expect(layout.withoutPullRequests == [docs])
        #expect(layout.sections.map(\.issue) == [export, ledger])
    }

    @Test func aClosingIssueNobodyListedStillGetsASectionAfterTheListedOnes() {
        let layout = ReviewIssueSections.layout(issues: [export], repositories: repositories, members: [])

        #expect(layout.sections.map(\.issue) == [export, ledger])
    }

    @Test func countsAreScopedToTheSection() {
        let members = [
            ReviewIssueSections.Member(id: "api", issues: [export, ledger]),
            ReviewIssueSections.Member(id: "web", issues: [export]),
            ReviewIssueSections.Member(id: "ledger", issues: [ledger]),
        ]
        let layout = ReviewIssueSections.layout(issues: [export, ledger], repositories: repositories, members: members)

        #expect(layout.sections[0].sessionIDs == ["api", "web"])
        #expect(layout.sections[0].pullRequestCount == 2)
        #expect(layout.sections[0].repositoryCount == 2)
        #expect(layout.sections[1].sessionIDs == ["api", "ledger"])
        #expect(layout.sections[1].pullRequestCount == 2)
        #expect(layout.sections[1].repositoryCount == 2)
    }

    @Test func withoutIssuesEverythingIsLeftover() {
        let plain = repositories.map { ReviewIssueSections.Repository(id: $0.id, pullRequests: $0.pullRequests.map { entry($0.link.repository, $0.link.number) }) }
        let layout = ReviewIssueSections.layout(issues: [], repositories: plain, members: [])

        #expect(layout.sections.isEmpty)
        #expect(layout.loose.map(\.id) == ["billing", "web", "ledger", "mobile", "infra"])
    }

    @Test func theTabGroupsEveryPullRequestUnderItsIssueThenNoIssue() {
        let groups = ReviewIssueSections.groups(issues: [export, ledger, docs], pullRequests: repositories.flatMap(\.pullRequests))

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
