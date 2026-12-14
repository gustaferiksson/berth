import Foundation
import Observation

@Observable
final class TabPresentation {
    var showsSurface = false
    var showsConversation = false
    var conversation: ConversationModel?
}

extension Store {
    func presentation(of id: Tab.ID) -> TabPresentation {
        if let presentation = tabPresentations[id] { return presentation }

        let presentation = TabPresentation()
        tabPresentations[id] = presentation
        syncTabPresentations()
        return presentation
    }

    func syncTabPresentations() {
        let shown = isHarborShown ? nil : mainTabID
        let open = Set(tabs.map(\.id))
        tabPresentations = tabPresentations.filter { open.contains($0.key) }
        for (id, presentation) in tabPresentations {
            let conversation = isConversationEnabled ? recentConversationModels[id]?.model : nil
            let isShown = id == shown || separateWindows[id] != nil
            let showsConversation = isShown && conversationModels[id] != nil
            // Observation notifies on every write of an optional class, so only a real change is written.
            if presentation.conversation !== conversation { presentation.conversation = conversation }
            presentation.showsConversation = showsConversation
            presentation.showsSurface = isShown && !showsConversation
        }
    }
}
