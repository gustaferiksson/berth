#if DEBUG
import AppKit
import BerthCore
import Foundation

@MainActor
enum ItemPageProbe {
    static var frames: [ItemPageMetric: CGRect] = [:]
    static var values: [String: [String]] = [:]
    static var pendingMarkdown: Set<String> = []
}

extension Snapshot {
    static let showsReviewIssueDetails = UserDefaults.standard.bool(forKey: "snapshotReviewIssueDetails")
    static let itemPageTab = UserDefaults.standard.string(forKey: "snapshotItemPageTab")
    static let itemPageScroll = UserDefaults.standard.string(forKey: "snapshotItemPageScroll")
    static let itemPageSessions = output != nil && UserDefaults.standard.bool(forKey: "snapshotItemPageSessions") ? SnapshotItemPageSessions() : nil
    static let itemActionsRepository: String? = UserDefaults.standard.string(forKey: "snapshotItemActionsLive").flatMap { repository in
        repository.split(separator: "/").count == 2 && repository.split(separator: "/").last?.hasPrefix("berth-scratch-") == true ? repository : nil
    }

    @MainActor
    static func openItemSnapshotHooks() async {
        if showsReviewIssueDetails { Store.shared.showIssueDetails(reviewIssueFixture.ref) }
        guard let repository = itemActionsRepository else { return }

        let issue = ItemPageModel(reference: ItemReference(repository: repository, number: 1, isPullRequest: false))
        let pullRequest = ItemPageModel(reference: ItemReference(repository: repository, number: 2, isPullRequest: true))
        for model in [issue, pullRequest] {
            await model.load()
            let page = model.page
            print("item-live load #\(model.reference.number) title=\(page?.preview.title ?? "nil") state=\(String(describing: page?.preview.state)) timeline=\(page?.timeline.count ?? -1) files=\(page?.files.count ?? -1) viewerIsAuthor=\(page?.viewerIsAuthor ?? false) mergeState=\(String(describing: page?.mergeState)) methods=\(page?.mergeMethods.map(\.rawValue) ?? [])")
        }
        await print("item-live issue comment \(issue.comment("Comment from the native issue view")) notice=\(issue.notice ?? "-") timeline=\(issue.page?.timeline.count ?? -1)")
        await print("item-live pr comment \(pullRequest.comment("Comment from the native PR view")) notice=\(pullRequest.notice ?? "-") timeline=\(pullRequest.page?.timeline.count ?? -1)")
        await print("item-live pr approve \(pullRequest.review(.approve, body: "")) notice=\(pullRequest.notice ?? "-")")
        await print("item-live pr request-changes \(pullRequest.review(.requestChanges, body: "Please change")) notice=\(pullRequest.notice ?? "-")")
        await issue.setOpen(false)
        print("item-live issue close notice=\(issue.notice ?? "-") state=\(String(describing: issue.page?.preview.state))")
        await issue.setOpen(true)
        print("item-live issue reopen notice=\(issue.notice ?? "-") state=\(String(describing: issue.page?.preview.state))")
        fflush(stdout)
    }

