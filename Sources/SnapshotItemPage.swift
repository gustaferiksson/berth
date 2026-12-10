#if DEBUG
import BerthCore
import Foundation

extension Snapshot {
    static let showsReviewIssueDetails = UserDefaults.standard.bool(forKey: "snapshotReviewIssueDetails")
    static let itemPageTab = UserDefaults.standard.string(forKey: "snapshotItemPageTab")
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
            return ItemPage(preview: preview, viewer: "mara", timeline: [
                .init(id: 0, author: "inez-park", date: hoursAgo(120), kind: .event("added the label bug")),
                .init(id: 1, author: "nico-chen", date: hoursAgo(100), kind: .comment(body: "I can reproduce this on **main**. The export stops at exactly 10,000 rows.")),
                .init(id: 2, author: "nico-chen", date: hoursAgo(99), kind: .event("assigned nico-chen")),
                .init(id: 3, author: "inez-park", date: hoursAgo(48), kind: .event("mentioned this in #4911")),
                .init(id: 4, author: nil, date: hoursAgo(2), kind: .comment(body: "Is there a workaround until the streaming change lands?")),
            ], projectStatuses: statuses)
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
                .init(id: 1, author: "marin-cole", date: hoursAgo(71), kind: .event("requested a review from ines-nash")),
                .init(id: 2, author: "ines-nash", date: hoursAgo(30), kind: .review(state: .changesRequested, body: "Please add a replay test for a negative adjustment at the half-cent boundary.")),
                .init(id: 3, author: "marin-cole", date: hoursAgo(26), kind: .commit(sha: "b72e0d4", headline: "Cover negative adjustments in the replay fixtures")),
                .init(id: 4, author: "ren-owens", date: hoursAgo(4), kind: .review(state: .approved, body: "")),
                .init(id: 5, author: nil, date: hoursAgo(2), kind: .comment(body: "The replay is running again.\n\n- [x] Positive\n- [ ] Negative")),
            ],
            projectStatuses: statuses, mergeMethods: [.squash, .merge], mergeState: .blocked, commitCount: 2
        )
    }
}
#endif
