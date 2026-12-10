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
        for child in ["b4", "c2"] { store.reveal(.agent(child)) }
        model.open(model.workingDocument("README.md"))
        keepAll()
        await settle()
        print("document tabs \(model.tabs.count): \(model.tabs.map { $0.document.path.isEmpty ? ($0.document.issue != nil ? "issue" : "pr") : $0.document.path }.joined(separator: ", "))")
        save(".tabs.png")
        guard let agent = model.tabs.first(where: { $0.document.agent == "b4" }) else { return print("document tabs FAIL no agent tab") }

        model.showTab(agent.id)
        try? await Task.sleep(for: .seconds(4))
        print("document tabs select agent \(model.selectedTabID == agent.id ? "PASS" : "FAIL"), side conversation \(store.sideConversationModels.count)")
        save(".agent.png")
        let first = model.tabs[0].id
        model.moveTab(first, to: model.tabs.count - 1)
        print("document tabs move \(model.tabs.last?.id == first ? "PASS" : "FAIL")")
        store.closeDiff(tab: agent.id)
        print("document tabs close agent \(model.tabs.contains { $0.id == agent.id } ? "FAIL" : "PASS"), side conversation \(store.sideConversationModels.count)")
    }
}
#endif
