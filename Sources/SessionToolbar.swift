import BerthCore
import BerthUI
import SwiftUI

extension Store {
    var showsSessionToolbar: Bool {
        !isHarborShown && (selectedSessionID != nil || sessionPane == .browser)
    }
}

// Items are hidden rather than removed: changing the item set makes AppKit rebuild and relayout the whole window toolbar.
// A toolbar-less inspector gets no tracking separator, so the window's trailing items would sit over it.
struct SessionToolbar: ToolbarContent {
    let store: Store
    let isTrailing: Bool
    let showsItems: Bool

    var body: some ToolbarContent {
        // swiftlint:disable:next redundant_discardable_let
        let _ = PerfCounters.body(Self.self)
        let showsContext = !showsItems && store.showsSessionToolbar && store.selectedSessionID != nil && !store.selectedStatusBarIsReachable
        let showsReopen = !showsItems && !store.isHarborShown && !store.selectedStaleTabs.isEmpty
        ToolbarItem(placement: .primaryAction) { ReopenButton() }
            .hidden(!showsReopen)
        ToolbarSpacer(.fixed, placement: .primaryAction).hidden(!showsReopen)
        ToolbarItem(placement: .primaryAction) { SelectedContextButton() }
            .hidden(!showsContext)
        if !isTrailing { ToolbarSpacer(.fixed, placement: .primaryAction).hidden(!showsContext) }
        ToolbarItem(placement: isTrailing ? .primaryAction : .navigation) { ConversationButton() }
            .hidden(showsItems || !store.canShowConversation)
    }
}

struct ChangesToolbar: ToolbarContent {
    let store: Store
    let switcher: ModeSwitcher
    let paneSidebarWidth: CGFloat
    let isTrailing: Bool
    let showsItems: Bool

    var body: some ToolbarContent {
        let isHidden = showsItems || !store.showsSessionToolbar
        if !isTrailing {
            ToolbarItem(id: "session-mode-gap", placement: .primaryAction) {
                ModeGap(store: store, switcherWidth: switcher.minimumWidth, paneSidebarWidth: paneSidebarWidth, showsItems: showsItems)
            }
            .sharedBackgroundVisibility(.hidden)
            .hidden(isHidden)
        }
        ToolbarItem(id: "session-mode-switcher", placement: isTrailing ? .navigation : .primaryAction) { switcher }
            .hidden(isHidden)
        if isTrailing { ToolbarSpacer(.fixed, placement: .primaryAction).hidden(isHidden) }
    }
}

private struct ModeGap: View {
    let store: Store
    let switcherWidth: CGFloat
    let paneSidebarWidth: CGFloat
    let showsItems: Bool

    var body: some View {
        let showsPanelSidebar = store.shownPane.map { $0 != .browser } == true && !showsItems
        // The measured toolbar adds 12 pt to the switcher and 8 pt per inset or item boundary.
        let switcherToolbarWidth = switcherWidth + 12
        // A toolbar item is at least 36 pt wide; the extra 8 pt is the item boundary of the gap item. Whole points only, so the toolbar never relayouts for sub-point drift.
        let width = (max(36, showsPanelSidebar ? min(paneSidebarWidth - switcherToolbarWidth - 2 * 8, 400) : 0) + 8).rounded()
        Color.clear.frame(width: width, height: 24)
            .accessibilityHidden(true)
    }
}

struct PanelToggleItem: ToolbarContent {
    let store: Store
    let isHidden: Bool

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) { PanelToggle() }
            .hidden(isHidden || store.showsSessionToolbar)
    }
}

private struct PanelToggle: View {
    @Environment(Store.self) private var store

    var body: some View {
        let action = AppAction.hideChanges.isAvailable(in: store) ? AppAction.hideChanges : .showChanges
        Button(action.title, systemImage: "sidebar.right") { action.perform(on: store) }
            .help("\(action.title) (⇧⌘R)")
    }
}

private struct ReopenButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        Button(store.sessionTab == nil ? "Reopen Terminal" : "Reopen Session", systemImage: "arrow.clockwise") { Task { await store.reopenSelected() } }
            .help("Started before Berth updated, so it can’t reach the local network until you reopen it")
    }
}

private struct SelectedContextButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        ContextButton(context: store.selectedSessionID.flatMap { store.sessionsByID[$0]?.context })
    }
}

private struct ConversationButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let action = store.selectedConversationIsVisible ? AppAction.showTerminal : .showConversation

        Button { action.perform(on: store) } label: {
            Image(systemName: action.symbol)
        }
        .accessibilityLabel(action.title)
        .help("\(action.title) (⌥⌘J)")
    }
}

struct ContextButton: View {
    let context: SessionContext?
    var arrowEdge = Edge.bottom
    @Environment(\.ghosttyTheme) private var theme
    @State private var isShown = false

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let fill = context.flatMap { context in context.window.map { Double(context.tokens) / Double($0) } }
        let percent = fill?.formatted(.wholePercent)
        Button { isShown.toggle() } label: {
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
        .help("Context")
        .popover(isPresented: $isShown, arrowEdge: arrowEdge) {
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
