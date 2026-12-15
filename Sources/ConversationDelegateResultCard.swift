import BerthCore
import SwiftUI

struct ConversationDelegateResultCard: View {
    let result: ControlDelegate
    var model: String?
    var startedAt: Date?
    var settledAt: Date?

    @Environment(Store.self) private var store
    @Environment(\.conversationDelegates) private var delegates

    var body: some View {
        let harness = Agent(rawValue: result.harness)?.harness
        let session = store.sessionID(ofDelegate: result, parent: delegates.sessionID)
        ConversationDelegateCardContent(
            title: result.title ?? "Delegated task",
            harness: harness,
            harnessName: harness?.name ?? result.harness,
            model: model,
            status: result.status,
            startedAt: startedAt,
            settledAt: settledAt,
            question: result.pendingQuestion,
            reply: result.summary,
            open: session.map { session in { store.reveal(.agent(session)) } }
        )
    }
}
