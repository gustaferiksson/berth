import SwiftUI

extension EnvironmentValues {
    @Entry var openAgentConversation = OpenAgentConversation { _, _ in }
}

struct OpenAgentConversation {
    let open: (String?, String?) -> Void

    func callAsFunction(_ agentID: String?, _ toolUseID: String?) {
        open(agentID, toolUseID)
    }
}

struct ConversationAgentButton<Content: View>: View {
    let isAgent: Bool
    let agentID: String?
    let toolUseID: String?
    let title: String
    var beforeOpen: (() -> Void)?
    var taskID: String?
    var delegateID: Tab.ID?
    var terminalID: Tab.ID?
    @ViewBuilder let content: () -> Content

    @Environment(\.openAgentConversation) private var open
    @Environment(Store.self) private var store

    var body: some View {
        if isAgent {
            let openAgent = {
                beforeOpen?()
                if let delegateID {
                    store.openDelegate(delegateID)
                } else {
                    open(agentID, toolUseID)
                }
            }
            Button(action: openAgent) {
                content()
                    .contentShape(.rect)
            }
            .buttonStyle(PopoverRowButtonStyle())
            .focusEffectDisabled(beforeOpen != nil)
            .accessibilityLabel("Open agent conversation for \(title)")
            .help("Open agent conversation")
            #if DEBUG
            .onAppear {
                if UserDefaults.standard.string(forKey: "snapshotConversationOpenAgent") == taskID { ConversationProbe.clickAgent = openAgent }
            }
            #endif
        } else if let taskID {
            let showTask = {
                beforeOpen?()
                if let terminalID {
                    store.activate(.tab(terminalID))
                } else {
                    store.showTasksPane(selecting: taskID)
                }
            }
            Button(action: showTask) {
                content()
                    .contentShape(.rect)
            }
            .buttonStyle(PopoverRowButtonStyle())
            .focusEffectDisabled()
            .accessibilityLabel(terminalID == nil ? "Show \(title) in Background Tasks" : "Show terminal \(title)")
            .help(terminalID == nil ? "Show in Background Tasks" : "Show Terminal")
            #if DEBUG
            .onAppear {
                if UserDefaults.standard.string(forKey: "snapshotConversationOpenTask") == taskID { showTask() }
            }
            #endif
        } else {
            content()
        }
    }
}

struct PopoverRowHover: ViewModifier {
    var isEnabled = true
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .background(Color.primary.opacity(isEnabled && isHovering ? 0.08 : 0), in: .rect(cornerRadius: 8))
            .onHover { isHovering = $0 }
    }
}

private struct PopoverRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.12 : 0), in: .rect(cornerRadius: 8))
    }
}
