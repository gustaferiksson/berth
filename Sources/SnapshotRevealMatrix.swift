#if DEBUG
import AppKit
import BerthCore

extension Snapshot {
    static func probeRevealSurfaces(store: Store, model: ReviewModel, window: NSWindow, save: (String) -> Void) async {
        if UserDefaults.standard.bool(forKey: "snapshotRevealMatrix") { await probeRevealMatrix(store: store, model: model, save: save) }
        if UserDefaults.standard.bool(forKey: "snapshotDocumentTabsRestore") { await probeDocumentTabsRestored(model: model, save: save) }
        if UserDefaults.standard.bool(forKey: "snapshotDocumentTabs") { await probeDocumentTabs(store: store, model: model, window: window, save: save) }
        if let paths = UserDefaults.standard.string(forKey: "snapshotDocumentTabsOpen") { await openDocumentTabs(paths.split(separator: "|").map(String.init), store: store, model: model, save: save) }
        if UserDefaults.standard.bool(forKey: "snapshotTabStrip") { await probeTabStrip(store: store, model: model, window: window, save: save) }
    }

    private static func probeRevealMatrix(store: Store, model: ReviewModel, save: (String) -> Void) async {
        let settle = { try? await Task.sleep(for: .seconds(2)) }
        let landed = { (kind: String) in
            let document = model.selectedDocument
            let place = document.map { "\($0.issue.map { "issue #\($0.number) details" } ?? ($0.pullRequestTab == .details ? "PR #\($0.pullRequestNumber ?? 0) details" : $0.compare.map { "\($0) \($0.isHistorical ? "diff" : "")" } ?? $0.path)) read-only \(model.isReadOnly($0))" } ?? "nothing"
            print("reveal \(kind) landed on \(place), tabs \(model.tabs.count), panel \(store.showsReviewPanel), selected tab \(store.selectedTabID.map { String($0.uuidString.prefix(4)) } ?? "-")")
        }
        store.reveal(.pullRequest(PullRequestLink(repository: "acme/billing", number: 1445)))
        await settle()
        landed("pull request")
        save(".reveal-pr.png")
        store.reveal(.issue(IssueRef(repository: "acme/billing", number: 377)))
        await settle()
        landed("issue")
        save(".reveal-issue.png")
        if let sha = model.status?.commits.first?.sha {
            store.reveal(.commit(sha, model: model))
            await settle()
            landed("commit")
            save(".reveal-commit.png")
        }
        store.reveal(.session("snapshot-review"))
        await settle()
        print("reveal session selected \(store.selectedSessionID ?? "-")")
        save(".reveal-session.png")
    }
}
#endif
