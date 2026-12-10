#if DEBUG
import AppKit
import BerthCore

extension Snapshot {
    static func probeDocumentTabs(store: Store, model: ReviewModel, save: (String) -> Void) async {
        let settle = { try? await Task.sleep(for: .seconds(1)) }
        let keepAll = { for tab in model.tabs { model.keep(tab.id) } }
        store.reveal(.pullRequest(PullRequestLink(repository: "acme/billing", number: 1445)))
        keepAll()
        store.reveal(.issue(IssueRef(repository: "acme/billing", number: 377)))
        keepAll()
        if let sha = model.status?.commits.first?.sha {
            store.reveal(.commit(sha, model: model))
            await settle()
            keepAll()
        }
        model.open(model.workingDocument("README.md"))
        keepAll()
        await settle()
        print("document tabs \(model.tabs.count): \(model.tabs.map { $0.document.path.isEmpty ? ($0.document.issue != nil ? "issue" : "pr") : $0.document.path }.joined(separator: ", "))")
        save(".tabs.png")
    }
}
#endif
