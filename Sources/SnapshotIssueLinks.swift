#if DEBUG
import BerthCore
import Foundation

extension Snapshot {
    static let reviewExtraIssueFixtures: [(ref: IssueRef, title: String, state: ItemPreview.State)] = UserDefaults.standard.bool(forKey: "snapshotReviewIssueMany") ? [
        (IssueRef(repository: "acme/billing", number: 350), "Currency symbol missing in the PDF invoice footer", .completed),
        (IssueRef(repository: "acme/web", number: 88), "Add a download button to the usage dashboard", .open),
    ] : reviewSections == "three" ? [
        (IssueRef(repository: "acme/web", number: 88), "Add a download button to the usage dashboard", .open),
    ] : []

    static let reviewIssueFixture = ClosingIssue(ref: IssueRef(repository: "acme/billing", number: 377), title: "CSV export drops the currency column for EUR invoices", state: .open)

    static let showsReviewIssueLinks = output != nil && UserDefaults.standard.bool(forKey: "snapshotReviewIssueLinks")
    static let issueLinks = output != nil && UserDefaults.standard.bool(forKey: "snapshotIssueLinks") ? SnapshotIssueLinks() : nil

    static let fixtureIssueLinks: IssueLinkMemory? = {
        guard let issue = issueLinks?.issue ?? (showsReviewIssueLinks ? reviewIssueFixture.ref : nil) else { return nil }

        var memory = IssueLinkMemory()
        memory.record(IssuePullRequests.parse(Data(SnapshotIssueLinks.timeline.utf8)), for: issue)
        return memory
    }()

    static let fixtureIssueLinkedPullRequests: [PullRequestLink: PullRequest] = issueLinks != nil || showsReviewIssueLinks ? SnapshotIssueLinks.pullRequests : [:]
}

struct SnapshotIssueLinks {
    static let rows: [(repository: String, number: Int, title: String, state: PullRequestState, checks: PullRequestChecks.State?, decision: InboxPullRequest.ReviewDecision?)] = [
        ("acme/web", 488, "Add the export button to the usage dashboard", .open, .failed, .changesRequested),
        ("acme/ledger", 212, "Add the usage export endpoint", .open, .passed, .approved),
        ("acme/infra", 31, "Schedule the nightly usage export job", .merged, nil, nil),
    ]

    private static func node(_ row: (repository: String, number: Int, title: String, state: PullRequestState, checks: PullRequestChecks.State?, decision: InboxPullRequest.ReviewDecision?)) -> String {
        #"{"__typename":"CrossReferencedEvent","source":{"__typename":"PullRequest","number":\#(row.number),"title":"\#(row.title)","url":"https://github.com/\#(row.repository)/pull/\#(row.number)","state":"\#(row.state.rawValue.uppercased())","isDraft":false,"headRefName":"usage-export","repository":{"nameWithOwner":"\#(row.repository)"}}}"#
    }

    static let timeline = #"{"data":{"repository":{"issueOrPullRequest":{"__typename":"Issue"},"issue":{"timelineItems":{"nodes":[\#(rows.map { node($0) }.joined(separator: ","))]}}}}}"#

    static let pullRequests: [PullRequestLink: PullRequest] = Dictionary(uniqueKeysWithValues: rows.map { row in
        (PullRequestLink(repository: row.repository, number: row.number), PullRequest(number: row.number, url: URL(string: "https://github.com/\(row.repository)/pull/\(row.number)")!, title: row.title, state: row.state, headRefName: "usage-export", checks: row.checks, reviewDecision: row.decision))
    })

    let issue = IssueRef(repository: "acme/ledger", number: 57)
    let sessions: [SessionSummary]
    let repositories: [String: String?]

    init() {
        let root = FileManager.default.temporaryDirectory.appending(path: "berth-issue-links-\(UUID().uuidString)")
        let ledger = root.appending(path: "ledger")
        let web = root.appending(path: "web")
        for folder in [ledger, web] { try? FileManager.default.createDirectory(at: folder.appending(path: ".git"), withIntermediateDirectories: true) }
        repositories = [RepositoryRoot.resolve(ledger.path): "acme/ledger", RepositoryRoot.resolve(web.path): "acme/web"]
        sessions = [
            SessionSummary(id: "issue-main", cwd: ledger.path, title: "Review the work on issue 57", lastActivity: .now - 120, branch: "main", issueNumbers: [57]),
            SessionSummary(id: "issue-agy", cwd: web.path, title: "Check the export button in the browser", lastActivity: .now - 300, branch: "main", agent: .antigravity),
            SessionSummary(id: "issue-other", cwd: ledger.path, title: "Tidy the invoice footer", lastActivity: .now - 3600, branch: "main"),
        ]
    }

    func prepare(store: Store) async {
        store.delegateSessionIDs.insert("issue-agy")
        store.setParentLink(child: "issue-agy", parent: "issue-main")
        store.formTasks()
        try? await Task.sleep(for: .milliseconds(500))
        for task in store.sessionTasks {
            print("task \(task.title) | issue \(task.issue.map { "#\($0.number)" } ?? "none") | members \(task.sessions.map(\.id))")
        }
        print("stored: \(store.tasks.tasks.map { "\($0.id) \($0.origin) \($0.sessionIDs)" })")
    }
}
#endif
