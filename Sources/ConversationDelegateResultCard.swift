import BerthCore
import SwiftUI

struct ConversationDelegateResultCard: View {
    let id: String
    let result: ControlDelegate
    var model: String?
    var isTakenOver = false
    var startedAt: Date?
    var settledAt: Date?

    @Environment(Store.self) private var store
    @Environment(\.conversationDelegates) private var delegates

    var body: some View {
        let harness = Agent(rawValue: result.harness)?.harness
        let tab = store.tabs.first { $0.id.uuidString.lowercased().hasPrefix(result.delegateId.lowercased()) }
        let session = store.sessionID(ofDelegate: result, parent: delegates.sessionID)
        let open: (() -> Void)? = if let tab { { store.openDelegate(tab.id) } } else if let session { { store.reveal(.agent(session)) } } else { nil }
        ConversationDelegateCardContent(
            id: id,
            title: result.title ?? "Delegated task",
            harness: harness,
            harnessName: harness?.name ?? result.harness,
            model: model,
            status: isTakenOver ? .takenOver : result.status,
            startedAt: startedAt,
            settledAt: settledAt,
            question: result.pendingQuestion,
            reply: result.summary,
            open: open
        )
    }
}
