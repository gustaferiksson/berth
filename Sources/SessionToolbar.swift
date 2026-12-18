import BerthCore
import BerthUI
import SwiftUI

extension Store {
    var showsSessionToolbar: Bool {
        !isHarborShown && (selectedSessionID != nil || shownPane == .browser)
    }
}

struct SessionToolbar: ToolbarContent {
    let store: Store
    let showsItems: Bool
    let showsPanelToggle: Bool
    let isReviewEnabled: Bool
    let isSimulatorEnabled: Bool

    var body: some ToolbarContent {
        let showsSession = !showsItems && store.showsSessionToolbar
        let showsContext = showsSession && store.selectedSessionID != nil && !store.selectedStatusBarIsReachable
        let showsPanel = showsPanelToggle && !showsItems && !store.showsSessionToolbar
        let conversation = store.selectedConversationIsVisible ? AppAction.showTerminal : .showConversation
        let reviewRequests = store.inbox?.count { $0.role == .reviewRequested } ?? 0

        ToolbarItem(placement: .navigation) {
            Button(conversation.title, systemImage: conversation.symbol) { conversation.perform(on: store) }
                .help("\(conversation.title) (⌥⌘J)")
        }
        .hidden(showsItems || !store.canShowConversation)

        ToolbarItem(id: "session-mode-switcher", placement: .navigation) {
            ModeSwitcher(store: store, isReviewEnabled: isReviewEnabled, isSimulatorEnabled: isSimulatorEnabled)
        }
        .hidden(!showsSession)

        ToolbarItem(placement: .primaryAction) {
            Button("Pull Requests to Review", systemImage: "tray") {
                store.launcherRole = .reviewRequested
                store.launcherMode = .pullRequests
            }
            .accessibilityLabel(Text("^[\(reviewRequests) pull request](inflect: true) to review"))
            .help(Text("^[\(reviewRequests) pull request](inflect: true) waiting for your review"))
        }
        .hidden(reviewRequests == 0)

        ToolbarItem(placement: .primaryAction) {
            ContextButton(context: store.selectedSessionID.flatMap { store.sessionsByID[$0]?.context }, placement: .toolbar)
        }
        .hidden(!showsContext)

        ToolbarSpacer(.fixed, placement: .primaryAction).hidden(!showsPanel || reviewRequests == 0)
        ToolbarItem(placement: .primaryAction) {
            let action = AppAction.hideChanges.isAvailable(in: store) ? AppAction.hideChanges : .showChanges
            Button(action.title, systemImage: "sidebar.right") { action.perform(on: store) }
                .help("\(action.title) (⇧⌘R)")
        }
        .hidden(!showsPanel)
    }
}

struct ContextButton: View {
    enum Placement {
        case toolbar
        case statusBar
    }

    let context: SessionContext?
    let placement: Placement
    @Environment(\.ghosttyTheme) private var theme
    @State private var isShown = false

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let fill = context.flatMap { context in context.window.map { Double(context.tokens) / Double($0) } }
        let percent = fill?.formatted(.wholePercent)
        Button { isShown.toggle() } label: {
            if placement == .toolbar {
                Label("Context", systemImage: "gauge.with.dots.needle.50percent")
                    .labelStyle(.iconOnly)
            } else {
                HStack(spacing: 5) {
                    if let context, let window = context.window {
                        ContextRing(context: context, window: window)
                            .frame(width: 14)
                    } else {
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.2), lineWidth: 2)
                            .frame(width: 13, height: 13)
                            .accessibilityLabel("Context unknown")
                    }
                    if let percent { Text(percent).monospacedDigit() }
                }
            }
        }
        .accessibilityLabel("Context")
        .accessibilityValue(percent ?? "Unknown")
        .help(percent.map { "Context \($0) full" } ?? "Context")
        .popover(isPresented: $isShown, arrowEdge: placement == .toolbar ? .bottom : .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text(context.map { $0.modelName ?? $0.model } ?? "Context")
                    .font(.headline)
                if let context, let window = context.window, let fill, let percent {
                    ProgressView(value: min(fill, 1))
                        .tint(fill >= 0.9 ? theme.closed : fill >= 0.7 ? theme.needsYou : nil)
                    Text("\(tokenCount(context.tokens)) of \(tokenCount(window)) tokens, \(percent) full")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Context size unknown until the agent replies")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(width: 260, alignment: .leading)
        }
    }
}