    @MainActor
    static func itemPage(for reference: ItemReference) -> ItemPage? {
        let previews: [ItemPreview?] = [.fixtureRoundingPullRequest, .fixtureStartupIssue, .fixtureReviewIssue, .fixtureReviewPullRequest]
        guard let preview = previews.compactMap(\.self).first(where: { ItemReference(url: $0.url) == reference }) else { return nil }

        let hoursAgo = { (hours: Double) in Date.now.addingTimeInterval(-hours * 3600) }
        let statuses: [ItemPage.ProjectStatus] = [.init(project: "Roadmap", status: "In progress")]
        guard preview.kind == .pullRequest else {
            let streaming = ItemPreview.Related(repository: "alder-labs/ledger", number: 4911, title: "Stream rows when exporting a large ledger", isPullRequest: true, state: "OPEN")
            return ItemPage(preview: crossRepositoryLinks(preview), viewer: "mara", timeline: [
                .init(id: 0, author: "inez-park", date: hoursAgo(120), kind: .event("added the label bug"), event: .labeled, label: .init(name: "bug", color: "d73a4a")),
                .init(id: 1, author: "nico-chen", date: hoursAgo(100), kind: .comment(body: "I can reproduce this on **main**. The export stops at exactly 10,000 rows.")),
                .init(id: 2, author: "nico-chen", date: hoursAgo(99), kind: .event("assigned nico-chen"), event: .assigned),
                .init(id: 3, author: "inez-park", date: hoursAgo(48), kind: .event("mentioned this in alder-labs/ledger#4911"), event: .referenced, reference: streaming),
                .init(id: 4, author: nil, date: hoursAgo(2), kind: .comment(body: "Is there a workaround until the streaming change lands?")),
            ], projectStatuses: statuses, milestone: "Exports 2.0")
        }

        return ItemPage(
            preview: preview, viewer: "mara",
            files: [
                .init(path: "Sources/Ledger/Reconciliation.swift", additions: 96, deletions: 21, changeType: "MODIFIED"),
                .init(path: "Sources/Ledger/Rounding.swift", additions: 54, deletions: 0, changeType: "ADDED"),
                .init(path: "Tests/LedgerTests/SettlementReplayTests.swift", additions: 41, deletions: 9, changeType: "MODIFIED"),
                .init(path: "Tests/LedgerTests/Fixtures/negative-adjustments-at-the-half-cent-boundary.json", additions: 23, deletions: 7, changeType: "MODIFIED"),
            ],
            timeline: [
                .init(id: 0, author: "marin-cole", date: hoursAgo(72), kind: .commit(sha: "3f9a1c2", headline: "Round half-cents up before comparing totals")),
                .init(id: 1, author: "marin-cole", date: hoursAgo(71), kind: .event("requested a review from ines-nash"), event: .reviewRequested),
                .init(id: 2, author: "ines-nash", date: hoursAgo(30), kind: .review(state: .changesRequested, body: "Please add a replay test for a negative adjustment at the half-cent boundary.")),
                .init(id: 3, author: "marin-cole", date: hoursAgo(26), kind: .commit(sha: "b72e0d4", headline: "Cover negative adjustments in the replay fixtures")),
                .init(id: 4, author: "ren-owens", date: hoursAgo(4), kind: .review(state: .approved, body: "")),
                .init(id: 5, author: nil, date: hoursAgo(2), kind: .comment(body: "The replay is running again.\n\n- [x] Positive\n- [ ] Negative")),
            ],
            projectStatuses: statuses, mergeMethods: [.squash, .merge], mergeState: .blocked, commitCount: 2, milestone: "Ledger 4.2"
        )
    }

    private static func crossRepositoryLinks(_ base: ItemPreview) -> ItemPreview {
        let title = "Move ledger exports to the streaming writer"
        let crossRepository: [ItemPreview.Related] = [
            .init(repository: "alder-labs/ledger-web", number: 26, title: title, isPullRequest: true, state: "OPEN"),
            .init(repository: "alder-labs/ledger-api", number: 26, title: title, isPullRequest: true, state: "MERGED"),
            .init(repository: "alder-labs/ledger-cli", number: 14, title: title, isPullRequest: true, state: "OPEN"),
            .init(repository: "alder-labs/ledger-docs", number: 14, title: title, isPullRequest: true, state: "CLOSED"),
        ]
        return ItemPreview(
            kind: base.kind, repository: base.repository, number: base.number, url: base.url, title: base.title, state: base.state, body: base.body,
            author: base.author, createdAt: base.createdAt, updatedAt: base.updatedAt, labels: base.labels, assignees: base.assignees,
            related: base.related + crossRepository, comments: base.comments, commentCount: base.commentCount
        )
    }

    @MainActor
    static func captureItemPageProbes(store: Store, window: NSWindow) async {
        guard ItemPageProbe.frames[.page] != nil else { return }

        try? await Task.sleep(for: .seconds(1.5))
        let frames = ItemPageProbe.frames
        let values = ItemPageProbe.values
        func report(_ name: String, _ passed: Bool, _ detail: String) {
            print("item page \(name) \(detail) \(passed ? "PASS" : "FAIL")")
        }

        let page = frames[.page]?.width ?? 0
        let column = page - 2 * ItemPageLayout.padding(forPage: page)
        let content = frames[.content]?.width ?? 0
        report("content width", content <= column + 0.5 && column >= ItemPageLayout.minimumContentWidth, "page \(Int(page)) pt, column \(Int(column)) pt, content \(Int(content)) pt, minimum \(Int(ItemPageLayout.minimumContentWidth)) pt")
        let main = frames[.main]?.width ?? 0
        report("main column", main > 0 && main <= ItemPageLayout.mainMaxWidth + 0.5, "\(Int(main)) pt, maximum \(Int(ItemPageLayout.mainMaxWidth)) pt")
        let development = values["development"] ?? []
        report("development rows distinct", Set(development).count == development.count, "\(development.count) rows")
        report("markdown rendered", ItemPageProbe.pendingMarkdown.isEmpty, "\(ItemPageProbe.pendingMarkdown.count) pending")
        guard let fixture = itemPageSessions else { return }

        let shown = values["sessions"] ?? []
        let card = frames[.sessionsCard] ?? .zero
        let height = window.contentLayoutRect.height
        let isVisible = itemPageScroll != nil || card.minY >= 0 && card.maxY <= height
        let detail = "\(shown.count) sessions [\(shown.joined(separator: " "))], \(values["folders"]?.count ?? 0) folders, y \(Int(card.minY))-\(Int(card.maxY)) of \(Int(height))"
        report("sessions card", !shown.isEmpty && !shown.contains("item-other") && isVisible, detail)
        let before = shown.compactMap { frames[.sessionRow($0)] }
        fixture.setLive(store: store, flipped: true)
        try? await Task.sleep(for: .milliseconds(700))
        let after = shown.compactMap { ItemPageProbe.frames[.sessionRow($0)] }
        report("status change keeps rows in place", !before.isEmpty && before == after, "\(before.count) rows")
        fixture.setLive(store: store, flipped: false)
        try? await Task.sleep(for: .milliseconds(500))
    }
}

