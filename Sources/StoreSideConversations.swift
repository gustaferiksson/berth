import Foundation

extension Store {
    func startSideConversation(for tab: Tab) {
        guard conversationModels[tab.id] == nil, sideConversationModels[tab.id] == nil else { return }

        let model = ConversationModel(tabID: tab.id, store: self)
        sideConversationModels[tab.id] = model
        model.start()
    }

    func pruneSideConversations() {
        var shown = Set(reviewModels.values.flatMap { $0.tabs.compactMap(\.document.agent) })
        if shownPane == .tasks, let task = selectedBackgroundTask(in: tasksForPane), let child = taskDelegate(for: task),
           let session = tabs.first(where: { $0.id == child.id })?.sessionID {
            shown.insert(session)
        }
        for (id, model) in sideConversationModels where !tabs.contains(where: { $0.id == id && $0.sessionID.map(shown.contains) == true }) {
            model.stop()
            sideConversationModels[id] = nil
        }
    }
}
