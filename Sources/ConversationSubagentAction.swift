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
    @ViewBuilder let content: () -> Content

    @Environment(\.openAgentConversation) private var open
    @Environment(Store.self) private var store

    var body: some View {
        if isAgent {
            Button {
                beforeOpen?()
                open(agentID, toolUseID)
            } label: {
                content()
                    .contentShape(.rect)
            }
            .buttonStyle(PopoverRowButtonStyle(isSelectable: beforeOpen != nil))
            .focusEffectDisabled(beforeOpen != nil)
            .accessibilityLabel("Open agent conversation for \(title)")
            .help("Open agent conversation")
        } else if let taskID {
            let showTask = {
                beforeOpen?()
                store.showTasksPane(selecting: taskID)
            }
            Button(action: showTask) {
                content()
                    .contentShape(.rect)
            }
            .buttonStyle(PopoverRowButtonStyle(isSelectable: true))
            .focusEffectDisabled()
            .accessibilityLabel("Show \(title) in Background Tasks")
            .help("Show in Background Tasks")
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
    let isSelectable: Bool

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, isSelectable: isSelectable)
    }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        let isSelectable: Bool
        @State private var isHovering = false
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            let opacity = configuration.isPressed ? 0.12 : isSelectable && (isHovering || isFocused) ? 0.08 : 0
            configuration.label
                .background(Color.primary.opacity(opacity), in: .rect(cornerRadius: 8))
                .onHover { isHovering = $0 }
        }
    }
}
