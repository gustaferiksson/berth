#if DEBUG
import BerthCore
import Foundation

extension Snapshot {
    static func probeSubagentTab(store: Store, tab: Tab, save: (String) -> Void) async {
        let setup = { (problem: String) in print("subagent tab probe SETUP \(problem)") }
        guard let agentID = UserDefaults.standard.string(forKey: "snapshotConversationOpenAgent") else { return setup("pass -snapshotConversationOpenAgent <task id>") }
        guard let conversation = store.conversationModels[tab.id] else { return setup("no conversation model") }
        guard conversation.tasks.contains(where: { $0.kind == RemoteTask.agent && $0.id == agentID }) else {
            return setup("no agent row \(agentID) among \(conversation.tasks.map { "\($0.kind) \($0.id)" })")
        }

        store.showsReviewPanel = true
        store.prepareReviewModel()
        guard let review = store.reviewModel else { return setup("no review model, pass -reviewEnabled YES") }

        let deadline = Date.now + 5
        while ConversationProbe.clickAgent == nil, Date.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let click = ConversationProbe.clickAgent else { return setup("the agent row never appeared, pass -snapshotConversationTasksExpanded YES") }

        let session = store.selectedSessionID
        let before = review.tabs.map(\.document)
        click()
        try? await Task.sleep(for: .seconds(2))
        let opened = review.tabs.first { $0.id == review.selectedTabID }
        let results = [
            ("conversation keeps the parent, no overlay", conversation.openSubagent == nil && store.selectedSessionID == session),
            ("a new document tab is selected", opened.map { !before.contains($0.document) } ?? false),
        ]
        save(".subagent-tab.png")
        let tabs = review.tabs.count
        click()
        try? await Task.sleep(for: .seconds(1))
        let second = [("second click keeps the tab count and selection", review.tabs.count == tabs && review.selectedTabID == opened?.id)]
        for (name, passed) in results + second { print("subagent tab probe \(passed ? "PASS" : "FAIL") \(name)") }
        print("subagent tab probe \((results + second).allSatisfy(\.1) ? "PASS" : "FAIL")")
    }
}
#endif
