import BerthCore
import SwiftUI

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
