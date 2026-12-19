import SwiftUI

struct ConversationFindBar: View {
    @Environment(Store.self) private var store
    @State private var selection: TextSelection?
    @FocusState private var isFocused: Bool

    var body: some View {
        let query = Binding(get: { store.conversationFind?.query ?? "" }, set: { store.conversationFind?.query = $0 })
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Find", text: query, selection: $selection, prompt: Text("Find"))
                .textFieldStyle(.plain)
                .frame(width: 180)
                .focused($isFocused)
                .onKeyPress(.return, phases: .down) { press in
                    store.stepConversationFind(backwards: press.modifiers.contains(.shift))
                    return .handled
                }
                .onExitCommand { store.closeConversationFind() }
            Text("9999 of 9999")
                .hidden()
                .overlay(alignment: .trailing) { Text(count) }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
            HStack(spacing: 2) {
                Button("Previous Match", systemImage: "chevron.up") { store.stepConversationFind(backwards: true) }
                    .help("Previous Match (⇧⌘G)")
                Button("Next Match", systemImage: "chevron.down") { store.stepConversationFind(backwards: false) }
                    .help("Next Match (⌘G)")
                Button("Close", systemImage: "xmark") { store.closeConversationFind() }
                    .help("Close (esc)")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        // swiftlint:disable:next glass_in_content - floating find bar chrome in the top safeAreaInset
        .glassEffect(.regular, in: .capsule)
        .onChange(of: store.conversationFind?.focusRequests, initial: true) {
            isFocused = true
            selection = TextSelection(range: query.wrappedValue.startIndex..<query.wrappedValue.endIndex)
        }
    }

    private var count: String {
        guard let find = store.conversationFind, !find.query.isEmpty else { return "" }

        if find.total == 0 { return "No results" }
        return find.selected.map { "\($0 + 1) of \(find.total)" } ?? ""
    }
}

extension Store {
    var isConversationFindAvailable: Bool {
        selectedConversationIsVisible && selectedShowsConversation && selectedTabID == mainTabID && mainTabID.flatMap { conversationModels[$0]?.openSubagent } == nil
    }

    func openConversationFind() {
        conversationFind = conversationFind ?? ConversationFind()
        conversationFind?.focusRequests += 1
    }

    func stepConversationFind(backwards: Bool) {
        conversationFind?.isBackwards = backwards
        conversationFind?.steps += 1
    }

    func closeConversationFind() {
        conversationFind = nil
        conversationFocusRequests += 1
    }
}
