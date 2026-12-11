import BerthCore
import SwiftUI

struct SubagentTabView: View {
    let subagent: ReviewSubagent
    @Environment(Store.self) private var store
    @State private var model: ConversationSubagentModel?

    var body: some View {
        let tab = store.tab(forSession: subagent.sessionID)
        Group {
            if let model, let tab {
                ConversationSubagentView(model: model, back: nil)
                    .conversationTypography()
                    .environment(\.conversationFolder, tab.cwd)
                    .environment(\.conversationBackgroundTasks, store.backgroundTasks)
                    .environment(\.openURL, store.linkOpeningAction)
                    .environment(\.openAgentConversation, OpenAgentConversation { agentID, toolUseID in
                        guard let nested = store.subagentModel(agentID: agentID, toolUseID: toolUseID, inSession: subagent.sessionID) else { return }

                        store.showSubagentTab(nested.subagent, ofSession: subagent.sessionID)
                    })
            } else {
                ContentUnavailableView(subagent.title, systemImage: "moon.zzz", description: Text("This agent’s session isn’t open in a tab."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: tab?.id) { model = store.subagentModel(agentID: subagent.id, toolUseID: nil, inSession: subagent.sessionID) }
    }
}

struct ChildAgentTabView: View {
    let sessionID: String
    @Environment(Store.self) private var store
    @AppStorage(GeneralSettings.conversationKey) private var isConversationEnabled = false

    var body: some View {
        let tab = store.tab(forSession: sessionID)
        let model = tab.flatMap { store.conversationModels[$0.id] ?? store.sideConversationModels[$0.id] }
        if let tab, let model, isConversationEnabled {
            ConversationView(model: model, tab: tab)
                .conversationTypography()
        } else {
            ContentUnavailableView {
                Label(store.sessionsByID[sessionID]?.title ?? "Agent", systemImage: tab == nil ? "moon.zzz" : "terminal")
            } description: {
                Text(tab == nil ? "This agent isn’t running in a tab." : "Turn on the Conversation view to read this agent here, or open its terminal.")
            } actions: {
                Button(tab == nil ? "Resume Session" : "Show Terminal") { store.activate(.session(sessionID)) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