struct SnapshotItemPageSessions {
    let sessions: [SessionSummary]
    let repositories: [String: String?]
    let linkedPullRequests: [PullRequestLink: PullRequest]
    private let root: String
    private let worktree: WorktreeEntry
    private let statuses = [("item-stream", "busy"), ("item-repro", "waiting"), ("item-round", "busy")]

    init() {
        let base = FileManager.default.temporaryDirectory.appending(path: "berth-item-sessions-\(UUID().uuidString)")
        let ledger = base.appending(path: "ledger")
        let review = base.appending(path: "ledger-settlement-rounding")
        do {
            try FileManager.default.createDirectory(at: ledger.appending(path: ".git"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: review, withIntermediateDirectories: true)
        } catch {
            Snapshot.fail("could not create item page session folders: \(error)")
        }

        root = RepositoryRoot.resolve(ledger.path)
        repositories = [root: "alder-labs/ledger"]
        worktree = WorktreeEntry(path: review.path, branch: "fix/settlement-rounding")
        let issue = IssueRef(repository: "alder-labs/ledger", number: 4902)
        let rounding = PullRequestLink(repository: "alder-labs/ledger", number: 4837)
        let streaming = PullRequestLink(repository: "alder-labs/ledger", number: 4911)
        linkedPullRequests = [
            rounding: PullRequest(number: 4837, url: URL(string: "https://github.com/alder-labs/ledger/pull/4837")!, title: "Round half up in the ledger reconciliation", state: .open, headRefName: "fix/settlement-rounding", checks: .failed),
            streaming: PullRequest(number: 4911, url: URL(string: "https://github.com/alder-labs/ledger/pull/4911")!, title: "Stream rows when exporting a large ledger", state: .open, headRefName: "fix/export-streaming", checks: .running),
        ]
        sessions = [
            SessionSummary(id: "item-stream", cwd: ledger.path, title: "Stream rows from the export writer", lastActivity: .now - 120, branch: "fix/export-streaming", pullRequests: [streaming], issueRefs: [issue]),
            SessionSummary(id: "item-repro", cwd: ledger.path, title: "Reproduce the 10,000 row cut-off", lastActivity: .now - 1500, branch: "main", issueRefs: [issue], agent: .codex),
            SessionSummary(id: "item-round", cwd: ledger.path, title: "Round half-cents before comparing totals", lastActivity: .now - 600, branch: "main", pullRequests: [rounding]),
            SessionSummary(id: "item-replay", cwd: ledger.path, title: "Add the negative replay fixture", lastActivity: .now - 7200, branch: "main", pullRequests: [rounding]),
            SessionSummary(id: "item-other", cwd: ledger.path, title: "Tidy the invoice footer", lastActivity: .now - 300, branch: "main"),
        ]
    }

    @MainActor
    func prepare(store: Store) {
        store.reviewWorktrees[root] = [worktree]
        setLive(store: store, flipped: false)
    }

    @MainActor
    func setLive(store: Store, flipped: Bool) {
        let cwd = sessions[0].cwd
        store.fakeLiveSessions = statuses.map { id, status in
            LiveSession(pid: 0, sessionId: id, cwd: cwd, status: flipped ? (status == "busy" ? "waiting" : "busy") : status)
        }
        store.refreshLive()
    }
}
#endif
