#if DEBUG
import BerthCore
import Foundation

extension Snapshot {
    static let itemPageTab = UserDefaults.standard.string(forKey: "snapshotItemPageTab")
    static let itemActionsRepository: String? = UserDefaults.standard.string(forKey: "snapshotItemActionsLive").flatMap { repository in
        repository.split(separator: "/").count == 2 && repository.split(separator: "/").last?.hasPrefix("berth-scratch-") == true ? repository : nil
    }

    @MainActor
    static func itemPage(for reference: ItemReference) -> ItemPage? {
        let previews: [ItemPreview?] = [.fixtureRoundingPullRequest, .fixtureStartupIssue, .fixtureReviewIssue, .fixtureReviewPullRequest]
        guard let preview = previews.compactMap(\.self).first(where: { ItemReference(url: $0.url) == reference }) else { return nil }

        let at = { (hours: Double) in Date.now.addingTimeInterval(-hours * 3600) }
        let statuses: [ItemPage.ProjectStatus] = [.init(project: "Roadmap", status: "In progress")]
        guard preview.kind == .pullRequest else {
            return ItemPage(preview: preview, viewer: "mara", timeline: [
                .init(id: 0, author: "inez-park", date: at(120), kind: .event("added the label bug")),
                .init(id: 1, author: "nico-chen", date: at(100), kind: .comment(body: "I can reproduce this on **main**. The export stops at exactly 10,000 rows.")),
                .init(id: 2, author: "nico-chen", date: at(99), kind: .event("assigned nico-chen")),
                .init(id: 3, author: "inez-park", date: at(48), kind: .event("mentioned this in #4911")),
                .init(id: 4, author: nil, date: at(2), kind: .comment(body: "Is there a workaround until the streaming change lands?")),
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
                .init(id: 0, author: "marin-cole", date: at(72), kind: .commit(sha: "3f9a1c2", headline: "Round half-cents up before comparing totals")),
                .init(id: 1, author: "marin-cole", date: at(71), kind: .event("requested a review from ines-nash")),
                .init(id: 2, author: "ines-nash", date: at(30), kind: .review(state: .changesRequested, body: "Please add a replay test for a negative adjustment at the half-cent boundary.")),
                .init(id: 3, author: "marin-cole", date: at(26), kind: .commit(sha: "b72e0d4", headline: "Cover negative adjustments in the replay fixtures")),
                .init(id: 4, author: "ren-owens", date: at(4), kind: .review(state: .approved, body: "")),
                .init(id: 5, author: nil, date: at(2), kind: .comment(body: "The replay is running again.\n\n- [x] Positive\n- [ ] Negative")),
            ],
            projectStatuses: statuses, mergeMethods: [.squash, .merge], mergeState: .blocked, commitCount: 2
        )
    }
}
#endif
